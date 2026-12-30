import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct BeModKeyRotationPayload: Codable, Sendable {
    public let schemaVersion: Int
    public let epoch: UInt64
    public let previousKeyID: String
    public let newKeyID: String
    public let newPublicKeyBase64: String

    public init(epoch: UInt64, previousKeyID: String, newKeyID: String, newPublicKeyBase64: String) {
        self.schemaVersion = 1
        self.epoch = epoch
        self.previousKeyID = previousKeyID
        self.newKeyID = newKeyID
        self.newPublicKeyBase64 = newPublicKeyBase64
    }
}

public struct BeModKeyRevocationPayload: Codable, Sendable {
    public let schemaVersion: Int
    public let epoch: UInt64
    public let keyID: String
    public let reasonCode: String

    public init(epoch: UInt64, keyID: String, reasonCode: String) {
        self.schemaVersion = 1
        self.epoch = epoch
        self.keyID = keyID
        self.reasonCode = reasonCode
    }
}

public enum BeModReleaseTrustError: Error, Equatable {
    case unsupportedPlatform
    case invalidPinnedKeys
    case unsafeStorePath
    case corruptStore
    case unknownSigningKey
    case invalidSignature
    case invalidRotation
    case invalidRevocation
    case noActiveSigningKeys
    case sequenceExhausted
}

/// Persistent trust-root/key lifecycle and anti-replay state. Initial roots must
/// be embedded/provisioned by the host app; the feed can never add its own trust.
public final class BeModReleaseTrustStore {
    private struct FileFormat: Codable {
        let schemaVersion: Int
        var keyEpoch: UInt64
        var trustedPublicKeys: [String: Data]
        var revokedKeyIDs: Set<String>
        var highestSequenceByChannel: [String: UInt64]
    }

    private static let lock = NSLock()
    private static let maximumStoreBytes = 128 * 1024
    private let fileURL: URL

    public static func defaultFileURL(fileManager: FileManager = .default) throws -> URL {
        guard let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return support
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("release-trust.json", isDirectory: false)
    }

