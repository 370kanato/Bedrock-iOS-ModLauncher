import Foundation
import XCTest
@testable import BedrockModCore

final class ModActivationOrderCodecTests: XCTestCase {
    func testRoundTripPreservesDependencyFirstOrder() throws {
        let ids = ["org.example.core", "org.example.addon"]
        let data = try ModActivationOrderCodec.encode(dependencyFirstIDs: ids)
        XCTAssertEqual(String(data: data, encoding: .utf8), "org.example.core\norg.example.addon\n")
        XCTAssertEqual(try ModActivationOrderCodec.decode(data), ids)
    }

    func testEmptyDataMeansExplicitlyNoEnabledMODs() throws {
        XCTAssertEqual(try ModActivationOrderCodec.decode(Data()), [])
        XCTAssertEqual(try ModActivationOrderCodec.encode(dependencyFirstIDs: []), Data())
    }

    func testAcceptsCRLFButRejectsDuplicateIDs() throws {
        XCTAssertEqual(
            try ModActivationOrderCodec.decode(Data("org.example.core\r\n".utf8)),
            ["org.example.core"]
        )
        XCTAssertThrowsError(
            try ModActivationOrderCodec.decode(Data("org.example.core\norg.example.core\n".utf8))
        ) { error in
            XCTAssertEqual(error as? ModActivationOrderCodecError, .duplicateMODID("org.example.core"))
        }
    }

    func testRejectsEmbeddedNULAndInvalidUTF8() {
        XCTAssertThrowsError(try ModActivationOrderCodec.decode(Data([0x6f, 0x00, 0x6b])))
        XCTAssertThrowsError(try ModActivationOrderCodec.decode(Data([0xff, 0xfe])))
    }

    func testRejectsMoreThanBootstrapMODLimit() {
        let ids = (0..<33).map { "org.example.mod\($0)" }
        XCTAssertThrowsError(try ModActivationOrderCodec.encode(dependencyFirstIDs: ids)) { error in
            XCTAssertEqual(error as? ModActivationOrderCodecError, .tooManyMODs)
        }
    }

    func testRejectsOversizedInputBeforeParsing() {
        let data = Data(repeating: 0x61, count: ModActivationOrderCodec.maximumBytes + 1)
        XCTAssertThrowsError(try ModActivationOrderCodec.decode(data)) { error in
            XCTAssertEqual(error as? ModActivationOrderCodecError, .tooLarge)
        }
    }
}
