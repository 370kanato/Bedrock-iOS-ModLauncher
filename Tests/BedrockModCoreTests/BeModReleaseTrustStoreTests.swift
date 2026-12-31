import Foundation
import XCTest
@testable import BedrockModCore
#if canImport(CryptoKit)
import CryptoKit
#endif

final class BeModReleaseTrustStoreTests: XCTestCase {
    #if canImport(CryptoKit)
    private func temporaryStore(
        rootKey: Curve25519.Signing.PrivateKey
    ) throws -> (BeModReleaseTrustStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModReleaseTrustTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let store = try BeModReleaseTrustStore(
            fileURL: directory.appendingPathComponent("trust.json"),
            pinnedPublicKeys: ["root": rootKey.publicKey.rawRepresentation]
        )
        return (store, directory)
    }

    private func signed<T: Encodable>(_ value: T, key: Curve25519.Signing.PrivateKey) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try key.signature(for: encoder.encode(value)).base64EncodedString()
    }

    func testRotationRequiresOldSignatureAndNewKeyProofThenAllowsRevocation() throws {
        let root = Curve25519.Signing.PrivateKey()
        let next = Curve25519.Signing.PrivateKey()
        let (store, directory) = try temporaryStore(rootKey: root)
        defer { try? FileManager.default.removeItem(at: directory) }

        let rotation = BeModKeyRotationPayload(
            epoch: 1,
            previousKeyID: "root",
            newKeyID: "release-2027",
            newPublicKeyBase64: next.publicKey.rawRepresentation.base64EncodedString()
        )
        try store.applyRotation(
            rotation,
            previousKeySignatureBase64: signed(rotation, key: root),
            newKeyProofBase64: signed(rotation, key: next)
        )
        XCTAssertEqual(try store.currentKeyIDs(), ["release-2027", "root"])

        let revoke = BeModKeyRevocationPayload(
            epoch: 2, keyID: "root", reasonCode: "scheduled_rotation"
        )
        try store.revokeKey(
            revoke,
            authorizingKeyID: "release-2027",
            signatureBase64: signed(revoke, key: next)
        )
        XCTAssertEqual(try store.currentKeyIDs(), ["release-2027"])
        XCTAssertThrowsError(try store.applyRotation(
            rotation,
            previousKeySignatureBase64: signed(rotation, key: root),
            newKeyProofBase64: signed(rotation, key: next)
        ))
    }

    func testDeferredSequenceCommitAllowsRetryUntilArtifactValidationCompletes() throws {
        let root = Curve25519.Signing.PrivateKey()
        let (store, directory) = try temporaryStore(rootKey: root)
        defer { try? FileManager.default.removeItem(at: directory) }
        let artifact = BeModReleaseManifest.Artifact(
            url: URL(string: "https://updates.example.invalid/release.bemod")!,
            size: 32,
            sha256: String(repeating: "b", count: 64),
            format: "bemod"
        )
        let manifest = BeModReleaseManifest(
            schemaVersion: 1,
            channel: "stable",
            sequence: 4,
            componentID: "mod.org.example.demo",
            version: "1.2.0",
            supportedMinecraftBuilds: ["1.26.71"],
            artifact: artifact
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try encoder.encode(manifest)
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "root",
            payloadBase64: payload.base64EncodedString(),
            signatureBase64: try root.signature(for: payload).base64EncodedString()
        )

        let verified = try store.verifyRelease(envelope, commitSequence: false)
        XCTAssertEqual(try store.verifyRelease(envelope, commitSequence: false).sequence, 4)
        try store.commitAcceptedRelease(verified)
        XCTAssertThrowsError(try store.verifyRelease(envelope, commitSequence: false))
    }

    func testReleaseSequenceIsPersistedPerChannelAndReplayRejected() throws {
        let root = Curve25519.Signing.PrivateKey()
        let (store, directory) = try temporaryStore(rootKey: root)
        defer { try? FileManager.default.removeItem(at: directory) }

        let artifact = BeModReleaseManifest.Artifact(
            url: URL(string: "https://updates.example.invalid/release.bemod")!,
            size: 32,
            sha256: String(repeating: "a", count: 64),
            format: "bemod"
        )
        let manifest = BeModReleaseManifest(
            schemaVersion: 1,
            channel: "stable",
            sequence: 1,
            componentID: "bemod.host",
            version: "1.0.0",
            artifact: artifact
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try encoder.encode(manifest)
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "root",
            payloadBase64: payload.base64EncodedString(),
            signatureBase64: try root.signature(for: payload).base64EncodedString()
        )
        XCTAssertEqual(try store.verifyRelease(envelope).sequence, 1)
        XCTAssertThrowsError(try store.verifyRelease(envelope))

        let reloaded = try BeModReleaseTrustStore(
            fileURL: directory.appendingPathComponent("trust.json"),
            pinnedPublicKeys: ["root": root.publicKey.rawRepresentation]
        )
        XCTAssertThrowsError(try reloaded.verifyRelease(envelope))
    }
    #endif
}
