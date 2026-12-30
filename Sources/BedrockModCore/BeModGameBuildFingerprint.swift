import Foundation

/// Exact, fail-closed identity of one extracted Minecraft app executable.
/// A version string alone is never sufficient to select a game adapter.
public struct BeModGameBuildFingerprint: Codable, Hashable, Sendable {
    public let bundleIdentifier: String
    public let shortVersion: String?
    public let buildVersion: String?
    public let minimumOSVersion: String?
    public let architectures: [String]
    public let arm64BuildUUIDs: [String?]
    /// Signature-independent canonical SHA-256 of the exact patched executable (BeMod fingerprint v1).
    public let executableSHA256: String

    public init(
        bundleIdentifier: String,
        shortVersion: String?,
        buildVersion: String?,
        minimumOSVersion: String?,
        architectures: [String],
        arm64BuildUUIDs: [String?],
        executableSHA256: String
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.shortVersion = shortVersion
        self.buildVersion = buildVersion
        self.minimumOSVersion = minimumOSVersion
        self.architectures = architectures
        self.arm64BuildUUIDs = arm64BuildUUIDs
        self.executableSHA256 = executableSHA256.lowercased()
    }

    /// A fingerprint is complete only when the binary hash and every arm64 slice
    /// UUID are present. Incomplete identities must never activate game APIs.
    public var isComplete: Bool {
        !bundleIdentifier.isEmpty &&
        !(shortVersion ?? "").isEmpty &&
        !(buildVersion ?? "").isEmpty &&
        !architectures.isEmpty &&
        architectures.contains("arm64") &&
        !arm64BuildUUIDs.isEmpty &&
        arm64BuildUUIDs.allSatisfy { value in
            guard let value else { return false }
            return UUID(uuidString: value) != nil
        } &&
        executableSHA256.count == 64 &&
        executableSHA256.allSatisfy { $0.isHexDigit }
    }
}

/// A release adapter pins one exact binary identity. This gate intentionally
/// does not claim that the adapter's symbols, layouts, or thread contract have
/// been proven; those are additional required evidence before any API is exposed.
public struct BeModGameAdapterCompatibilityGate: Sendable {
    public let supportedFingerprint: BeModGameBuildFingerprint

    public init(supportedFingerprint: BeModGameBuildFingerprint) {
        self.supportedFingerprint = supportedFingerprint
    }

    public func matches(_ candidate: BeModGameBuildFingerprint) -> Bool {
        supportedFingerprint.isComplete &&
        candidate.isComplete &&
        supportedFingerprint == candidate
    }
}
