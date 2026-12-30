import Foundation
import ZIPFoundation

public enum IPAArchiveInspectionError: Error, Equatable, CustomStringConvertible {
    case unreadableArchive
    case malformedArchive
    case archiveUncompressedSizeTooLarge
    case unsafeEntryPath(String)
    case symbolicLinkEntry(String)
    case duplicateEntry(String)
    case caseInsensitivePathCollision(String)
    case missingAppBundle
    case multipleAppBundles
    case missingInfoPlist
    case infoPlistTooLarge
    case invalidInfoPlist
    case invalidBundleIdentifier
    case invalidExecutableName
    case missingMainExecutable
    case mainExecutableTooLarge
    case mainExecutableTooSmall
    case invalidMainExecutable(String)
    case entryChecksumMismatch(String)

    public var description: String {
        switch self {
        case .unreadableArchive: return "IPA archive could not be opened"
        case .malformedArchive: return "IPA ZIP central directory is malformed"
        case .archiveUncompressedSizeTooLarge: return "IPA total uncompressed size exceeds the extraction safety limit"
        case .unsafeEntryPath(let path): return "IPA contains an unsafe entry path: \(path)"
        case .symbolicLinkEntry(let path): return "IPA contains a symbolic-link entry: \(path)"
        case .duplicateEntry(let path): return "IPA contains a duplicate entry: \(path)"
        case .caseInsensitivePathCollision(let path): return "IPA contains a case-insensitive path collision: \(path)"
        case .missingAppBundle: return "IPA does not contain Payload/<App>.app"
        case .multipleAppBundles: return "IPA contains multiple top-level app bundles"
        case .missingInfoPlist: return "IPA app bundle is missing Info.plist"
        case .infoPlistTooLarge: return "IPA Info.plist exceeds the inspection limit"
        case .invalidInfoPlist: return "IPA Info.plist is malformed or is not an application plist"
        case .invalidBundleIdentifier: return "IPA app bundle identifier is missing or invalid"
        case .invalidExecutableName: return "IPA CFBundleExecutable is missing or unsafe"
        case .missingMainExecutable: return "IPA main executable is missing"
        case .mainExecutableTooLarge: return "IPA main executable exceeds the inspection limit"
        case .mainExecutableTooSmall: return "IPA main executable is too small to contain a Mach-O header"
        case .invalidMainExecutable(let reason): return "IPA main executable inspection failed: \(reason)"
        case .entryChecksumMismatch(let path): return "IPA ZIP entry CRC32 does not match its central directory: \(path)"
        }
    }
}

public struct IPAArchiveInspection: Sendable {
    public let appBundlePath: String
    public let bundleIdentifier: String
    public let executableName: String
    public let shortVersion: String?
    public let buildVersion: String?
    public let minimumOSVersion: String?
    public let mainExecutable: MachOExecutableInspection
    /// SHA-256 of the exact extracted main executable bytes, not a version-string proxy.
    public let mainExecutableSHA256: String
    public let mainExecutableExportedSymbols: [String]
    public var gameBuildFingerprint: BeModGameBuildFingerprint {
        BeModGameBuildFingerprint(
            bundleIdentifier: bundleIdentifier,
            shortVersion: shortVersion,
            buildVersion: buildVersion,
            minimumOSVersion: minimumOSVersion,
            architectures: mainExecutable.architectures,
            arm64BuildUUIDs: mainExecutable.arm64BuildUUIDs,
            executableSHA256: mainExecutableSHA256
        )
    }
    public let codeSignature: EmbeddedCodeSignatureSummary?
    public let codeSignatureIdentifierMatchesBundleIdentifier: Bool?
    public let embeddedFrameworks: IPAEmbeddedFrameworkInspection
    public let signingPlan: IPASigningPlan
    public let bootstrapPatchReadiness: MachOPatchReadiness?
    public let bootstrapPatchReadinessError: String?
    public let bootstrapLoadOrder: [String]?

    public var bootstrapLoadCommandPresent: Bool {
        mainExecutable.arm64Dependencies.contains(IPAArchiveInspector.bootstrapInstallName)
    }

    public var bootstrapFrameworkRunPathPresent: Bool {
        mainExecutable.arm64RunPaths.contains("@executable_path/Frameworks") ||
            mainExecutable.arm64RunPaths.contains("@loader_path/Frameworks")
    }

