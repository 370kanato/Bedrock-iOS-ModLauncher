import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct BeModCommunityStoreEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let version: String
    public let publisher: String
    public let repositoryURL: URL
    public let artifactURL: URL
    public let artifactSize: UInt64
    public let sha256: String
    public let minecraftVersions: [String]
    public let requiredAPIVersion: String?

    public init(id: String, name: String, description: String, version: String, publisher: String,
                repositoryURL: URL, artifactURL: URL, artifactSize: UInt64, sha256: String,
                minecraftVersions: [String], requiredAPIVersion: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.version = version
        self.publisher = publisher
        self.repositoryURL = repositoryURL
        self.artifactURL = artifactURL
        self.artifactSize = artifactSize
        self.sha256 = sha256.lowercased()
        self.minecraftVersions = minecraftVersions
        self.requiredAPIVersion = requiredAPIVersion
    }
}

public struct BeModCommunityStoreCatalog: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let sequence: UInt64
    public let channel: String
    public let entries: [BeModCommunityStoreEntry]
}

public struct BeModSignedCommunityStoreCatalog: Codable, Sendable {
    public let keyID: String
    public let payloadBase64: String
    public let signatureBase64: String
}

public enum BeModCommunityStoreError: Error, Equatable, LocalizedError {
    case invalidConfiguration
    case responseTooLarge
    case invalidResponse
    case untrustedKey
    case invalidSignature
    case invalidCatalog
    case staleCatalog
    case invalidArtifact
    case destinationAlreadyExists
    case artifactTooLarge
    case digestMismatch
    case unsupportedPlatform
    case transportFailure

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: return "The community store URL or signing keys are not configured safely."
        case .responseTooLarge: return "The community store response exceeds its size limit."
        case .invalidResponse: return "The community store returned an invalid response."
        case .untrustedKey: return "The community store was signed by an untrusted publisher key."
        case .invalidSignature: return "The community store signature is invalid."
        case .invalidCatalog: return "The community store catalog contains invalid metadata."
        case .staleCatalog: return "The community store catalog is older than a catalog already accepted on this device."
        case .invalidArtifact: return "The MOD download URL or metadata is invalid."
        case .destinationAlreadyExists: return "The MOD download destination already exists; it was left untouched."
        case .artifactTooLarge: return "The MOD package exceeds the configured download size limit."
        case .digestMismatch: return "The downloaded MOD package failed its SHA-256 integrity check."
        case .unsupportedPlatform: return "Signature verification is unavailable on this platform."
        case .transportFailure: return "The community store request failed."
        }
    }
}

/// Signed, bounded community catalogue. The public keys must be embedded in the
/// host IPA; a catalogue can never add or rotate its own trust roots.
public struct BeModCommunityStoreClient {
    public static let maximumCatalogBytes = 2 * 1024 * 1024
    public static let maximumArtifactBytes: UInt64 = 512 * 1024 * 1024

    private let session: URLSession
    private let redirectDelegate: BeModCommunityStoreRedirectDelegate
    private let trustedPublicKeys: [String: Data]

    public init(trustedPublicKeys: [String: Data]) throws {
        guard !trustedPublicKeys.isEmpty, trustedPublicKeys.count <= 16,
              trustedPublicKeys.allSatisfy({
                  $0.key.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil &&
                  $0.value.count == 32
              }) else { throw BeModCommunityStoreError.invalidConfiguration }
        self.trustedPublicKeys = trustedPublicKeys
        let delegate = BeModCommunityStoreRedirectDelegate()
        self.redirectDelegate = delegate
        self.session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
    }

