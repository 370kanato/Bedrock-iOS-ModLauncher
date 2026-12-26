import Foundation
import ZIPFoundation

public struct IPAEmbeddedFrameworkSummary: Equatable, Sendable {
    public let bundlePath: String
    public let bundleIdentifier: String?
    public let executableName: String?
    public let installName: String?
    public let hasModRegistrationExport: Bool
    public let isReferencedByMainExecutable: Bool
    public let codeDirectoryIdentifier: String?
    public let teamIdentifier: String?
    public let teamIdentifierMatchesHost: Bool?
    public let hasCodeResources: Bool
    public let codeResourcesIsValidPropertyList: Bool?
    public let inspectionError: String?
}

public struct IPAEmbeddedFrameworkInspection: Equatable, Sendable {
    public let frameworksDirectoryPresent: Bool
    public let appCodeResourcesPresent: Bool
    public let appCodeResourcesIsValidPropertyList: Bool?
    public let frameworks: [IPAEmbeddedFrameworkSummary]
    public let extensionFrameworkPaths: [String]
    public let appExtensionPaths: [String]
    public let dynamicLibraryPaths: [String]
    public let misplacedFrameworkPaths: [String]
    public let looseDynamicLibraryPaths: [String]
    public var allFrameworksHaveCodeResources: Bool { frameworks.allSatisfy(\.hasCodeResources) }
    public var allFrameworkTeamsMatchHost: Bool { frameworks.allSatisfy { $0.teamIdentifierMatchesHost == true } }
}

/// Static inspection of app-level embedded Framework bundles in an IPA.
/// It never modifies the archive and does not cryptographically validate signatures or seals.
public enum IPAEmbeddedFrameworkInspector {
    public static let maximumFrameworkCount = 128
    public static let maximumFrameworkInfoPlistBytes: UInt64 = 2 * 1_024 * 1_024
    public static let maximumFrameworkExecutableBytes: UInt64 = 512 * 1_024 * 1_024
    public static let maximumCodeResourcesBytes: UInt64 = 32 * 1_024 * 1_024

