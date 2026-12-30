import XCTest
@testable import BedrockModCore

final class BeModHostRuntimeCompositionTests: XCTestCase {
    func testBuildNumberInputUsesShortVersionForMODCompatibility() throws {
        let fingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.71",
            buildVersion: "1.26.71.01",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["2420A368-8C38-342D-BB29-73DDDF3B0D73"],
            executableSHA256: String(repeating: "a", count: 64)
        )
        let composition = try BeModHostRuntimeComposition(
            minecraftVersion: "1.26.71.01",
            gameFingerprint: fingerprint,
            restorePreviousUpdate: { _ in }
        )

        XCTAssertEqual(composition.minecraftVersion, "1.26.71")
    }

    func testRejectsMinecraftVersionNotPresentInExecutableFingerprint() {
        let fingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.71",
            buildVersion: "1.26.71.01",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["2420A368-8C38-342D-BB29-73DDDF3B0D73"],
            executableSHA256: String(repeating: "a", count: 64)
        )

        XCTAssertThrowsError(
            try BeModHostRuntimeComposition(
                minecraftVersion: "1.26.70.01",
                gameFingerprint: fingerprint,
                restorePreviousUpdate: { _ in }
            )
        ) { error in
            XCTAssertEqual(
                error as? BeModHostRuntimeComposition.CompositionError,
                .minecraftVersionFingerprintMismatch
            )
        }
    }
}
