import XCTest
@testable import BedrockModCore

final class BeModUpdateCompatibilityTests: XCTestCase {
    func testSemanticVersionPreReleaseOrdering() throws {
        let versions = ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0"]
        let parsed = try versions.map { value in try XCTUnwrap(BeModVersion(value)) }
        for index in 0..<(parsed.count - 1) {
            XCTAssertLessThan(parsed[index], parsed[index + 1])
        }
    }

    func testBuildMetadataDoesNotChangePrecedence() throws {
        let first = try XCTUnwrap(BeModVersion("2.3.4+build.1"))
        let second = try XCTUnwrap(BeModVersion("2.3.4+build.9"))
        XCTAssertEqual(first, second)
        XCTAssertFalse(first < second)
        XCTAssertEqual(Set([first, second]).count, 1, "Equal SemVer values must hash identically")
    }

    func testRejectsInvalidSemanticVersions() {
        for value in ["01.2.3", "1.2", "1.2.3-", "1.2.3+bad..meta", "1.2.3-alpha.01"] {
            XCTAssertNil(BeModVersion(value), "Should reject \(value)")
        }
    }

    func testRequirementSupportsCaretTildeAndCombinedBounds() throws {
        let caret = try BeModVersionRequirement("^1.2.3")
        XCTAssertTrue(caret.contains(try XCTUnwrap(BeModVersion("1.9.0"))))
        XCTAssertFalse(caret.contains(try XCTUnwrap(BeModVersion("2.0.0"))))

        let tilde = try BeModVersionRequirement("~1.2.3")
        XCTAssertTrue(tilde.contains(try XCTUnwrap(BeModVersion("1.2.99"))))
        XCTAssertFalse(tilde.contains(try XCTUnwrap(BeModVersion("1.3.0"))))

        let bounded = try BeModVersionRequirement(">=1.2.0,<2.0.0")
        XCTAssertTrue(bounded.contains(try XCTUnwrap(BeModVersion("1.8.0"))))
        XCTAssertFalse(bounded.contains(try XCTUnwrap(BeModVersion("2.0.0"))))
    }

    func testCompatibilityPlannerReportsAllFailures() throws {
        let candidate = BeModUpdateCandidate(
            componentID: "org.example.mod",
            version: try XCTUnwrap(BeModVersion("2.0.0")),
            minimumHostVersion: try XCTUnwrap(BeModVersion("3.0.0")),
            maximumHostVersion: try XCTUnwrap(BeModVersion("4.0.0")),
            requiredAPIVersion: try XCTUnwrap(BeModVersion("2.1.0")),
            supportedMinecraftBuilds: ["1.26.80"]
        )
        let context = BeModCompatibilityContext(
            hostVersion: try XCTUnwrap(BeModVersion("2.0.0")),
            apiVersion: try XCTUnwrap(BeModVersion("2.0.0")),
            minecraftBuild: "1.26.71"
        )
        XCTAssertEqual(
            BeModUpdateCompatibilityPlanner.failures(for: candidate, in: context),
            [
                .hostTooOld(required: "3.0.0", actual: "2.0.0"),
                .apiTooOld(required: "2.1.0", actual: "2.0.0"),
                .unsupportedMinecraftBuild("1.26.71")
            ]
        )
    }

    func testCompatibilityRejectsHostAboveMaximum() throws {
        let candidate = BeModUpdateCandidate(
            componentID: "org.example.mod",
            version: try XCTUnwrap(BeModVersion("1.0.0")),
            maximumHostVersion: try XCTUnwrap(BeModVersion("2.0.0"))
        )
        let context = BeModCompatibilityContext(
            hostVersion: try XCTUnwrap(BeModVersion("2.1.0")),
            apiVersion: try XCTUnwrap(BeModVersion("1.0.0")),
            minecraftBuild: "1.26.71"
        )
        XCTAssertEqual(
            BeModUpdateCompatibilityPlanner.failures(for: candidate, in: context),
            [.hostTooNew(maximum: "2.0.0", actual: "2.1.0")]
        )
    }

    func testInvalidRequirementIsRejected() {
        XCTAssertThrowsError(try BeModVersionRequirement(">=1.0.0,"))
        XCTAssertThrowsError(try BeModVersionRequirement("not-a-version"))
    }

    func testCompatibleCandidatePasses() throws {
        let candidate = BeModUpdateCandidate(
            componentID: "org.example.mod",
            version: try XCTUnwrap(BeModVersion("1.4.0")),
            minimumHostVersion: try XCTUnwrap(BeModVersion("1.0.0")),
            maximumHostVersion: try XCTUnwrap(BeModVersion("3.0.0")),
            requiredAPIVersion: try XCTUnwrap(BeModVersion("1.2.0")),
            supportedMinecraftBuilds: ["1.26.71"]
        )
        let context = BeModCompatibilityContext(
            hostVersion: try XCTUnwrap(BeModVersion("2.0.0")),
            apiVersion: try XCTUnwrap(BeModVersion("1.5.0")),
            minecraftBuild: "1.26.71"
        )
        XCTAssertTrue(BeModUpdateCompatibilityPlanner.isCompatible(candidate, in: context))
    }
}