    public static func inspect(
        archive: Archive,
        appBundlePath: String,
        entriesByPath: [String: Entry],
        hostTeamIdentifier: String?,
        mainExecutableDependencies: [String]
    ) throws -> IPAEmbeddedFrameworkInspection {
        let frameworkPrefix = appBundlePath + "/Frameworks/"
        let appCodeResourcesPath = appBundlePath + "/_CodeSignature/CodeResources"
        let appCodeResources = try inspectCodeResources(archive: archive, entry: entriesByPath[appCodeResourcesPath])
        let frameworkPaths = Set(entriesByPath.keys.compactMap { path -> String? in
            guard path.hasPrefix(frameworkPrefix) else { return nil }
            let remainder = path.dropFirst(frameworkPrefix.count)
            let component: Substring
            if let slash = remainder.firstIndex(of: "/") {
                component = remainder[..<slash]
            } else {
                component = remainder
            }
            guard component.hasSuffix(".framework"), component.count > ".framework".count else { return nil }
            return frameworkPrefix + component
        }).sorted()
        guard frameworkPaths.count <= maximumFrameworkCount else {
            throw IPAArchiveInspectionError.invalidMainExecutable("IPA contains too many embedded Framework bundles")
        }

        let allFrameworkPaths = Set(entriesByPath.keys.compactMap { path -> String? in
            guard path.hasPrefix(appBundlePath + "/") else { return nil }
            let components = path.split(separator: "/")
            guard let index = components.firstIndex(where: { $0.hasSuffix(".framework") }),
                  components[index].count > ".framework".count else { return nil }
            return components.prefix(index + 1).joined(separator: "/")
        })
        let extensionRoots = Set(entriesByPath.keys.compactMap { path -> String? in
            guard path.hasPrefix(appBundlePath + "/") else { return nil }
            let components = path.split(separator: "/")
            guard let index = components.firstIndex(where: { $0.hasSuffix(".appex") }) else { return nil }
            return components.prefix(index + 1).joined(separator: "/")
        })
        let allDynamicLibraries = entriesByPath.keys.filter {
            $0.hasPrefix(appBundlePath + "/") && $0.lowercased().hasSuffix(".dylib")
        }.sorted()
        let extensionFrameworks = allFrameworkPaths.filter { frameworkPath in
            extensionRoots.contains { extensionRoot in
                frameworkPath.hasPrefix(extensionRoot + "/Frameworks/")
            }
        }.sorted()
        let inspectedRootFrameworks = Set(frameworkPaths)
        let misplaced = allFrameworkPaths.filter { frameworkPath in
            !inspectedRootFrameworks.contains(frameworkPath) && !extensionFrameworks.contains(frameworkPath)
        }.sorted()
        let looseDylibs = entriesByPath.keys.filter { path in
            path.hasPrefix(frameworkPrefix) && path.lowercased().hasSuffix(".dylib")
        }.sorted()

        var summaries: [IPAEmbeddedFrameworkSummary] = []
        for frameworkPath in frameworkPaths {
            let components = frameworkPath.dropFirst(frameworkPrefix.count).split(separator: "/")
            guard components.count == 1 else { continue }
            let frameworkName = String(components[0])
            let infoPath = frameworkPath + "/Info.plist"
            let infoEntry = entriesByPath[infoPath]
            var bundleID: String?
            var executableName: String?
            var installName: String?
            var hasModRegistrationExport = false
            var isReferencedByMainExecutable = false
            var codeDirectoryID: String?
            var teamID: String?
            var teamMatches: Bool?
            var inspectionError: String?

            do {
                guard let infoEntry, infoEntry.type == .file,
                      infoEntry.uncompressedSize <= maximumFrameworkInfoPlistBytes else {
                    throw IPAArchiveInspectionError.invalidInfoPlist
                }
                let infoData = try extractData(archive: archive, entry: infoEntry, limit: maximumFrameworkInfoPlistBytes)
                guard let info = try PropertyListSerialization.propertyList(from: infoData, options: [], format: nil) as? [String: Any],
                      info["CFBundlePackageType"] as? String == "FMWK",
                      let identifier = info["CFBundleIdentifier"] as? String,
                      isValidBundleIdentifier(identifier),
                      let executable = info["CFBundleExecutable"] as? String,
                      isSafeComponent(executable) else {
                    throw IPAArchiveInspectionError.invalidInfoPlist
                }
                bundleID = identifier
                executableName = executable

                let executablePath = frameworkPath + "/" + executable
                guard let executableEntry = entriesByPath[executablePath],
                      executableEntry.type == .file,
                      executableEntry.uncompressedSize >= 32,
                      executableEntry.uncompressedSize <= maximumFrameworkExecutableBytes else {
                    throw IPAArchiveInspectionError.invalidMainExecutable("Framework executable is missing or outside size limits")
                }
                let binary = try extractMappedData(archive: archive, entry: executableEntry, limit: maximumFrameworkExecutableBytes)
                let machO = try MachOFrameworkInspector.inspect(data: binary)
                installName = machO.arm64.installName
                hasModRegistrationExport = machO.arm64.exportedSymbols.contains("_BIModGetRegistration")
                let expectedInstallName = "@rpath/\(frameworkName)/\(executable)"
                isReferencedByMainExecutable = mainExecutableDependencies.contains(expectedInstallName)
                guard installName == expectedInstallName else {
                    throw IPAArchiveInspectionError.invalidMainExecutable(
                        "Framework install name mismatch: expected \(expectedInstallName), got \(installName ?? "none")"
                    )
                }
                if let signature = try MachOCodeSignatureBlobLocator.locate(in: binary, expectedFileType: 6) {
                    let parsed = try CodeSignatureBlobInspector.inspect(signature)
                    let primary = parsed.codeDirectories.first
                    codeDirectoryID = primary?.identifier
                    teamID = primary?.teamIdentifier
                    if let hostTeamIdentifier, let teamID {
                        teamMatches = hostTeamIdentifier == teamID
                    }
                    if let codeDirectoryID, codeDirectoryID != identifier {
                        throw IPAArchiveInspectionError.invalidMainExecutable(
                            "Framework CodeDirectory identifier does not match CFBundleIdentifier"
                        )
                    }
                }
            } catch {
                inspectionError = String(describing: error)
            }

            let resourcesPath = frameworkPath + "/_CodeSignature/CodeResources"
            let resources = try inspectCodeResources(archive: archive, entry: entriesByPath[resourcesPath])
            summaries.append(IPAEmbeddedFrameworkSummary(
                bundlePath: frameworkPath,
                bundleIdentifier: bundleID,
                executableName: executableName,
                installName: installName,
                hasModRegistrationExport: hasModRegistrationExport,
                isReferencedByMainExecutable: isReferencedByMainExecutable,
                codeDirectoryIdentifier: codeDirectoryID,
                teamIdentifier: teamID,
                teamIdentifierMatchesHost: teamMatches,
                hasCodeResources: resources.present,
                codeResourcesIsValidPropertyList: resources.valid,
                inspectionError: inspectionError
            ))
        }

        return IPAEmbeddedFrameworkInspection(
            frameworksDirectoryPresent: entriesByPath[appBundlePath + "/Frameworks"] != nil ||
                entriesByPath.keys.contains(where: { $0.hasPrefix(frameworkPrefix) }),
            appCodeResourcesPresent: appCodeResources.present,
            appCodeResourcesIsValidPropertyList: appCodeResources.valid,
            frameworks: summaries,
            extensionFrameworkPaths: extensionFrameworks,
            appExtensionPaths: extensionRoots.sorted(),
            dynamicLibraryPaths: allDynamicLibraries,
            misplacedFrameworkPaths: misplaced,
            looseDynamicLibraryPaths: looseDylibs
        )
    }

