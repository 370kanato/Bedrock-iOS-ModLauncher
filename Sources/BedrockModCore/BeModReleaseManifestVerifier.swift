import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct BeModReleaseManifest: Codable, Sendable {
    public struct Artifact: Codable, Sendable {
        public let url: URL
        public let size: UInt64
        public let sha256: String
        public let format: String
    }

    public let schemaVersion: Int
    public let channel: String
    public let sequence: UInt64
    public let componentID: String
    public let version: String
    public let minimumHostVersion: String?
    public let maximumHostVersion: String?
    public let requiredAPIVersion: String?
    public let supportedMinecraftBuilds: [String]
    public let artifact: Artifact

    public init(
        schemaVersion: Int,
        channel: String,
        sequence: UInt64,
        componentID: String,
        version: String,
        minimumHostVersion: String? = nil,
        maximumHostVersion: String? = nil,
        requiredAPIVersion: String? = nil,
        supportedMinecraftBuilds: [String] = [],
        artifact: Artifact
    ) {
        self.schemaVersion = schemaVersion
        self.channel = channel
        self.sequence = sequence
        self.componentID = componentID
        self.version = version
        self.minimumHostVersion = minimumHostVersion
        self.maximumHostVersion = maximumHostVersion
        self.requiredAPIVersion = requiredAPIVersion
        self.supportedMinecraftBuilds = supportedMinecraftBuilds
        self.artifact = artifact
    }
}

/// Transport envelope. The signature covers the exact decoded payload bytes, not re-encoded JSON.
public struct BeModSignedReleaseEnvelope: Codable, Sendable {
    public let keyID: String
    public let payloadBase64: String
    public let signatureBase64: String

    public init(keyID: String, payloadBase64: String, signatureBase64: String) {
        self.keyID = keyID
        self.payloadBase64 = payloadBase64
        self.signatureBase64 = signatureBase64
    }
}

public enum BeModReleaseVerificationError: Error, Equatable, CustomStringConvertible {
    case unsupportedPlatform
    case unknownKey(String)
    case invalidBase64
    case oversizedPayload
    case invalidSignature
    case malformedManifest
    case unsupportedSchema(Int)
    case invalidChannel(String)
    case invalidComponentID
    case invalidVersion(String)
    case invalidCompatibilityVersion(String)
    case invalidMinecraftBuild(String)
    case invalidArtifact
    case sequenceRollback(minimum: UInt64, received: UInt64)

    public var description: String {
        switch self {
        case .unsupportedPlatform: return "Ed25519 verification is unavailable on this platform"
        case .unknownKey(let id): return "Untrusted release signing key: \(id)"
        case .invalidBase64: return "Invalid base64 in signed release envelope"
        case .oversizedPayload: return "Signed release manifest payload exceeds the size limit"
        case .invalidSignature: return "Release manifest signature is invalid"
        case .malformedManifest: return "Release manifest payload is malformed"
        case .unsupportedSchema(let version): return "Unsupported release manifest schema: \(version)"
        case .invalidChannel(let channel): return "Unsupported release channel: \(channel)"
        case .invalidComponentID: return "Invalid release component identifier"
        case .invalidVersion(let version): return "Invalid release version: \(version)"
        case .invalidCompatibilityVersion(let version): return "Invalid compatibility version: \(version)"
        case .invalidMinecraftBuild(let build): return "Invalid Minecraft build identifier: \(build)"
        case .invalidArtifact: return "Invalid release artifact metadata"
        case .sequenceRollback(let minimum, let received):
            return "Release sequence rollback: minimum \(minimum), received \(received)"
        }
    }
}

/// Verifies an Ed25519-signed manifest and validates its security-sensitive metadata.
/// The key ring must be provisioned by the application, never by the untrusted feed.
public enum BeModReleaseManifestVerifier {
    /// A release manifest is metadata, not an artifact. Bound decoding before
    /// allocating its payload so an untrusted envelope cannot force unbounded memory use.
    public static let maximumPayloadBytes = 1 * 1024 * 1024
    public static let ed25519SignatureBytes = 64

