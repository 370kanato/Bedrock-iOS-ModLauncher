import Foundation

/// Manifest for installable, non-native MOD packages.
/// Native Framework packages continue to use ModPackageInspector and the v1 manifest.
public struct InstallableModManifest: Codable, Equatable, Sendable {
    public struct Target: Codable, Equatable, Sendable {
        public let platform: String
        public let game: String
        public let minecraftVersions: [String]
    }

    public struct Runtime: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable, Equatable {
            case wasm
            case resources
        }
        public let kind: Kind
        public let entry: String
    }

    public struct APIRequirement: Codable, Equatable, Sendable {
        public let id: String
        public let version: String
        public let optional: Bool

        private enum CodingKeys: String, CodingKey { case id, version, optional }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            version = try values.decode(String.self, forKey: .version)
            optional = try values.decodeIfPresent(Bool.self, forKey: .optional) ?? false
        }
    }

    public struct Permission: Codable, Equatable, Sendable {
        public let id: String
        public let reason: String
    }

    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let version: String
    public let target: Target
    public let runtime: Runtime
    public let apiRequirements: [APIRequirement]
    public let permissions: [Permission]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, version, target, runtime, apiRequirements, permissions
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        version = try values.decode(String.self, forKey: .version)
        target = try values.decode(Target.self, forKey: .target)
        runtime = try values.decode(Runtime.self, forKey: .runtime)
        apiRequirements = try values.decodeIfPresent([APIRequirement].self, forKey: .apiRequirements) ?? []
        permissions = try values.decodeIfPresent([Permission].self, forKey: .permissions) ?? []
    }
}

public enum InstallableModPackageError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case missingManifest
    case oversizedManifest
    case malformedManifest
    case unsupportedSchema
    case invalidIdentity
    case invalidTarget
    case invalidRuntime
    case invalidRelativePath(String)
    case payloadMissing(String)
    case payloadNotRegularFile(String)
    case symbolicLinkNotAllowed(String)
    case invalidWasmHeader
    case nativeCodeNotAllowed(String)
    case unknownPermission(String)
    case unexpectedPackageEntry(String)
    case tooManyPackageEntries
    case packageFileTooLarge(String)
    case packageTooLarge

    public var description: String {
        switch self {
        case .missingManifest: return "mod.json is missing"
        case .oversizedManifest: return "mod.json exceeds the size limit"
        case .malformedManifest: return "mod.json is malformed or contains unsupported fields"
        case .unsupportedSchema: return "Unsupported installable MOD manifest schema"
        case .invalidIdentity: return "MOD identity or version is invalid"
        case .invalidTarget: return "MOD target is invalid"
        case .invalidRuntime: return "MOD runtime declaration is invalid"
        case .invalidRelativePath(let path): return "Unsafe package path: \(path)"
        case .payloadMissing(let path): return "MOD payload is missing: \(path)"
        case .payloadNotRegularFile(let path): return "MOD payload is not a regular file: \(path)"
        case .symbolicLinkNotAllowed(let path): return "Symbolic links are not allowed: \(path)"
        case .invalidWasmHeader: return "WASM payload has an invalid WebAssembly magic/version header"
        case .nativeCodeNotAllowed(let path): return "Native executable payloads are not supported in installable packages: \(path)"
        case .unknownPermission(let id): return "Unknown MOD permission request: \(id)"
        case .unexpectedPackageEntry(let path): return "Unexpected or unlisted package entry: \(path)"
        case .tooManyPackageEntries: return "Installable MOD package contains too many filesystem entries"
        case .packageFileTooLarge(let path): return "Installable MOD package file exceeds the size limit: \(path)"
        case .packageTooLarge: return "Installable MOD package exceeds the total size limit"
        }
    }
    public var errorDescription: String? { description }
}

public struct InstallableModPackageInspection: Sendable {
    public let manifest: InstallableModManifest
    public let payloadURL: URL
}

/// Static validator for v2 .bemod packages. It never executes WASM or native code.
public enum InstallableModPackageInspector {
    public static let maximumManifestBytes = 256 * 1024
    public static let maximumPackageEntries = 2_048
    public static let maximumSinglePayloadBytes: UInt64 = 256 * 1_024 * 1_024
    public static let maximumTotalPayloadBytes: UInt64 = 512 * 1_024 * 1_024
    private static let idPattern = try! NSRegularExpression(pattern: "^[a-z0-9]+([.-][a-z0-9]+)+$")
    private static let versionPattern = try! NSRegularExpression(pattern: "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$")