    public var embeddedBootstrapFramework: IPAEmbeddedFrameworkSummary? {
        let matches = embeddedFrameworks.frameworks.filter {
            $0.installName == IPAArchiveInspector.bootstrapInstallName && $0.inspectionError == nil
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Structural readiness only; code-signature cryptography and device acceptance are not verified.
    /// Structural readiness before a signing tool regenerates CodeResources and Team ID signatures.
    public var bootstrapBundleLayoutReadyForSigning: Bool {
        guard embeddedBootstrapFramework != nil else { return false }
        return bootstrapLoadCommandPresent &&
            bootstrapFrameworkRunPathPresent &&
            bootstrapLoadOrder != nil &&
            embeddedFrameworks.frameworks.allSatisfy { $0.inspectionError == nil }
    }

    public var bootstrapBundleLayoutLooksComplete: Bool {
        guard let framework = embeddedBootstrapFramework else { return false }
        return bootstrapLoadCommandPresent &&
            bootstrapFrameworkRunPathPresent &&
            bootstrapLoadOrder != nil &&
            framework.teamIdentifierMatchesHost == true &&
            embeddedFrameworks.allFrameworkTeamsMatchHost &&
            framework.hasCodeResources &&
            framework.codeResourcesIsValidPropertyList == true &&
            embeddedFrameworks.appCodeResourcesPresent &&
            embeddedFrameworks.appCodeResourcesIsValidPropertyList == true
    }
}

/// Read-only IPA inspection. It reads Info.plist and streams executable entries to
/// bounded private temporary files; it does not modify or re-sign the IPA.
public enum IPAArchiveInspector {
    public static let bootstrapInstallName = "@rpath/BedrockBootstrap.framework/BedrockBootstrap"
    public static let maximumArchiveEntries = 50_000
    public static let maximumArchiveBytes: UInt64 = 2 * 1_024 * 1_024 * 1_024
    public static let maximumTotalUncompressedBytes: UInt64 = 3 * 1_024 * 1_024 * 1_024
    public static let maximumInfoPlistBytes: UInt64 = 2 * 1_024 * 1_024
    public static let maximumMainExecutableBytes: UInt64 = 1_500 * 1_024 * 1_024

    public static func inspect(ipaAt ipaURL: URL, requireSignedFrameworks: Bool = true) throws -> IPAArchiveInspection {
        let expectedCount: Int
        do {
            expectedCount = try ZIPCentralDirectoryPreflight.validate(archiveAt: ipaURL, maximumEntryCount: maximumArchiveEntries, maximumArchiveBytes: maximumArchiveBytes)
        } catch {
            throw IPAArchiveInspectionError.malformedArchive
        }

        let archive: Archive
        do {
            archive = try Archive(url: ipaURL, accessMode: .read)
        } catch {
            throw IPAArchiveInspectionError.unreadableArchive
        }

        let entries = Array(archive)
        guard entries.count == expectedCount else {
            throw IPAArchiveInspectionError.malformedArchive
        }
        var totalUncompressedBytes: UInt64 = 0
        for entry in entries {
            let (nextTotal, overflow) = totalUncompressedBytes.addingReportingOverflow(entry.uncompressedSize)
            guard !overflow, nextTotal <= maximumTotalUncompressedBytes else {
                throw IPAArchiveInspectionError.archiveUncompressedSizeTooLarge
            }
            totalUncompressedBytes = nextTotal
        }

        var exactPaths = Set<String>()
        var foldedPaths = Set<String>()
        var appRoots = Set<String>()
        var entryByPath: [String: Entry] = [:]
        var entryKinds: [String: Entry.EntryType] = [:]

        for entry in entries {
            if entry.type == .symlink {
                throw IPAArchiveInspectionError.symbolicLinkEntry(entry.path)
            }
            var normalizedPath = entry.path
            if entry.type == .directory, normalizedPath.hasSuffix("/") {
                normalizedPath.removeLast()
            }
            let components: [String]
            do {
                components = try ModPackagePath.components(of: normalizedPath)
            } catch {
                throw IPAArchiveInspectionError.unsafeEntryPath(entry.path)
            }
            guard exactPaths.insert(normalizedPath).inserted else {
                throw IPAArchiveInspectionError.duplicateEntry(normalizedPath)
            }
            let folded = normalizedPath.lowercased()
            guard foldedPaths.insert(folded).inserted else {
                throw IPAArchiveInspectionError.caseInsensitivePathCollision(normalizedPath)
            }
            if components.count >= 2,
               components[0] == "Payload",
               components[1].hasSuffix(".app"),
               components[1].count > ".app".count {
                appRoots.insert("Payload/" + components[1])
            }
            entryByPath[normalizedPath] = entry
            entryKinds[normalizedPath] = entry.type
        }

        let sortedPaths = exactPaths.sorted()
        for (index, path) in sortedPaths.enumerated() {
            let components = try ModPackagePath.components(of: path)
            if components.count > 1 {
                for count in 1..<components.count {
                    let parent = components.prefix(count).joined(separator: "/")
                    if entryKinds[parent] == .file {
                        throw IPAArchiveInspectionError.unsafeEntryPath(parent)
                    }
                }
            }
            if entryKinds[path] == .file, index + 1 < sortedPaths.count,
               sortedPaths[index + 1].hasPrefix(path + "/") {
                throw IPAArchiveInspectionError.unsafeEntryPath(path)
            }
        }

        guard !appRoots.isEmpty else { throw IPAArchiveInspectionError.missingAppBundle }
        guard appRoots.count == 1, let appRoot = appRoots.first else {
            throw IPAArchiveInspectionError.multipleAppBundles
        }

        guard let infoEntry = entryByPath[appRoot + "/Info.plist"],
              infoEntry.type == .file else {
            throw IPAArchiveInspectionError.missingInfoPlist
        }
        guard infoEntry.uncompressedSize <= maximumInfoPlistBytes else {
            throw IPAArchiveInspectionError.infoPlistTooLarge
        }

        var infoData = Data()
        do {
            let checksum = try archive.extract(infoEntry, consumer: { chunk in
                guard UInt64(infoData.count) + UInt64(chunk.count) <= maximumInfoPlistBytes else {
                    throw IPAArchiveInspectionError.infoPlistTooLarge
                }
                infoData.append(chunk)
            })
            guard checksum == infoEntry.checksum else {
                throw IPAArchiveInspectionError.entryChecksumMismatch(infoEntry.path)
            }
        } catch let error as IPAArchiveInspectionError {
            throw error
        } catch {
            throw IPAArchiveInspectionError.invalidInfoPlist
        }

        guard UInt64(infoData.count) == infoEntry.uncompressedSize else {
            throw IPAArchiveInspectionError.invalidInfoPlist
        }

        let plistObject: Any
        do {
            plistObject = try PropertyListSerialization.propertyList(
                from: infoData,
                options: [],
                format: nil
            )
        } catch {
            throw IPAArchiveInspectionError.invalidInfoPlist
        }
        guard let info = plistObject as? [String: Any],
              (info["CFBundlePackageType"] as? String) == "APPL" else {
            throw IPAArchiveInspectionError.invalidInfoPlist
        }

        guard let bundleIdentifier = info["CFBundleIdentifier"] as? String,
              isValidBundleIdentifier(bundleIdentifier) else {
            throw IPAArchiveInspectionError.invalidBundleIdentifier
        }
        guard let executableName = info["CFBundleExecutable"] as? String,
              isSafeSingleComponent(executableName) else {
            throw IPAArchiveInspectionError.invalidExecutableName
        }

        let executablePath = appRoot + "/" + executableName
        guard let executableEntry = entryByPath[executablePath],
              executableEntry.type == .file else {
            throw IPAArchiveInspectionError.missingMainExecutable
        }
        guard executableEntry.uncompressedSize >= 32 else {
            throw IPAArchiveInspectionError.mainExecutableTooSmall
        }
        guard executableEntry.uncompressedSize <= maximumMainExecutableBytes else {
            throw IPAArchiveInspectionError.mainExecutableTooLarge
        }

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipa-inspection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: false
        )
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let executableURL = temporaryDirectory.appendingPathComponent("main-executable")
        guard FileManager.default.createFile(atPath: executableURL.path, contents: nil) else {
            throw IPAArchiveInspectionError.invalidMainExecutable("Could not create a temporary executable file")
        }
        let outputHandle: FileHandle
        do {
            outputHandle = try FileHandle(forWritingTo: executableURL)
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(String(describing: error))
        }
        var outputHandleIsOpen = true
        defer {
            if outputHandleIsOpen { outputHandle.closeFile() }
        }

        var extractedBytes: UInt64 = 0
        do {
            let checksum = try archive.extract(executableEntry, consumer: { chunk in
                let (nextBytes, overflow) = extractedBytes.addingReportingOverflow(UInt64(chunk.count))
                guard !overflow, nextBytes <= maximumMainExecutableBytes else {
                    throw IPAArchiveInspectionError.mainExecutableTooLarge
                }
                outputHandle.write(chunk)
                extractedBytes = nextBytes
            })
            outputHandle.closeFile()
            outputHandleIsOpen = false
            guard checksum == executableEntry.checksum else {
                throw IPAArchiveInspectionError.entryChecksumMismatch(executableEntry.path)
            }
        } catch let error as IPAArchiveInspectionError {
            throw error
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(String(describing: error))
        }
        guard extractedBytes == executableEntry.uncompressedSize else {
            throw IPAArchiveInspectionError.invalidMainExecutable("Uncompressed size does not match ZIP metadata")
        }

        let executableData: Data
        do {
            executableData = try Data(contentsOf: executableURL, options: [.mappedIfSafe])
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(String(describing: error))
        }

        let mainExecutable: MachOExecutableInspection
        let mainExecutableExportedSymbols: [String]
        let mainExecutableSHA256 = try SHA256Hasher.hexDigest(fileAt: executableURL)
        do {
            mainExecutable = try MachOFrameworkInspector.inspectExecutable(data: executableData)
            mainExecutableExportedSymbols = try MachOFrameworkInspector.inspectExecutableExports(data: executableData)
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(String(describing: error))
        }

        let codeSignature: EmbeddedCodeSignatureSummary?
        let signatureIdentifierMatches: Bool?
        do {
            if let signatureBlob = try MachOCodeSignatureBlobLocator.locate(in: executableData) {
                let summary = try CodeSignatureBlobInspector.inspect(signatureBlob)
                codeSignature = summary
                signatureIdentifierMatches = summary.codeDirectories
                    .first?
                    .identifier == bundleIdentifier
            } else {
                codeSignature = nil
                signatureIdentifierMatches = nil
            }
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(
                "Embedded code-signature metadata is malformed: \(error)"
            )
        }

        let hostTeamIdentifier = codeSignature?.codeDirectories.first?.teamIdentifier
        let embeddedFrameworks: IPAEmbeddedFrameworkInspection
        do {
            embeddedFrameworks = try IPAEmbeddedFrameworkInspector.inspect(
                archive: archive,
                appBundlePath: appRoot,
                entriesByPath: entryByPath,
                hostTeamIdentifier: hostTeamIdentifier,
                mainExecutableDependencies: mainExecutable.arm64Dependencies
            )
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(
                "Embedded Framework inspection failed: \(error)"
            )
        }

        let bootstrapLoadCommandBytes = (24 + Self.bootstrapInstallName.utf8.count + 1 + 7) & ~7
        let bootstrapPatchReadiness: MachOPatchReadiness?
        let bootstrapPatchReadinessError: String?
        do {
            bootstrapPatchReadiness = try MachOPatchReadinessInspector.inspect(
                data: executableData,
                requiredLoadCommandBytes: bootstrapLoadCommandBytes
            )
            bootstrapPatchReadinessError = nil
        } catch {
            bootstrapPatchReadiness = nil
            bootstrapPatchReadinessError = String(describing: error)
        }

        let bootstrapLoadOrder: [String]?
        do {
            bootstrapLoadOrder = try IPABootstrapLoadOrderInspector.inspect(
                archive: archive,
                appBundlePath: appRoot,
                entriesByPath: entryByPath,
                embeddedFrameworks: embeddedFrameworks.frameworks,
                requireSignedFrameworks: requireSignedFrameworks
            )
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(
                "Bootstrap load-order inspection failed: \(error)"
            )
        }

        let signingPlan: IPASigningPlan
        do {
            signingPlan = try IPASigningPlanBuilder.build(
                appBundlePath: appRoot,
                frameworkPaths: embeddedFrameworks.frameworks.map(\.bundlePath) +
                    embeddedFrameworks.extensionFrameworkPaths,
                // Standalone .dylib files are reported as unsupported iOS bundle content, not scheduled for signing.
                dynamicLibraryPaths: [],
                appExtensionPaths: embeddedFrameworks.appExtensionPaths
            )
        } catch {
            throw IPAArchiveInspectionError.invalidMainExecutable(
                "Signing order plan could not be built: \(error)"
            )
        }

        return IPAArchiveInspection(
            appBundlePath: appRoot,
            bundleIdentifier: bundleIdentifier,
            executableName: executableName,
            shortVersion: info["CFBundleShortVersionString"] as? String,
            buildVersion: info["CFBundleVersion"] as? String,
            minimumOSVersion: info["MinimumOSVersion"] as? String,
            mainExecutable: mainExecutable,
            mainExecutableSHA256: mainExecutableSHA256,
            mainExecutableExportedSymbols: mainExecutableExportedSymbols,
            codeSignature: codeSignature,
            codeSignatureIdentifierMatchesBundleIdentifier: signatureIdentifierMatches,
            embeddedFrameworks: embeddedFrameworks,
            signingPlan: signingPlan,
            bootstrapPatchReadiness: bootstrapPatchReadiness,
            bootstrapPatchReadinessError: bootstrapPatchReadinessError,
            bootstrapLoadOrder: bootstrapLoadOrder
        )
    }

    private static func isSafeSingleComponent(_ value: String) -> Bool {
        !value.isEmpty &&
        value.utf8.count <= 255 &&
        value != "." &&
        value != ".." &&
        !value.contains("/") &&
        !value.contains("\\") &&
        !value.unicodeScalars.contains(where: { $0.value == 0 })
    }

    private static func isValidBundleIdentifier(_ value: String) -> Bool {
        guard value.utf8.count <= 255 else { return false }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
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
