import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct BeModDataPackageManifest: Codable, Equatable, Sendable {
    public struct Target: Codable, Equatable, Sendable {
        public let platform: String
        public let game: String
        public let minecraftVersions: [String]?
    }

    public struct Content: Codable, Equatable, Sendable {
        public let root: String
        public let kind: String
    }

    public struct File: Codable, Equatable, Sendable {
        public let path: String
        public let sha256: String
        public let size: UInt64
    }

    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let version: String
    public let description: String?
    public let authors: [String]?
    public let target: Target
    public let content: Content
    public let files: [File]
}

public enum BeModDataPackageError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case missingManifest
    case malformedManifest
    case unsupportedSchema
    case invalidIdentity
    case invalidTarget
    case invalidContent
    case invalidFilePath(String)
    case duplicateFilePath(String)
    case pathCollision(String)
    case unexpectedEntry(String)
    case missingFile(String)
    case symbolicLink(String)
    case nonRegularFile(String)
    case fileTooLarge(String)
    case packageTooLarge
    case tooManyEntries
    case sizeMismatch(String)
    case checksumMismatch(String)
    case unsupportedExecutable(String)
    case unsupportedResourceType(String)
    case invalidResourcePayload(String)
    case hashingUnavailable

    public var description: String {
        switch self {
        case .missingManifest: return "bedatapack.json is missing"
        case .malformedManifest: return "bedatapack.json is malformed or contains unsupported fields"
        case .unsupportedSchema: return "Unsupported .bedatapack schema version"
        case .invalidIdentity: return "Data package identity or version is invalid"
        case .invalidTarget: return "Data package target is invalid"
        case .invalidContent: return "Data package content declaration is invalid"
        case .invalidFilePath(let path): return "Invalid data package file path: \(path)"
        case .duplicateFilePath(let path): return "Duplicate manifest file path: \(path)"
        case .pathCollision(let path): return "Case or Unicode-normalization path collision: \(path)"
        case .unexpectedEntry(let path): return "Unlisted or unsupported package entry: \(path)"
        case .missingFile(let path): return "Manifest file is missing: \(path)"
        case .symbolicLink(let path): return "Symbolic links are not allowed: \(path)"
        case .nonRegularFile(let path): return "Expected a regular file: \(path)"
        case .fileTooLarge(let path): return "Data package file exceeds 16 MiB: \(path)"
        case .packageTooLarge: return "Data package exceeds 256 MiB"
        case .tooManyEntries: return "Data package contains too many files or directories"
        case .sizeMismatch(let path): return "Data package file size does not match manifest: \(path)"
        case .checksumMismatch(let path): return "Data package SHA-256 mismatch: \(path)"
        case .unsupportedExecutable(let path): return "Executable content is not allowed in .bedatapack: \(path)"
        case .unsupportedResourceType(let path): return "Resource path or file type is not allowed for this .bedatapack content kind: \(path)"
        case .invalidResourcePayload(let path): return "Resource file content is invalid for its declared type: \(path)"
        case .hashingUnavailable: return "SHA-256 verification is unavailable on this platform"
        }
    }
    public var errorDescription: String? { description }
}

public struct BeModDataPackageInspection: Sendable {
    public let manifest: BeModDataPackageManifest
    public let packageURL: URL
    public let resourceURL: URL
}

/// Validates an already-extracted .bedatapack directory. This does not install,
/// activate, translate, or apply assets to Minecraft.
public enum BeModDataPackageInspector {
    public static let manifestFileName = "bedatapack.json"
    public static let maximumManifestBytes: UInt64 = 512 * 1024
    public static let maximumFileBytes: UInt64 = 16 * 1024 * 1024
    public static let maximumTotalBytes: UInt64 = 256 * 1024 * 1024
    public static let maximumFileCount = 4_096

