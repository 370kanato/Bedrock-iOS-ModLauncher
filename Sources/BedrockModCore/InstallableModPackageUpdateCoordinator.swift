import Foundation

public enum InstallableModPackageUpdateError: Error, Equatable, CustomStringConvertible {
    case permissionDenied(modID: String, permissions: [String])

    public var description: String {
        switch self {
        case .permissionDenied(let id, let permissions):
            return "MOD \(id) is missing permission grants: \(permissions.joined(separator: ", "))"
        }
    }
}

public struct InstallableModPackageUpdateResult: Equatable, Sendable {
    public let installed: InstallableModPackageReference
    public let previousEnabledPackages: [InstallableModPackageReference]
    public let activated: Bool

    public init(
        installed: InstallableModPackageReference,
        previousEnabledPackages: [InstallableModPackageReference],
        activated: Bool
    ) {
        self.installed = installed
        self.previousEnabledPackages = previousEnabledPackages
        self.activated = activated
    }
}

/// Coordinates package installation with persisted enablement and crash recovery.
public enum InstallableModPackageUpdateCoordinator {
    private static let transactionLock = NSRecursiveLock()

    /// Runs host startup/session activation under the same lock as package
    /// enable, disable, update, permission-revocation, and removal transactions.
    /// Incoming archive import must finish before entering this critical section.
    public static func withActivationTransaction<T>(_ operation: () throws -> T) rethrows -> T {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        return try operation()
    }

    /// Persists a user's enable/disable choice under the same transaction lock
    /// used by install, update, remove, and startup reconciliation.
    public static func setEnabled(
        _ enabled: Bool,
        modID: String,
        version: String,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore
    ) throws {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        try packageStore.withExclusiveAccess {
            if enabled {
                let isInstalled = try packageStore.containsInstalledPackage(modID: modID, version: version)
                guard isInstalled else {
                    throw InstallableModPackageStoreError.invalidPackageDirectory
                }
            }
            _ = try activationStore.setEnabled(enabled, modID: modID, version: version)
        }
    }

    @discardableResult
    public static func installAndActivate(
        archiveAt archiveURL: URL,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        journalStore: InstallableModPackageUpdateJournalStore,
        permissionStore: ModPermissionStore? = nil
    ) throws -> InstallableModPackageUpdateResult {
        transactionLock.lock()
        defer { transactionLock.unlock() }

        return try packageStore.withExclusiveAccess {
            try installAndActivateExclusively(
                archiveAt: archiveURL,
                packageStore: packageStore,
                activationStore: activationStore,
                journalStore: journalStore,
                permissionStore: permissionStore
            )
        }
    }

