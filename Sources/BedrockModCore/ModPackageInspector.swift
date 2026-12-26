import Foundation

public enum ModPackageInspectionError: Error, Equatable, CustomStringConvertible {
    case packageRootMissing
    case manifestMissing
    case manifestTooLarge
    case malformedManifest
    case unsupportedBinaryKind(String)
    case invalidRelativePath(String)
    case pathEscapesPackage(String)
    case symbolicLinkNotAllowed(String)
    case frameworkMissing(String)
    case frameworkInfoMissing
    case frameworkExecutableMissing
    case invalidFramework(String)
    case invalidChecksums(String)
    case checksumMismatch(String)

    public var description: String {
        switch self {
        case .packageRootMissing: return "MOD package root is missing or is not a directory"
        case .manifestMissing: return "mod.json is missing"
        case .manifestTooLarge: return "mod.json exceeds the allowed size"
        case .malformedManifest: return "mod.json has an invalid package layout"
        case .unsupportedBinaryKind(let kind): return "Unsupported MOD binary kind: \(kind)"
        case .invalidRelativePath(let path): return "Unsafe package-relative path: \(path)"
        case .pathEscapesPackage(let path): return "Package path escapes its root: \(path)"
        case .symbolicLinkNotAllowed(let path): return "Symbolic links are not allowed in MOD packages: \(path)"
        case .frameworkMissing(let path): return "Framework directory is missing: \(path)"
        case .frameworkInfoMissing: return "Framework Info.plist is missing"
        case .frameworkExecutableMissing: return "Framework executable is missing"
        case .invalidFramework(let reason): return "Framework validation failed: \(reason)"
        case .invalidChecksums(let reason): return "MOD package checksum manifest is invalid: \(reason)"
        case .checksumMismatch(let path): return "MOD package file checksum mismatch: \(path)"
        }
    }
}

/// Result of inspecting an already-extracted .iosmod package.
/// It validates manifest, file hashes and Framework metadata but never loads native code.
public struct ModPackageInspection: Sendable {
    public let manifest: ModManifest
    public let frameworkURL: URL

    public init(manifest: ModManifest, frameworkURL: URL) {
        self.manifest = manifest
        self.frameworkURL = frameworkURL
    }
}

public enum ModPackagePath {
    /// Validates a POSIX-style relative path used inside an .iosmod package.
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
            throw ModPackageInspectionError.invalidRelativePath(relativePath)
        }

        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 128 }) else {
            throw ModPackageInspectionError.invalidRelativePath(relativePath)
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
            throw ModPackageInspectionError.pathEscapesPackage(relativePath)
        }
        return standardized
    }
}

public enum ModPackageInspector {
    public static let maximumManifestBytes = 256 * 1024

    /// Inspects an extracted .iosmod package, including its conventional
    /// Framework bundle and arm64 Mach-O metadata. It does not load code.
    public static func inspect(extractedPackageAt packageURL: URL) throws -> ModPackageInspection {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: packageURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ModPackageInspectionError.packageRootMissing
        }

        let candidateRoot = packageURL.standardizedFileURL
        let rootValues = try candidateRoot.resourceValues(forKeys: [.isSymbolicLinkKey])
        if rootValues.isSymbolicLink == true {
            throw ModPackageInspectionError.symbolicLinkNotAllowed(candidateRoot.path)
        }
        let root = candidateRoot.resolvingSymlinksInPath()