    private static func collisionKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func inspect(extractedPackageAt packageURL: URL) throws -> BeModDataPackageInspection {
        let fileManager = FileManager.default
        let root = packageURL.standardizedFileURL
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true else { throw BeModDataPackageError.missingManifest }
        guard rootValues.isSymbolicLink != true else { throw BeModDataPackageError.symbolicLink(root.path) }

        let manifestURL = root.appendingPathComponent(manifestFileName, isDirectory: false)
        let manifestValues = try manifestURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard manifestValues.isSymbolicLink != true else { throw BeModDataPackageError.symbolicLink(manifestFileName) }
        guard manifestValues.isRegularFile == true else { throw BeModDataPackageError.missingManifest }
        guard UInt64(manifestValues.fileSize ?? 0) <= maximumManifestBytes else {
            throw BeModDataPackageError.malformedManifest
        }

        let manifestData = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        guard let object = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              Self.hasOnlyKeys(object, allowed: ["schemaVersion", "id", "name", "version", "description", "authors", "target", "content", "files"]),
              let target = object["target"] as? [String: Any],
              Self.hasOnlyKeys(target, allowed: ["platform", "game", "minecraftVersions"]),
              let content = object["content"] as? [String: Any],
              Self.hasOnlyKeys(content, allowed: ["root", "kind"]),
              let files = object["files"] as? [[String: Any]],
              files.allSatisfy({ Self.hasOnlyKeys($0, allowed: ["path", "sha256", "size"]) }) else {
            throw BeModDataPackageError.malformedManifest
        }

        let manifest: BeModDataPackageManifest
        do {
            manifest = try JSONDecoder().decode(BeModDataPackageManifest.self, from: manifestData)
        } catch {
            throw BeModDataPackageError.malformedManifest
        }
        try validateManifest(manifest)

        let resourceURL = root.appendingPathComponent("Resources", isDirectory: true)
        let resourceValues = try resourceURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard resourceValues.isDirectory == true else { throw BeModDataPackageError.invalidContent }
        guard resourceValues.isSymbolicLink != true else { throw BeModDataPackageError.symbolicLink("Resources") }

        let declared = Dictionary(uniqueKeysWithValues: manifest.files.map { ($0.path, $0) })
        var actualFiles = Set<String>()
        var actualDirectories = Set<String>()
        var totalBytes: UInt64 = 0
        let rootChildren = try fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
        for child in rootChildren {
            let name = child.lastPathComponent
            guard name == manifestFileName || name == "Resources" else {
                throw BeModDataPackageError.unexpectedEntry(name)
            }
        }

        try enumerate(resourceURL, relativeTo: root, files: &actualFiles, directories: &actualDirectories)
        guard actualFiles == Set(declared.keys) else {
            if let missing = Set(declared.keys).subtracting(actualFiles).sorted().first {
                throw BeModDataPackageError.missingFile(missing)
            }
            if let extra = actualFiles.subtracting(Set(declared.keys)).sorted().first {
                throw BeModDataPackageError.unexpectedEntry(extra)
            }
            throw BeModDataPackageError.malformedManifest
        }

        for file in manifest.files {
            let url = root.appendingPathComponent(file.path, isDirectory: false)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isSymbolicLink != true else { throw BeModDataPackageError.symbolicLink(file.path) }
            guard values.isRegularFile == true else { throw BeModDataPackageError.nonRegularFile(file.path) }
            guard let size = values.fileSize.map(UInt64.init) else { throw BeModDataPackageError.nonRegularFile(file.path) }
            guard size <= maximumFileBytes else { throw BeModDataPackageError.fileTooLarge(file.path) }
            guard size == file.size else { throw BeModDataPackageError.sizeMismatch(file.path) }
            let (sum, overflow) = totalBytes.addingReportingOverflow(size)
            guard !overflow, sum <= maximumTotalBytes else { throw BeModDataPackageError.packageTooLarge }
            totalBytes = sum
            try rejectExecutablePayload(at: url, relativePath: file.path)
            try validateResourcePayload(at: url, relativePath: file.path)
            #if canImport(CryptoKit)
            let digest = SHA256.hash(data: try Data(contentsOf: url, options: [.mappedIfSafe]))
                .map { String(format: "%02x", $0) }.joined()
            guard digest == file.sha256 else { throw BeModDataPackageError.checksumMismatch(file.path) }
            #else
            throw BeModDataPackageError.hashingUnavailable
            #endif
        }

        // Every directory must be an ancestor of at least one declared file.
        let requiredDirectories = Set(declared.keys.flatMap { path -> [String] in
            // Include every directory component below the package root.
            // dropLast() removes the file name, so Resources/texts is still
            // required for a direct child such as en_US.lang.
            let components = path.split(separator: "/").dropLast()
            guard components.count >= 2 else { return [] }
            return (2...components.count).map { components.prefix($0).joined(separator: "/") }
        })
        guard actualDirectories.isSubset(of: requiredDirectories) else {
            throw BeModDataPackageError.unexpectedEntry(actualDirectories.subtracting(requiredDirectories).sorted().first ?? "Resources")
        }

        return BeModDataPackageInspection(manifest: manifest, packageURL: root, resourceURL: resourceURL)
    }

