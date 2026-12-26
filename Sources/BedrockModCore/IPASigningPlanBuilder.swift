import Foundation

public enum IPASigningPlanError: Error, Equatable, CustomStringConvertible {
    case invalidAppBundlePath
    case invalidNestedCodePath(String)
    case duplicatePath(String)

    public var description: String {
        switch self {
        case .invalidAppBundlePath: return "Main app bundle path is invalid"
        case .invalidNestedCodePath(let path): return "Nested signing path is unsafe or outside the app: \(path)"
        case .duplicatePath(let path): return "Signing plan contains a duplicate path: \(path)"
        }
    }
}

public enum IPASigningItemKind: String, Codable, Sendable {
    case framework
    case dynamicLibrary
    case appExtension
    case mainApp
}

public struct IPASigningStep: Equatable, Sendable {
    public let order: Int
    public let kind: IPASigningItemKind
    public let bundleRelativePath: String
}

public struct IPASigningPlan: Equatable, Sendable {
    public let steps: [IPASigningStep]
    public var orderedPaths: [String] { steps.map(\.bundleRelativePath) }
}

/// Produces a signing order only; it does not sign binaries or validate certificates.
/// Embedded code is processed deepest-first, then app extensions, then the containing app.
public enum IPASigningPlanBuilder {
    public static func build(
        appBundlePath: String,
        frameworkPaths: [String],
        dynamicLibraryPaths: [String],
        appExtensionPaths: [String]
    ) throws -> IPASigningPlan {
        guard isSafeArchivePath(appBundlePath), appBundlePath.hasSuffix(".app") else {
            throw IPASigningPlanError.invalidAppBundlePath
        }

        var seen = Set<String>()
        var items: [(IPASigningItemKind, String)] = []

        func append(_ paths: [String], kind: IPASigningItemKind, suffix: String) throws {
            for path in paths {
                guard isSafeArchivePath(path),
                      path.hasPrefix(appBundlePath + "/"),
                      path.hasSuffix(suffix),
                      path != appBundlePath else {
                    throw IPASigningPlanError.invalidNestedCodePath(path)
                }
                guard seen.insert(path).inserted else {
                    throw IPASigningPlanError.duplicatePath(path)
                }
                items.append((kind, path))
            }
        }

        try append(frameworkPaths, kind: .framework, suffix: ".framework")
        try append(dynamicLibraryPaths, kind: .dynamicLibrary, suffix: ".dylib")
        try append(appExtensionPaths, kind: .appExtension, suffix: ".appex")

        let frameworksAndLibraries = items.filter { $0.0 == .framework || $0.0 == .dynamicLibrary }
            .sorted {
                let leftDepth = $0.1.split(separator: "/").count
                let rightDepth = $1.1.split(separator: "/").count
                return leftDepth == rightDepth ? $0.1 < $1.1 : leftDepth > rightDepth
            }
        let extensions = items.filter { $0.0 == .appExtension }
            .sorted {
                let leftDepth = $0.1.split(separator: "/").count
                let rightDepth = $1.1.split(separator: "/").count
                return leftDepth == rightDepth ? $0.1 < $1.1 : leftDepth > rightDepth
            }

        var ordered = frameworksAndLibraries + extensions
        ordered.append((.mainApp, appBundlePath))
        return IPASigningPlan(steps: ordered.enumerated().map { index, item in
            IPASigningStep(order: index, kind: item.0, bundleRelativePath: item.1)
        })
    }

    private static func isSafeArchivePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              !path.unicodeScalars.contains(where: { $0.value == 0 }) else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !components.isEmpty && components.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }
}
