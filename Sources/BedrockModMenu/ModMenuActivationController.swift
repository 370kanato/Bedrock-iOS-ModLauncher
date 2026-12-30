import Foundation
import BedrockModCore

public enum ModMenuActivationError: Error, Equatable {
    case modNotEmbedded(String)
    case missingManifest(String)
    case dependencyNotEmbedded(String)
    case tooManyRuntimeMods
    case unsafeActivationOrderFile
    case activationOrderRollbackFailed
    case requiredDependency(String)
    case permissionDenied(modID: String, permissions: [String])
}

/// Persists the user's root selections and a dependency-first plain-text order
/// consumed by the native Bootstrap on the next Minecraft launch.
public final class ModMenuActivationController: @unchecked Sendable {
    private let store: ModActivationStore
    private let selectionChangeLock = NSRecursiveLock()
    private let embeddedModIDs: Set<String>
    private let installedManifests: [String: ModManifest]
    private let permissionStore: ModPermissionStore?
    public let activationOrderURL: URL

    public init(
        configurationURL: URL,
        embeddedModIDs: Set<String>,
        installedManifests: [String: ModManifest],
        activationOrderURL: URL? = nil,
        permissionStore: ModPermissionStore? = nil
    ) {
        self.store = ModActivationStore(fileURL: configurationURL)
        self.embeddedModIDs = embeddedModIDs
        self.installedManifests = installedManifests
        self.permissionStore = permissionStore
        self.activationOrderURL = activationOrderURL
            ?? configurationURL.deletingLastPathComponent()
                .appendingPathComponent("activation-order.txt", isDirectory: false)
    }

    public static func defaultConfigurationURL(
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let support = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return support
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("activation.json", isDirectory: false)
    }

    public func loadSelection() throws -> ModActivationConfiguration {
        selectionChangeLock.lock()
        defer { selectionChangeLock.unlock() }
        let configuration = try store.load()
        try validateEmbedded(configuration.enabledModIDs)
        return configuration
    }

    /// Includes dependencies that will be enabled automatically for the selected roots.
    public func loadEffectiveSelection() throws -> Set<String> {
        selectionChangeLock.lock()
        defer { selectionChangeLock.unlock() }
        return Set(try resolveOrder(for: loadSelection().enabledModIDs))
    }

    /// MODs enabled only as transitive dependencies, not as explicit user roots.
    public func loadRequiredDependencyIDs() throws -> Set<String> {
        selectionChangeLock.lock()
        defer { selectionChangeLock.unlock() }
        let roots = Set(try loadSelection().enabledModIDs)
        // Derive this from the resolver's effective result rather than walking
        // every declared edge: incompatible optional dependencies are deliberately
        // skipped by the resolver and must not appear locked in the menu.
        return Set(try resolveOrder(for: Array(roots))).subtracting(roots)
    }

    /// Adapter for ModMenuView. Each successful change updates both the JSON
    /// preference and the dependency-first order consumed by native Bootstrap.
    public func selectionChangeHandler() -> @Sendable (String, Bool) throws -> Set<String> {
        { [self] modID, enabled in
            selectionChangeLock.lock()
            defer { selectionChangeLock.unlock() }
            _ = try self.setEnabled(enabled, for: modID)
            return try self.loadRequiredDependencyIDs()
        }
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool, for modID: String) throws -> ModActivationConfiguration {
        selectionChangeLock.lock()
        defer { selectionChangeLock.unlock() }
        try validateEmbedded([modID])
        var proposed = try store.load().enabledModIDs
        if enabled {
            if !proposed.contains(modID) { proposed.append(modID) }
        } else {
            proposed.removeAll { $0 == modID }
            if try resolveOrder(for: proposed).contains(modID) {
                throw ModMenuActivationError.requiredDependency(modID)
            }
        }
        return try persist(proposed)
    }

    @discardableResult
    public func replaceSelection(_ modIDs: [String]) throws -> ModActivationConfiguration {
        selectionChangeLock.lock()
        defer { selectionChangeLock.unlock() }
        try validateEmbedded(modIDs)
        return try persist(modIDs)
    }

