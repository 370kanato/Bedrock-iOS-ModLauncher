import Foundation

public enum ModPackagePathError: Error, Equatable {
    case invalidRelativePath(String)
    case pathEscapesPackage(String)
}

public enum ModPackagePath {
    /// Validates a POSIX-style relative path used inside an .bemod package.
    /// Backslashes, absolute paths, empty components, dot components and parent
    /// traversal are rejected instead of being normalized silently.
    public static func components(of relativePath: String) throws -> [String] {
        guard !relativePath.isEmpty,
              relativePath.utf8.count <= 512,
              !relativePath.hasPrefix("/"),
              !relativePath.contains("\\"),
              !relativePath.unicodeScalars.contains(where: { $0.value == 0 || CharacterSet.controlCharacters.contains($0) }),
              !relativePath.contains(":"),
              !relativePath.hasSuffix("/") else {
            throw ModPackagePathError.invalidRelativePath(relativePath)
        }

        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 128 }) else {
            throw ModPackagePathError.invalidRelativePath(relativePath)
        }
        return parts
    }

    public static func resolve(_ relativePath: String, under packageRoot: URL) throws -> URL {
        let parts = try components(of: relativePath)
        let root = packageRoot.standardizedFileURL
        var result = root
        for part in parts {
            result.appendPathComponent(part, isDirectory: false)
        }
        let standardized = result.standardizedFileURL
        let rootParts = root.pathComponents
        let resultParts = standardized.pathComponents
        guard resultParts.count > rootParts.count,
              Array(resultParts.prefix(rootParts.count)) == rootParts else {
            throw ModPackagePathError.pathEscapesPackage(relativePath)
        }
        return standardized
    }
}
