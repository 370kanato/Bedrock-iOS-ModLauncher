import Foundation

/// Reviewed evidence manifest required before trusted host code may expose
/// game-specific hooks or resource registration to any MOD. This type checks
/// completeness and identity; release review must verify the referenced artifacts.
public struct BeModGameAdapterEvidence: Codable, Equatable, Sendable {
    public let adapterVersion: String
    public let fingerprint: BeModGameBuildFingerprint
    public let textSegmentSHA256: String
    public let symbolEvidenceSHA256: String
    public let layoutEvidenceSHA256: String
    public let threadContractID: String
    public let lifetimeContractID: String
    public let reversibleTransactionTestID: String
    public let positiveCompatibilityTestID: String
    public let negativeCompatibilityTestID: String

    public init(
        adapterVersion: String,
        fingerprint: BeModGameBuildFingerprint,
        textSegmentSHA256: String,
        symbolEvidenceSHA256: String,
        layoutEvidenceSHA256: String,
        threadContractID: String,
        lifetimeContractID: String,
        reversibleTransactionTestID: String,
        positiveCompatibilityTestID: String,
        negativeCompatibilityTestID: String
    ) {
        self.adapterVersion = adapterVersion
        self.fingerprint = fingerprint
        self.textSegmentSHA256 = textSegmentSHA256.lowercased()
        self.symbolEvidenceSHA256 = symbolEvidenceSHA256.lowercased()
        self.layoutEvidenceSHA256 = layoutEvidenceSHA256.lowercased()
        self.threadContractID = threadContractID
        self.lifetimeContractID = lifetimeContractID
        self.reversibleTransactionTestID = reversibleTransactionTestID
        self.positiveCompatibilityTestID = positiveCompatibilityTestID
        self.negativeCompatibilityTestID = negativeCompatibilityTestID
    }

    public var isComplete: Bool {
        fingerprint.isComplete &&
        adapterVersion.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil &&
        Self.isSHA256(textSegmentSHA256) &&
        Self.isSHA256(symbolEvidenceSHA256) &&
        Self.isSHA256(layoutEvidenceSHA256) &&
        Self.isEvidenceID(threadContractID) &&
        Self.isEvidenceID(lifetimeContractID) &&
        Self.isEvidenceID(reversibleTransactionTestID) &&
        Self.isEvidenceID(positiveCompatibilityTestID) &&
        Self.isEvidenceID(negativeCompatibilityTestID)
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit }
    }

    private static func isEvidenceID(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9][A-Za-z0-9._:/-]{2,127}$", options: .regularExpression) != nil
    }
}

public struct BeModGameAdapterEvidenceGate: Sendable {
    public let evidence: BeModGameAdapterEvidence

    public init(evidence: BeModGameAdapterEvidence) {
        self.evidence = evidence
    }

    public func matches(_ candidate: BeModGameBuildFingerprint) -> Bool {
        evidence.isComplete && evidence.fingerprint == candidate
    }
}
