import Foundation
import XCTest
@testable import BedrockModCore

final class CodeSignatureBlobInspectorTests: XCTestCase {
    func testParsesCodeDirectoryMetadata() throws {
        let summary = try CodeSignatureBlobInspector.inspect(makeSignature())
        XCTAssertEqual(summary.codeDirectories.count, 1)
        XCTAssertEqual(summary.codeDirectories[0].identifier, "com.example.game")
        XCTAssertEqual(summary.codeDirectories[0].teamIdentifier, "ABCDE12345")
        XCTAssertEqual(summary.codeDirectories[0].hashType, 2)
        XCTAssertEqual(summary.codeDirectories[0].hashSize, 32)
        XCTAssertEqual(summary.codeDirectories[0].codeSlotCount, 2)
        XCTAssertTrue(summary.hasEntitlementsBlob)
        XCTAssertTrue(summary.hasCmsSignatureBlob)
    }

    func testRejectsMissingCodeDirectory() {
        XCTAssertThrowsError(try CodeSignatureBlobInspector.inspect(Data([
            0xfa,0xde,0x0c,0xc0, 0,0,0,12, 0,0,0,0
        ])))
    }

    func testRejectsInvalidTeamIdentifierFormat() {
        var data = makeSignature()
        data[36 + 133] = 0x61
        XCTAssertThrowsError(try CodeSignatureBlobInspector.inspect(data)) { error in
            XCTAssertEqual(error as? CodeSignatureInspectionError, .invalidTeamIdentifier)
        }
    }

    func testRejectsOutOfBoundsCodeSlots() {
        var data = makeSignature()
        put32(&data, 12 + 3 * 8 + 28, 0xffff)
        XCTAssertThrowsError(try CodeSignatureBlobInspector.inspect(data))
    }

    private func makeSignature() -> Data {
        // SuperBlob: CodeDirectory + empty entitlements + placeholder CMS blob.
        var cd = Data(repeating: 0, count: 52 + 64 + 17 + 11)
        put32(&cd, 0, 0xfade0c02)
        let codeDirectoryLength = UInt32(cd.count)
        put32(&cd, 4, codeDirectoryLength)
        put32(&cd, 8, 0x20200)
        put32(&cd, 12, 0x10000)
        put32(&cd, 16, 52)
        put32(&cd, 20, 116)
        put32(&cd, 24, 0)
        put32(&cd, 28, 2)
        put32(&cd, 32, 4096)
        cd[36] = 32
        cd[37] = 2
        cd[39] = 12
        put32(&cd, 48, 133)
        let id = Array("com.example.game".utf8) + [0]
        cd.replaceSubrange(116..<(116 + id.count), with: id)
        let team = Array("ABCDE12345".utf8) + [0]
        cd.replaceSubrange(133..<(133 + team.count), with: team)

        let entitlements = Data([0xfa,0xde,0x71,0x71, 0,0,0,8])
        let cms = Data([0xfa,0xde,0x0b,0x01, 0,0,0,8])
        let headerSize = 12 + 3 * 8
        var blob = Data(repeating: 0, count: headerSize)
        put32(&blob, 0, 0xfade0cc0)
        put32(&blob, 4, UInt32(headerSize + cd.count + entitlements.count + cms.count))
        put32(&blob, 8, 3)
        put32(&blob, 12, 0)
        put32(&blob, 16, UInt32(headerSize))
        put32(&blob, 20, 5)
        put32(&blob, 24, UInt32(headerSize + cd.count))
        put32(&blob, 28, 0x10000)
        put32(&blob, 32, UInt32(headerSize + cd.count + entitlements.count))
        blob.append(cd)
        blob.append(entitlements)
        blob.append(cms)
        return blob
    }

    private func put32(_ data: inout Data, _ offset: Int, _ value: UInt32) {
        for index in 0..<4 {
            data[offset + index] = UInt8((value >> (24 - index * 8)) & 0xff)
        }
    }
}
