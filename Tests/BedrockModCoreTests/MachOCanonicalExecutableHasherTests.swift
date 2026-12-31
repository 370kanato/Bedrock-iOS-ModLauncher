import Foundation
import XCTest
@testable import BedrockModCore

final class MachOCanonicalExecutableHasherTests: XCTestCase {
    func testCanonicalFingerprintSchemaVersionIsExplicit() {
        XCTAssertEqual(MachOCanonicalExecutableHasher.fingerprintVersion, 1)
    }

    func testSignaturePayloadAndSigningSizeFieldsDoNotChangeIdentity() throws {
        let original = makeExecutable(signatureSize: 32)
        let resigned = makeExecutable(signatureSize: 96)
        XCTAssertEqual(
            try MachOCanonicalExecutableHasher.hexDigest(original),
            try MachOCanonicalExecutableHasher.hexDigest(resigned)
        )
    }

    func testSignaturePayloadChangesDoNotChangeIdentity() throws {
        let original = makeExecutable(signatureByte: 0xaa)
        let resigned = makeExecutable(signatureByte: 0x55)
        XCTAssertEqual(
            try MachOCanonicalExecutableHasher.hexDigest(original),
            try MachOCanonicalExecutableHasher.hexDigest(resigned)
        )
    }

    func testExecutableByteTamperingChangesIdentity() throws {
        let original = makeExecutable()
        var tampered = makeExecutable()
        tampered[0x140] ^= 0x01
        XCTAssertNotEqual(
            try MachOCanonicalExecutableHasher.hexDigest(original),
            try MachOCanonicalExecutableHasher.hexDigest(tampered)
        )
    }

    func testLoadCommandTamperingChangesIdentity() throws {
        let original = makeExecutable()
        var tampered = makeExecutable()
        tampered[56] ^= 0x01 // __LINKEDIT vmaddr field in LC_SEGMENT_64
        XCTAssertNotEqual(
            try MachOCanonicalExecutableHasher.hexDigest(original),
            try MachOCanonicalExecutableHasher.hexDigest(tampered)
        )
    }

    func testRejectsExtendedCodeSignatureCommand() {
        var image = makeExecutable()
        put32(96, into: &image, at: 20)
        put32(24, into: &image, at: 108)
        XCTAssertThrowsError(try MachOCanonicalExecutableHasher.hexDigest(image)) { error in
            XCTAssertEqual(error as? MachOCanonicalExecutableHashError, .malformedCodeSignature)
        }
    }

    func testRejectsDuplicateCodeSignatureCommand() {
        var image = makeExecutable()
        put32(3, into: &image, at: 16)
        put32(104, into: &image, at: 20)
        put32(0x1d, into: &image, at: 120)
        put32(16, into: &image, at: 124)
        put32(0x180, into: &image, at: 128)
        put32(32, into: &image, at: 132)
        XCTAssertThrowsError(try MachOCanonicalExecutableHasher.hexDigest(image)) { error in
            XCTAssertEqual(error as? MachOCanonicalExecutableHashError, .duplicateCodeSignature)
        }
    }

    func testLinkeditVirtualSizeRemainsCoveredByIdentity() throws {
        let original = makeExecutable(linkeditVMSize: 0x4000)
        let tampered = makeExecutable(linkeditVMSize: 0x8000)
        XCTAssertNotEqual(
            try MachOCanonicalExecutableHasher.hexDigest(original),
            try MachOCanonicalExecutableHasher.hexDigest(tampered)
        )
    }

    func testRejectsMalformedSignatureRange() {
        var image = makeExecutable()
        put32(8, into: &image, at: 108)
        XCTAssertThrowsError(try MachOCanonicalExecutableHasher.hexDigest(image)) { error in
            XCTAssertEqual(error as? MachOCanonicalExecutableHashError, .malformedCodeSignature)
        }
    }

    func testRequiresCodeSignatureAndLinkedit() {
        XCTAssertThrowsError(
            try MachOCanonicalExecutableHasher.hexDigest(makeExecutable(includeSignature: false))
        ) { error in
            XCTAssertEqual(error as? MachOCanonicalExecutableHashError, .missingCodeSignature)
        }
    }

    private func makeExecutable(signatureSize: Int = 32, includeSignature: Bool = true, linkeditVMSize: UInt64 = 0x4000, signatureByte: UInt8 = 0xaa) -> Data {
        let signatureOffset = 0x180
        let totalSize = signatureOffset + (includeSignature ? signatureSize : 0)
        var data = Data(repeating: 0, count: totalSize)
        put32(0xfeedfacf, into: &data, at: 0)
        put32(0x0100000c, into: &data, at: 4)
        put32(2, into: &data, at: 12)
        put32(includeSignature ? 2 : 1, into: &data, at: 16)
        put32(includeSignature ? 88 : 72, into: &data, at: 20)

        put32(0x19, into: &data, at: 32) // LC_SEGMENT_64
        put32(72, into: &data, at: 36)
        var segmentName = Data("__LINKEDIT".utf8)
        segmentName.append(Data(repeating: 0, count: 6))
        data.replaceSubrange(40..<56, with: segmentName)
        put64(linkeditVMSize, into: &data, at: 64)
        put64(0x100, into: &data, at: 72)
        put64(UInt64(totalSize - 0x100), into: &data, at: 80)

        if includeSignature {
            put32(0x1d, into: &data, at: 104) // LC_CODE_SIGNATURE
            put32(16, into: &data, at: 108)
            put32(UInt32(signatureOffset), into: &data, at: 112)
            put32(UInt32(signatureSize), into: &data, at: 116)
        }

        for index in 0..<0x80 {
            data[0x100 + index] = UInt8((index * 7) & 0xff)
        }
        if includeSignature {
            for index in signatureOffset..<totalSize { data[index] = signatureByte }
        }
        return data
    }

    private func put32(_ value: UInt32, into data: inout Data, at offset: Int) {
        for index in 0..<4 {
            data[offset + index] = UInt8((value >> (index * 8)) & 0xff)
        }
    }

    private func put64(_ value: UInt64, into data: inout Data, at offset: Int) {
        for index in 0..<8 {
            data[offset + index] = UInt8((value >> (index * 8)) & 0xff)
        }
    }
}