    public func fetchCatalog(from endpoint: URL, minimumSequence: UInt64 = 0) async throws -> BeModCommunityStoreCatalog {
        guard Self.isHTTPS(endpoint) else { throw BeModCommunityStoreError.invalidConfiguration }
        do {
            var request = URLRequest(url: endpoint)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let finalURL = response.url, Self.sameOrigin(endpoint, finalURL) else {
                throw BeModCommunityStoreError.invalidResponse
            }
            if http.expectedContentLength > Int64(Self.maximumCatalogBytes) {
                throw BeModCommunityStoreError.responseTooLarge
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < Self.maximumCatalogBytes else { throw BeModCommunityStoreError.responseTooLarge }
                data.append(byte)
            }
            let envelope = try JSONDecoder().decode(BeModSignedCommunityStoreCatalog.self, from: data)
            guard envelope.keyID.utf8.count <= 64,
                  let keyData = trustedPublicKeys[envelope.keyID],
                  envelope.payloadBase64.utf8.count <= ((Self.maximumCatalogBytes + 2) / 3) * 4 + 4,
                  envelope.signatureBase64.utf8.count == 88,
                  let payload = Data(base64Encoded: envelope.payloadBase64),
                  payload.count <= Self.maximumCatalogBytes,
                  let signature = Data(base64Encoded: envelope.signatureBase64), signature.count == 64 else {
                throw BeModCommunityStoreError.untrustedKey
            }
            #if canImport(CryptoKit)
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
            guard key.isValidSignature(signature, for: payload) else {
                throw BeModCommunityStoreError.invalidSignature
            }
            #else
            throw BeModCommunityStoreError.unsupportedPlatform
            #endif
            let catalog = try JSONDecoder().decode(BeModCommunityStoreCatalog.self, from: payload)
            guard catalog.schemaVersion == 1, catalog.sequence >= minimumSequence,
                  catalog.sequence > 0, ["stable", "beta"].contains(catalog.channel),
                  catalog.entries.count <= 500,
                  Set(catalog.entries.map(\.id)).count == catalog.entries.count,
                  catalog.entries.allSatisfy(Self.isValidEntry) else {
                throw catalog.sequence < minimumSequence ? BeModCommunityStoreError.staleCatalog : BeModCommunityStoreError.invalidCatalog
            }
            return catalog
        } catch let error as BeModCommunityStoreError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw BeModCommunityStoreError.transportFailure }
    }

    public func download(_ entry: BeModCommunityStoreEntry, to destination: URL) async throws -> URL {
        guard Self.isValidEntry(entry), entry.artifactSize <= Self.maximumArtifactBytes else {
            throw BeModCommunityStoreError.invalidArtifact
        }
        do {
            var request = URLRequest(url: entry.artifactURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 120
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
            let (temporaryURL, response) = try await session.download(for: request)
            // URLSession owns this temporary file only until this method returns.
            // Remove it on every validation/error path; after a successful move
            // this cleanup is harmless because the original path no longer exists.
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            if response.expectedContentLength > 0 {
                guard UInt64(response.expectedContentLength) == entry.artifactSize else {
                    throw BeModCommunityStoreError.invalidArtifact
                }
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let finalURL = response.url, Self.isAllowedArtifactRedirect(entry.artifactURL, finalURL),
                  let values = try? temporaryURL.resourceValues(forKeys: [.fileSizeKey]),
                  let fileSize = values.fileSize, fileSize > 0,
                  UInt64(fileSize) == entry.artifactSize else {
                throw BeModCommunityStoreError.invalidArtifact
            }
            guard UInt64(fileSize) <= Self.maximumArtifactBytes else { throw BeModCommunityStoreError.artifactTooLarge }
            guard try Self.sha256(of: temporaryURL) == entry.sha256 else {
                throw BeModCommunityStoreError.digestMismatch
            }
            let parent = destination.deletingLastPathComponent()
            guard let parentValues = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  parentValues.isDirectory == true, parentValues.isSymbolicLink != true,
                  (try? FileManager.default.destinationOfSymbolicLink(atPath: destination.path)) == nil else {
                throw BeModCommunityStoreError.invalidArtifact
            }
            // Never delete an existing path here. In particular, removeItem(at:)
            // would recursively delete a directory supplied as the destination.
            // A unique caller-owned destination is required; this also avoids
            // destroying a previously downloaded package if the final move fails.
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw BeModCommunityStoreError.destinationAlreadyExists
            }
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            return destination
        } catch let error as BeModCommunityStoreError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw BeModCommunityStoreError.transportFailure }
    }

    private static func isValidEntry(_ entry: BeModCommunityStoreEntry) -> Bool {
        entry.id.range(of: "^[a-z0-9][a-z0-9._-]{2,127}$", options: .regularExpression) != nil &&
        !entry.name.isEmpty && entry.name.utf8.count <= 160 &&
        entry.description.utf8.count <= 4096 && !entry.publisher.isEmpty && entry.publisher.utf8.count <= 128 &&
        entry.version.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil &&
        isHTTPS(entry.repositoryURL) && isHTTPS(entry.artifactURL) &&
        (entry.repositoryURL.host?.lowercased() == "github.com") &&
        isAllowedArtifactRedirect(entry.artifactURL, entry.artifactURL) &&
        entry.artifactSize > 0 && entry.artifactSize <= maximumArtifactBytes &&
        entry.sha256.count == 64 && entry.sha256.allSatisfy(\.isHexDigit) &&
        !entry.minecraftVersions.isEmpty && entry.minecraftVersions.count <= 32 &&
        entry.minecraftVersions.allSatisfy { $0.range(of: "^[0-9]+(\\.[0-9]+){2,3}$", options: .regularExpression) != nil } &&
        (entry.requiredAPIVersion.map { $0.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil } ?? true)
    }

    private static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host != nil && url.user == nil && url.password == nil && url.fragment == nil
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        isHTTPS(rhs) && lhs.host?.lowercased() == rhs.host?.lowercased() &&
        (lhs.port ?? 443) == (rhs.port ?? 443)
    }

    private static func isAllowedArtifactRedirect(_ source: URL, _ destination: URL) -> Bool {
        guard isHTTPS(source), isHTTPS(destination) else { return false }
        let allowed = Set(["github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"])
        return allowed.contains(source.host?.lowercased() ?? "") && allowed.contains(destination.host?.lowercased() ?? "")
    }

    private static func sha256(of url: URL) throws -> String {
        #if canImport(CryptoKit)
        guard let stream = InputStream(url: url) else { throw BeModCommunityStoreError.invalidArtifact }
        stream.open()
        defer { stream.close() }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while stream.hasBytesAvailable {
            let count = buffer.withUnsafeMutableBufferPointer { pointer -> Int in
                guard let baseAddress = pointer.baseAddress else { return 0 }
                return stream.read(baseAddress, maxLength: pointer.count)
            }
            if count < 0 { throw BeModCommunityStoreError.invalidArtifact }
            if count == 0 { break }
            hasher.update(data: Data(buffer[0..<count]))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        throw BeModCommunityStoreError.unsupportedPlatform
        #endif
    }
}

private final class BeModCommunityStoreRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let source = task.originalRequest?.url, let destination = request.url,
              let sourceHost = source.host?.lowercased(), let destinationHost = destination.host?.lowercased(),
              source.scheme?.lowercased() == "https", destination.scheme?.lowercased() == "https" else {
            completionHandler(nil)
            return
        }
        let allowed = Set(["github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"])
        completionHandler(allowed.contains(sourceHost) && allowed.contains(destinationHost) ? request : nil)
    }
}
