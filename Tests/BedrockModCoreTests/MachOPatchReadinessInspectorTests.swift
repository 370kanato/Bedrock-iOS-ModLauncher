import Foundation
import XCTest
@testable import BedrockModCore

final class MachOPatchReadinessInspectorTests: XCTestCase {
    func testDetectsAvailableHeaderPadding() throws {
        let data = makeExecutable(firstSectionOffset: 0x1000)
        let result = try MachOPatchReadinessInspector.inspect(data: data, requiredLoadCommandBytes: 64)
        XCTAssertEqual(result.arm64?.headerPaddingBytes, 0x1000 - 32 - 152)
        XCTAssertTrue(result.arm64?.hasHeaderRoom == true)
    }

    func testRejectsInsufficientHeaderPadding() throws {
        let data = makeExecutable(firstSectionOffset: 0x200)
        let result = try MachOPatchReadinessInspector.inspect(data: data, requiredLoadCommandBytes: 400)
        XCTAssertFalse(result.arm64?.hasHeaderRoom ?? true)
    }

    func testRejectsEncryptedSliceAsNotPatchReady() throws {
        let data = makeExecutable(firstSectionOffset: 0x1000, encrypted: true)
        let result = try MachOPatchReadinessInspector.inspect(data: data, requiredLoadCommandBytes: 32)
        XCTAssertTrue(result.arm64?.encrypted == true)
        XCTAssertFalse(result.arm64?.hasHeaderRoom ?? true)
    }

    private func makeExecutable(firstSectionOffset: Int, encrypted: Bool = false) -> Data {
        var data = Data(repeating: 0, count: 0x1100)
        func put32(_ value: UInt32, _ offset: Int) {
            for i in 0..<4 { data[offset + i] = UInt8((value >> (8 * i)) & 0xff) }
        }
        func put64(_ value: UInt64, _ offset: Int) {
            for i in 0..<8 { data[offset + i] = UInt8((value >> (8 * i)) & 0xff) }
        }
        put32(0xfeedfacf, 0)
        put32(0x0100000c, 4)
        put32(2, 12)
        put32(encrypted ? 2 : 1, 16)
        put32(encrypted ? 176 : 152, 20)
        put32(0x19, 32)
        put32(152, 36)
        put64(0, 32 + 40)
        put64(UInt64(data.count), 32 + 48)
        put32(1, 32 + 64)
        put32(UInt32(firstSectionOffset), 32 + 72 + 48)
        if encrypted {
            put32(0x2c, 184)
            put32(24, 188)
            put32(1, 200)
        }
        return data
    }
}
