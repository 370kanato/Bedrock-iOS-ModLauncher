import Foundation

public enum ModRuntimeLoadPlanError: Error, Equatable, CustomStringConvertible {
    case missingEmbeddedFramework(String)
    case frameworkOutsideAppBundle(String)
    case invalidFrameworkPath(String)
    case duplicateFrameworkPath(String)
    case invalidEmbeddedFramework(String)
    case tooManyRuntimeMods
    case permissionDenied(modID: String, permissions: [String])

    public var description: String {
        switch self {
        case .missingEmbeddedFramework(let id): return "Enabled MOD is not embedded in the app: \(id)"
        case .frameworkOutsideAppBundle(let path): return "MOD Framework is not a direct child of the app Frameworks directory: \(path)"
        case .invalidFrameworkPath(let path): return "MOD Framework path is missing, unsafe, or not a directory: \(path)"
        case .duplicateFrameworkPath(let path): return "Multiple MODs resolve to the same Framework path: \(path)"
        case .invalidEmbeddedFramework(let reason): return "Embedded MOD Framework failed validation: \(reason)"
        case .tooManyRuntimeMods: return "The runtime Bootstrap supports at most 32 distinct MOD Frameworks per game process"
        case .permissionDenied(let id, let permissions): return "MOD \\(id) is missing permission grants: \\(permissions.joined(separator: ", "))"
        }
    }
}

public struct ModRuntimeLoadEntry: Equatable, Sendable {
    public let modID: String
    public let version: String
    public let displayName: String
    public let frameworkURL: URL
}

public struct ModRuntimeLoadPlan: Equatable, Sendable {
    public let selectedRootModIDs: [String]
    public let entries: [ModRuntimeLoadEntry]
    public var dependencyFirstModIDs: [String] { entries.map(\.modID) }
    /// Plain-text file to embed at BedrockIOSMods/load-order.txt in the IPA before signing.
    public var bootstrapLoadOrderText: String {
        entries.isEmpty ? "" : entries.map(\.modID).joined(separator: "\n") + "\n"
    }
}

/// Maps saved root selections and installed manifests to Frameworks already embedded
/// in the host app. Writable package directories are deliberately not load locations.
public enum ModRuntimeLoadPlanBuilder {
    public static let maximumRuntimeMods = 32

    public static func build(
        configuration: ModActivationConfiguration,
        installedManifests: [String: ModManifest],
        embeddedFrameworkURLs: [String: URL],
        appFrameworksDirectory: URL,
        permissionStore: ModPermissionStore? = nil
    ) throws -> ModRuntimeLoadPlan {
        try ModManifestValidator.validateCatalog(installedManifests)
        let orderedManifests = try ModDependencyResolver.resolve(
            enabledModIDs: configuration.enabledModIDs,
            manifests: installedManifests
        )
        guard orderedManifests.count <= maximumRuntimeMods else {
            throw ModRuntimeLoadPlanError.tooManyRuntimeMods
        }

        let frameworksRoot = appFrameworksDirectory.standardizedFileURL
        guard let rootValues = try? frameworksRoot.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              rootValues.isDirectory == true,
              rootValues.isSymbolicLink != true else {
            throw ModRuntimeLoadPlanError.invalidFrameworkPath(frameworksRoot.path)
        }
        var usedPaths = Set<String>()
        var entries: [ModRuntimeLoadEntry] = []

        for manifest in orderedManifests {
            if !manifest.requestedPermissions.isEmpty {
                guard let permissionStore else {
                    throw ModRuntimeLoadPlanError.permissionDenied(
                        modID: manifest.id,
                        permissions: manifest.requestedPermissions.sorted()
                    )
                }
                do {
                    try permissionStore.authorize(manifest.requestedPermissions, for: manifest.id)
                } catch let error as ModPermissionError {
                    if case .denied(_, let permissions) = error {
                        throw ModRuntimeLoadPlanError.permissionDenied(modID: manifest.id, permissions: permissions)
                    }
                    throw error
                }
            }
            guard let frameworkURL = embeddedFrameworkURLs[manifest.id] else {
                throw ModRuntimeLoadPlanError.missingEmbeddedFramework(manifest.id)
            }
            let standardized = frameworkURL.standardizedFileURL
            let parent = standardized.deletingLastPathComponent()
            guard parent == frameworksRoot,
                  standardized.pathExtension == "framework",
                  standardized.lastPathComponent.count > ".framework".count else {
                throw ModRuntimeLoadPlanError.frameworkOutsideAppBundle(standardized.path)
            }
            guard usedPaths.insert(standardized.path).inserted else {
                throw ModRuntimeLoadPlanError.duplicateFrameworkPath(standardized.path)
            }
            guard let values = try? standardized.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else {
                throw ModRuntimeLoadPlanError.invalidFrameworkPath(standardized.path)
            }
            do {
                let inspection = try FrameworkBundleInspector.inspect(frameworkAt: standardized)
                guard inspection.bundleIdentifier == manifest.id else {
                    throw ModRuntimeLoadPlanError.invalidEmbeddedFramework(
                        "Framework CFBundleIdentifier does not match MOD ID \(manifest.id)"
                    )
                }
            } catch let error as ModRuntimeLoadPlanError {
                throw error
            } catch {
                throw ModRuntimeLoadPlanError.invalidEmbeddedFramework(String(describing: error))
            }
            entries.append(ModRuntimeLoadEntry(
                modID: manifest.id,
                version: manifest.version,
                displayName: manifest.name,
                frameworkURL: standardized
            ))
        }

        return ModRuntimeLoadPlan(
            selectedRootModIDs: configuration.enabledModIDs.sorted(),
            entries: entries
        )
    }
}