    public init(fileURL: URL, pinnedPublicKeys: [String: Data]) throws {
        guard !pinnedPublicKeys.isEmpty,
              pinnedPublicKeys.count <= 16,
              pinnedPublicKeys.allSatisfy({
                  $0.key.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil &&
                  $0.value.count == 32
              }) else {
            throw BeModReleaseTrustError.invalidPinnedKeys
        }
        self.fileURL = fileURL.standardizedFileURL
        try Self.lock.synchronized {
            let parent = self.fileURL.deletingLastPathComponent()
            let manager = FileManager.default
            for url in [parent.deletingLastPathComponent(), parent, self.fileURL] {
                if (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil {
                    throw BeModReleaseTrustError.unsafeStorePath
                }
            }
            if !manager.fileExists(atPath: parent.path) {
                try manager.createDirectory(at: parent, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
            }
            guard let values = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else {
                throw BeModReleaseTrustError.unsafeStorePath
            }
            if manager.fileExists(atPath: self.fileURL.path) {
                let existing = try Self.load(self.fileURL)
                guard pinnedPublicKeys.allSatisfy({ existing.trustedPublicKeys[$0.key] == $0.value }) else {
                    throw BeModReleaseTrustError.corruptStore
                }
            } else {
                let seed = FileFormat(schemaVersion: 1, keyEpoch: 0,
                                      trustedPublicKeys: pinnedPublicKeys,
                                      revokedKeyIDs: [], highestSequenceByChannel: [:])
                try Self.save(seed, to: self.fileURL)
            }
        }
    }

    public func verifyRelease(
        _ envelope: BeModSignedReleaseEnvelope,
        allowedChannels: Set<String> = ["stable"],
        commitSequence: Bool = true
    ) throws -> BeModReleaseManifest {
        try Self.lock.synchronized {
            var state = try Self.load(fileURL)
            guard envelope.keyID.utf8.count <= 64,
                  envelope.signatureBase64.utf8.count == 88,
                  let current = state.trustedPublicKeys[envelope.keyID],
                  !state.revokedKeyIDs.contains(envelope.keyID) else {
                throw BeModReleaseTrustError.unknownSigningKey
            }
            guard envelope.payloadBase64.utf8.count <= ((BeModReleaseManifestVerifier.maximumPayloadBytes + 2) / 3) * 4 + 4,
                  let payload = Data(base64Encoded: envelope.payloadBase64),
                  payload.count <= BeModReleaseManifestVerifier.maximumPayloadBytes,
                  let preview = try? JSONDecoder().decode(BeModReleaseManifest.self, from: payload) else {
                throw BeModReleaseTrustError.invalidSignature
            }
            let lastForChannel = state.highestSequenceByChannel[preview.channel] ?? 0
            guard lastForChannel < UInt64.max else { throw BeModReleaseTrustError.sequenceExhausted }
            let manifest = try BeModReleaseManifestVerifier.verify(
                envelope: envelope,
                trustedPublicKeys: [envelope.keyID: current],
                minimumSequence: lastForChannel + 1,
                allowedChannels: allowedChannels
            )
            guard manifest.channel == preview.channel else {
                throw BeModReleaseTrustError.invalidSignature
            }
            if commitSequence {
                state.highestSequenceByChannel[manifest.channel] = manifest.sequence
                try Self.save(state, to: fileURL)
            }
            return manifest
        }
    }

    /// Commits a previously verified manifest sequence after its artifact has
    /// passed download and package validation. The sequence is monotonic and
    /// concurrent commits of the same release are rejected.
    func commitAcceptedRelease(_ manifest: BeModReleaseManifest) throws {
        try Self.lock.synchronized {
            var state = try Self.load(fileURL)
            let last = state.highestSequenceByChannel[manifest.channel] ?? 0
            guard last < UInt64.max, manifest.sequence > last else {
                throw BeModReleaseVerificationError.sequenceRollback(minimum: last + 1, received: manifest.sequence)
            }
            state.highestSequenceByChannel[manifest.channel] = manifest.sequence
            try Self.save(state, to: fileURL)
        }
    }

    /// A rotation requires signatures from both the currently trusted key and
    /// the incoming key (proof of possession), and a strictly increasing epoch.
    public func applyRotation(
        _ payload: BeModKeyRotationPayload,
        previousKeySignatureBase64: String,
        newKeyProofBase64: String
    ) throws {
        try Self.lock.synchronized {
            var state = try Self.load(fileURL)
            guard payload.schemaVersion == 1,
                  state.keyEpoch < UInt64.max, payload.epoch == state.keyEpoch + 1,
                  payload.previousKeyID != payload.newKeyID,
                  payload.previousKeyID.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil,
                  payload.newKeyID.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil,
                  state.revokedKeyIDs.contains(payload.newKeyID) == false,
                  state.trustedPublicKeys[payload.newKeyID] == nil,
                  !state.revokedKeyIDs.contains(payload.previousKeyID),
                  let oldKey = state.trustedPublicKeys[payload.previousKeyID],
                  let newKey = Data(base64Encoded: payload.newPublicKeyBase64),
                  newKey.count == 32 else {
                throw BeModReleaseTrustError.invalidRotation
            }
            let message = try Self.canonicalData(payload)
            try Self.verify(signatureBase64: previousKeySignatureBase64, message: message, publicKey: oldKey)
            try Self.verify(signatureBase64: newKeyProofBase64, message: message, publicKey: newKey)
            state.trustedPublicKeys[payload.newKeyID] = newKey
            state.keyEpoch = payload.epoch
            try Self.save(state, to: fileURL)
        }
    }

    /// Revocation is authorized by a different active key. A key cannot revoke
    /// itself, and the final active signing key cannot be removed.
    public func revokeKey(
        _ payload: BeModKeyRevocationPayload,
        authorizingKeyID: String,
        signatureBase64: String
    ) throws {
        try Self.lock.synchronized {
            var state = try Self.load(fileURL)
            guard payload.schemaVersion == 1,
                  state.keyEpoch < UInt64.max, payload.epoch == state.keyEpoch + 1,
                  payload.keyID != authorizingKeyID,
                  authorizingKeyID.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil,
                  signatureBase64.utf8.count == 88,
                  !state.revokedKeyIDs.contains(payload.keyID),
                  !state.revokedKeyIDs.contains(authorizingKeyID),
                  let authorizer = state.trustedPublicKeys[authorizingKeyID],
                  state.trustedPublicKeys[payload.keyID] != nil,
                  !payload.reasonCode.isEmpty,
                  payload.reasonCode.range(of: "^[a-z0-9._-]{1,64}$", options: .regularExpression) != nil else {
                throw BeModReleaseTrustError.invalidRevocation
            }
            let activeCount = state.trustedPublicKeys.keys.filter { !state.revokedKeyIDs.contains($0) }.count
            guard activeCount > 1 else { throw BeModReleaseTrustError.noActiveSigningKeys }
            try Self.verify(signatureBase64: signatureBase64,
                            message: Self.canonicalData(payload), publicKey: authorizer)
            state.revokedKeyIDs.insert(payload.keyID)
            state.keyEpoch = payload.epoch
            try Self.save(state, to: fileURL)
        }
    }

    public func currentKeyIDs() throws -> [String] {
        try Self.lock.synchronized {
            let state = try Self.load(fileURL)
            return state.trustedPublicKeys.keys
                .filter { !state.revokedKeyIDs.contains($0) }
                .sorted()
        }
    }

    private static func canonicalData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static func verify(signatureBase64: String, message: Data, publicKey: Data) throws {
        guard signatureBase64.utf8.count == 88,
              let signature = Data(base64Encoded: signatureBase64), signature.count == 64 else {
            throw BeModReleaseTrustError.invalidSignature
        }
        #if canImport(CryptoKit)
        do {
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
            guard key.isValidSignature(signature, for: message) else {
                throw BeModReleaseTrustError.invalidSignature
            }
        } catch let error as BeModReleaseTrustError {
            throw error
        } catch {
            throw BeModReleaseTrustError.invalidSignature
        }
        #else
        throw BeModReleaseTrustError.unsupportedPlatform
        #endif
    }

    private static func load(_ url: URL) throws -> FileFormat {
        let manager = FileManager.default
        if (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw BeModReleaseTrustError.unsafeStorePath
        }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BeModReleaseTrustError.unsafeStorePath
        }
        let attributes = try manager.attributesOfItem(atPath: url.path)
        guard let storedSize = attributes[.size] as? NSNumber,
              storedSize.uint64Value <= UInt64(maximumStoreBytes) else {
            throw BeModReleaseTrustError.corruptStore
        }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let decoder = JSONDecoder()
        guard data.count <= maximumStoreBytes,
              let state = try? decoder.decode(FileFormat.self, from: data),
              state.schemaVersion == 1,
              !state.trustedPublicKeys.isEmpty,
              state.trustedPublicKeys.count <= 32,
              state.trustedPublicKeys.allSatisfy({
                  $0.key.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil &&
                  $0.value.count == 32
              }),
              state.trustedPublicKeys.keys.contains(where: { !state.revokedKeyIDs.contains($0) }),
              state.revokedKeyIDs.isSubset(of: Set(state.trustedPublicKeys.keys)),
              state.revokedKeyIDs.allSatisfy({ $0.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil }),
              state.highestSequenceByChannel.count <= 16,
              state.highestSequenceByChannel.allSatisfy({
                  $0.key.range(of: "^[a-z0-9][a-z0-9._-]{0,31}$", options: .regularExpression) != nil && $0.value > 0
              }) else {
            throw BeModReleaseTrustError.corruptStore
        }
        return state
    }

    private static func save(_ state: FileFormat, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(state)
        guard data.count <= maximumStoreBytes else { throw BeModReleaseTrustError.corruptStore }
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

private extension NSLock {
    func synchronized<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