    private static func installAndActivateExclusively(
        archiveAt archiveURL: URL,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        journalStore: InstallableModPackageUpdateJournalStore,
        permissionStore: ModPermissionStore?
    ) throws -> InstallableModPackageUpdateResult {
        let previous = try activationStore.load().enabledPackages
        // Persist the recovery intent before touching the package store. This closes
        // the crash window where extraction succeeded but no journal existed yet.
        let preview = try packageStore.inspectArchive(at: archiveURL)
        let requestedPermissions = preview.manifest.permissions.map(\.id)
        if !requestedPermissions.isEmpty {
            guard let permissionStore else {
                throw InstallableModPackageUpdateError.permissionDenied(
                    modID: preview.manifest.id,
                    permissions: requestedPermissions.sorted()
                )
            }
            do {
                try permissionStore.authorize(requestedPermissions, for: preview.manifest.id)
            } catch let error as ModPermissionError {
                if case .denied(_, let permissions) = error {
                    throw InstallableModPackageUpdateError.permissionDenied(
                        modID: preview.manifest.id,
                        permissions: permissions
                    )
                }
                throw error
            }
        }
        let installed = InstallableModPackageReference(
            modID: preview.id,
            version: preview.version
        )
        let previousForMod = previous.filter { $0.modID == installed.modID }
        // A failed duplicate install must never delete a package that was already
        // present before this transaction. Recovery cleanup owns only new installs.
        let packageExistedBeforeTransaction = try packageStore.containsInstalledPackage(
            modID: installed.modID,
            version: installed.version
        )
        let next = previous.filter { $0.modID != installed.modID } + [installed]
        let transactionID = UUID()
        try journalStore.begin(.init(
            transactionID: transactionID,
            installedPackage: installed,
            previousEnabledPackages: previous,
            // Start conservatively: until install succeeds, recovery must not
            // assume that a package appearing at this path belongs to this transaction.
            packageExistedBeforeTransaction: true
        ))

        let installedPackage: InstalledModPackage
        do {
            installedPackage = try packageStore.install(archiveAt: archiveURL)
        } catch {
            // The store's installer owns and cleans its private staging directory.
            // Never infer ownership from "package now exists": another installer may
            // have created that exact version after the preflight check.
            try journalStore.clear()
            throw error
        }

        try journalStore.recordPackageOwnership(
            transactionID: transactionID,
            packageExistedBeforeTransaction: packageExistedBeforeTransaction
        )

        guard installedPackage.manifest.id == installed.modID,
              installedPackage.manifest.version == installed.version else {
            // Installation returned successfully, so this exact returned package is
            // owned by this transaction even if the source archive changed after preview.
            do {
                try packageStore.remove(
                    modID: installedPackage.manifest.id,
                    version: installedPackage.manifest.version
                )
                try journalStore.clear()
            } catch {
                // Keep the pending journal if cleanup cannot complete.
                throw error
            }
            throw InstallableModPackageStoreError.invalidPackageDirectory
        }

        do {
            _ = try activationStore.replaceEnabledPackages(next)
            try journalStore.markCommitted(transactionID: transactionID)
        } catch {
            let activationError = error
            do {
                _ = try activationStore.replaceEnabledPackages(previous)
                try packageStore.remove(modID: installed.modID, version: installed.version)
                try journalStore.clear()
            } catch {
                // Keep a pending journal and the package if rollback itself cannot finish.
                throw error
            }
            throw activationError
        }

        // A committed journal left behind by a failed unlink is safe: startup recovery
        // recognizes the committed phase and only clears the journal.
        try? journalStore.clear()
        return InstallableModPackageUpdateResult(
            installed: installed,
            previousEnabledPackages: previousForMod,
            activated: true
        )
    }

    /// Installs a candidate MOD package, runs the host health proof, and restores
    /// the previous activation set if any required check fails. The caller supplies
    /// real host checks; this method never treats installation alone as healthy.
    @discardableResult
    public static func installAndActivateWithHealth(
        archiveAt archiveURL: URL,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        journalStore: InstallableModPackageUpdateJournalStore,
        healthCoordinator: BeModUpdateHealthCoordinator,
        permissionStore: ModPermissionStore? = nil,
        runHealthCheck: (BeModUpdateHealthCheck) throws -> Void
    ) throws -> InstallableModPackageUpdateResult {
        transactionLock.lock()
        defer { transactionLock.unlock() }

        let preview = try packageStore.inspectArchive(at: archiveURL)
        let previous = try activationStore.load().enabledPackages
        let previousForMod = previous.filter { $0.modID == preview.id }
        let previousVersion = previousForMod.first?.version ?? "0.0.0"
        let candidate = InstallableModPackageReference(modID: preview.id, version: preview.version)
        let existedBefore = try packageStore.containsInstalledPackage(modID: preview.id, version: preview.version)
        var updateResult: InstallableModPackageUpdateResult?

        _ = try healthCoordinator.apply(
            componentID: "mod.\(preview.id)",
            previousVersion: previousVersion,
            candidateVersion: preview.version,
            activateCandidate: {
                updateResult = try installAndActivate(
                    archiveAt: archiveURL,
                    packageStore: packageStore,
                    activationStore: activationStore,
                    journalStore: journalStore,
                    permissionStore: permissionStore
                )
            },
            runHealthCheck: runHealthCheck,
            restorePrevious: { _ in
                _ = try activationStore.replaceEnabledPackages(previous)
                if !existedBefore,
                   try packageStore.containsInstalledPackage(modID: candidate.modID, version: candidate.version) {
                    try packageStore.remove(modID: candidate.modID, version: candidate.version)
                }
            }
        )
        guard let updateResult else {
            throw InstallableModPackageStoreError.invalidPackageDirectory
        }
        return updateResult
    }

