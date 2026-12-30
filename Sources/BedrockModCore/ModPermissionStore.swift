import Foundation

/// Stable permission identifiers. A declared permission is a request, never a grant.
public enum ModPermissionID {
    public static let modDataRead = "permission.files.mod-data.read"
    public static let modDataWrite = "permission.files.mod-data.write"
    public static let sharedData = "permission.files.shared-data"
    public static let outboundNetwork = "permission.network.outbound"
    public static let gameSnapshotRead = "permission.game.snapshot.read"
    public static let worldModify = "permission.world.modify"
    public static let playerModify = "permission.player.modify"
    public static let entityModify = "permission.entity.modify"
    public static let inventoryModify = "permission.inventory.modify"
    public static let renderModify = "permission.render.modify"
    public static let inputCapture = "permission.input.capture"
    public static let chatWrite = "permission.chat.write"
    public static let multiplayerSync = "permission.multiplayer.sync"

    public static let all: Set<String> = [
        modDataRead, modDataWrite, sharedData, outboundNetwork, gameSnapshotRead, worldModify,
        playerModify, entityModify, inventoryModify, renderModify, inputCapture,
        chatWrite, multiplayerSync
    ]
}

public enum ModPermissionError: Error, Equatable, CustomStringConvertible {
    case invalidModID(String)
    case unknownPermission(String)
    case unsafeStorePath
    case corruptStore
    case denied(modID: String, permissions: [String])
    case unrequestedPermission(String)

    public var description: String {
        switch self {
        case .invalidModID(let id): return "Invalid MOD identifier: \(id)"
        case .unknownPermission(let id): return "Unknown MOD permission: \(id)"
        case .unsafeStorePath: return "MOD permission store path is unsafe"
        case .corruptStore: return "MOD permission store is malformed"
        case .denied(let id, let permissions):
            return "MOD \(id) is missing permission grants: \(permissions.joined(separator: ", "))"
        case .unrequestedPermission(let permission):
            return "MOD attempted to grant a permission it did not request: \(permission)"
        }
    }
}

/// Persistent, deny-by-default grants. Callers must obtain explicit user consent
/// before invoking grant or grantConsentedPermissions; manifest declarations alone never modify this store.
public final class ModPermissionStore {
    private struct FileFormat: Codable {
        let schemaVersion: Int
        let grants: [String: [String]]
    }

