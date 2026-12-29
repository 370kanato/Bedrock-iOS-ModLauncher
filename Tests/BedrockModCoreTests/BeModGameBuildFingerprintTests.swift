import XCTest
@testable import BedrockModCore

final class BeModGameBuildFingerprintTests: XCTestCase {
    private func fingerprint(
        version: String = "1.26.71",
        uuid: String? = "01234567-89AB-CDEF-0123-456789ABCDEF",
        hash: String = String(repeating: "a", count: 64)
    ) -> BeModGameBuildFingerprint {
        BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: version,
            buildVersion: "1267100",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: [uuid],
            executableSHA256: hash
        )
    }

    func testExactCompleteFingerprintMatches() {
        let supported = fingerprint()
        XCTAssertTrue(supported.isComplete)
        XCTAssertTrue(BeModGameAdapterCompatibilityGate(supportedFingerprint: supported).matches(fingerprint()))
    }

    func testDifferentUUIDOrExecutableHashFailsClosed() {
        let supported = fingerprint()
        let gate = BeModGameAdapterCompatibilityGate(supportedFingerprint: supported)
        XCTAssertFalse(gate.matches(fingerprint(uuid: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")))
        XCTAssertFalse(gate.matches(fingerprint(hash: String(repeating: "b", count: 64))))
    }

    func testMissingUUIDOrVersionCannotBeActivated() {
        let supported = fingerprint()
        let gate = BeModGameAdapterCompatibilityGate(supportedFingerprint: supported)
        XCTAssertFalse(gate.matches(fingerprint(uuid: nil)))
        let incomplete = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: nil,
            buildVersion: "1267100",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["01234567-89AB-CDEF-0123-456789ABCDEF"],
            executableSHA256: String(repeating: "a", count: 64)
        )
        XCTAssertFalse(gate.matches(incomplete))
    }
}