    /// Applies explicit permission consent and installs under one package transaction.
    /// The previous grant set is restored if the install transaction fails.
    public static func installAndActivateWithConsent(
        archiveAt archiveURL: URL,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        journalStore: InstallableModPackageUpdateJournalStore,
        permissionStore: ModPermissionStore,
        consentedPermissions: Set<String>
    ) throws -> (update: InstallableModPackageUpdateResult, manifest: InstallableModManifest) {
        transactionLock.lock()
        defer { transactionLock.unlock() }

        return try packageStore.withExclusiveAccess {
            let preview = try packageStore.inspectArchive(at: archiveURL)
            let requested = Set(preview.permissions.map(\.id))
            let previousGrants = try permissionStore.grantConsentedPermissions(
                consentedPermissions,
                for: preview.id,
                requiring: requested
            )

            do {
                let update = try installAndActivateExclusively(
                    archiveAt: archiveURL,
                    packageStore: packageStore,
                    activationStore: activationStore,
                    journalStore: journalStore,
                    permissionStore: permissionStore
                )
                guard update.installed.modID == preview.id,
                      update.installed.version == preview.version else {
                    let current = try activationStore.load().enabledPackages
                    let retained = current.filter { $0.modID != update.installed.modID }
                    _ = try activationStore.replaceEnabledPackages(retained + update.previousEnabledPackages)
                    try packageStore.remove(modID: update.installed.modID, version: update.installed.version)
                    throw InstallableModPackageStoreError.invalidPackageDirectory
                }
                return (update, preview)
            } catch {
                let installError = error
                do {
                    try permissionStore.setGrantedPermissions(previousGrants, for: preview.id)
                } catch {
                    throw NSError(
                        domain: "org.bedrockios.bemod.permission-rollback",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Package installation failed (\(installError.localizedDescription)) and previous permission grants could not be restored (\(error.localizedDescription)). Review this MOD's grants in Settings."]
                    )
                }
                throw installError
            }
        }
    }