        let manifestURL = try ModPackagePath.resolve("mod.json", under: root)
        try rejectSymlinkComponents(from: root, to: manifestURL)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw ModPackageInspectionError.manifestMissing
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: manifestURL.path)
        guard let size = attributes[.size] as? NSNumber,
              size.uint64Value <= UInt64(maximumManifestBytes) else {
            throw ModPackageInspectionError.manifestTooLarge
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw ModPackageInspectionError.malformedManifest
        }

        let data = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        let manifest: ModManifest
        do {
            manifest = try ModManifestValidator.decode(data)
        } catch {
            throw ModPackageInspectionError.malformedManifest
        }

        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ModPackageInspectionError.malformedManifest
        }
        try validatePackageManifestShape(object)
        guard let binary = object["binary"] as? [String: Any],
              let kind = binary["kind"] as? String,
              let relativeFrameworkPath = binary["path"] as? String,
              let entrySymbol = binary["entrySymbol"] as? String,
              entrySymbol == "BIModGetRegistration" else {
            throw ModPackageInspectionError.malformedManifest
        }
        guard let checksumMetadata = object["checksums"] as? [String: Any],
              checksumMetadata["algorithm"] as? String == "sha256",
              let checksumFilePath = checksumMetadata["file"] as? String,
              checksumFilePath == ModPackageChecksumVerifier.defaultChecksumPath else {
            throw ModPackageInspectionError.malformedManifest
        }
        guard kind == "framework" else {
            throw ModPackageInspectionError.unsupportedBinaryKind(kind)
        }

        let components = try ModPackagePath.components(of: relativeFrameworkPath)
        guard components.count == 2,
              components[0] == "Frameworks",
              components[1].hasSuffix(".framework"),
              components[1].count > ".framework".count else {
            throw ModPackageInspectionError.invalidRelativePath(relativeFrameworkPath)
        }

        let frameworkURL = try ModPackagePath.resolve(relativeFrameworkPath, under: root)
        try rejectSymlinkComponents(from: root, to: frameworkURL)
        var frameworkIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: frameworkURL.path, isDirectory: &frameworkIsDirectory),
              frameworkIsDirectory.boolValue else {
            throw ModPackageInspectionError.frameworkMissing(relativeFrameworkPath)
        }

        let frameworkName = String(components[1].dropLast(".framework".count))
        let infoURL = frameworkURL.appendingPathComponent("Info.plist")
        let executableURL = frameworkURL.appendingPathComponent(frameworkName)
        try rejectSymlinkComponents(from: root, to: infoURL)
        try rejectSymlinkComponents(from: root, to: executableURL)
        guard isRegularFile(infoURL) else { throw ModPackageInspectionError.frameworkInfoMissing }
        guard isRegularFile(executableURL) else { throw ModPackageInspectionError.frameworkExecutableMissing }
        do {
            try ModPackageChecksumVerifier.verify(packageRoot: root, checksumFilePath: checksumFilePath)
        } catch let error as ModPackageChecksumError {
            if case .checksumMismatch(let path) = error {
                throw ModPackageInspectionError.checksumMismatch(path)
            }
            throw ModPackageInspectionError.invalidChecksums(String(describing: error))
        } catch {
            throw ModPackageInspectionError.invalidChecksums(String(describing: error))
        }
        do {
            let frameworkInspection = try FrameworkBundleInspector.inspect(frameworkAt: frameworkURL)
            guard frameworkInspection.bundleIdentifier == manifest.id else {
                throw ModPackageInspectionError.invalidFramework("Framework CFBundleIdentifier must match mod.json id")
            }
        } catch {
            throw ModPackageInspectionError.invalidFramework(String(describing: error))
        }

        return ModPackageInspection(manifest: manifest, frameworkURL: frameworkURL)
    }

    private static func validatePackageManifestShape(_ object: [String: Any]) throws {
        let requiredKeys: Set<String> = [
            "schemaVersion", "id", "name", "version", "target", "loader",
            "binary", "dependencies", "capabilities", "signature", "checksums"
        ]
        let allowedKeys = requiredKeys.union(["description", "authors", "conflicts"])
        let keys = Set(object.keys)
        guard requiredKeys.isSubset(of: keys), keys.isSubset(of: allowedKeys) else {
            throw ModPackageInspectionError.malformedManifest
        }

        if let description = object["description"] {
            guard let value = description as? String, value.utf8.count <= 2_048 else {
                throw ModPackageInspectionError.malformedManifest
            }
        }
        if let authors = object["authors"] {
            guard let values = authors as? [String], values.count <= 16,
                  values.allSatisfy({ $0.utf8.count <= 128 }) else {
                throw ModPackageInspectionError.malformedManifest
            }
        }

        guard let target = object["target"] as? [String: Any],
              Set(target.keys) == Set(["platform", "game", "architectures", "minecraftVersions"]),
              target["platform"] as? String == "ios",
              target["game"] as? String == "minecraft-bedrock",
              let architectures = target["architectures"] as? [String],
              !architectures.isEmpty, Set(architectures).count == architectures.count,
              architectures.allSatisfy({ $0 == "arm64" }),
              let versions = target["minecraftVersions"] as? [String],
              !versions.isEmpty, versions.count <= 64,
              versions.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 }) else {
            throw ModPackageInspectionError.malformedManifest
        }

        guard let loader = object["loader"] as? [String: Any],
              Set(loader.keys) == Set(["id", "apiVersion"]),
              loader["id"] as? String == "bedrock-ios-native-loader",
              let apiVersion = loader["apiVersion"] as? String,
              !apiVersion.isEmpty, apiVersion.utf8.count <= 32 else {
            throw ModPackageInspectionError.malformedManifest
        }

        guard let binary = object["binary"] as? [String: Any],
              Set(binary.keys) == Set(["kind", "path", "entrySymbol"]) else {
            throw ModPackageInspectionError.malformedManifest
        }

        guard let dependencies = object["dependencies"] as? [[String: Any]],
              dependencies.count <= 128 else {
            throw ModPackageInspectionError.malformedManifest
        }
        for dependency in dependencies {
            let dependencyKeys = Set(dependency.keys)
            guard Set(["id", "version"]).isSubset(of: dependencyKeys),
                  dependencyKeys.isSubset(of: Set(["id", "version", "optional"])),
                  dependency["id"] is String,
                  dependency["version"] is String,
                  dependency["optional"] == nil || dependency["optional"] is Bool else {
                throw ModPackageInspectionError.malformedManifest
            }
        }

        guard let capabilities = object["capabilities"] as? [String],
              capabilities.count <= 64,
              Set(capabilities).count == capabilities.count,
              capabilities.allSatisfy({ value in
                  let bytes = Array(value.utf8)
                  return !bytes.isEmpty && bytes.count <= 64 &&
                      (97...122).contains(bytes[0]) &&
                      bytes.dropFirst().allSatisfy {
                          (97...122).contains($0) || (48...57).contains($0) || $0 == 46 || $0 == 45
                      }
              }) else {
            throw ModPackageInspectionError.malformedManifest
        }

        guard let signature = object["signature"] as? [String: Any],
              Set(signature.keys) == Set(["required", "teamIdPolicy"]),
              signature["required"] as? Bool == true,
              signature["teamIdPolicy"] as? String == "must-match-host-app-after-packaging" else {
            throw ModPackageInspectionError.malformedManifest
        }

        guard let checksums = object["checksums"] as? [String: Any],
              Set(checksums.keys) == Set(["algorithm", "file"]),
              checksums["algorithm"] as? String == "sha256",
              checksums["file"] as? String == ModPackageChecksumVerifier.defaultChecksumPath else {
            throw ModPackageInspectionError.malformedManifest
        }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeRegular
    }

    private static func rejectSymlinkComponents(from root: URL, to target: URL) throws {
        let rootParts = root.pathComponents
        let targetParts = target.pathComponents
        guard targetParts.count >= rootParts.count,
              Array(targetParts.prefix(rootParts.count)) == rootParts else {
            throw ModPackageInspectionError.pathEscapesPackage(target.path)
        }
        var current = root
        for component in targetParts.dropFirst(rootParts.count) {
            current.appendPathComponent(component)
            guard FileManager.default.fileExists(atPath: current.path) else { continue }
            let attributes = try FileManager.default.attributesOfItem(atPath: current.path)
            if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                throw ModPackageInspectionError.symbolicLinkNotAllowed(current.path)
            }
        }
    }
}
