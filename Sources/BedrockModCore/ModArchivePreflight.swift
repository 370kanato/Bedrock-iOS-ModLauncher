import Foundation

public enum ModArchiveEntryKind: Sendable, Equatable {
    case file
    case directory
    case symbolicLink
}

/// Metadata read from a ZIP central-directory entry before any file is extracted.
public struct ModArchiveEntryMetadata: Sendable, Equatable {
    public let path: String
    public let kind: ModArchiveEntryKind
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64

    public init(path: String, kind: ModArchiveEntryKind, compressedSize: UInt64, uncompressedSize: UInt64) {
        self.path = path
        self.kind = kind
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
    }
}

public enum ModArchivePreflightError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case tooManyEntries
    case symbolicLinkEntry(String)
    case invalidEntryPath(String)
    case duplicateEntry(String)
    case caseInsensitivePathCollision(String)
    case fileDirectoryCollision(String)
    case entryTooLarge(String)
    case archiveTooLarge
    case suspiciousCompressionRatio(String)
    case invalidSizeMetadata(String)

    public var description: String {
        switch self {
        case .tooManyEntries: return "MOD archive contains too many entries"
        case .symbolicLinkEntry(let path): return "Symbolic-link ZIP entries are not allowed: \(path)"
        case .invalidEntryPath(let path): return "Invalid ZIP entry path: \(path)"
        case .duplicateEntry(let path): return "Duplicate ZIP entry: \(path)"
        case .caseInsensitivePathCollision(let path): return "Case-insensitive ZIP path collision: \(path)"
        case .fileDirectoryCollision(let path): return "ZIP file/directory path collision: \(path)"
        case .entryTooLarge(let path): return "ZIP entry exceeds the per-file size limit: \(path)"
        case .archiveTooLarge: return "MOD archive exceeds the total uncompressed size limit"
        case .suspiciousCompressionRatio(let path): return "ZIP entry has a suspicious compression ratio: \(path)"
        case .invalidSizeMetadata(let path): return "Invalid ZIP size metadata: \(path)"
        }
    }
    public var errorDescription: String? { description }
}

/// Performs metadata-only safety checks before a ZIP library writes any entries.
/// The ZIP adapter must pass every central-directory entry through this check first.
public enum ModArchivePreflight {
    public static let maximumEntryCount = 2_048
    public static let maximumSingleFileBytes: UInt64 = 256 * 1_024 * 1_024
    public static let maximumTotalUncompressedBytes: UInt64 = 512 * 1_024 * 1_024
    public static let maximumCompressionRatio: UInt64 = 200

    /// Canonical Unicode normalization plus locale-stable case folding prevents
    /// visually equivalent NFC/NFD names from bypassing path-collision checks.
    private static func collisionKey(for path: String) -> String {
        path.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func validate(
        _ entries: [ModArchiveEntryMetadata],
        maximumEntryCount: Int = ModArchivePreflight.maximumEntryCount,
        maximumSingleFileBytes: UInt64 = ModArchivePreflight.maximumSingleFileBytes,
        maximumTotalUncompressedBytes: UInt64 = ModArchivePreflight.maximumTotalUncompressedBytes,
        maximumCompressionRatio: UInt64 = ModArchivePreflight.maximumCompressionRatio
    ) throws {
        guard maximumEntryCount > 0, maximumSingleFileBytes > 0,
              maximumTotalUncompressedBytes > 0, maximumCompressionRatio > 0,
              entries.count <= maximumEntryCount else {
            throw ModArchivePreflightError.tooManyEntries
        }

        var normalized: [(path: String, kind: ModArchiveEntryKind)] = []
        normalized.reserveCapacity(entries.count)
        // Swift String equality treats canonically equivalent Unicode
        // sequences as equal. Preserve raw UTF-8 identity for exact duplicates
        // so NFC/NFD aliases are classified by the normalized collision key.
        var exactPaths = Set<Data>()
        var foldedPaths = Set<String>()
        var total: UInt64 = 0

        for entry in entries {
            guard entry.kind != .symbolicLink else {
                throw ModArchivePreflightError.symbolicLinkEntry(entry.path)
            }
            var path = entry.path
            if entry.kind == .directory, path.hasSuffix("/") { path.removeLast() }
            do {
                _ = try ModPackagePath.components(of: path)
            } catch {
                throw ModArchivePreflightError.invalidEntryPath(entry.path)
            }
            guard exactPaths.insert(Data(path.utf8)).inserted else {
                throw ModArchivePreflightError.duplicateEntry(path)
            }
            let folded = collisionKey(for: path)
            guard foldedPaths.insert(folded).inserted else {
                throw ModArchivePreflightError.caseInsensitivePathCollision(path)
            }
            guard entry.uncompressedSize <= maximumSingleFileBytes else {
                throw ModArchivePreflightError.entryTooLarge(path)
            }
            if entry.kind == .directory && (entry.compressedSize != 0 || entry.uncompressedSize != 0) {
                throw ModArchivePreflightError.invalidSizeMetadata(path)
            }
            if entry.uncompressedSize > 0 && entry.compressedSize == 0 {
                throw ModArchivePreflightError.invalidSizeMetadata(path)
            }
            if entry.compressedSize > 0 {
                let (ratioLimit, overflow) = entry.compressedSize.multipliedReportingOverflow(by: maximumCompressionRatio)
                if !overflow && entry.uncompressedSize > ratioLimit {
                    throw ModArchivePreflightError.suspiciousCompressionRatio(path)
                }
            }
            let (newTotal, overflow) = total.addingReportingOverflow(entry.uncompressedSize)
            guard !overflow, newTotal <= maximumTotalUncompressedBytes else {
                throw ModArchivePreflightError.archiveTooLarge
            }
            total = newTotal
            normalized.append((path, entry.kind))
        }

        let entriesByFoldedPath = Dictionary(
            uniqueKeysWithValues: normalized.map { (collisionKey(for: $0.path), $0) }
        )
        // Check explicit ancestors first so a file used as a parent is
        // reported as the conflicting file path, independent of entry order.
        for item in normalized {
            let components = try ModPackagePath.components(of: item.path)
            if components.count > 1 {
                for count in 1..<components.count {
                    let parent = components.prefix(count).joined(separator: "/")
                    if let existingParent = entriesByFoldedPath[collisionKey(for: parent)] {
                        if existingParent.kind == .file {
                            throw ModArchivePreflightError.fileDirectoryCollision(existingParent.path)
                        }
                        guard existingParent.path == parent else {
                            throw ModArchivePreflightError.caseInsensitivePathCollision(parent)
                        }
                    }
                }
            }
        }
        // Then detect files which shadow descendants when no explicit parent
        // entry exists.
        for item in normalized where item.kind == .file {
            let foldedPrefix = collisionKey(for: item.path) + "/"
            if let descendant = normalized.first(where: { collisionKey(for: $0.path).hasPrefix(foldedPrefix) }) {
                throw ModArchivePreflightError.fileDirectoryCollision(descendant.path)
            }
        }
    }
}