    /// Revokes one permission only after disabling the MOD's selected package,
    /// serialized against install/update transactions.
    public static func revokePermissionAndDeactivate(
        _ permissionID: String,
        from modID: String,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        permissionStore: ModPermissionStore
    ) throws {
        transactionLock.lock()
        defer { transactionLock.unlock() }

        var firstError: Error?
        do {
            try packageStore.withExclusiveAccess {
                let current = try activationStore.load()
                let retained = current.enabledPackages.filter { $0.modID != modID }
                if retained != current.enabledPackages {
                    _ = try activationStore.replaceEnabledPackages(retained)
                }
                try permissionStore.revoke(permissionID, from: modID)
            }
        } catch {
            firstError = error
        }

        if firstError != nil {
            // Permission denial is safety-critical and must not depend on a healthy
            // package directory. Retry the independent stores without package access.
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
        if let firstError { throw firstError }
    }

    /// Reconciles desired activation under the same transaction lock used by
    /// install/remove so an in-process package operation cannot race the scan result.
    @discardableResult
    public static func reconcileActivation(
        installedPackages: Set<InstallableModPackageReference>,
        activationStore: InstallableModPackageActivationStore
    ) throws -> InstallableModActivationConfiguration {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        return try activationStore.reconcileInstalledPackages(installedPackages)
    }

    /// Re-reads the canonical package store while holding the transaction lock,
    /// then reconciles activation against that fresh snapshot atomically.
    @discardableResult
    public static func reconcileActivation(
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore
    ) throws -> InstallableModActivationConfiguration {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        return try packageStore.withExclusiveAccess {
            let installed = try packageStore.installedPackageReferencesWithoutIncomingImport()
            return try activationStore.reconcileInstalledPackages(installed)
        }
    }

    /// Reconciles activation and returns the matching installed package snapshot
    /// under one package transaction. Callers must import Incoming archives before
    /// entering this method to preserve the global lock order.
    public static func reconcileActivationAndLoadPackages(
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore
    ) throws -> (activation: InstallableModActivationConfiguration, installedPackages: [InstalledModPackage]) {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        return try packageStore.withExclusiveAccess {
            let installed = try packageStore.installedPackagesWithoutIncomingImport()
            let references = Set(installed.map {
                InstallableModPackageReference(modID: $0.manifest.id, version: $0.manifest.version)
            })
            let activation = try activationStore.reconcileInstalledPackages(references)
            return (activation, installed)
        }
    }

    /// Clears every desired package version for a MOD ID without removing its files.
    /// Permission revocation uses this before deleting a grant so next-launch selection
    /// cannot race an install/update transaction and retain a now-unauthorized package.
    public static func deactivate(
        modID: String,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore
    ) throws {
        transactionLock.lock()
        defer { transactionLock.unlock() }

        try packageStore.withExclusiveAccess {
            let current = try activationStore.load()
            let retained = current.enabledPackages.filter { $0.modID != modID }
            guard retained != current.enabledPackages else { return }
            _ = try activationStore.replaceEnabledPackages(retained)
        }
    }

    /// Removes a stored package and clears its desired activation under the same
    /// transaction lock used by install/update. This prevents an install/remove race
    /// from leaving activation enabled for a package that was just deleted.
    public static func removeAndDeactivate(
        modID: String,
        version: String,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        permissionStore: ModPermissionStore? = nil
    ) throws {
        transactionLock.lock()
        defer { transactionLock.unlock() }

        try packageStore.withExclusiveAccess {
            // Clear desired activation first. If filesystem removal fails, the package
            // remains safely disabled and can be removed again after the error is fixed.
            _ = try activationStore.setEnabled(false, modID: modID, version: version)
            if try packageStore.containsInstalledPackage(modID: modID, version: version) {
                try packageStore.remove(modID: modID, version: version)
            }
            if let permissionStore {
                let remaining = try packageStore.installedPackageReferencesWithoutIncomingImport()
                if !remaining.contains(where: { $0.modID == modID }) {
                    try permissionStore.setGrantedPermissions([], for: modID)
                }
            }
        }
    }

    /// Runs crash recovery under the same transaction lock as install/remove.
    @discardableResult
    public static func recoverIfNeeded(
        journalStore: InstallableModPackageUpdateJournalStore,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        permissionStore: ModPermissionStore? = nil
    ) throws -> Bool {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let recovered = try packageStore.withExclusiveAccess {
            try journalStore.recover(
                activationStore: activationStore,
                packageStore: packageStore
            )
        }
        if let permissionStore {
            // Consent can be persisted immediately before the package journal is
            // created. If the process crashes in that narrow window, prune grants
            // that no installed manifest currently requests before package startup.
            let installed = try packageStore.installedPackagesWithoutIncomingImport()
            var requestedByMOD: [String: Set<String>] = [:]
            for package in installed {
                requestedByMOD[package.manifest.id, default: []]
                    .formUnion(package.manifest.permissions.map(\.id))
            }
            for (modID, grants) in try permissionStore.allGrantedPermissions() {
                let retained = grants.intersection(requestedByMOD[modID] ?? [])
                if retained != grants {
                    try permissionStore.setGrantedPermissions(retained, for: modID)
                }
            }
        }
        return recovered
    }

    @discardableResult
    public static func rollback(
        _ update: InstallableModPackageUpdateResult,
        activationStore: InstallableModPackageActivationStore
    ) throws -> InstallableModActivationConfiguration {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let current = try activationStore.load().enabledPackages
        let retained = current.filter { $0.modID != update.installed.modID }
        return try activationStore.replaceEnabledPackages(retained + update.previousEnabledPackages)
    }
}
