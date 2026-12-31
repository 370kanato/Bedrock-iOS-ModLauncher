import Foundation

public struct ModActivationConfiguration: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let enabledModIDs: [String]

    public init(schemaVersion: Int = 1, enabledModIDs: [String] = []) {
        self.schemaVersion = schemaVersion
        self.enabledModIDs = enabledModIDs
    }
}

public enum ModActivationStoreError: Error, Equatable, CustomStringConvertible {
    case unsupportedSchemaVersion(Int)
    case invalidModID(String)
    case duplicateModID(String)
    case tooManyEnabledMods
    case configurationTooLarge
    case invalidConfiguration
    case unsafeConfigurationFile

    public var description: String {
        switch self {
        case .unsupportedSchemaVersion(let version): return "Unsupported activation config schema version: \(version)"
        case .invalidModID(let id): return "Invalid MOD ID in activation config: \(id)"
        case .duplicateModID(let id): return "Duplicate enabled MOD ID: \(id)"
        case .tooManyEnabledMods: return "Activation config contains too many enabled MODs"
        case .configurationTooLarge: return "Activation config exceeds the size limit"
        case .invalidConfiguration: return "Activation config is malformed"
        case .unsafeConfigurationFile: return "Activation config path is not a regular file"
        }
    }
}

/// Persists the user's enabled root MOD IDs. Required dependencies are resolved separately
/// and are enabled automatically when a selected MOD depends on them.
public final class ModActivationStore {
    public static let maximumConfigurationBytes = 64 * 1024
    public static let maximumEnabledMods = 256
    private static let idExpression = try! NSRegularExpression(pattern: "^[a-z0-9]+([.-][a-z0-9]+)+$")

