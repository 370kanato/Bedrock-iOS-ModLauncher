import Foundation
import ZIPFoundation

public enum BeModDataPackageArchiveError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case unreadableArchive
    case invalidDestination
    case destinationAlreadyExists
    case invalidArchiveMetadata

    public var description: String {
        switch self {
        case .unreadableArchive: return "The .bedatapack ZIP archive could not be opened"
        case .invalidDestination: return "The .bedatapack extraction parent is not a safe directory"
        case .destinationAlreadyExists: return "The .bedatapack extraction destination already exists"
        case .invalidArchiveMetadata: return "The .bedatapack archive contains unsupported ZIP metadata"
        }
    }
    public var errorDescription: String? { description }
}

/// Performs ZIP preflight, extracts to a private staging directory, then validates
/// the complete data package before moving it to the caller-selected destination.
/// This is inspection/extraction only: it does not install, activate, or apply assets.
public enum BeModDataPackageArchiveInspector {
    private static let maximumArchiveEntries = BeModDataPackageInspector.maximumFileCount * 2
    private static let maximumCompressedArchiveBytes: UInt64 = ZIPCentralDirectoryPreflight.maximumArchiveFileBytes

    public static func inspect(
        archiveAt archiveURL: URL,
        extractingTo destinationURL: URL,
        progress: Progress? = nil,
        fileManager: FileManager = .default
    ) throws -> BeModDataPackageInspection {
        let destination = destinationURL.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        let parentValues = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard parentValues.isDirectory == true, parentValues.isSymbolicLink != true else {
            throw BeModDataPackageArchiveError.invalidDestination
        }
        let destinationValues = try? destination.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard destinationValues?.isSymbolicLink != true,
              !fileManager.fileExists(atPath: destination.path) else {
            throw BeModDataPackageArchiveError.destinationAlreadyExists
        }

        let sourceValues = try? archiveURL.resourceValues(forKeys: [.isSymbolicLinkKey])
        let sourceAttributes = try? fileManager.attributesOfItem(atPath: archiveURL.path)
        guard sourceValues?.isSymbolicLink != true,
              sourceAttributes?[.type] as? FileAttributeType == .typeRegular,
              let sourceSize = sourceAttributes?[.size] as? NSNumber,
              sourceSize.uint64Value <= maximumCompressedArchiveBytes else {
            throw BeModDataPackageArchiveError.unreadableArchive
        }

        let snapshot = fileManager.temporaryDirectory.appendingPathComponent(
            ".bedatapack-archive-\(UUID().uuidString).zip"
        )
        do {
            try fileManager.copyItem(at: archiveURL, to: snapshot)
        } catch {
            throw BeModDataPackageArchiveError.unreadableArchive
        }
        defer {
            if fileManager.fileExists(atPath: snapshot.path) {
                try? fileManager.removeItem(at: snapshot)
            }
        }

        let expectedEntryCount: Int
        do {
            expectedEntryCount = try ZIPCentralDirectoryPreflight.validate(
                archiveAt: snapshot,
                maximumEntryCount: maximumArchiveEntries,
                maximumArchiveBytes: maximumCompressedArchiveBytes
            )
        } catch {
            throw BeModDataPackageArchiveError.invalidArchiveMetadata
        }

        let archive: Archive
        do {
            archive = try Archive(url: snapshot, accessMode: .read)
        } catch {
            throw BeModDataPackageArchiveError.unreadableArchive
        }
        let entries = Array(archive)
        guard entries.count == expectedEntryCount else {
            throw BeModDataPackageArchiveError.invalidArchiveMetadata
        }

        let metadata: [ModArchiveEntryMetadata]
        do {
            metadata = try entries.map { entry in
                let kind: ModArchiveEntryKind
                switch entry.type {
                case .file: kind = .file
                case .directory: kind = .directory
                case .symlink: kind = .symbolicLink
                @unknown default: throw BeModDataPackageArchiveError.invalidArchiveMetadata
                }
                return ModArchiveEntryMetadata(
                    path: entry.path,
                    kind: kind,
                    compressedSize: entry.compressedSize,
                    uncompressedSize: entry.uncompressedSize
                )
            }
        } catch {
            throw BeModDataPackageArchiveError.invalidArchiveMetadata
        }

        do {
            try ModArchivePreflight.validate(
                metadata,
                maximumEntryCount: maximumArchiveEntries,
                maximumSingleFileBytes: BeModDataPackageInspector.maximumFileBytes,
                maximumTotalUncompressedBytes: BeModDataPackageInspector.maximumTotalBytes,
                maximumCompressionRatio: ModArchivePreflight.maximumCompressionRatio
            )
        } catch {
            throw BeModDataPackageArchiveError.invalidArchiveMetadata
        }

        let staging = parent.appendingPathComponent(
            ".bedatapack-staging-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: staging,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        defer {
            if fileManager.fileExists(atPath: staging.path) {
                try? fileManager.removeItem(at: staging)
            }
        }

        do {
            try fileManager.unzipItem(
                at: snapshot,
                to: staging,
                symlinksValidWithin: staging,
                progress: progress
            )
        } catch {
            throw BeModDataPackageArchiveError.invalidArchiveMetadata
        }

        let inspected = try BeModDataPackageInspector.inspect(extractedPackageAt: staging)
        try fileManager.moveItem(at: staging, to: destination)
        return BeModDataPackageInspection(
            manifest: inspected.manifest,
            packageURL: destination,
            resourceURL: destination.appendingPathComponent("Resources", isDirectory: true)
        )
    }
}
