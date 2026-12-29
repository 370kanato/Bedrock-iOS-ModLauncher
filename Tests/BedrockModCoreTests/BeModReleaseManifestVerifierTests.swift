import XCTest
@testable import BedrockModCore
#if canImport(CryptoKit)
import CryptoKit
#endif

final class BeModReleaseManifestVerifierTests: XCTestCase {
    #if canImport(CryptoKit)
    func testVerifiesValidEd25519Manifest() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let payload = Data("""
        {"schemaVersion":1,"channel":"stable","sequence":12,"componentID":"org.example.mod","version":"1.2.0","minimumHostVersion":"1.0.0","maximumHostVersion":null,"requiredAPIVersion":"1.1.0","supportedMinecraftBuilds":["1.26.71"],"artifact":{"url":"https://example.org/mod.bemod","size":1024,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","format":"bemod"}}
        """.utf8)
        let signature = try privateKey.signature(for: payload)
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "release-2026",
            payloadBase64: payload.base64EncodedString(),
            signatureBase64: signature.base64EncodedString()
        )
        let manifest = try BeModReleaseManifestVerifier.verify(
            envelope: envelope,
            trustedPublicKeys: ["release-2026": privateKey.publicKey.rawRepresentation],
            minimumSequence: 12
        )
        XCTAssertEqual(manifest.componentID, "org.example.mod")
        XCTAssertEqual(manifest.sequence, 12)
    }

    func testRejectsInvalidOrDuplicateMinecraftBuildIdentifiers() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        for builds in ["[\"1.26.71\",\"1.26.71\"]", "[\"\"]", "[\"1.26.71/evil\"]"] {
            let payload = Data("""
            {"schemaVersion":1,"channel":"stable","sequence":12,"componentID":"org.example.mod","version":"1.2.0","supportedMinecraftBuilds":\(builds),"artifact":{"url":"https://example.org/mod.bemod","size":1024,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","format":"bemod"}}
            """.utf8)
            let signature = try privateKey.signature(for: payload)
            let envelope = BeModSignedReleaseEnvelope(
                keyID: "release-2026",
                payloadBase64: payload.base64EncodedString(),
                signatureBase64: signature.base64EncodedString()
            )
            XCTAssertThrowsError(try BeModReleaseManifestVerifier.verify(
                envelope: envelope,
                trustedPublicKeys: ["release-2026": privateKey.publicKey.rawRepresentation],
                minimumSequence: 12
            ))
        }
    }

    func testRejectsTamperedPayload() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let payload = Data("""
        {"schemaVersion":1,"channel":"stable","sequence":12,"componentID":"org.example.mod","version":"1.2.0","supportedMinecraftBuilds":[],"artifact":{"url":"https://example.org/mod.bemod","size":1024,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","format":"bemod"}}
        """.utf8)
        let signature = try privateKey.signature(for: payload)
        let tampered = Data(payload + Data(" ".utf8))
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "release-2026",
            payloadBase64: tampered.base64EncodedString(),
            signatureBase64: signature.base64EncodedString()
        )
        XCTAssertThrowsError(try BeModReleaseManifestVerifier.verify(
            envelope: envelope,
            trustedPublicKeys: ["release-2026": privateKey.publicKey.rawRepresentation],
            minimumSequence: 0
        )) { error in
            XCTAssertEqual(error as? BeModReleaseVerificationError, .invalidSignature)
        }
    }
    #endif

    func testRejectsOversizedPayloadBeforeBase64Decoding() {
        let oversized = Data(repeating: 0x41, count: BeModReleaseManifestVerifier.maximumPayloadBytes + 1)
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "release-2026",
            payloadBase64: oversized.base64EncodedString(),
            signatureBase64: Data(repeating: 0, count: 64).base64EncodedString()
        )
        XCTAssertThrowsError(try BeModReleaseManifestVerifier.verify(
            envelope: envelope,
            trustedPublicKeys: [:],
            minimumSequence: 0
        )) { error in
            XCTAssertEqual(error as? BeModReleaseVerificationError, .oversizedPayload)
        }
    }

    #if canImport(CryptoKit)
    func testRejectsMalformedEd25519SignatureLength() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let payload = Data("""
        {"schemaVersion":1,"channel":"stable","sequence":12,"componentID":"org.example.mod","version":"1.2.0","supportedMinecraftBuilds":[],"artifact":{"url":"https://example.org/mod.bemod","size":1024,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","format":"bemod"}}
        """.utf8)
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "release-2026",
            payloadBase64: payload.base64EncodedString(),
            signatureBase64: Data(repeating: 0, count: 63).base64EncodedString()
        )
        XCTAssertThrowsError(try BeModReleaseManifestVerifier.verify(
            envelope: envelope,
            trustedPublicKeys: ["release-2026": privateKey.publicKey.rawRepresentation],
            minimumSequence: 0
        )) { error in
            XCTAssertEqual(error as? BeModReleaseVerificationError, .invalidSignature)
        }
    }
    #endif

    func testRejectsUnknownSigningKeyBeforeParsing() {
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "unknown",
            payloadBase64: "e30=",
            signatureBase64: Data(repeating: 0, count: BeModReleaseManifestVerifier.ed25519SignatureBytes).base64EncodedString()
        )
        XCTAssertThrowsError(try BeModReleaseManifestVerifier.verify(
            envelope: envelope, trustedPublicKeys: [:], minimumSequence: 0
        ))
    }

    func testRejectsSequenceRollbackWhenSignatureLayerIsAvailable() throws {
        #if canImport(CryptoKit)
        let privateKey = Curve25519.Signing.PrivateKey()
        let payload = Data("""
        {"schemaVersion":1,"channel":"stable","sequence":2,"componentID":"org.example.mod","version":"1.2.0","supportedMinecraftBuilds":[],"artifact":{"url":"https://example.org/mod.bemod","size":1024,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","format":"bemod"}}
        """.utf8)
        let signature = try privateKey.signature(for: payload)
        let envelope = BeModSignedReleaseEnvelope(keyID: "key", payloadBase64: payload.base64EncodedString(), signatureBase64: signature.base64EncodedString())
        XCTAssertThrowsError(try BeModReleaseManifestVerifier.verify(
            envelope: envelope, trustedPublicKeys: ["key": privateKey.publicKey.rawRepresentation], minimumSequence: 3
        ))
        #endif
    }

    func testRejectsOversizedSignatureBeforeBase64Decoding() {
        let envelope = BeModSignedReleaseEnvelope(
            keyID: "release-2026",
            payloadBase64: "e30=",
            signatureBase64: String(repeating: "A", count: 1024 * 1024)
        )
        XCTAssertThrowsError(try BeModReleaseManifestVerifier.verify(
            envelope: envelope,
            trustedPublicKeys: [:],
            minimumSequence: 0
        )) { error in
            XCTAssertEqual(error as? BeModReleaseVerificationError, .invalidSignature)
        }
    }

}
