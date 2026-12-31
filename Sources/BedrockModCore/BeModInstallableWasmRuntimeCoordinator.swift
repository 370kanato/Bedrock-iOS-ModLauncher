import Foundation

/// Connects the validated v2 package store and its persisted enablement intent
/// to the WASM session manager. This is the first executable path for installable
/// WASM packages; it deliberately does not pretend that Minecraft gameplay APIs
/// (player/world/entity/tick/render) exist.
public final class BeModInstallableWasmRuntimeCoordinator {
    public enum CoordinatorError: Error, Equatable, LocalizedError {
        case packageNotInstalled(String, String)
        case packageNotEnabled(String, String)
        case unsupportedRuntime(String)
        case incompatibleTarget(String)
        case unsafePayload(String)
        case payloadTooLarge(String)
        case invalidAPIRequirement(String)
        case permissionDenied(String, [String])
        case apiPermissionNotDeclared(String, [String])

        public var errorDescription: String? {
            switch self {
            case .packageNotInstalled(let id, let version):
                return "Installed package not found: \(id)@\(version)"
            case .packageNotEnabled(let id, let version):
                return "Package is not enabled: \(id)@\(version)"
            case .unsupportedRuntime(let id):
                return "Package runtime is not executable by the WASM runtime: \(id)"
            case .incompatibleTarget(let id):
                return "Package does not target this iOS Minecraft Bedrock version: \(id)"
            case .unsafePayload(let id):
                return "WASM payload is not a safe regular file: \(id)"
            case .payloadTooLarge(let id):
                return "WASM payload exceeds the runtime module limit: \(id)"
            case .invalidAPIRequirement(let id):
                return "Package contains an invalid host API requirement: \(id)"
            case .permissionDenied(let id, let permissions):
                return "MOD \(id) is missing explicit grants: \(permissions.joined(separator: ", "))"
            case .apiPermissionNotDeclared(let id, let permissions):
                return "MOD \(id) does not declare permissions required by its host APIs: \(permissions.joined(separator: ", "))"
            }
        }
    }

    private let packageStore: InstallableModPackageStore
    private let activationStore: InstallableModPackageActivationStore
    private let isolationStore: BeModRuntimeIsolationStore
    private let runtimeManager: BeModWasmModRuntimeManager
    private let permissionStore: ModPermissionStore
    private let minecraftVersion: String
    private let fileManager: FileManager

    public init(
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        isolationStore: BeModRuntimeIsolationStore,
        runtimeManager: BeModWasmModRuntimeManager,
        permissionStore: ModPermissionStore,
        minecraftVersion: String,
        fileManager: FileManager = .default
    ) {
        self.packageStore = packageStore
        self.activationStore = activationStore
        self.isolationStore = isolationStore
        self.runtimeManager = runtimeManager
        self.permissionStore = permissionStore
        self.minecraftVersion = minecraftVersion
        self.fileManager = fileManager
    }

    /// Starts only exact package versions selected by the user. A package is
    /// re-discovered and revalidated from disk immediately before its bytes are read.
    /// A failed package does not prevent later selected packages from being attempted.
    @discardableResult
    public func startEnabledPackages(
        shouldContinue: @escaping @Sendable () -> Bool = { true }
    ) throws -> [String: String] {
        // Incoming import must finish before taking the shared activation lock:
        // import itself enters the package transaction coordinator. After that,
        // keep one activation transaction open through reconciliation AND session
        // creation so a concurrent disable/revoke/remove cannot be overwritten by
        // a stale startup snapshot.
        guard shouldContinue() else { return [:] }
        _ = try packageStore.installedPackages()
        guard shouldContinue() else { return [:] }
        return try InstallableModPackageUpdateCoordinator.withActivationTransaction {
            guard shouldContinue() else { return [:] }
            let snapshot = try InstallableModPackageUpdateCoordinator.reconcileActivationAndLoadPackages(
                packageStore: packageStore,
                activationStore: activationStore
            )
            let activation = snapshot.activation
            let installed = snapshot.installedPackages
            let byReference = Dictionary(uniqueKeysWithValues: installed.map {
                (InstallableModPackageReference(modID: $0.manifest.id, version: $0.manifest.version), $0)
            })

            var failures: [String: String] = [:]
            let alreadyRunning = Set(runtimeManager.activeMODIDs)
            for reference in activation.enabledPackages {
                guard shouldContinue() else { break }
                // Repeated host/window activation must not attempt to create a second
                // instance for a package that is already live.
                if alreadyRunning.contains(reference.modID) { continue }
                do {
                    guard let package = byReference[reference] else {
                        throw CoordinatorError.packageNotInstalled(reference.modID, reference.version)
                    }
                    _ = try start(package: package)
                } catch {
                    failures[reference.modID] = String(describing: error)
                }
            }
            return failures
        }
    }

