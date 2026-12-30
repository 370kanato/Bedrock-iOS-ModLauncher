import Foundation

public struct InstallableModPackageReference: Codable, Equatable, Hashable, Sendable {
    public let modID: String
    public let version: String

    public init(modID: String, version: String) {
        self.modID = modID
        self.version = version
    }
}

public struct InstallableModActivationConfiguration: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let enabledPackages: [InstallableModPackageReference]

    public init(schemaVersion: Int = 1, enabledPackages: [InstallableModPackageReference] = []) {
        self.schemaVersion = schemaVersion
        self.enabledPackages = enabledPackages
    }
}

public enum InstallableModPackageActivationStoreError: Error, Equatable, CustomStringConvertible {
    case unsupportedSchemaVersion(Int)
    case invalidModID(String)
    case invalidVersion(String)
    case duplicatePackage(String, String)
    case tooManyEnabledPackages
    case configurationTooLarge
    case invalidConfiguration
    case unsafeConfigurationPath

    public var description: String {
        switch self {
        case .unsupportedSchemaVersion(let version): return "Unsupported package activation schema version: \(version)"
        case .invalidModID(let id): return "Invalid MOD ID in package activation config: \(id)"
        case .invalidVersion(let version): return "Invalid package version in activation config: \(version)"
        case .duplicatePackage(let id, let version): return "Duplicate enabled package: \(id)@\(version)"
        case .tooManyEnabledPackages: return "Package activation config contains too many enabled packages"
        case .configurationTooLarge: return "Package activation config exceeds the size limit"
        case .invalidConfiguration: return "Package activation config is malformed"
        case .unsafeConfigurationPath: return "Package activation config path is unsafe"
        }
    }
}

/// Persists desired enablement for installable v2 packages. This records user intent only;
/// it does not execute WASM or activate resource payloads in the Minecraft process.
public final class InstallableModPackageActivationStore {
    public static let maximumConfigurationBytes = 64 * 1024
    public static let maximumEnabledPackages = 256
    private static let idExpression = try! NSRegularExpression(pattern: "^[a-z0-9]+([.-][a-z0-9]+)+$")

    public let fileURL: URL
    private let fileManager: FileManager
    // Multiple store instances point at the same durable file (UI, runtime, updater).
    // A process-wide lock prevents cross-instance read/modify/write loss.
    private static let processLock = NSLock()

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public static func defaultFileURL(fileManager: FileManager = .default) throws -> URL {
        let packageRoot = try InstallableModPackageStore.defaultRootURL(fileManager: fileManager)
        return packageRoot.deletingLastPathComponent()
            .appendingPathComponent("State", isDirectory: true)
            .appendingPathComponent("package-activation.json", isDirectory: false)
    }

    public func load() throws -> InstallableModActivationConfiguration {
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        return try loadUnlocked()
    }

    @discardableResult
    public func setEnabled(
        _ enabled: Bool,
        modID: String,
        version: String
    ) throws -> InstallableModActivationConfiguration {
        let reference = InstallableModPackageReference(modID: modID, version: version)
        try Self.validate(reference)
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        var packages = Set(try loadUnlocked().enabledPackages)
        if enabled {
            packages = Set(packages.filter { $0.modID != modID })
            guard packages.count < Self.maximumEnabledPackages else {
                throw InstallableModPackageActivationStoreError.tooManyEnabledPackages
            }
            packages.insert(reference)
        } else {
            packages.remove(reference)
        }
        return try saveUnlocked(InstallableModActivationConfiguration(enabledPackages: packages.sorted {
            if $0.modID == $1.modID { return $0.version < $1.version }
            return $0.modID < $1.modID
        }))
    }

    @discardableResult
    public func replaceEnabledPackages(
        _ references: [InstallableModPackageReference]
    ) throws -> InstallableModActivationConfiguration {
        guard references.count <= Self.maximumEnabledPackages else {
            throw InstallableModPackageActivationStoreError.tooManyEnabledPackages
        }
        var seen = Set<InstallableModPackageReference>()
        for reference in references {
            try Self.validate(reference)
            guard seen.insert(reference).inserted else {
                throw InstallableModPackageActivationStoreError.duplicatePackage(reference.modID, reference.version)
            }
        }
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        return try saveUnlocked(InstallableModActivationConfiguration(enabledPackages: references.sorted {
            if $0.modID == $1.modID { return $0.version < $1.version }
            return $0.modID < $1.modID
        }))
    }

    /// Removes desired activation for packages that are no longer present and valid
    /// in the canonical package store (for example, after edits in the iOS Files app).
    @discardableResult
    public func reconcileInstalledPackages(
        _ installedPackages: Set<InstallableModPackageReference>
    ) throws -> InstallableModActivationConfiguration {
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        let current = try loadUnlocked()
        let retained = current.enabledPackages.filter { installedPackages.contains($0) }
        guard retained != current.enabledPackages else { return current }
        return try saveUnlocked(InstallableModActivationConfiguration(enabledPackages: retained))
    }