    public static func inspect(extractedPackageAt packageURL: URL) throws -> InstallableModPackageInspection {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: packageURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { throw InstallableModPackageError.missingManifest }
        let root = packageURL.standardizedFileURL
        try rejectSymlink(root)

        let manifestURL = try ModPackagePath.resolve("mod.json", under: root)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw InstallableModPackageError.missingManifest
        }
        try rejectSymlinkPath(manifestURL, under: root)
        let attributes = try FileManager.default.attributesOfItem(atPath: manifestURL.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber else {
            throw InstallableModPackageError.malformedManifest
        }
        guard size.uint64Value <= UInt64(maximumManifestBytes) else {
            throw InstallableModPackageError.oversizedManifest
        }
        let data = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              hasOnlyKeys(object, allowed: ["schemaVersion", "id", "name", "version", "target", "runtime", "apiRequirements", "permissions"]),
              let targetObject = object["target"] as? [String: Any],
              hasOnlyKeys(targetObject, allowed: ["platform", "game", "minecraftVersions"]),
              let runtimeObject = object["runtime"] as? [String: Any],
              hasOnlyKeys(runtimeObject, allowed: ["kind", "entry"]),
              validateObjectArray(object["apiRequirements"], allowed: ["id", "version", "optional"]),
              validateObjectArray(object["permissions"], allowed: ["id", "reason"]) else {
            throw InstallableModPackageError.malformedManifest
        }

        let manifest: InstallableModManifest
        do {
            manifest = try JSONDecoder().decode(InstallableModManifest.self, from: data)
        } catch {
            throw InstallableModPackageError.malformedManifest
        }
        try validate(manifest)
        try validatePackageTree(at: root, manifest: manifest)

        let payloadURL = try ModPackagePath.resolve(manifest.runtime.entry, under: root)
        var payloadIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: payloadURL.path, isDirectory: &payloadIsDirectory) else {
            throw InstallableModPackageError.payloadMissing(manifest.runtime.entry)
        }
        try rejectSymlinkPath(payloadURL, under: root)

        switch manifest.runtime.kind {
        case .wasm:
            guard !payloadIsDirectory.boolValue else {
                throw InstallableModPackageError.payloadNotRegularFile(manifest.runtime.entry)
            }
            let payloadAttributes = try FileManager.default.attributesOfItem(atPath: payloadURL.path)
            guard payloadAttributes[.type] as? FileAttributeType == .typeRegular,
                  let payloadSize = payloadAttributes[.size] as? NSNumber,
                  payloadSize.uint64Value >= 8,
                  payloadSize.uint64Value <= 64 * 1_024 * 1_024 else {
                throw InstallableModPackageError.payloadNotRegularFile(manifest.runtime.entry)
            }
            let handle = try FileHandle(forReadingFrom: payloadURL)
            let header = handle.readData(ofLength: 8)
            handle.closeFile()
            guard Array(header) == [0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00] else {
                throw InstallableModPackageError.invalidWasmHeader
            }
        case .resources:
            guard payloadIsDirectory.boolValue else {
                throw InstallableModPackageError.payloadNotRegularFile(manifest.runtime.entry)
            }
        }

