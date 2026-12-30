import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum BeModArtifactDownloadError: Error, Equatable, CustomStringConvertible {
    case unsupportedPlatform
    case invalidArtifactURL
    case invalidStagingDirectory
    case httpStatus(Int)
    case unexpectedContentLength
    case artifactTooLarge
    case sizeMismatch(expected: UInt64, received: UInt64)
    case checksumMismatch
    case transportFailure

    public var description: String {
        switch self {
        case .unsupportedPlatform: return "Secure artifact hashing is unavailable on this platform"
        case .invalidArtifactURL: return "Artifact URL must use HTTPS"
        case .invalidStagingDirectory: return "Artifact staging directory is unsafe"
        case .httpStatus(let status): return "Artifact server returned HTTP status \(status)"
        case .unexpectedContentLength: return "Artifact response has an invalid content length"
        case .artifactTooLarge: return "Downloaded artifact exceeds its signed size limit"
        case .sizeMismatch(let expected, let received):
            return "Artifact size mismatch: expected \(expected), received \(received)"
        case .checksumMismatch: return "Downloaded artifact SHA-256 does not match the signed manifest"
        case .transportFailure: return "Artifact download failed"
        }
    }
}

/// Streams a signed artifact into a unique staging file, enforcing the manifest byte limit
/// while receiving data. The returned file is not installed or activated.
public struct BeModArtifactDownloader {
    private let session: URLSession
    public let fileManager: FileManager
    // Keep the redirect delegate private and retained for the URLSession lifetime.
    private let redirectDelegate: BeModSameOriginHTTPSRedirectDelegate
    private let allowGitHubArtifactRedirects: Bool

    /// Always creates an ephemeral session that blocks cross-origin and HTTPS
    /// downgrade redirects. GitHub asset CDN redirects are opt-in and still
    /// constrained to the documented GitHub download host set.
    public init(fileManager: FileManager = .default, allowGitHubArtifactRedirects: Bool = false) {
        self.fileManager = fileManager
        self.allowGitHubArtifactRedirects = allowGitHubArtifactRedirects
        let delegate = BeModSameOriginHTTPSRedirectDelegate(
            originCheck: { source, destination in
                BeModReleaseFeedClient.isSameSecureOrigin(source, destination) ||
                (allowGitHubArtifactRedirects && Self.isGitHubArtifactRedirect(source, destination))
            }
        )
        self.redirectDelegate = delegate
        self.session = URLSession(
            configuration: .ephemeral,
            delegate: delegate,
            delegateQueue: nil
        )
    }

    private static func isGitHubArtifactRedirect(_ source: URL, _ destination: URL) -> Bool {
        let allowed = Set(["github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"])
        return source.scheme?.lowercased() == "https" &&
            destination.scheme?.lowercased() == "https" &&
            allowed.contains(source.host?.lowercased() ?? "") &&
            allowed.contains(destination.host?.lowercased() ?? "")
    }

    public func download(
        artifact: BeModReleaseManifest.Artifact,
        to stagingDirectory: URL
    ) async throws -> URL {
        #if canImport(CryptoKit)
        guard artifact.url.scheme?.lowercased() == "https", artifact.url.host != nil,
              artifact.size > 0,
              artifact.size <= (artifact.format == "ipa" ? 2 * 1024 * 1024 * 1024 : 512 * 1024 * 1024),
              artifact.sha256.count == 64,
              artifact.sha256.allSatisfy({ $0.isHexDigit }),
              artifact.url.user == nil, artifact.url.password == nil, artifact.url.fragment == nil,
              ["bemod", "zip", "ipa"].contains(artifact.format) else {
            throw BeModArtifactDownloadError.invalidArtifactURL
        }
        let directory = stagingDirectory.standardizedFileURL
        // Never recursively create a caller-supplied staging path: recursive
        // creation can traverse a pre-existing symlink in the managed path.
        // The caller must provide an existing, app-owned parent directory.
        let parent = directory.deletingLastPathComponent()
        let parentValues = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard parentValues.isDirectory == true, parentValues.isSymbolicLink != true else {
            throw BeModArtifactDownloadError.invalidStagingDirectory
        }
        if fileManager.fileExists(atPath: directory.path) {
            let directoryValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard directoryValues.isDirectory == true, directoryValues.isSymbolicLink != true else {
                throw BeModArtifactDownloadError.invalidStagingDirectory
            }
        } else {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            let directoryValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard directoryValues.isDirectory == true, directoryValues.isSymbolicLink != true else {
                throw BeModArtifactDownloadError.invalidStagingDirectory
            }
        }

        let destination = directory.appendingPathComponent("artifact-\(UUID().uuidString).\(artifact.format)")
        guard fileManager.createFile(atPath: destination.path, contents: nil,
                                     attributes: [.posixPermissions: 0o600]) else {
            throw BeModArtifactDownloadError.invalidStagingDirectory
        }
        var keepFile = false
        defer {
            if !keepFile { try? fileManager.removeItem(at: destination) }
        }

        var request = URLRequest(url: artifact.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 180
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let finalURL = response.url,
                  (BeModReleaseFeedClient.isSameSecureOrigin(artifact.url, finalURL) ||
                   (allowGitHubArtifactRedirects && Self.isGitHubArtifactRedirect(artifact.url, finalURL))) else {
                throw BeModArtifactDownloadError.invalidArtifactURL
            }
            guard let http = response as? HTTPURLResponse else {
                throw BeModArtifactDownloadError.transportFailure
            }
            guard (200...299).contains(http.statusCode) else {
                throw BeModArtifactDownloadError.httpStatus(http.statusCode)
            }
            if http.expectedContentLength > 0 {
                guard UInt64(http.expectedContentLength) == artifact.size else {
                    throw BeModArtifactDownloadError.unexpectedContentLength
                }
            }

            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }
            var hasher = SHA256()
            var buffer = Data()
            buffer.reserveCapacity(64 * 1024)
            var received: UInt64 = 0

            for try await byte in bytes {
                received += 1
                guard received <= artifact.size else {
                    throw BeModArtifactDownloadError.artifactTooLarge
                }
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: buffer)
                    hasher.update(data: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                hasher.update(data: buffer)
            }
            try handle.synchronize()
            guard received == artifact.size else {
                throw BeModArtifactDownloadError.sizeMismatch(expected: artifact.size, received: received)
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard digest.lowercased() == artifact.sha256.lowercased() else {
                throw BeModArtifactDownloadError.checksumMismatch
            }
            keepFile = true
            return destination
        } catch let error as BeModArtifactDownloadError {
            throw error
        } catch is CancellationError {
            // Preserve cooperative task cancellation so callers can stop an update
            // without presenting it as a network failure. The outer defer removes
            // the incomplete staging file in either case.
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BeModArtifactDownloadError.transportFailure
        }
        #else
        throw BeModArtifactDownloadError.unsupportedPlatform
        #endif
    }
}
