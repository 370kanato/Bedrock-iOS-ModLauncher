import XCTest
@testable import BedrockModCore

final class ModManifestValidatorTests: XCTestCase {
    func testAcceptsValidManifest() throws {
        let manifest = ModManifest(id: "org.example.sample", name: "Sample", version: "1.0.0")
        XCTAssertNoThrow(try ModManifestValidator.validate(manifest))
    }

    func testRejectsIdentifierWithTrailingNewline() {
        let manifest = ModManifest(id: "org.example.sample\n", name: "Sample", version: "1.0.0")
        XCTAssertThrowsError(try ModManifestValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? ModManifestValidationError, .invalidID("org.example.sample\n"))
        }
    }

    func testAcceptsSemVerPrereleaseVersion() {
        let manifest = ModManifest(id: "org.example.mod", name: "Mod", version: "1.2.0-rc.2")
        XCTAssertNoThrow(try ModManifestValidator.validate(manifest))
    }

    func testRejectsMalformedDependencyVersionRequirement() {
        let manifest = ModManifest(
            id: "org.example.mod", name: "Mod", version: "1.0.0",
            dependencies: [ModDependency(id: "org.example.core", version: "not-a-version")]
        )
        XCTAssertThrowsError(try ModManifestValidator.validate(manifest))
    }

    func testRejectsVersionWithTrailingNewline() {
        let manifest = ModManifest(id: "org.example.sample", name: "Sample", version: "1.0.0\n")
        XCTAssertThrowsError(try ModManifestValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? ModManifestValidationError, .invalidVersion("1.0.0\n"))
        }
    }

    func testAcceptsKnownRequestedPermissionsWithoutGrantingThem() throws {
        let manifest = ModManifest(
            id: "org.example.network",
            name: "Network",
            version: "1.0.0",
            requestedPermissions: [ModPermissionID.outboundNetwork]
        )
        XCTAssertNoThrow(try ModManifestValidator.validate(manifest))
    }

    func testRejectsUnknownAndDuplicateRequestedPermissions() {
        let unknown = ModManifest(
            id: "org.example.network", name: "Network", version: "1.0.0",
            requestedPermissions: ["permission.root.access"]
        )
        XCTAssertThrowsError(try ModManifestValidator.validate(unknown)) { error in
            XCTAssertEqual(error as? ModManifestValidationError, .unknownPermission("permission.root.access"))
        }

        let duplicate = ModManifest(
            id: "org.example.network", name: "Network", version: "1.0.0",
            requestedPermissions: [ModPermissionID.outboundNetwork, ModPermissionID.outboundNetwork]
        )
        XCTAssertThrowsError(try ModManifestValidator.validate(duplicate)) { error in
            XCTAssertEqual(error as? ModManifestValidationError, .duplicatePermission(ModPermissionID.outboundNetwork))
        }
    }

}
