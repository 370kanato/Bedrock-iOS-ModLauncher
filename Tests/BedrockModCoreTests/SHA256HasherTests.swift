import XCTest
@testable import BedrockModCore

final class SHA256HasherTests: XCTestCase {
    func testHashesEmptyData() {
        XCTAssertEqual(
            SHA256Hasher.hexDigest(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
    }

    func testHashesABC() {
        XCTAssertEqual(
            SHA256Hasher.hexDigest(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testHashesMillionRepeatedABytes() {
        let data = Data(repeating: 0x61, count: 1_000_000)
        XCTAssertEqual(
            SHA256Hasher.hexDigest(data),
            "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
        )
    }

    func testIncrementalUpdatesMatchSingleBuffer() {
        var hasher = SHA256Hasher()
        hasher.update(Data("a".utf8))
        hasher.update(Data("b".utf8))
        hasher.update(Data("c".utf8))
        XCTAssertEqual(
            hasher.finalizeHexDigest(),
            SHA256Hasher.hexDigest(Data("abc".utf8))
        )
    }

    func testFileHashMatchesDataHash() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data(repeating: 0x5a, count: 200_000)
        try data.write(to: file)
        XCTAssertEqual(try SHA256Hasher.hexDigest(fileAt: file), SHA256Hasher.hexDigest(data))
    }
}
