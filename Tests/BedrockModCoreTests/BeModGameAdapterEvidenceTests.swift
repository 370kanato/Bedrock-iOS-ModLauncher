import XCTest
@testable import BedrockModCore

final class BeModGameAdapterEvidenceTests: XCTestCase {
    private func fingerprint(executableHash: String) -> BeModGameBuildFingerprint {
        BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.71",
            buildVersion: "1267100",
            minimumOSVersion: "14.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["2420A368-8C38-342D-BB29-73DDDF3B0D73"],
            executableSHA256: executableHash
        )
    }

    func testIncompleteEvidenceCannotEnableAdapterEvenWithMatchingFingerprint() {
        let target = fingerprint(executableHash: String(repeating: "a", count: 64))
        let incomplete = BeModGameAdapterEvidence(
            adapterVersion: "1.0.0",
            fingerprint: target,
            textSegmentSHA256: "",
            symbolEvidenceSHA256: "",
            layoutEvidenceSHA256: "",
            threadContractID: "",
            lifetimeContractID: "",
            reversibleTransactionTestID: "",
            positiveCompatibilityTestID: "",
            negativeCompatibilityTestID: ""
        )
        XCTAssertFalse(incomplete.isComplete)
        XCTAssertFalse(BeModGameAdapterEvidenceGate(evidence: incomplete).matches(target))
    }

    func testCompleteEvidenceMatchesOnlyTheExactExecutableFingerprint() {
        let target = fingerprint(executableHash: String(repeating: "a", count: 64))
        let evidence = BeModGameAdapterEvidence(
            adapterVersion: "1.0.0",
            fingerprint: target,
            textSegmentSHA256: String(repeating: "1", count: 64),
            symbolEvidenceSHA256: String(repeating: "2", count: 64),
            layoutEvidenceSHA256: String(repeating: "3", count: 64),
            threadContractID: "proof.thread.v1",
            lifetimeContractID: "proof.lifetime.v1",
            reversibleTransactionTestID: "test.rollback.v1",
            positiveCompatibilityTestID: "test.compatible.v1",
            negativeCompatibilityTestID: "test.reject.v1"
        )
        XCTAssertTrue(evidence.isComplete)
        XCTAssertTrue(BeModGameAdapterEvidenceGate(evidence: evidence).matches(target))
        XCTAssertFalse(BeModGameAdapterEvidenceGate(evidence: evidence).matches(
            fingerprint(executableHash: String(repeating: "b", count: 64))
        ))
    }
}