        try rejectNativePayloads(
            under: root,
            allowingWasmAt: manifest.runtime.kind == .wasm ? manifest.runtime.entry : nil
        )
        return InstallableModPackageInspection(manifest: manifest, payloadURL: payloadURL)
    }

    /// Enforces an exact package layout. WASM packages contain only the declared
    /// module; resource packages contain only mod.json and data under Resources.
    private static func validatePackageTree(
        at root: URL,
        manifest: InstallableModManifest
    ) throws {
        let expectedRootEntries: Set<String> = [
            "mod.json",
            manifest.runtime.kind == .wasm ? "Modules" : "Resources"
        ]

        var files = Set<String>()
        var directories = Set<String>()
        var entryCount = 0
        var totalPayloadBytes: UInt64 = 0
        try enumeratePackageTree(
            at: root,
            relativeTo: root,
            files: &files,
            directories: &directories,
            entryCount: &entryCount,
            totalPayloadBytes: &totalPayloadBytes
        )
        guard files.contains("mod.json") else {
            throw InstallableModPackageError.missingManifest
        }
        let actualRootEntries = Set(files.filter { !$0.contains("/") })
            .union(directories.filter { !$0.contains("/") })
        if let unexpected = actualRootEntries.subtracting(expectedRootEntries).sorted().first {
            throw InstallableModPackageError.unexpectedPackageEntry(unexpected)
        }

        switch manifest.runtime.kind {
        case .wasm:
            let expectedFiles: Set<String> = ["mod.json", manifest.runtime.entry]
            guard files == expectedFiles else {
                throw InstallableModPackageError.unexpectedPackageEntry(
                    files.subtracting(expectedFiles).sorted().first ??
                    expectedFiles.subtracting(files).sorted().first ?? "package file set"
                )
            }
            let components = manifest.runtime.entry.split(separator: "/")
            let expectedDirectories = Set((1..<components.count).map {
                components.prefix($0).joined(separator: "/")
            })
            guard directories == expectedDirectories else {
                throw InstallableModPackageError.unexpectedPackageEntry(
                    directories.subtracting(expectedDirectories).sorted().first ??
                    expectedDirectories.subtracting(directories).sorted().first ?? "package directory set"
                )
            }
        case .resources:
            guard directories.contains("Resources"),
                  files.allSatisfy({ $0 == "mod.json" || $0.hasPrefix("Resources/") }),
                  directories.allSatisfy({ $0 == "Resources" || $0.hasPrefix("Resources/") }) else {
                throw InstallableModPackageError.unexpectedPackageEntry(
                    files.first(where: { $0 != "mod.json" && !$0.hasPrefix("Resources/") }) ?? "Resources"
                )
            }
        }
    }

    private static func enumeratePackageTree(
        at directory: URL,
        relativeTo root: URL,
        files: inout Set<String>,
        directories: inout Set<String>,
        entryCount: inout Int,
        totalPayloadBytes: inout UInt64
    ) throws {
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            throw InstallableModPackageError.malformedManifest
        }

        for case let child as URL in enumerator {
            entryCount += 1
            guard entryCount <= maximumPackageEntries else {
                throw InstallableModPackageError.tooManyPackageEntries
            }
            let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            // Directory URLs may retain a trailing slash in path. Normalize
            // the root prefix before slicing, otherwise the first character of
            // every child name (including the m in mod.json) is discarded.
            let rootPath = root.path.hasSuffix("/") ? String(root.path.dropLast()) : root.path
            let relative = String(child.path.dropFirst(rootPath.count + 1))
            guard values.isSymbolicLink != true else {
                throw InstallableModPackageError.symbolicLinkNotAllowed(relative)
            }
            if values.isDirectory == true {
                directories.insert(relative)
            } else if values.isRegularFile == true {
                let attributes = try FileManager.default.attributesOfItem(atPath: child.path)
                guard let size = attributes[.size] as? NSNumber else {
                    throw InstallableModPackageError.payloadNotRegularFile(relative)
                }
                let byteCount = size.uint64Value
                guard byteCount <= maximumSinglePayloadBytes else {
                    throw InstallableModPackageError.packageFileTooLarge(relative)
                }
                let (newTotal, overflow) = totalPayloadBytes.addingReportingOverflow(byteCount)
                guard !overflow, newTotal <= maximumTotalPayloadBytes else {
                    throw InstallableModPackageError.packageTooLarge
                }
                totalPayloadBytes = newTotal
                files.insert(relative)
            } else {
                throw InstallableModPackageError.payloadNotRegularFile(relative)
            }
        }
        if let enumerationError {
            throw enumerationError
        }
    }

    private static func hasOnlyKeys(_ object: [String: Any], allowed: Set<String>) -> Bool {
        Set(object.keys).isSubset(of: allowed)
    }

    private static func validateObjectArray(_ value: Any?, allowed: Set<String>) -> Bool {
        guard let value else { return true }
        guard let objects = value as? [[String: Any]] else { return false }
        return objects.allSatisfy { hasOnlyKeys($0, allowed: allowed) }
    }

    private static func validate(_ manifest: InstallableModManifest) throws {
        guard manifest.schemaVersion == 2 else { throw InstallableModPackageError.unsupportedSchema }
        guard matches(manifest.id, pattern: idPattern),
              manifest.id.utf8.count <= 128,
              !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              manifest.name.utf8.count <= 128,
              manifest.version.utf8.count <= 64,
              matches(manifest.version, pattern: versionPattern) else {
            throw InstallableModPackageError.invalidIdentity
        }
        guard manifest.target.platform == "ios",
              manifest.target.game == "minecraft-bedrock",
              !manifest.target.minecraftVersions.isEmpty,
              manifest.target.minecraftVersions.count <= 64,
              Set(manifest.target.minecraftVersions).count == manifest.target.minecraftVersions.count,
              manifest.target.minecraftVersions.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 }) else {
            throw InstallableModPackageError.invalidTarget
        }
        guard manifest.runtime.entry.utf8.count <= 512,
              (manifest.runtime.kind == .wasm && manifest.runtime.entry.hasPrefix("Modules/") && manifest.runtime.entry.hasSuffix(".wasm"))
                || (manifest.runtime.kind == .resources && manifest.runtime.entry == "Resources") else {
            throw InstallableModPackageError.invalidRuntime
        }
        if manifest.runtime.kind == .wasm {
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/-")
            guard manifest.runtime.entry.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
                throw InstallableModPackageError.invalidRuntime
            }
        }
        _ = try ModPackagePath.components(of: manifest.runtime.entry)
        guard manifest.apiRequirements.count <= 128, manifest.permissions.count <= 128 else {
            throw InstallableModPackageError.invalidRuntime
        }
        var apiIDs = Set<String>()
        for requirement in manifest.apiRequirements {
            guard !requirement.id.isEmpty, requirement.id.utf8.count <= 128,
                  !requirement.version.isEmpty, requirement.version.utf8.count <= 32,
                  apiIDs.insert(requirement.id).inserted else {
                throw InstallableModPackageError.invalidRuntime
            }
        }
        var permissionIDs = Set<String>()
        for permission in manifest.permissions {
            guard ModPermissionID.all.contains(permission.id) else {
                throw InstallableModPackageError.unknownPermission(permission.id)
            }
            guard !permission.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  permission.reason.utf8.count <= 512,
                  permissionIDs.insert(permission.id).inserted else {
                throw InstallableModPackageError.invalidRuntime
            }
        }
    }

    private static func matches(_ value: String, pattern: NSRegularExpression) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return pattern.firstMatch(in: value, range: range)?.range == range
    }

    private static func rejectSymlink(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
        if values.isSymbolicLink == true {
            throw InstallableModPackageError.symbolicLinkNotAllowed(url.path)
        }
    }

    private static func rejectSymlinkPath(_ url: URL, under root: URL) throws {
        let relative = String(url.path.dropFirst(root.path.count + 1))
        let components = try ModPackagePath.components(of: relative)
        var current = root
        for component in components {
            current.appendPathComponent(component)
            try rejectSymlink(current)
        }
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedTarget = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedTarget.hasPrefix(resolvedRoot + "/") else {
            throw InstallableModPackageError.invalidRelativePath(relative)
        }
    }

    private static func rejectNativePayloads(
        under root: URL,
        allowingWasmAt allowedWasmPath: String?
    ) throws {
        let blockedExtensions: Set<String> = [
            "framework", "dylib", "so", "appex", "dll", "exe", "com", "scr",
            "js", "mjs", "cjs", "ts", "py", "pyc", "rb", "pl", "php", "lua",
            "jar", "class", "sh", "bash", "zsh", "command", "bat", "cmd",
            "ps1", "psm1", "vbs", "hta", "html", "svg", "o", "a", "apk", "ipa"
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else { throw InstallableModPackageError.malformedManifest }
        for case let fileURL as URL in enumerator {
            try rejectSymlink(fileURL)
            let relativePath = String(fileURL.path.dropFirst(root.path.count + 1))
            let ext = fileURL.pathExtension.lowercased()
            if blockedExtensions.contains(ext) || (ext == "wasm" && relativePath != allowedWasmPath) {
                throw InstallableModPackageError.nativeCodeNotAllowed(relativePath)
            }
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            let handle = try FileHandle(forReadingFrom: fileURL)
            let prefix = Array(handle.readData(ofLength: 4))
            handle.closeFile()
            let isMachO = [
                [0xFE, 0xED, 0xFA, 0xCE], [0xCE, 0xFA, 0xED, 0xFE],
                [0xCF, 0xFA, 0xED, 0xFE], [0xFE, 0xED, 0xFA, 0xCF],
                [0xCA, 0xFE, 0xBA, 0xBE], [0xBE, 0xBA, 0xFE, 0xCA],
                [0xCA, 0xFE, 0xBA, 0xBF], [0xBF, 0xBA, 0xFE, 0xCA]
            ].contains(prefix)
            let isELF = prefix == [0x7F, 0x45, 0x4C, 0x46]
            let isWindowsExecutable = prefix.count >= 2 && prefix[0] == 0x4D && prefix[1] == 0x5A
            let isScript = prefix.starts(with: [0x23, 0x21])
            let isWasm = prefix == [0x00, 0x61, 0x73, 0x6D] && relativePath != allowedWasmPath
            if isMachO || isELF || isWindowsExecutable || isScript || isWasm {
                throw InstallableModPackageError.nativeCodeNotAllowed(relativePath)
            }
        }
    }
}
