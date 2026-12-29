import Foundation
import ZIPFoundation

public enum InstallableModArchiveInstallError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case unreadableArchive
    case destinationAlreadyExists
    case destinationMustBeDirectory
    case invalidArchiveMetadata

    public var description: String {
        switch self {
        case .unreadableArchive: return "The installable .bemod ZIP archive could not be opened"
        case .destinationAlreadyExists: return "The MOD installation destination already exists"
        case .destinationMustBeDirectory: return "The installation parent must be a directory"
        case .invalidArchiveMetadata: return "The MOD archive contains unsupported or invalid ZIP metadata"
        }
    }
    public var errorDescription: String? { description }
}

/// Installs v2 WASM/resource packages into a caller-selected app-owned directory.
/// Native Framework packages must continue through ModArchiveInstaller and IPA packaging.
public enum InstallableModArchiveInstaller {
    public static func install(
        archiveAt archiveURL: URL,
        to destinationURL: URL,
        progress: Progress? = nil,
        fileManager: FileManager = .default
    ) throws -> InstallableModPackageInspection {
        let destination = destinationURL.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        var parentIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: parent.path, isDirectory: &parentIsDirectory),
              parentIsDirectory.boolValue else {
            throw InstallableModArchiveInstallError.destinationMustBeDirectory
        }
        let parentValues = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard parentValues.isDirectory == true, parentValues.isSymbolicLink != true else {
            throw InstallableModArchiveInstallError.destinationMustBeDirectory
        }
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw InstallableModArchiveInstallError.destinationAlreadyExists
        }

        let sourceValues = try? archiveURL.resourceValues(forKeys: [.isSymbolicLinkKey])
        let sourceAttributes = try? fileManager.attributesOfItem(atPath: archiveURL.path)
        guard sourceValues?.isSymbolicLink != true,
              sourceAttributes?[.type] as? FileAttributeType == .typeRegular,
              let sourceSize = sourceAttributes?[.size] as? NSNumber,
              sourceSize.uint64Value <= ZIPCentralDirectoryPreflight.maximumArchiveFileBytes else {
            throw InstallableModArchiveInstallError.unreadableArchive
        }

        let snapshot = fileManager.temporaryDirectory.appendingPathComponent(
            ".bemod-archive-\(UUID().uuidString).zip"
        )
        do {
            try fileManager.copyItem(at: archiveURL, to: snapshot)
        } catch {
            throw InstallableModArchiveInstallError.unreadableArchive
        }
        defer {
            if fileManager.fileExists(atPath: snapshot.path) {
                try? fileManager.removeItem(at: snapshot)
            }
        }

        let expectedEntryCount = try ZIPCentralDirectoryPreflight.validate(archiveAt: snapshot)
        do {
            try fileManager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: snapshot.path)
        } catch {
            throw InstallableModArchiveInstallError.unreadableArchive
        }

        let archive: Archive
        do {
            archive = try Archive(url: snapshot, accessMode: .read)
        } catch {
            throw InstallableModArchiveInstallError.unreadableArchive
        }
        let entries = Array(archive)
        guard entries.count == expectedEntryCount else {
            throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
        }

        let metadata = try entries.map { entry -> ModArchiveEntryMetadata in
            let kind: ModArchiveEntryKind
            switch entry.type {
            case .file: kind = .file
            case .directory: kind = .directory
            case .symlink: kind = .symbolicLink
            @unknown default: throw InstallableModArchiveInstallError.invalidArchiveMetadata
            }
            return ModArchiveEntryMetadata(
                path: entry.path,
                kind: kind,
                compressedSize: entry.compressedSize,
                uncompressedSize: entry.uncompressedSize
            )
        }
        try ModArchivePreflight.validate(metadata)

        let staging = parent.appendingPathComponent(".bemod-staging-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer {
            if fileManager.fileExists(atPath: staging.path) {
                try? fileManager.removeItem(at: staging)
            }
        }

        try fileManager.unzipItem(
            at: snapshot,
            to: staging,
            symlinksValidWithin: staging,
            progress: progress
        )
        let inspected = try InstallableModPackageInspector.inspect(extractedPackageAt: staging)
        let relativePayloadPath = String(inspected.payloadURL.path.dropFirst(staging.path.count + 1))
        try fileManager.moveItem(at: staging, to: destination)

        return InstallableModPackageInspection(
            manifest: inspected.manifest,
            payloadURL: destination.appendingPathComponent(relativePayloadPath, isDirectory: inspected.manifest.runtime.kind == .resources)
        )
    }
}
