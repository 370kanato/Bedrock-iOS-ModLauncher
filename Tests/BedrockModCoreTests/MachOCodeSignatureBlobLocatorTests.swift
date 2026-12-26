import Foundation
import XCTest
@testable import BedrockModCore

final class MachOCodeSignatureBlobLocatorTests: XCTestCase {
    func testLocatesSignatureBlobInArm64Executable() throws {
        let data = makeExecutable()
        let blob = try MachOCodeSignatureBlobLocator.locate(in: data)
        XCTAssertEqual(blob, Data([0xfa,0xde,0x0c,0xc0, 0,0,0,12, 0,0,0,0]))
    }

    func testLocatesSignatureBlobInArm64FrameworkDylib() throws {
        let data = makeExecutable(fileType: 6)
        let blob = try MachOCodeSignatureBlobLocator.locate(in: data, expectedFileType: 6)
        XCTAssertEqual(blob, Data([0xfa,0xde,0x0c,0xc0, 0,0,0,12, 0,0,0,0]))
    }

    func testReturnsNilWhenSignatureCommandIsAbsent() throws {
        XCTAssertNil(try MachOCodeSignatureBlobLocator.locate(in: makeExecutable(includeSignature: false)))
    }

    func testRejectsSignatureOutsideImage() {
        XCTAssertThrowsError(try MachOCodeSignatureBlobLocator.locate(in: makeExecutable(signatureOffset: 0x2000)))
    }

    private func makeExecutable(fileType: UInt32 = 2, includeSignature: Bool = true, signatureOffset: Int = 0x100) -> Data {
        var data = Data(repeating: 0, count: 0x200)
        func put32(_ value: UInt32, _ offset: Int) {
            for i in 0..<4 { data[offset + i] = UInt8((value >> (8 * i)) & 0xff) }
        }
        put32(0xfeedfacf, 0)
        put32(0x0100000c, 4)
        put32(fileType, 12)
        put32(includeSignature ? 1 : 0, 16)
        put32(includeSignature ? 16 : 0, 20)
        if includeSignature {
            put32(0x1d, 32)
            put32(16, 36)
            put32(UInt32(signatureOffset), 40)
            put32(12, 44)
            if signatureOffset + 12 <= data.count {
                data.replaceSubrange(signatureOffset..<(signatureOffset + 12),
                                      with: [0xfa,0xde,0x0c,0xc0, 0,0,0,12, 0,0,0,0])
            }
        }
        return data
    }
}
