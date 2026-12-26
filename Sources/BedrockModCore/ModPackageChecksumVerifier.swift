import Foundation

public enum ModPackageChecksumError: Error, Equatable, CustomStringConvertible {
    case checksumFileMissing
    case checksumFileTooLarge
    case malformedChecksumFile
    case unsafePackageEntry(String)
    case duplicateChecksum(String)
    case missingChecksum(String)
    case unexpectedChecksum(String)
    case checksumMismatch(String)
    case packageTooLarge
    case tooManyFiles

    public var description: String {
        switch self {
        case .checksumFileMissing: return "Checksums/SHA256SUMS is missing"
        case .checksumFileTooLarge: return "SHA256SUMS exceeds the allowed size"
        case .malformedChecksumFile: return "SHA256SUMS has an invalid format"
        case .unsafePackageEntry(let path): return "Unsafe package file entry: \(path)"
        case .duplicateChecksum(let path): return "Duplicate checksum entry: \(path)"
        case .missingChecksum(let path): return "Package file has no checksum: \(path)"
        case .unexpectedChecksum(let path): return "Checksum references a missing file: \(path)"
        case .checksumMismatch(let path): return "SHA-256 checksum mismatch: \(path)"
        case .packageTooLarge: return "MOD package exceeds the total file-size limit"
        case .tooManyFiles: return "MOD package contains too many files"
        }
    }
}

/// Verifies every regular file in an extracted MOD package except SHA256SUMS itself.
public enum ModPackageChecksumVerifier {
    public static let defaultChecksumPath = "Checksums/SHA256SUMS"
    public static let maximumChecksumFileBytes = 1 * 1_024 * 1_024
    public static let maximumFileCount = 2_048
    public static let maximumTotalBytes: UInt64 = 512 * 1_024 * 1_024

    public static func verify(packageRoot: URL) throws {
        try verify(packageRoot: packageRoot, checksumFilePath: defaultChecksumPath)
    }

    public static func verify(
        packageRoot: URL,
        checksumFilePath: String
    ) throws {
        let candidateRoot = packageRoot.standardizedFileURL
        let rootValues = try candidateRoot.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw ModPackageChecksumError.unsafePackageEntry(candidateRoot.path)
        }
        // Foundation may enumerate a temporary directory through a different
        // symlink spelling than the URL originally supplied. Canonicalize both
        // sides before deriving relative paths; never slice paths by character count.
        let root = candidateRoot.resolvingSymlinksInPath().standardizedFileURL
        let checksumURL = try ModPackagePath.resolve(checksumFilePath, under: root)
        try rejectSymlinkComponents(from: root, to: checksumURL)
        guard isRegularFile(checksumURL) else {
            throw ModPackageChecksumError.checksumFileMissing
        }
        let checksumAttributes = try FileManager.default.attributesOfItem(atPath: checksumURL.path)
        guard let checksumSize = checksumAttributes[.size] as? NSNumber,
              checksumSize.uint64Value <= UInt64(maximumChecksumFileBytes) else {
            throw ModPackageChecksumError.checksumFileTooLarge
        }
        let checksumData = try Data(contentsOf: checksumURL, options: [.mappedIfSafe])
        guard let checksumText = String(data: checksumData, encoding: .utf8) else {
            throw ModPackageChecksumError.malformedChecksumFile
        }

        var expected: [String: String] = [:]
        let normalizedText = checksumText.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalizedText.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, rawLine) in lines.enumerated() {
            let line = String(rawLine)
            if line.isEmpty && index == lines.count - 1 { continue }
            guard let separator = line.range(of: "  ") else {
                throw ModPackageChecksumError.malformedChecksumFile
            }
            let digest = String(line[..<separator.lowerBound])
            let path = String(line[separator.upperBound...])
            guard digest.count == 64,
                  digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  !path.isEmpty,
                  path != checksumFilePath else {
                throw ModPackageChecksumError.malformedChecksumFile
            }
            do {
                _ = try ModPackagePath.components(of: path)
            } catch {
                throw ModPackageChecksumError.unsafePackageEntry(path)
            }
            guard expected.updateValue(digest, forKey: path) == nil else {
                throw ModPackageChecksumError.duplicateChecksum(path)
            }
        }

        var actualFiles = Set<String>()
        var allPaths = Set<String>()
        var foldedPaths = Set<String>()
        var totalBytes: UInt64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            throw ModPackageChecksumError.unsafePackageEntry(root.path)
        }

        for case let itemURL as URL in enumerator {
            let values = try itemURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                let relative = String(itemURL.path.dropFirst(root.path.count + 1))
                throw ModPackageChecksumError.unsafePackageEntry(relative)
            }
            let canonicalItemURL = itemURL.resolvingSymlinksInPath().standardizedFileURL
            let rootParts = root.pathComponents
            let itemParts = canonicalItemURL.pathComponents
            guard itemParts.count > rootParts.count,
                  Array(itemParts.prefix(rootParts.count)) == rootParts else {
                throw ModPackageChecksumError.unsafePackageEntry(itemURL.path)
            }
            let relativePath = itemParts.dropFirst(rootParts.count).joined(separator: "/")
            do {
                _ = try ModPackagePath.components(of: relativePath)
            } catch {
                throw ModPackageChecksumError.unsafePackageEntry(relativePath)
            }
            guard allPaths.insert(relativePath).inserted,
                  foldedPaths.insert(relativePath.lowercased()).inserted else {
                throw ModPackageChecksumError.unsafePackageEntry(relativePath)
            }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else {
                throw ModPackageChecksumError.unsafePackageEntry(relativePath)
            }
            guard actualFiles.insert(relativePath).inserted else {
                throw ModPackageChecksumError.unsafePackageEntry(relativePath)
            }
            guard actualFiles.count <= maximumFileCount else {
                throw ModPackageChecksumError.tooManyFiles
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: itemURL.path)
            guard let fileSize = attributes[.size] as? NSNumber else {
                throw ModPackageChecksumError.unsafePackageEntry(relativePath)
            }
            let (newTotal, overflow) = totalBytes.addingReportingOverflow(fileSize.uint64Value)
            guard !overflow, newTotal <= maximumTotalBytes else {
                throw ModPackageChecksumError.packageTooLarge
            }
            totalBytes = newTotal
        }

        actualFiles.remove(checksumFilePath)
        for path in actualFiles where expected[path] == nil {
            throw ModPackageChecksumError.missingChecksum(path)
        }
        for path in expected.keys where !actualFiles.contains(path) {
            throw ModPackageChecksumError.unexpectedChecksum(path)
        }

        for (path, expectedDigest) in expected {
            let fileURL = try ModPackagePath.resolve(path, under: root)
            let actualDigest = try SHA256Hasher.hexDigest(fileAt: fileURL)
            guard actualDigest == expectedDigest else {
                throw ModPackageChecksumError.checksumMismatch(path)
            }
        }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeRegular
    }

    private static func rejectSymlinkComponents(from root: URL, to target: URL) throws {
        let rootParts = root.pathComponents
        let targetParts = target.pathComponents
        guard targetParts.count >= rootParts.count,
              Array(targetParts.prefix(rootParts.count)) == rootParts else {
            throw ModPackageChecksumError.unsafePackageEntry(target.path)
        }
        var current = root
        for component in targetParts.dropFirst(rootParts.count) {
            current.appendPathComponent(component)
            guard FileManager.default.fileExists(atPath: current.path) else { continue }
            let values = try current.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                throw ModPackageChecksumError.unsafePackageEntry(target.path)
            }
        }
    }
}