    private static func validateManifest(_ manifest: BeModDataPackageManifest) throws {
        guard manifest.schemaVersion == 1 else { throw BeModDataPackageError.unsupportedSchema }
        guard manifest.id.count <= 128,
              manifest.id.range(of: "^[a-z0-9]+([.-][a-z0-9]+)+$", options: .regularExpression) != nil,
              manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              manifest.name.count <= 128,
              manifest.version.range(of: "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$", options: .regularExpression) != nil,
              (manifest.description?.count ?? 0) <= 2_048,
              (manifest.authors?.count ?? 0) <= 16,
              (manifest.authors ?? []).allSatisfy({ $0.count <= 128 }) else {
            throw BeModDataPackageError.invalidIdentity
        }
        guard manifest.target.platform == "ios", manifest.target.game == "minecraft-bedrock",
              (manifest.target.minecraftVersions == nil || !(manifest.target.minecraftVersions ?? []).isEmpty),
              (manifest.target.minecraftVersions?.count ?? 0) <= 64,
              Set(manifest.target.minecraftVersions ?? []).count == (manifest.target.minecraftVersions ?? []).count,
              (manifest.target.minecraftVersions ?? []).allSatisfy({ !$0.isEmpty && $0.count <= 64 }) else {
            throw BeModDataPackageError.invalidTarget
        }
        guard manifest.content.root == "Resources",
              ["resource", "configuration", "localization", "mixed"].contains(manifest.content.kind),
              !manifest.files.isEmpty, manifest.files.count <= maximumFileCount else {
            throw BeModDataPackageError.invalidContent
        }
        var exact = Set<String>()
        var folded = Set<String>()
        for file in manifest.files {
            let path = file.path
            guard path.hasPrefix("Resources/"), path.utf8.count <= 512,
                  !path.contains("\\"),
                  !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
                  path.range(of: "^Resources/[A-Za-z0-9._/-]+$", options: .regularExpression) != nil,
                  path.split(separator: "/").count >= 2 else {
                throw BeModDataPackageError.invalidFilePath(path)
            }
            guard exact.insert(path).inserted else { throw BeModDataPackageError.duplicateFilePath(path) }
            guard folded.insert(collisionKey(path)).inserted else { throw BeModDataPackageError.pathCollision(path) }
            guard file.sha256.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
                  file.size <= maximumFileBytes else {
                throw BeModDataPackageError.invalidFilePath(path)
            }
        }
        for path in exact {
            guard supportsResourcePath(path, kind: manifest.content.kind) else {
                throw BeModDataPackageError.unsupportedResourceType(path)
            }
        }
        // A declared file must never also be used as a directory by another
        // path. Compare canonical/case-folded ancestors too, not just exact
        // strings, so case-insensitive filesystems cannot hide a collision.
        var directoryByFoldedPath: [String: String] = [:]
        for path in exact {
            let components = path.split(separator: "/")
            if components.count > 2 {
                for index in 2..<components.count {
                    let ancestor = components.prefix(index).joined(separator: "/")
                    let foldedAncestor = collisionKey(ancestor)
                    if let previous = directoryByFoldedPath[foldedAncestor], previous != ancestor {
                        throw BeModDataPackageError.pathCollision(ancestor)
                    }
                    directoryByFoldedPath[foldedAncestor] = ancestor
                    guard !exact.contains(ancestor), !folded.contains(foldedAncestor) else {
                        throw BeModDataPackageError.pathCollision(ancestor)
                    }
                }
            }
        }
    }

