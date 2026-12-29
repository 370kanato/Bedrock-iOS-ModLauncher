import Foundation

public enum ModManifestValidationError: Error, Equatable, CustomStringConvertible {
    case unsupportedSchemaVersion(Int)
    case invalidID(String)
    case emptyName
    case invalidVersion(String)
    case duplicateDependency(String)
    case selfDependency(String)
    case invalidDependency(String)
    case duplicateConflict(String)
    case selfConflict
    case duplicatePermission(String)
    case unknownPermission(String)

    public var description: String {
        switch self {
        case .unsupportedSchemaVersion(let version): return "Unsupported manifest schema version: \(version)"
        case .invalidID(let id): return "Invalid MOD ID: \(id)"
        case .emptyName: return "MOD display name is empty"
        case .invalidVersion(let version): return "Invalid MOD version: \(version)"
        case .duplicateDependency(let id): return "Duplicate dependency: \(id)"
        case .selfDependency(let id): return "MOD cannot depend on itself: \(id)"
        case .invalidDependency(let id): return "Invalid dependency declaration: \(id)"
        case .duplicateConflict(let id): return "Duplicate conflict declaration: \(id)"
        case .selfConflict: return "MOD cannot conflict with itself"
        case .duplicatePermission(let id): return "Duplicate permission request: \(id)"
        case .unknownPermission(let id): return "Unknown permission request: \(id)"
        }
    }
}

public enum ModManifestValidator {
    private static let idExpression = try! NSRegularExpression(pattern: "^[a-z0-9]+([.-][a-z0-9]+)+$")

    public static func decode(_ data: Data) throws -> ModManifest {
        let manifest = try JSONDecoder().decode(ModManifest.self, from: data)
        try validate(manifest)
        return manifest
    }

    public static func validate(_ manifest: ModManifest) throws {
        guard manifest.schemaVersion == 1 else {
            throw ModManifestValidationError.unsupportedSchemaVersion(manifest.schemaVersion)
        }
        guard manifest.id.utf8.count <= 128, matches(manifest.id, expression: idExpression) else {
            throw ModManifestValidationError.invalidID(manifest.id)
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, manifest.name.utf8.count <= 128 else {
            throw ModManifestValidationError.emptyName
        }
        guard manifest.version.utf8.count <= 64, BeModVersion(manifest.version) != nil else {
            throw ModManifestValidationError.invalidVersion(manifest.version)
        }

        var dependencyIDs = Set<String>()
        for dependency in manifest.dependencies {
            guard dependency.id.utf8.count <= 128, matches(dependency.id, expression: idExpression), dependency.version.utf8.count <= 64, (try? BeModVersionRequirement(dependency.version)) != nil else {
                throw ModManifestValidationError.invalidDependency(dependency.id)
            }
            guard dependency.id != manifest.id else {
                throw ModManifestValidationError.selfDependency(manifest.id)
            }
            guard dependencyIDs.insert(dependency.id).inserted else {
                throw ModManifestValidationError.duplicateDependency(dependency.id)
            }
        }

        var permissionIDs = Set<String>()
        for permission in manifest.requestedPermissions {
            guard ModPermissionID.all.contains(permission) else {
                throw ModManifestValidationError.unknownPermission(permission)
            }
            guard permissionIDs.insert(permission).inserted else {
                throw ModManifestValidationError.duplicatePermission(permission)
            }
        }

        var conflictIDs = Set<String>()
        for id in manifest.conflicts {
            guard id.utf8.count <= 128, matches(id, expression: idExpression) else {
                throw ModManifestValidationError.invalidID(id)
            }
            guard id != manifest.id else { throw ModManifestValidationError.selfConflict }
            guard conflictIDs.insert(id).inserted else {
                throw ModManifestValidationError.duplicateConflict(id)
            }
        }
    }

    public static func validateCatalog(_ manifests: [String: ModManifest]) throws {
        for (key, manifest) in manifests {
            guard key == manifest.id else {
                throw ModResolutionError.invalidManifestID(expected: key, actual: manifest.id)
            }
            try validate(manifest)
        }
    }

    private static func matches(_ value: String, expression: NSRegularExpression) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return expression.firstMatch(in: value, range: range)?.range == range
    }
}
