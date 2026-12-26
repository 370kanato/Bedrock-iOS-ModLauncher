import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class ZIPCentralDirectoryPreflightTests: XCTestCase {
    func testAcceptsOrdinaryZIPAndReturnsCentralEntryCount() throws {
        let (directory, archive) = try makeArchive()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(try ZIPCentralDirectoryPreflight.validate(archiveAt: archive), 1)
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
