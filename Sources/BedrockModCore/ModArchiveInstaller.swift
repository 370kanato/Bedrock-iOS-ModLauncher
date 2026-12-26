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

        // Inspect the raw central directory before asking ZIPFoundation to parse
        // or enumerate untrusted archive entries.
        let expectedEntryCount = try ZIPCentralDirectoryPreflight.validate(archiveAt: archiveURL)

        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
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

        // No filesystem writes occur before the complete central directory passes.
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
            at: archiveURL,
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
