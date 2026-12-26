import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class ZIPCentralDirectoryPreflightTests: XCTestCase {
    func testAcceptsOrdinaryZIPAndReturnsCentralEntryCount() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive), 1)
    }

    func testRejectsSymbolicLinkArchiveURL() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        let link = directory.appendingPathComponent("archive-link.zip")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: link)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .symbolicLinkArchive)
        }
    }

    func testRejectsEncryptedCentralDirectoryEntry() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        var data = try Data(contentsOf: archive)
        let central = try XCTUnwrap(findSignature(0x02014b50, in: data))
        data[central + 8] |= 0x01
        try data.write(to: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .encryptedEntry)
        }
    }

    func testRejectsUnsupportedCompressionMethod() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        var data = try Data(contentsOf: archive)
        let central = try XCTUnwrap(findSignature(0x02014b50, in: data))
        data[central + 10] = 99
        data[central + 11] = 0
        try data.write(to: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .unsupportedCompressionMethod(99))
        }
    }

    func testRejectsLocalHeaderCompressionMismatch() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        var data = try Data(contentsOf: archive)
        let local = try XCTUnwrap(findSignature(0x04034b50, in: data))
        data[local + 8] = 99
        data[local + 9] = 0
        try data.write(to: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .malformedCentralDirectory)
        }
    }

    func testRejectsLocalHeaderEncryptionFlagMismatch() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        var data = try Data(contentsOf: archive)
        let local = try XCTUnwrap(findSignature(0x04034b50, in: data))
        data[local + 6] |= 0x01
        try data.write(to: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .malformedCentralDirectory)
        }
    }

    func testRejectsLocalHeaderCRCThatDiffersFromCentralDirectory() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        var data = try Data(contentsOf: archive)
        let local = try XCTUnwrap(findSignature(0x04034b50, in: data))
        data[local + 14] ^= 0xff
        try data.write(to: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .malformedCentralDirectory)
        }
    }

    func testRejectsLocalHeaderSizeThatDiffersFromCentralDirectory() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        var data = try Data(contentsOf: archive)
        let local = try XCTUnwrap(findSignature(0x04034b50, in: data))
        data[local + 18] ^= 0xff
        try data.write(to: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .malformedCentralDirectory)
        }
    }

    func testAcceptsSignedDataDescriptor() throws {
        let archive = makeDataDescriptorArchive(signed: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: url) }
        try archive.write(to: url)
        XCTAssertEqual(try ZIPCentralDirectoryPreflight.validate(archiveAt: url), 1)
    }

    func testAcceptsUnsignedDataDescriptor() throws {
        let archive = makeDataDescriptorArchive(signed: false)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: url) }
        try archive.write(to: url)
        XCTAssertEqual(try ZIPCentralDirectoryPreflight.validate(archiveAt: url), 1)
    }

    func testRejectsOverlappingLocalRecords() throws {
        let archive = makeDataDescriptorArchive(signed: true, duplicateCentralEntry: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: url) }
        try archive.write(to: url)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: url)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .malformedCentralDirectory)
        }
    }

    func testRejectsZIP64SentinelInsteadOfSilentlyTruncatingCount() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        var data = try Data(contentsOf: archive)
        let eocd = try XCTUnwrap(findSignature(0x06054b50, in: data))
        data[eocd + 8] = 0xff
        data[eocd + 9] = 0xff
        data[eocd + 10] = 0xff
        data[eocd + 11] = 0xff
        try data.write(to: archive)
        XCTAssertThrowsError(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive)) { error in
            XCTAssertEqual(error as? ZIPCentralDirectoryPreflightError, .zip64NotSupported)
        }
    }

    private func makeArchive() throws -> (URL, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("test".utf8).write(to: source.appendingPathComponent("mod.json"))
        let archive = directory.appendingPathComponent("test.iosmod")
        try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
        return (directory, archive)
    }

    private func makeDataDescriptorArchive(
        signed: Bool,
        duplicateCentralEntry: Bool = false
    ) -> Data {
        let name = Data("file.txt".utf8)
        let payload = Data("hello".utf8)
        let crc: UInt32 = 0x3610a686
        var data = Data()
        func append16(_ value: UInt16) {
            data.append(UInt8(value & 0xff))
            data.append(UInt8((value >> 8) & 0xff))
        }
        func append32(_ value: UInt32) {
            data.append(UInt8(value & 0xff))
            data.append(UInt8((value >> 8) & 0xff))
            data.append(UInt8((value >> 16) & 0xff))
            data.append(UInt8((value >> 24) & 0xff))
        }

        append32(0x04034b50)
        append16(20)
        append16(1 << 3)
        append16(0)
        append16(0)
        append16(0)
        append32(0)
        append32(0)
        append32(0)
        append16(UInt16(name.count))
        append16(0)
        data.append(name)
        data.append(payload)
        if signed { append32(0x08074b50) }
        append32(crc)
        append32(UInt32(payload.count))
        append32(UInt32(payload.count))

        let centralOffset = UInt32(data.count)
        let entryCount: UInt16 = duplicateCentralEntry ? 2 : 1
        for _ in 0..<entryCount {
            append32(0x02014b50)
            append16(20)
            append16(20)
            append16(1 << 3)
            append16(0)
            append16(0)
            append16(0)
            append32(crc)
            append32(UInt32(payload.count))
            append32(UInt32(payload.count))
            append16(UInt16(name.count))
            append16(0)
            append16(0)
            append16(0)
            append16(0)
            append32(0)
            append32(0) // Relative offset of the local file header.
            data.append(name)
        }
        let centralSize = UInt32(data.count) - centralOffset
        append32(0x06054b50)
        append16(0)
        append16(0)
        append16(entryCount)
        append16(entryCount)
        append32(centralSize)
        append32(centralOffset)
        append16(0)
        return data
    }

    private func findSignature(_ signature: UInt32, in data: Data) -> Int? {
        guard data.count >= 4 else { return nil }
        for offset in 0...(data.count - 4) {
            let value = UInt32(data[offset]) |
                (UInt32(data[offset + 1]) << 8) |
                (UInt32(data[offset + 2]) << 16) |
                (UInt32(data[offset + 3]) << 24)
            if value == signature { return offset }
        }
        return nil
    }
}
