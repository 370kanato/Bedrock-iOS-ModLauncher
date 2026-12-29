import Foundation

public struct ModDependency: Codable, Equatable, Sendable {
    public let id: String
    public let version: String
    public let optional: Bool

    public init(id: String, version: String, optional: Bool = false) {
        self.id = id
        self.version = version
        self.optional = optional
    }

    private enum CodingKeys: String, CodingKey { case id, version, optional }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        version = try container.decode(String.self, forKey: .version)
        optional = try container.decodeIfPresent(Bool.self, forKey: .optional) ?? false
    }
}

public struct ModManifest: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let version: String
    public let dependencies: [ModDependency]
    public let conflicts: [String]
    /// Requested permission IDs. These are never grants; the host checks a separate consent store.
    public let requestedPermissions: [String]

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        version: String,
        dependencies: [ModDependency] = [],
        conflicts: [String] = [],
        requestedPermissions: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.version = version
        self.dependencies = dependencies
        self.conflicts = conflicts
        self.requestedPermissions = requestedPermissions
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, version, dependencies, conflicts, requestedPermissions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        version = try container.decode(String.self, forKey: .version)
        dependencies = try container.decodeIfPresent([ModDependency].self, forKey: .dependencies) ?? []
        conflicts = try container.decodeIfPresent([String].self, forKey: .conflicts) ?? []
        requestedPermissions = try container.decodeIfPresent([String].self, forKey: .requestedPermissions) ?? []
    }
}