    @discardableResult
    public func start(modID: String, version: String) throws -> BeModWasmRuntimeSession {
        // Import before entering the activation transaction to preserve lock order.
        _ = try packageStore.installedPackages()
        return try InstallableModPackageUpdateCoordinator.withActivationTransaction {
            let packages = try packageStore.installedPackagesWithoutIncomingImport()
            guard let package = packages.first(where: {
                $0.manifest.id == modID && $0.manifest.version == version
            }) else {
                throw CoordinatorError.packageNotInstalled(modID, version)
            }
            guard try activationStore.isEnabled(modID: modID, version: version) else {
                throw CoordinatorError.packageNotEnabled(modID, version)
            }
            return try start(package: package)
        }
    }

    public func stop(modID: String) throws {
        try InstallableModPackageUpdateCoordinator.withActivationTransaction {
            // Persist the disable intent first, but never let a corrupt isolation
            // record prevent the live native handle from being torn down.
            var firstError: Error?
            do {
                try InstallableModPackageUpdateCoordinator.deactivate(
                    modID: modID,
                    packageStore: packageStore,
                    activationStore: activationStore
                )
            } catch {
                firstError = error
                // If package-store access failed, still attempt to persist the
                // disable intent directly through the activation store.
                do {
                    let retained = try activationStore.load().enabledPackages.filter { $0.modID != modID }
                    _ = try activationStore.replaceEnabledPackages(retained)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            do {
                let records = try isolationStore.allRecords().filter {
                    $0.identity.id == modID && $0.desiredEnabled
                }
                for record in records {
                    do {
                        try isolationStore.setDesiredEnabled(false, for: record.identity)
                    } catch {
                        if firstError == nil { firstError = error }
                    }
                }
            } catch {
                if firstError == nil { firstError = error }
            }
            _ = runtimeManager.stopIfRunning(modID: modID)
            do {
                _ = try isolationStore.markAllStoppedAndDisabled(forMODID: modID)
            } catch {
                if firstError == nil { firstError = error }
            }
            if let firstError { throw firstError }
        }
    }

    /// Revokes durable consent and synchronously tears down the matching live
    /// WASM instance before returning. The activation transaction excludes a
    /// concurrent start/update/remove; session.stop() clears its cached game
    /// snapshot and destroys the handle before this method reports completion.
    public func revokePermission(_ permissionID: String, from modID: String) throws {
        // Close admission before waiting for the activation transaction. A queued
        // dispatcher callback must not win the race while this call is waiting
        // behind another package operation. Recheck inside the transaction too,
        // because a concurrent start may have completed before we acquire it.
        runtimeManager.preventNewCalls(modID: modID)
        try InstallableModPackageUpdateCoordinator.withActivationTransaction {
            runtimeManager.preventNewCalls(modID: modID)
            var firstError: Error?
            do {
                try InstallableModPackageUpdateCoordinator.revokePermissionAndDeactivate(
                    permissionID,
                    from: modID,
                    packageStore: packageStore,
                    activationStore: activationStore,
                    permissionStore: permissionStore
                )
            } catch {
                firstError = error
                // Best-effort fallback keeps permission denial and activation
                // disabled even if the package-store lock/path itself is damaged.
                do {
                    let retained = try activationStore.load().enabledPackages.filter { $0.modID != modID }
                    _ = try activationStore.replaceEnabledPackages(retained)
                } catch {
                    if firstError == nil { firstError = error }
                }
                do {
                    try permissionStore.revoke(permissionID, from: modID)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }

            // Teardown is unconditional. Do not call bemod_on_stop here: it is
            // guest code and must not execute after a revoke request, especially
            // when the permission store itself is unavailable.
            _ = runtimeManager.stopIfRunning(modID: modID, invokeStopExport: false)
            do {
                _ = try isolationStore.markAllStoppedAndDisabled(forMODID: modID)
            } catch {
                if firstError == nil { firstError = error }
            }
            if let firstError { throw firstError }
        }
    }

    /// Stops one live generation after a successful package update while
    /// preserving the user's next-launch activation selection for the new version.
    public func stopLiveSessionPreservingActivation(modID: String) throws {
        try InstallableModPackageUpdateCoordinator.withActivationTransaction {
            _ = runtimeManager.stopIfRunning(modID: modID)
            _ = try isolationStore.markAllStoppedAndDisabled(forMODID: modID)
        }
    }

    /// Process teardown/background suspension stops live instances but preserves
    /// the user's package enablement selection for the next host launch.
    public func stopAll() {
        InstallableModPackageUpdateCoordinator.withActivationTransaction {
            runtimeManager.stopAll()
        }
    }

    public var activeMODIDs: [String] { runtimeManager.activeMODIDs }

    private func start(package: InstalledModPackage) throws -> BeModWasmRuntimeSession {
        let manifest = package.manifest
        guard manifest.runtime.kind == .wasm else {
            throw CoordinatorError.unsupportedRuntime(manifest.id)
        }
        guard manifest.target.platform == "ios",
              manifest.target.game == "minecraft-bedrock",
              manifest.target.minecraftVersions.contains(minecraftVersion) else {
            throw CoordinatorError.incompatibleTarget(manifest.id)
        }
        let requirements: [BeModWasmAPIRequirement]
        let availableAPIs: Set<String>
        let apiPermissions: Set<String>
        do {
            requirements = try manifest.apiRequirements.map {
                try BeModWasmAPIRequirement(id: $0.id, version: $0.version, optional: $0.optional)
            }
            availableAPIs = try BeModWasmHostAPIVersionRegistry.validate(requirements)
            apiPermissions = try BeModWasmHostAPIVersionRegistry.requiredPermissions(for: availableAPIs)
        } catch {
            throw CoordinatorError.invalidAPIRequirement(manifest.id)
        }

        // Manifest declarations are requests, never grants. Each admitted host
        // API must have its required permissions declared, and every declared
        // permission must have an explicit durable user grant.
        let declaredPermissions = Set(manifest.permissions.map(\.id))
        let undeclared = apiPermissions.subtracting(declaredPermissions).sorted()
        guard undeclared.isEmpty else {
            throw CoordinatorError.apiPermissionNotDeclared(manifest.id, undeclared)
        }
        do {
            try permissionStore.authorize(Array(declaredPermissions.union(apiPermissions)), for: manifest.id)
        } catch let error as ModPermissionError {
            if case .denied(_, let permissions) = error {
                throw CoordinatorError.permissionDenied(manifest.id, permissions)
            }
            throw error
        }

        let payloadURL = package.payloadURL.standardizedFileURL
        let rootURL = package.packageURL.standardizedFileURL
        let expectedPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard payloadURL.path.hasPrefix(expectedPrefix),
              let values = try? payloadURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CoordinatorError.unsafePayload(manifest.id)
        }
        let attributes = try fileManager.attributesOfItem(atPath: payloadURL.path)
        guard let size = attributes[.size] as? NSNumber,
              size.uint64Value > 0,
              size.uint64Value <= UInt64(BeModWasmRuntimeSession.maximumModuleBytes) else {
            throw CoordinatorError.payloadTooLarge(manifest.id)
        }
        let module = try Data(contentsOf: payloadURL, options: [.mappedIfSafe])
        guard !module.isEmpty, module.count <= BeModWasmRuntimeSession.maximumModuleBytes else {
            throw CoordinatorError.payloadTooLarge(manifest.id)
        }

        // Bind quarantine/identity to both the validated manifest and executable
        // module bytes. A manifest-only permission/target/API change must not
        // accidentally inherit the previous package's runtime identity.
        let manifestURL = rootURL.appendingPathComponent("mod.json", isDirectory: false)
        let manifestData = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        var identityMaterial = Data("BeModRuntimePackageV1".utf8)
        var manifestLength = UInt64(manifestData.count).bigEndian
        var moduleLength = UInt64(module.count).bigEndian
        withUnsafeBytes(of: &manifestLength) { identityMaterial.append(contentsOf: $0) }
        identityMaterial.append(manifestData)
        withUnsafeBytes(of: &moduleLength) { identityMaterial.append(contentsOf: $0) }
        identityMaterial.append(module)
        let digest = SHA256Hasher.hexDigest(identityMaterial)
        let identity = try BeModRuntimeIdentity(
            id: manifest.id,
            packageVersion: manifest.version,
            packageDigest: digest,
            runtimeABI: BeModWasmRuntimeSession.supportedABIVersion
        )
        try isolationStore.setDesiredEnabled(true, for: identity)

        return try runtimeManager.start(
            module: module,
            identity: identity,
            apiRequirements: requirements
        )
    }
}