    private func persist(_ rootIDs: [String]) throws -> ModActivationConfiguration {
        try validateEmbedded(rootIDs)
        try ModManifestValidator.validateCatalog(installedManifests)
        for id in rootIDs where installedManifests[id] == nil {
            throw ModMenuActivationError.missingManifest(id)
        }

        let ordered = try ModDependencyResolver.resolve(
            enabledModIDs: rootIDs,
            manifests: installedManifests
        )
        guard ordered.count <= ModActivationOrderCodec.maximumMODs else {
            throw ModMenuActivationError.tooManyRuntimeMods
        }
        for manifest in ordered where !embeddedModIDs.contains(manifest.id) {
            throw ModMenuActivationError.dependencyNotEmbedded(manifest.id)
        }
        for manifest in ordered where !manifest.requestedPermissions.isEmpty {
            guard let permissionStore else {
                throw ModMenuActivationError.permissionDenied(
                    modID: manifest.id,
                    permissions: manifest.requestedPermissions.sorted()
                )
            }
            do {
                try permissionStore.authorize(manifest.requestedPermissions, for: manifest.id)
            } catch let error as ModPermissionError {
                if case .denied(_, let permissions) = error {
                    throw ModMenuActivationError.permissionDenied(modID: manifest.id, permissions: permissions)
                }
                throw error
            }
        }

        _ = try store.load()
        let data = try ModActivationOrderCodec.encode(dependencyFirstIDs: ordered.map(\.id))
        let manager = FileManager.default
        let hadPreviousOrder = manager.fileExists(atPath: activationOrderURL.path)
        let previousOrderData = try readExistingActivationOrder()
        do {
            try writeActivationOrder(data)
            return try store.replaceEnabledModIDs(rootIDs)
        } catch {
            do {
                if hadPreviousOrder, let previousOrderData {
                    try writeActivationOrder(previousOrderData)
                } else if manager.fileExists(atPath: activationOrderURL.path) {
                    try manager.removeItem(at: activationOrderURL)
                }
            } catch {
                throw ModMenuActivationError.activationOrderRollbackFailed
            }
            throw error
        }
    }

    private func resolveOrder(for rootIDs: [String]) throws -> [String] {
        for id in rootIDs where installedManifests[id] == nil {
            throw ModMenuActivationError.missingManifest(id)
        }
        let ordered = try ModDependencyResolver.resolve(
            enabledModIDs: rootIDs,
            manifests: installedManifests
        ).map(\.id)
        guard ordered.count <= ModActivationOrderCodec.maximumMODs else {
            throw ModMenuActivationError.tooManyRuntimeMods
        }
        for id in ordered where !embeddedModIDs.contains(id) {
            throw ModMenuActivationError.dependencyNotEmbedded(id)
        }
        return ordered
    }

    private func readExistingActivationOrder() throws -> Data? {
        let manager = FileManager.default
        try validateActivationOrderParent(createIfMissing: false)
        try rejectActivationOrderFileSymlink()
        guard manager.fileExists(atPath: activationOrderURL.path) else { return nil }
        let values = try activationOrderURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            throw ModMenuActivationError.unsafeActivationOrderFile
        }
        let attributes = try manager.attributesOfItem(atPath: activationOrderURL.path)
        guard let size = attributes[.size] as? NSNumber, size.uint64Value <= UInt64(ModActivationOrderCodec.maximumBytes) else {
            throw ModMenuActivationError.tooManyRuntimeMods
        }
        let data = try Data(contentsOf: activationOrderURL)
        guard data.count <= ModActivationOrderCodec.maximumBytes else {
            throw ModMenuActivationError.tooManyRuntimeMods
        }
        return data
    }

    private func writeActivationOrder(_ data: Data) throws {
        let manager = FileManager.default
        try validateActivationOrderParent(createIfMissing: true)
        try rejectActivationOrderFileSymlink()
        if manager.fileExists(atPath: activationOrderURL.path) {
            let values = try activationOrderURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else {
                throw ModMenuActivationError.unsafeActivationOrderFile
            }
        }
        guard data.count <= ModActivationOrderCodec.maximumBytes else { throw ModMenuActivationError.tooManyRuntimeMods }
        try data.write(to: activationOrderURL, options: [.atomic])
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: activationOrderURL.path)
    }

    private func rejectActivationOrderFileSymlink() throws {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: activationOrderURL.path)) != nil {
            throw ModMenuActivationError.unsafeActivationOrderFile
        }
    }

    /// Validates the existing parent before creating the activation-order
    /// directory. Recursive directory creation could follow a pre-existing
    /// symlink and redirect the order file outside the app's managed container.
    private func validateActivationOrderParent(createIfMissing: Bool) throws {
        let manager = FileManager.default
        let directory = activationOrderURL.deletingLastPathComponent()
        let ancestor = directory.deletingLastPathComponent()
        guard let ancestorValues = try? ancestor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              ancestorValues.isDirectory == true, ancestorValues.isSymbolicLink != true else {
            throw ModMenuActivationError.unsafeActivationOrderFile
        }
        if manager.fileExists(atPath: directory.path) {
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw ModMenuActivationError.unsafeActivationOrderFile
            }
        } else if createIfMissing {
            try manager.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw ModMenuActivationError.unsafeActivationOrderFile
            }
        }
    }

    private func validateEmbedded(_ modIDs: [String]) throws {
        for id in modIDs where !embeddedModIDs.contains(id) {
            throw ModMenuActivationError.modNotEmbedded(id)
        }
    }
}
