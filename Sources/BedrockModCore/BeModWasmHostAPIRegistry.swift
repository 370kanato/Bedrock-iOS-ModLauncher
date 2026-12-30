import Foundation

public struct BeModWasmAPIRequirement: Equatable, Sendable {
    public let id: String
    public let version: String
    public let optional: Bool

    public init(id: String, version: String, optional: Bool = false) throws {
        guard id.range(of: "^[a-z][a-z0-9.-]{0,127}$", options: .regularExpression) != nil,
              version.range(of: "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$", options: .regularExpression) != nil else {
            throw BeModWasmHostAPIError.invalidRequirement
        }
        self.id = id
        self.version = version
        self.optional = optional
    }
}

public enum BeModWasmHostAPIError: Error, Equatable {
    case invalidRequirement
    case duplicateRequirement(String)
    case unsupportedRequiredAPI(String, String)
}

/// Host API versions are explicit and exact until a compatibility policy is
/// implemented. Unknown optional APIs are ignored; unknown required APIs fail closed.
public enum BeModWasmHostAPIVersionRegistry {
    public static let supportedVersions: [String: String] = [
        "bemod.logging": "1.0.0",
        "bemod.game.snapshot": "1.0.0",
        "bemod.game.events": "1.0.0"
    ]

    public static func mask(for availableAPIs: Set<String>) throws -> UInt64 {
        var mask: UInt64 = 0
        for api in availableAPIs {
            guard let bit = apiBits[api] else {
                throw BeModWasmHostAPIError.unsupportedRequiredAPI(api, "unknown")
            }
            mask |= bit
        }
        return mask
    }

    private static let apiBits: [String: UInt64] = [
        "bemod.logging": 1,
        "bemod.game.snapshot": 2,
        "bemod.game.events": 4
    ]

    /// Permissions required by each admitted API. Logging is deliberately
    /// permission-free because it has no access to files, network, or game state.
    /// Future APIs must be added here and to the native import dispatcher together.
    private static let apiPermissions: [String: Set<String>] = [
        "bemod.logging": [],
        "bemod.game.snapshot": [ModPermissionID.gameSnapshotRead],
        "bemod.game.events": []
    ]

    public static func requiredPermissions(for availableAPIs: Set<String>) throws -> Set<String> {
        var result = Set<String>()
        for api in availableAPIs {
            guard supportedVersions[api] != nil, let permissions = apiPermissions[api] else {
                throw BeModWasmHostAPIError.unsupportedRequiredAPI(api, "no permission policy")
            }
            result.formUnion(permissions)
        }
        return result
    }

    @discardableResult
    public static func validate(_ requirements: [BeModWasmAPIRequirement]) throws -> Set<String> {
        guard requirements.count <= 128 else { throw BeModWasmHostAPIError.invalidRequirement }
        var seen = Set<String>()
        var available = Set<String>()
        for requirement in requirements {
            guard seen.insert(requirement.id).inserted else {
                throw BeModWasmHostAPIError.duplicateRequirement(requirement.id)
            }
            guard let supported = supportedVersions[requirement.id] else {
                if requirement.optional { continue }
                throw BeModWasmHostAPIError.unsupportedRequiredAPI(requirement.id, requirement.version)
            }
            guard supported == requirement.version else {
                if requirement.optional { continue }
                throw BeModWasmHostAPIError.unsupportedRequiredAPI(requirement.id, requirement.version)
            }
            available.insert(requirement.id)
        }
        return available
    }
}
