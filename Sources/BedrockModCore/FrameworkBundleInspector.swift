import Foundation

public enum FrameworkBundleInspectionError: Error, Equatable, CustomStringConvertible {
    case notFrameworkBundle
    case invalidFrameworkName
    case invalidBundleIdentifier
    case invalidExecutableName
    case executableMissing
    case invalidInstallName(expected: String, actual: String?)
    case unsafeDependency(String)
    case symbolicLinkNotAllowed(String)
    case unableToEnumerateBundle
    case invalidInfoPlist
    case infoPlistTooLarge
    case executableTooLarge

    public var description: String {
        switch self {
        case .notFrameworkBundle: return "Info.plist does not describe a Framework bundle"
        case .invalidFrameworkName: return "Framework directory must have a .framework extension"
        case .invalidBundleIdentifier: return "Framework bundle identifier is missing or invalid"
        case .invalidExecutableName: return "Framework executable name is missing or unsafe"
        case .executableMissing: return "Framework executable is missing or is not a regular file"
        case .invalidInstallName(let expected, let actual):
            return "Unexpected Framework install name (expected \(expected), got \(actual ?? "none"))"
        case .unsafeDependency(let path): return "Framework has an unsupported dependency path: \(path)"
        case .symbolicLinkNotAllowed(let path): return "Framework bundle contains a symbolic link: \(path)"
        case .unableToEnumerateBundle: return "Framework bundle contents could not be enumerated safely"
        case .invalidInfoPlist: return "Framework Info.plist is malformed"
        case .infoPlistTooLarge: return "Framework Info.plist exceeds the inspection limit"
        case .executableTooLarge: return "Framework executable exceeds the inspection limit"
        }
    }
}

public struct FrameworkBundleInspection: Sendable {
    public let bundleIdentifier: String
    public let executableName: String
    public let executableURL: URL
    public let machO: MachOFrameworkInspection
}

/// Inspects the conventional iOS .framework bundle layout and its arm64 Mach-O.
/// This is static inspection only: it does not validate code signatures,
/// provisioning, Team ID, ABI function signatures, or runtime loadability.
public enum FrameworkBundleInspector {
    public static let maximumInfoPlistBytes: UInt64 = 2 * 1_024 * 1_024
    public static let maximumExecutableBytes: UInt64 = 512 * 1_024 * 1_024

    public static func inspect(frameworkAt frameworkURL: URL) throws -> FrameworkBundleInspection {
        let fileManager = FileManager.default
        let root = frameworkURL.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FrameworkBundleInspectionError.notFrameworkBundle
        }
        guard root.pathExtension == "framework" else {
            throw FrameworkBundleInspectionError.invalidFrameworkName
        }
        try rejectSymlink(at: root)
        try rejectNestedSymlinks(in: root)

        let infoURL = root.appendingPathComponent("Info.plist")
        try rejectSymlink(at: infoURL)
        guard let infoAttributes = try? fileManager.attributesOfItem(atPath: infoURL.path),
              infoAttributes[.type] as? FileAttributeType == .typeRegular,
              let infoSize = (infoAttributes[.size] as? NSNumber)?.uint64Value else {
            throw FrameworkBundleInspectionError.invalidInfoPlist
        }
        guard infoSize <= maximumInfoPlistBytes else {
            throw FrameworkBundleInspectionError.infoPlistTooLarge
        }
        guard let infoData = try? Data(contentsOf: infoURL),
              UInt64(infoData.count) == infoSize,
              let info = try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil) as? [String: Any] else {
            throw FrameworkBundleInspectionError.invalidInfoPlist
        }
        guard (info["CFBundlePackageType"] as? String) == "FMWK" else {
            throw FrameworkBundleInspectionError.notFrameworkBundle
        }

        guard let bundleIdentifier = info["CFBundleIdentifier"] as? String,
              isValidBundleIdentifier(bundleIdentifier) else {
            throw FrameworkBundleInspectionError.invalidBundleIdentifier
        }
        guard let executableName = info["CFBundleExecutable"] as? String,
              !executableName.isEmpty,
              executableName != ".",
              executableName != "..",
              executableName == URL(fileURLWithPath: executableName).lastPathComponent,
              !executableName.contains("/"),
              !executableName.contains("\\") else {
            throw FrameworkBundleInspectionError.invalidExecutableName
        }

        let executableURL = root.appendingPathComponent(executableName)
        try rejectSymlink(at: executableURL)
        guard isRegularFile(executableURL) else {
            throw FrameworkBundleInspectionError.executableMissing
        }
        guard let executableAttributes = try? fileManager.attributesOfItem(atPath: executableURL.path),
              let executableSize = (executableAttributes[.size] as? NSNumber)?.uint64Value else {
            throw FrameworkBundleInspectionError.executableMissing
        }
        guard executableSize <= maximumExecutableBytes else {
            throw FrameworkBundleInspectionError.executableTooLarge
        }
        let data = try Data(contentsOf: executableURL, options: [.mappedIfSafe])
        guard UInt64(data.count) == executableSize else {
            throw FrameworkBundleInspectionError.executableMissing
        }
        let machO = try MachOFrameworkInspector.inspect(data: data, requiringExportedSymbol: "BIModGetRegistration")
        let expectedInstallName = "@rpath/\(root.lastPathComponent)/\(executableName)"
        guard machO.arm64.installName == expectedInstallName else {
            throw FrameworkBundleInspectionError.invalidInstallName(
                expected: expectedInstallName,
                actual: machO.arm64.installName
            )
        }
        for dependency in machO.arm64.dependencies {
            let allowed = dependency.hasPrefix("@rpath/") ||
                dependency.hasPrefix("@loader_path/") ||
                dependency.hasPrefix("@executable_path/") ||
                dependency.hasPrefix("/System/Library/") ||
                dependency.hasPrefix("/usr/lib/")
            guard allowed else {
                throw FrameworkBundleInspectionError.unsafeDependency(dependency)
            }
        }

        return FrameworkBundleInspection(
            bundleIdentifier: bundleIdentifier,
            executableName: executableName,
            executableURL: executableURL,
            machO: machO
        )
    }

    private static func isValidBundleIdentifier(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.utf8.count <= 63 &&
            part.first.map { ($0 >= "A" && $0 <= "Z") || ($0 >= "a" && $0 <= "z") } == true &&
            part.allSatisfy { ($0 >= "A" && $0 <= "Z") || ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") || $0 == "-" }
        }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeRegular
    }

    private static func rejectNestedSymlinks(in root: URL) throws {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            throw FrameworkBundleInspectionError.unableToEnumerateBundle
        }
        for case let itemURL as URL in enumerator {
            let values = try itemURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                throw FrameworkBundleInspectionError.symbolicLinkNotAllowed(itemURL.path)
            }
        }
    }

    private static func rejectSymlink(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
        if values.isSymbolicLink == true {
            throw FrameworkBundleInspectionError.symbolicLinkNotAllowed(url.path)
        }
    }
}