    private static func validateResourcePayload(at url: URL, relativePath: String) throws {
        let fileExtension = url.pathExtension.lowercased()
        switch fileExtension {
        case "json":
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard let json = try? JSONSerialization.jsonObject(with: data),
                  let object = json as? [String: Any] else {
                throw BeModDataPackageError.invalidResourcePayload(relativePath)
            }
            try validateJSONResource(object, relativePath: relativePath)
        case "lang":
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  !text.contains("\0") else {
                throw BeModDataPackageError.invalidResourcePayload(relativePath)
            }
            for line in text.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                guard let separator = trimmed.firstIndex(of: "="),
                      !String(trimmed[..<separator]).trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw BeModDataPackageError.invalidResourcePayload(relativePath)
                }
            }
        case "png":
            let handle = try FileHandle(forReadingFrom: url)
            let header = handle.readData(ofLength: 24)
            try handle.close()
            let bytes = Array(header)
            let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            let widthIsNonzero = bytes.count == 24 && bytes[16..<20].contains(where: { $0 != 0 })
            let heightIsNonzero = bytes.count == 24 && bytes[20..<24].contains(where: { $0 != 0 })
            guard bytes.count == 24,
                  Array(bytes.prefix(8)) == signature,
                  Array(bytes[12..<16]) == [0x49, 0x48, 0x44, 0x52],
                  widthIsNonzero, heightIsNonzero else {
                throw BeModDataPackageError.invalidResourcePayload(relativePath)
            }
        case "tga":
            let handle = try FileHandle(forReadingFrom: url)
            let header = handle.readData(ofLength: 18)
            try handle.close()
            let bytes = Array(header)
            guard bytes.count == 18, bytes[1] == 0,
                  [2, 3, 10, 11].contains(Int(bytes[2])),
                  (bytes[12] != 0 || bytes[13] != 0),
                  (bytes[14] != 0 || bytes[15] != 0),
                  [8, 16, 24, 32].contains(Int(bytes[16])) else {
                throw BeModDataPackageError.invalidResourcePayload(relativePath)
            }
        case "ogg":
            let handle = try FileHandle(forReadingFrom: url)
            let header = handle.readData(ofLength: 4)
            try handle.close()
            guard header == Data([0x4F, 0x67, 0x67, 0x53]) else {
                throw BeModDataPackageError.invalidResourcePayload(relativePath)
            }
        default:
            throw BeModDataPackageError.invalidResourcePayload(relativePath)
        }
    }

    /// Validates Bedrock resource-document envelopes without pretending to
    /// implement the full, build-specific Bedrock schema. Full semantic validation
    /// remains the responsibility of a matching Minecraft resource adapter.
    private static func validateJSONResource(_ object: [String: Any], relativePath: String) throws {
        let components = relativePath.split(separator: "/")
        guard components.count >= 3 else {
            throw BeModDataPackageError.invalidResourcePayload(relativePath)
        }
        let directory = String(components[1])
        if directory == "config" || directory == "ui" { return }

        let requiredRootKeys: [String: String] = [
            "models": "minecraft:geometry",
            "animations": "animations",
            "animation_controllers": "animation_controllers",
            "attachables": "minecraft:attachable",
            "entity": "minecraft:entity",
            "fogs": "minecraft:fog_settings",
            "materials": "materials",
            "particles": "particle_effect",
            "render_controllers": "render_controllers"
        ]
        guard let rootKey = requiredRootKeys[directory],
              let formatVersion = object["format_version"] as? String,
              !formatVersion.isEmpty, formatVersion.utf8.count <= 32,
              object[rootKey] != nil else {
            throw BeModDataPackageError.invalidResourcePayload(relativePath)
        }
        switch directory {
        case "models":
            guard object[rootKey] is [[String: Any]] else {
                throw BeModDataPackageError.invalidResourcePayload(relativePath)
            }
        default:
            guard object[rootKey] is [String: Any] else {
                throw BeModDataPackageError.invalidResourcePayload(relativePath)
            }
        }
    }

    /// BeMod v1 deliberately accepts a narrow data-only asset vocabulary.
    /// This is a package safety/format allowlist, not proof that Minecraft can
    /// consume these assets; a verified game adapter is still required.
    private static func supportsResourcePath(_ path: String, kind: String) -> Bool {
        let components = path.split(separator: "/")
        guard components.count >= 3, components.first == "Resources" else { return false }
        let directory = String(components[1])
        let fileExtension = URL(fileURLWithPath: path).pathExtension.lowercased()

        switch kind {
        case "localization":
            return components.count == 3 && directory == "texts" && fileExtension == "lang"
        case "configuration":
            return components.count == 3 && directory == "config" && fileExtension == "json"
        case "resource", "mixed":
            let allowedExtensions: [String: Set<String>] = [
                "textures": ["png", "tga"],
                "sounds": ["ogg"],
                "texts": ["lang"],
                "models": ["json"],
                "animations": ["json"],
                "animation_controllers": ["json"],
                "attachables": ["json"],
                "entity": ["json"],
                "fogs": ["json"],
                "materials": ["json"],
                "particles": ["json"],
                "render_controllers": ["json"],
                "ui": ["json"],
                "config": ["json"]
            ]
            guard let extensions = allowedExtensions[directory] else { return false }
            return extensions.contains(fileExtension)
        default:
            return false
        }
    }

    private static func enumerate(
        _ directory: URL,
        relativeTo root: URL,
        files: inout Set<String>,
        directories: inout Set<String>
    ) throws {
        let children = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        )
        for child in children {
            let rootComponents = root.standardizedFileURL.pathComponents
            let childComponents = child.standardizedFileURL.pathComponents
            guard childComponents.count > rootComponents.count,
                  Array(childComponents.prefix(rootComponents.count)) == rootComponents else {
                throw BeModDataPackageError.unexpectedEntry(child.lastPathComponent)
            }
            let relative = childComponents.dropFirst(rootComponents.count).joined(separator: "/")
            let values = try child.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw BeModDataPackageError.symbolicLink(relative) }
            let attributes = try FileManager.default.attributesOfItem(atPath: child.path)
            let fileType = attributes[.type] as? FileAttributeType
            if fileType == .typeDirectory {
                let blockedBundleExtensions: Set<String> = ["framework", "app", "appex", "plugin"]
                guard !blockedBundleExtensions.contains(child.pathExtension.lowercased()) else {
                    throw BeModDataPackageError.unsupportedExecutable(relative)
                }
                directories.insert(relative)
                guard files.count + directories.count <= maximumFileCount * 2 else {
                    throw BeModDataPackageError.tooManyEntries
                }
                try enumerate(child, relativeTo: root, files: &files, directories: &directories)
            } else if fileType == .typeRegular {
                files.insert(relative)
                guard files.count + directories.count <= maximumFileCount * 2 else {
                    throw BeModDataPackageError.tooManyEntries
                }
            } else {
                throw BeModDataPackageError.nonRegularFile(relative)
            }
        }
    }

    private static func rejectExecutablePayload(at url: URL, relativePath: String) throws {
        let lower = url.lastPathComponent.lowercased()
        let blockedExtensions: Set<String> = [
            "wasm", "dylib", "so", "dll", "exe", "com", "scr", "sh", "bash", "zsh", "command",
            "js", "mjs", "cjs", "ts", "py", "pyc", "rb", "pl", "php", "lua", "jar", "class",
            "bat", "cmd", "ps1", "psm1", "vbs", "hta", "html", "svg", "o", "a", "apk", "ipa"
        ]
        guard !blockedExtensions.contains(url.pathExtension.lowercased()),
              !lower.hasSuffix(".framework") else {
            throw BeModDataPackageError.unsupportedExecutable(relativePath)
        }
        let handle = try FileHandle(forReadingFrom: url)
        let prefix = handle.readData(ofLength: 4)
        try handle.close()
        let bytes = Array(prefix)
        let isMachO = bytes.count == 4 && (
            bytes == [0xFE, 0xED, 0xFA, 0xCE] || bytes == [0xCE, 0xFA, 0xED, 0xFE] ||
            bytes == [0xFE, 0xED, 0xFA, 0xCF] || bytes == [0xCF, 0xFA, 0xED, 0xFE] ||
            bytes == [0xCA, 0xFE, 0xBA, 0xBE] || bytes == [0xBE, 0xBA, 0xFE, 0xCA]
        )
        let isELF = bytes == [0x7F, 0x45, 0x4C, 0x46]
        let isWindowsExecutable = bytes.count >= 2 && bytes[0] == 0x4D && bytes[1] == 0x5A
        let isScript = bytes.starts(with: [0x23, 0x21])
        guard !isMachO, !isELF, !isWindowsExecutable, !isScript,
              bytes != [0x00, 0x61, 0x73, 0x6D] else {
            throw BeModDataPackageError.unsupportedExecutable(relativePath)
        }
    }

    private static func hasOnlyKeys(_ object: [String: Any], allowed: Set<String>) -> Bool {
        object.keys.allSatisfy(allowed.contains)
    }
}