    public func isEnabled(modID: String, version: String) throws -> Bool {
        let reference = InstallableModPackageReference(modID: modID, version: version)
        try Self.validate(reference)
        return try load().enabledPackages.contains(reference)
    }

    private func loadUnlocked() throws -> InstallableModActivationConfiguration {
        try validateParentDirectoriesIfPresent()
        try rejectSymlink(at: fileURL)
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return InstallableModActivationConfiguration()
        }
        let values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
        }
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        guard let size = attributes[.size] as? NSNumber,
              size.uint64Value <= UInt64(Self.maximumConfigurationBytes) else {
            throw InstallableModPackageActivationStoreError.configurationTooLarge
        }
        let data = try Data(contentsOf: fileURL)
        guard data.count <= Self.maximumConfigurationBytes else {
            throw InstallableModPackageActivationStoreError.configurationTooLarge
        }
        let configuration: InstallableModActivationConfiguration
        do {
            configuration = try JSONDecoder().decode(InstallableModActivationConfiguration.self, from: data)
        } catch {
            throw InstallableModPackageActivationStoreError.invalidConfiguration
        }
        try Self.validate(configuration)
        return configuration
    }

    private func validateParentDirectoriesIfPresent() throws {
        let parent = fileURL.deletingLastPathComponent()
        for directory in [parent, parent.deletingLastPathComponent()] {
            try rejectSymlink(at: directory)
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
            }
        }
    }

    private func saveUnlocked(
        _ configuration: InstallableModActivationConfiguration
    ) throws -> InstallableModActivationConfiguration {
        try Self.validate(configuration)
        let directory = fileURL.deletingLastPathComponent()
        // Validate the existing ancestor before creating State. Recursive creation
        // here could follow a pre-existing BedrockIOSMods symlink and redirect writes.
        let ancestor = directory.deletingLastPathComponent()
        try rejectSymlink(at: ancestor)
        try rejectSymlink(at: directory)
        try rejectSymlink(at: fileURL)
        let ancestorValues = try ancestor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard ancestorValues.isDirectory == true, ancestorValues.isSymbolicLink != true else {
            throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
        }
        if fileManager.fileExists(atPath: directory.path) {
            let existingValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard existingValues.isDirectory == true, existingValues.isSymbolicLink != true else {
                throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
            }
        } else {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let directoryValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard directoryValues.isDirectory == true, directoryValues.isSymbolicLink != true else {
            throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
        }
        if fileManager.fileExists(atPath: fileURL.path) {
            let values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else {
                throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(configuration)
        guard data.count <= Self.maximumConfigurationBytes else {
            throw InstallableModPackageActivationStoreError.configurationTooLarge
        }
        let previousData: Data?
        if fileManager.fileExists(atPath: fileURL.path) {
            let old = try Data(contentsOf: fileURL)
            guard old.count <= Self.maximumConfigurationBytes else {
                throw InstallableModPackageActivationStoreError.configurationTooLarge
            }
            previousData = old
        } else {
            previousData = nil
        }
        do {
            try data.write(to: fileURL, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            do {
                if let previousData {
                    try previousData.write(to: fileURL, options: [.atomic])
                    try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                } else if fileManager.fileExists(atPath: fileURL.path) {
                    try fileManager.removeItem(at: fileURL)
                }
            } catch {
                throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
            }
            throw error
        }
        return configuration
    }

    private func rejectSymlink(at url: URL) throws {
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw InstallableModPackageActivationStoreError.unsafeConfigurationPath
        }
    }

    private static func validate(_ configuration: InstallableModActivationConfiguration) throws {
        guard configuration.schemaVersion == 1 else {
            throw InstallableModPackageActivationStoreError.unsupportedSchemaVersion(configuration.schemaVersion)
        }
        guard configuration.enabledPackages.count <= maximumEnabledPackages else {
            throw InstallableModPackageActivationStoreError.tooManyEnabledPackages
        }
        var seen = Set<InstallableModPackageReference>()
        var seenModIDs = Set<String>()
        for reference in configuration.enabledPackages {
            try validate(reference)
            guard seen.insert(reference).inserted,
                  seenModIDs.insert(reference.modID).inserted else {
                throw InstallableModPackageActivationStoreError.duplicatePackage(reference.modID, reference.version)
            }
        }
    }

    private static func validate(_ reference: InstallableModPackageReference) throws {
        let range = NSRange(reference.modID.startIndex..<reference.modID.endIndex, in: reference.modID)
        guard reference.modID.utf8.count <= 128,
              idExpression.firstMatch(in: reference.modID, range: range)?.range == range else {
            throw InstallableModPackageActivationStoreError.invalidModID(reference.modID)
        }
        guard BeModVersion(reference.version) != nil else {
            throw InstallableModPackageActivationStoreError.invalidVersion(reference.version)
        }
    }
}