    private static func inspectCodeResources(archive: Archive, entry: Entry?) throws -> (present: Bool, valid: Bool?) {
        guard let entry else { return (false, nil) }
        guard entry.type == .file, entry.uncompressedSize <= maximumCodeResourcesBytes else { return (true, false) }
        do {
            let data = try extractData(archive: archive, entry: entry, limit: maximumCodeResourcesBytes)
            guard let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  object["files"] != nil || object["files2"] != nil,
                  object["rules"] != nil || object["rules2"] != nil else { return (true, false) }
            return (true, true)
        } catch { return (true, false) }
    }

    private static func extractMappedData(archive: Archive, entry: Entry, limit: UInt64) throws -> Data {
        guard entry.uncompressedSize <= limit else {
            throw IPAArchiveInspectionError.invalidMainExecutable("Framework executable exceeds inspection limit")
        }
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipa-framework-inspection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let executableURL = temporaryDirectory.appendingPathComponent("framework-executable")
        guard FileManager.default.createFile(atPath: executableURL.path, contents: nil) else {
            throw IPAArchiveInspectionError.invalidMainExecutable("Could not create a temporary Framework executable file")
        }
        let handle = try FileHandle(forWritingTo: executableURL)
        var extractedBytes: UInt64 = 0
        do {
            let checksum = try archive.extract(entry, consumer: { chunk in
                let (next, overflow) = extractedBytes.addingReportingOverflow(UInt64(chunk.count))
                guard !overflow, next <= limit else {
                    throw IPAArchiveInspectionError.invalidMainExecutable("Extracted Framework executable exceeds inspection limit")
                }
                try handle.write(contentsOf: chunk)
                extractedBytes = next
            })
            try handle.close()
            guard checksum == entry.checksum else {
                throw IPAArchiveInspectionError.entryChecksumMismatch(entry.path)
            }
        } catch {
            try? handle.close()
            throw error
        }
        guard extractedBytes == entry.uncompressedSize else {
            throw IPAArchiveInspectionError.invalidMainExecutable("Framework executable size differs from ZIP metadata")
        }
        do {
            return try Data(contentsOf: executableURL, options: [.mappedIfSafe])
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(String(describing: error))
        }
    }

    private static func extractData(archive: Archive, entry: Entry, limit: UInt64) throws -> Data {
        guard entry.uncompressedSize <= limit else {
            throw IPAArchiveInspectionError.invalidMainExecutable("Archive entry exceeds inspection limit")
        }
        var result = Data()
        let checksum = try archive.extract(entry) { chunk in
            let (next, overflow) = result.count.addingReportingOverflow(chunk.count)
            guard !overflow, UInt64(next) <= limit else {
                throw IPAArchiveInspectionError.invalidMainExecutable("Extracted entry exceeds inspection limit")
            }
            result.append(chunk)
        }
        guard checksum == entry.checksum else {
            throw IPAArchiveInspectionError.entryChecksumMismatch(entry.path)
        }
        guard UInt64(result.count) == entry.uncompressedSize else {
            throw IPAArchiveInspectionError.invalidMainExecutable("Extracted entry size differs from ZIP metadata")
        }
        return result
    }

    private static func isSafeComponent(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 255 && value != "." && value != ".." &&
        !value.contains("/") && !value.contains("\\") &&
        !value.unicodeScalars.contains(where: { $0.value == 0 })
    }

    private static func isValidBundleIdentifier(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, value.utf8.count <= 255 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.utf8.count <= 63 &&
            part.first.map { ($0 >= "A" && $0 <= "Z") || ($0 >= "a" && $0 <= "z") } == true &&
            part.allSatisfy {
                ($0 >= "A" && $0 <= "Z") || ($0 >= "a" && $0 <= "z") ||
                ($0 >= "0" && $0 <= "9") || $0 == "-"
            }
        }
    }
}
