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

    func testRejectsVersionWithTrailingNewline() {
        let manifest = ModManifest(id: "org.example.sample", name: "Sample", version: "1.0.0\n")
        XCTAssertThrowsError(try ModManifestValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? ModManifestValidationError, .invalidVersion("1.0.0\n"))
        }
    }
}