    public static func verify(
        envelope: BeModSignedReleaseEnvelope,
        trustedPublicKeys: [String: Data],
        minimumSequence: UInt64,
        allowedChannels: Set<String> = ["stable"]
    ) throws -> BeModReleaseManifest {
        guard envelope.payloadBase64.utf8.count <= ((Self.maximumPayloadBytes + 2) / 3) * 4 + 4 else {
            throw BeModReleaseVerificationError.oversizedPayload
        }
        // A 64-byte Ed25519 signature has at most 88 Base64 characters.
        // Bound this independently before decoding so an untrusted envelope cannot
        // allocate an arbitrarily large signature buffer.
        guard envelope.signatureBase64.utf8.count <= ((Self.ed25519SignatureBytes + 2) / 3) * 4 else {
            throw BeModReleaseVerificationError.invalidSignature
        }
        guard let payload = Data(base64Encoded: envelope.payloadBase64),
              let signature = Data(base64Encoded: envelope.signatureBase64) else {
            throw BeModReleaseVerificationError.invalidBase64
        }
        guard payload.count <= Self.maximumPayloadBytes else {
            throw BeModReleaseVerificationError.oversizedPayload
        }
        guard signature.count == Self.ed25519SignatureBytes else {
            throw BeModReleaseVerificationError.invalidSignature
        }
        guard !envelope.keyID.isEmpty, envelope.keyID.utf8.count <= 128,
              let publicKey = trustedPublicKeys[envelope.keyID] else {
            throw BeModReleaseVerificationError.unknownKey(envelope.keyID)
        }

        #if canImport(CryptoKit)
        let key: Curve25519.Signing.PublicKey
        do {
            key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        } catch {
            throw BeModReleaseVerificationError.invalidSignature
        }
        guard key.isValidSignature(signature, for: payload) else {
            throw BeModReleaseVerificationError.invalidSignature
        }
        #else
        throw BeModReleaseVerificationError.unsupportedPlatform
        #endif

        let manifest: BeModReleaseManifest
        do {
            manifest = try JSONDecoder().decode(BeModReleaseManifest.self, from: payload)
        } catch {
            throw BeModReleaseVerificationError.malformedManifest
        }

        guard manifest.schemaVersion == 1 else {
            throw BeModReleaseVerificationError.unsupportedSchema(manifest.schemaVersion)
        }
        guard allowedChannels.contains(manifest.channel) else {
            throw BeModReleaseVerificationError.invalidChannel(manifest.channel)
        }
        guard manifest.sequence >= minimumSequence else {
            throw BeModReleaseVerificationError.sequenceRollback(minimum: minimumSequence, received: manifest.sequence)
        }
        guard !manifest.componentID.isEmpty,
              manifest.componentID.count <= 128,
              manifest.componentID == manifest.componentID.lowercased(),
              manifest.componentID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else {
            throw BeModReleaseVerificationError.invalidComponentID
        }
        guard BeModVersion(manifest.version) != nil else {
            throw BeModReleaseVerificationError.invalidVersion(manifest.version)
        }
        for version in [manifest.minimumHostVersion, manifest.maximumHostVersion, manifest.requiredAPIVersion].compactMap({ $0 }) {
            guard BeModVersion(version) != nil else {
                throw BeModReleaseVerificationError.invalidCompatibilityVersion(version)
            }
        }
        var minecraftBuilds = Set<String>()
        for build in manifest.supportedMinecraftBuilds {
            guard !build.isEmpty, build.utf8.count <= 64,
                  build == build.trimmingCharacters(in: .whitespacesAndNewlines),
                  build.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }),
                  minecraftBuilds.insert(build).inserted else {
                throw BeModReleaseVerificationError.invalidMinecraftBuild(build)
            }
        }
        guard manifest.artifact.url.scheme?.lowercased() == "https",
              manifest.artifact.url.host != nil,
              manifest.artifact.size > 0,
              manifest.artifact.size <= (manifest.artifact.format == "ipa" ? 2 * 1024 * 1024 * 1024 : 512 * 1024 * 1024),
              manifest.artifact.sha256.count == 64,
              manifest.artifact.sha256.allSatisfy({ $0.isHexDigit }),
              ["bemod", "zip", "ipa"].contains(manifest.artifact.format) else {
            throw BeModReleaseVerificationError.invalidArtifact
        }
        return manifest
    }
}
