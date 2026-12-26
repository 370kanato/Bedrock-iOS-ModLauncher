import Foundation
import ZIPFoundation

public enum ModArchiveInstallError: Error, Equatable, CustomStringConvertible {
    case unreadableArchive
    case destinationAlreadyExists
    case destinationMustBeDirectory
    case invalidArchiveMetadata

    public var description: String {
        switch self {
        case .unreadableArchive: return "The .iosmod ZIP archive could not be opened"
        case .destinationAlreadyExists: return "The MOD installation destination already exists"
        case .destinationMustBeDirectory: return "The installation parent must be a directory"
        case .invalidArchiveMetadata: return "The ZIP archive contains unsupported or invalid entry metadata"
        }
    }
}

/// Reads a real .iosmod ZIP archive, validates its complete central directory,
/// extracts into a private staging directory, and inspects the extracted package.
/// It does not verify Mach-O signatures or load code into Minecraft.
public enum ModArchiveInstaller {
    public static func install(
        archiveAt archiveURL: URL,
        to destinationURL: URL,
        progress: Progress? = nil
    ) throws -> ModPackageInspection {
        let fileManager = FileManager.default
        let destination = destinationURL.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        var parentIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: parent.path, isDirectory: &parentIsDirectory),
              parentIsDirectory.boolValue else {
            throw ModArchiveInstallError.destinationMustBeDirectory
        }
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw ModArchiveInstallError.destinationAlreadyExists
        }

        // Reject obvious oversized/non-regular inputs before copying them. The
        // snapshot is validated again below, so a source change during copying
        // cannot bypass the archive limits or central-directory checks.
        let sourceValues = try? archiveURL.resourceValues(forKeys: [.isSymbolicLinkKey])
        let sourceAttributes = try? fileManager.attributesOfItem(atPath: archiveURL.path)
        guard sourceValues?.isSymbolicLink != true,
              sourceAttributes?[.type] as? FileAttributeType == .typeRegular,
              let sourceSize = sourceAttributes?[.size] as? NSNumber,
              sourceSize.uint64Value <= ZIPCentralDirectoryPreflight.maximumArchiveFileBytes else {
            throw ModArchiveInstallError.unreadableArchive
        }

        // Snapshot the selected archive into the app-private temporary directory.
        // Both preflight and extraction consume this exact snapshot: validating the
        // picker URL and reopening it later leaves a replacement race between
        // validation, ZIPFoundation enumeration, and unzip.
        let archiveSnapshot = fileManager.temporaryDirectory.appendingPathComponent(
            ".iosmod-archive-\(UUID().uuidString).zip",
            isDirectory: false
        )
        do {
            try fileManager.copyItem(at: archiveURL, to: archiveSnapshot)
        } catch {
            throw ModArchiveInstallError.unreadableArchive
        }
        defer {
            if fileManager.fileExists(atPath: archiveSnapshot.path) {
                try? fileManager.removeItem(at: archiveSnapshot)
            }
        }

        // Inspect raw central-directory records before ZIPFoundation parses the
        // untrusted snapshot. No later operation reopens the caller-controlled URL.
        let expectedEntryCount = try ZIPCentralDirectoryPreflight.validate(archiveAt: archiveSnapshot)
        // Keep the validated input read-only for the remainder of this install.
        do {
            try fileManager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: archiveSnapshot.path)
        } catch {
            throw ModArchiveInstallError.unreadableArchive
        }

        let archive: Archive
        do {
            archive = try Archive(url: archiveSnapshot, accessMode: .read)
        } catch {
            throw ModArchiveInstallError.unreadableArchive
        }

        let archiveEntries = Array(archive)
        guard archiveEntries.count == expectedEntryCount else {
            throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
        }

        var metadata: [ModArchiveEntryMetadata] = []
        for entry in archiveEntries {
            let kind: ModArchiveEntryKind
            switch entry.type {
            case .file:
                kind = .file
            case .directory:
                kind = .directory
            case .symlink:
                kind = .symbolicLink
            @unknown default:
                throw ModArchiveInstallError.invalidArchiveMetadata
            }
            metadata.append(
                ModArchiveEntryMetadata(
                    path: entry.path,
                    kind: kind,
                    compressedSize: entry.compressedSize,
                    uncompressedSize: entry.uncompressedSize
                )
            )
        }

        // No package entries are extracted before every central-directory entry passes.
        try ModArchivePreflight.validate(metadata)

        let staging = parent.appendingPathComponent(".iosmod-staging-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer {
            if fileManager.fileExists(atPath: staging.path) {
                try? fileManager.removeItem(at: staging)
            }
        }

        // Symlinks are rejected by preflight. Keep ZIPFoundation's containment
        // guard enabled as defense in depth.
        try fileManager.unzipItem(
            at: archiveSnapshot,
            to: staging,
            symlinksValidWithin: staging,
            progress: progress
        )

        let inspected = try ModPackageInspector.inspect(extractedPackageAt: staging)
        let relativeFrameworkPath = String(inspected.frameworkURL.path.dropFirst(staging.path.count + 1))
        try fileManager.moveItem(at: staging, to: destination)

        return ModPackageInspection(
            manifest: inspected.manifest,
            frameworkURL: destination.appendingPathComponent(relativeFrameworkPath, isDirectory: true)
        )
    }
}