    private let fileURL: URL
    private static let processLock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL.standardizedFileURL
    }

    public static func defaultFileURL(fileManager: FileManager = .default) throws -> URL {
        guard let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return support
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("permissions.json", isDirectory: false)
    }

    /// Returns a validated snapshot of every stored grant for Settings UI.
    public func allGrantedPermissions() throws -> [String: Set<String>] {
        try withLock { try loadUnlocked() }
    }

    public func grantedPermissions(for modID: String) throws -> Set<String> {
        try validateModID(modID)
        return try withLock {
            try loadUnlocked()[modID] ?? []
        }
    }

    public func grant(_ permission: String, to modID: String) throws {
        try validateModID(modID)
        try validatePermission(permission)
        try withLock {
            var grants = try loadUnlocked()
            grants[modID, default: []].insert(permission)
            try saveUnlocked(grants)
        }
    }

    public func revoke(_ permission: String, from modID: String) throws {
        try validateModID(modID)
        try validatePermission(permission)
        try withLock {
            var grants = try loadUnlocked()
            grants[modID]?.remove(permission)
            if grants[modID]?.isEmpty == true { grants.removeValue(forKey: modID) }
            try saveUnlocked(grants)
        }
    }

    public func authorize(_ requestedPermissions: [String], for modID: String) throws {
        try validateModID(modID)
        for permission in requestedPermissions { try validatePermission(permission) }
        let granted = try grantedPermissions(for: modID)
        let missing = Set(requestedPermissions).subtracting(granted).sorted()
        guard missing.isEmpty else {
            throw ModPermissionError.denied(modID: modID, permissions: missing)
        }
    }

    /// Atomically applies explicit consent for a manifest's requested permissions.
    /// Returns the previous grant set so callers can restore it if installation fails.
    public func grantConsentedPermissions(
        _ consentedPermissions: Set<String>,
        for modID: String,
        requiring requestedPermissions: Set<String>
    ) throws -> Set<String> {
        try validateModID(modID)
        for permission in consentedPermissions.union(requestedPermissions) {
            try validatePermission(permission)
        }
        let unrequested = consentedPermissions.subtracting(requestedPermissions)
        guard unrequested.isEmpty else {
            throw ModPermissionError.unrequestedPermission(unrequested.sorted().first ?? "")
        }
        return try withLock {
            var grants = try loadUnlocked()
            let previous = grants[modID] ?? []
            let next = previous.union(consentedPermissions)
            let missing = requestedPermissions.subtracting(next).sorted()
            guard missing.isEmpty else {
                throw ModPermissionError.denied(modID: modID, permissions: missing)
            }
            if next != previous {
                grants[modID] = next
                try saveUnlocked(grants)
            }
            return previous
        }
    }

    /// Replaces the complete grant set in one atomic store write.
    /// Consent and revocation flows should use this instead of issuing multiple
    /// grant/revoke calls that could leave a partially updated set.
    public func setGrantedPermissions(_ permissions: Set<String>, for modID: String) throws {
        try validateModID(modID)
        for permission in permissions { try validatePermission(permission) }
        try withLock {
            var grants = try loadUnlocked()
            if permissions.isEmpty {
                grants.removeValue(forKey: modID)
            } else {
                grants[modID] = permissions
            }
            try saveUnlocked(grants)
        }
    }

    private func loadUnlocked() throws -> [String: Set<String>] {
        let manager = FileManager.default
        let parent = fileURL.deletingLastPathComponent()
        let ancestor = parent.deletingLastPathComponent()
        if (try? manager.destinationOfSymbolicLink(atPath: ancestor.path)) != nil ||
           (try? manager.destinationOfSymbolicLink(atPath: parent.path)) != nil {
            throw ModPermissionError.unsafeStorePath
        }
        guard manager.fileExists(atPath: ancestor.path) else { return [:] }
        guard let ancestorValues = try? ancestor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              ancestorValues.isDirectory == true, ancestorValues.isSymbolicLink != true else {
            throw ModPermissionError.unsafeStorePath
        }
        guard manager.fileExists(atPath: parent.path) else { return [:] }
        guard let parentValues = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              parentValues.isDirectory == true, parentValues.isSymbolicLink != true else {
            throw ModPermissionError.unsafeStorePath
        }
        if (try? manager.destinationOfSymbolicLink(atPath: fileURL.path)) != nil {
            throw ModPermissionError.unsafeStorePath
        }
        guard manager.fileExists(atPath: fileURL.path) else { return [:] }
        guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ModPermissionError.unsafeStorePath
        }
        do {
            let data = try Data(contentsOf: fileURL)
            guard data.count <= 256 * 1024 else { throw ModPermissionError.corruptStore }
            let decoded = try JSONDecoder().decode(FileFormat.self, from: data)
            guard decoded.schemaVersion == 1 else { throw ModPermissionError.corruptStore }
            var result: [String: Set<String>] = [:]
            for (modID, permissions) in decoded.grants {
                try validateModID(modID)
                var unique = Set<String>()
                for permission in permissions {
                    try validatePermission(permission)
                    guard unique.insert(permission).inserted else { throw ModPermissionError.corruptStore }
                }
                result[modID] = unique
            }
            return result
        } catch let error as ModPermissionError {
            throw error
        } catch {
            throw ModPermissionError.corruptStore
        }
    }

    private func saveUnlocked(_ grants: [String: Set<String>]) throws {
        let parent = fileURL.deletingLastPathComponent()
        let ancestor = parent.deletingLastPathComponent()
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: ancestor.path)) != nil ||
           (try? FileManager.default.destinationOfSymbolicLink(atPath: parent.path)) != nil ||
           (try? FileManager.default.destinationOfSymbolicLink(atPath: fileURL.path)) != nil {
            throw ModPermissionError.unsafeStorePath
        }
        guard let ancestorValues = try? ancestor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              ancestorValues.isDirectory == true, ancestorValues.isSymbolicLink != true else {
            throw ModPermissionError.unsafeStorePath
        }
        if !FileManager.default.fileExists(atPath: parent.path) {
            try FileManager.default.createDirectory(
                at: parent,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        }
        guard let values = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else {
            throw ModPermissionError.unsafeStorePath
        }
        let manager = FileManager.default
        let previousData: Data?
        if manager.fileExists(atPath: fileURL.path) {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else {
                throw ModPermissionError.unsafeStorePath
            }
            let oldData = try Data(contentsOf: fileURL)
            guard oldData.count <= 256 * 1024 else { throw ModPermissionError.corruptStore }
            previousData = oldData
        } else {
            previousData = nil
        }
        let format = FileFormat(
            schemaVersion: 1,
            grants: grants.mapValues { $0.sorted() }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(format)
        guard data.count <= 256 * 1024 else { throw ModPermissionError.corruptStore }
        do {
            try data.write(to: fileURL, options: [.atomic])
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            do {
                if let previousData {
                    try previousData.write(to: fileURL, options: [.atomic])
                    try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                } else if manager.fileExists(atPath: fileURL.path) {
                    try manager.removeItem(at: fileURL)
                }
            } catch {
                throw ModPermissionError.unsafeStorePath
            }
            throw error
        }
    }

    private func validatePermission(_ permission: String) throws {
        guard ModPermissionID.all.contains(permission) else {
            throw ModPermissionError.unknownPermission(permission)
        }
    }

    private func validateModID(_ modID: String) throws {
        guard modID.utf8.count <= 128,
              modID.range(of: "^[a-z0-9]+([.-][a-z0-9]+)+$", options: .regularExpression) != nil else {
            throw ModPermissionError.invalidModID(modID)
        }
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        return try body()
    }
}