    public let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    public func load() throws -> ModActivationConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return try loadUnlocked()
    }

    public func setEnabled(_ enabled: Bool, for modID: String) throws -> ModActivationConfiguration {
        try Self.validateID(modID)
        lock.lock()
        defer { lock.unlock() }
        var ids = Set(try loadUnlocked().enabledModIDs)
        if enabled { ids.insert(modID) } else { ids.remove(modID) }
        return try saveUnlocked(ModActivationConfiguration(enabledModIDs: ids.sorted()))
    }

    public func replaceEnabledModIDs(_ modIDs: [String]) throws -> ModActivationConfiguration {
        guard modIDs.count <= Self.maximumEnabledMods else {
            throw ModActivationStoreError.tooManyEnabledMods
        }
        var seen = Set<String>()
        for id in modIDs {
            try Self.validateID(id)
            guard seen.insert(id).inserted else {
                throw ModActivationStoreError.duplicateModID(id)
            }
        }
        lock.lock()
        defer { lock.unlock() }
        return try saveUnlocked(ModActivationConfiguration(enabledModIDs: modIDs.sorted()))
    }

    public func resolveEnabledMods(manifests: [String: ModManifest]) throws -> [ModManifest] {
        let configuration = try load()
        try ModManifestValidator.validateCatalog(manifests)
        return try ModDependencyResolver.resolve(
            enabledModIDs: configuration.enabledModIDs,
            manifests: manifests
        )
    }

    private func loadUnlocked() throws -> ModActivationConfiguration {
        guard try validateParentDirectory(createIfMissing: false) else {
            return ModActivationConfiguration()
        }
        try rejectConfigurationFileSymlink()
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return ModActivationConfiguration()
        }
        let values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            throw ModActivationStoreError.unsafeConfigurationFile
        }
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        guard let size = attributes[.size] as? NSNumber,
              size.uint64Value <= UInt64(Self.maximumConfigurationBytes) else {
            throw ModActivationStoreError.configurationTooLarge
        }
        let data = try Data(contentsOf: fileURL)
        guard data.count <= Self.maximumConfigurationBytes else {
            throw ModActivationStoreError.configurationTooLarge
        }
        let configuration: ModActivationConfiguration
        do {
            configuration = try JSONDecoder().decode(ModActivationConfiguration.self, from: data)
        } catch {
            throw ModActivationStoreError.invalidConfiguration
        }
        try Self.validate(configuration)
        return configuration
    }

    private func saveUnlocked(_ configuration: ModActivationConfiguration) throws -> ModActivationConfiguration {
        try Self.validate(configuration)
        _ = try validateParentDirectory(createIfMissing: true)
        try rejectConfigurationFileSymlink()
        if fileManager.fileExists(atPath: fileURL.path) {
            let values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else {
                throw ModActivationStoreError.unsafeConfigurationFile
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(configuration)
        guard data.count <= Self.maximumConfigurationBytes else {
            throw ModActivationStoreError.configurationTooLarge
        }
        let hadPreviousFile = fileManager.fileExists(atPath: fileURL.path)
        let previousData: Data?
        if hadPreviousFile {
            let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
            guard let size = attributes[.size] as? NSNumber,
                  size.uint64Value <= UInt64(Self.maximumConfigurationBytes) else {
                throw ModActivationStoreError.configurationTooLarge
            }
            let existing = try Data(contentsOf: fileURL)
            guard existing.count <= Self.maximumConfigurationBytes else {
                throw ModActivationStoreError.configurationTooLarge
            }
            previousData = existing
        } else {
            previousData = nil
        }
        do {
            try data.write(to: fileURL, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            do {
                if hadPreviousFile, let previousData {
                    try previousData.write(to: fileURL, options: [.atomic])
                    try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                } else if fileManager.fileExists(atPath: fileURL.path) {
                    try fileManager.removeItem(at: fileURL)
                }
            } catch {
                throw ModActivationStoreError.unsafeConfigurationFile
            }
            throw error
        }
        return configuration
    }

    /// Validates the existing state-root ancestor before creating the activation
    /// directory. Recursive creation could follow a pre-existing symlink.
    private func validateParentDirectory(createIfMissing: Bool) throws -> Bool {
        let directory = fileURL.deletingLastPathComponent()
        let ancestor = directory.deletingLastPathComponent()
        try rejectSymlink(at: ancestor)
        guard fileManager.fileExists(atPath: ancestor.path) else {
            if createIfMissing { throw ModActivationStoreError.unsafeConfigurationFile }
            return false
        }
        let ancestorValues = try ancestor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard ancestorValues.isDirectory == true, ancestorValues.isSymbolicLink != true else {
            throw ModActivationStoreError.unsafeConfigurationFile
        }

        try rejectSymlink(at: directory)
        if fileManager.fileExists(atPath: directory.path) {
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw ModActivationStoreError.unsafeConfigurationFile
            }
            return true
        }
        guard createIfMissing else { return false }
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw ModActivationStoreError.unsafeConfigurationFile
        }
        return true
    }

    private func rejectConfigurationFileSymlink() throws {
        try rejectSymlink(at: fileURL)
    }

    private func rejectSymlink(at url: URL) throws {
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw ModActivationStoreError.unsafeConfigurationFile
        }
    }

    private static func validate(_ configuration: ModActivationConfiguration) throws {
        guard configuration.schemaVersion == 1 else {
            throw ModActivationStoreError.unsupportedSchemaVersion(configuration.schemaVersion)
        }
        guard configuration.enabledModIDs.count <= maximumEnabledMods else {
            throw ModActivationStoreError.tooManyEnabledMods
        }
        var seen = Set<String>()
        for id in configuration.enabledModIDs {
            try Self.validateID(id)
            guard seen.insert(id).inserted else {
                throw ModActivationStoreError.duplicateModID(id)
            }
        }
    }

    private static func validateID(_ id: String) throws {
        let range = NSRange(id.startIndex..<id.endIndex, in: id)
        guard id.utf8.count <= 128,
              idExpression.firstMatch(in: id, range: range)?.range == range else {
            throw ModActivationStoreError.invalidModID(id)
        }
    }
}
