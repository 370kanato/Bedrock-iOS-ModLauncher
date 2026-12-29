import XCTest
@testable import BedrockModCore

final class ModArchivePreflightTests: XCTestCase {
    func testAcceptsNormalArchiveEntries() throws {
        let entries = [
            ModArchiveEntryMetadata(path: "Frameworks/", kind: .directory, compressedSize: 0, uncompressedSize: 0),
            ModArchiveEntryMetadata(path: "Frameworks/Example.framework/", kind: .directory, compressedSize: 0, uncompressedSize: 0),
            ModArchiveEntryMetadata(path: "Frameworks/Example.framework/Info.plist", kind: .file, compressedSize: 100, uncompressedSize: 500),
            ModArchiveEntryMetadata(path: "mod.json", kind: .file, compressedSize: 200, uncompressedSize: 800)
        ]
        XCTAssertNoThrow(try ModArchivePreflight.validate(entries))
    }

    func testRejectsSymbolicLinks() {
        let entries = [ModArchiveEntryMetadata(path: "outside", kind: .symbolicLink, compressedSize: 8, uncompressedSize: 8)]
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries))
    }

    func testRejectsDuplicateAndCaseCollidingPaths() {
        let duplicate = [
            ModArchiveEntryMetadata(path: "mod.json", kind: .file, compressedSize: 1, uncompressedSize: 1),
            ModArchiveEntryMetadata(path: "mod.json", kind: .file, compressedSize: 1, uncompressedSize: 1)
        ]
        XCTAssertThrowsError(try ModArchivePreflight.validate(duplicate))

        let collision = [
            ModArchiveEntryMetadata(path: "Frameworks/Mod.framework", kind: .directory, compressedSize: 0, uncompressedSize: 0),
            ModArchiveEntryMetadata(path: "frameworks/mod.framework", kind: .directory, compressedSize: 0, uncompressedSize: 0)
        ]
        XCTAssertThrowsError(try ModArchivePreflight.validate(collision))
    }

    func testRejectsTraversalAndFileDirectoryCollisions() {
        let traversal = [ModArchiveEntryMetadata(path: "../escape", kind: .file, compressedSize: 1, uncompressedSize: 1)]
        XCTAssertThrowsError(try ModArchivePreflight.validate(traversal))

        let collision = [
            ModArchiveEntryMetadata(path: "Frameworks", kind: .file, compressedSize: 1, uncompressedSize: 1),
            ModArchiveEntryMetadata(path: "Frameworks/Mod.framework", kind: .directory, compressedSize: 0, uncompressedSize: 0)
        ]
        XCTAssertThrowsError(try ModArchivePreflight.validate(collision))
    }

    func testRejectsCaseInsensitiveImplicitParentCollision() {
        let entries = [
            ModArchiveEntryMetadata(path: "Frameworks/", kind: .directory, compressedSize: 0, uncompressedSize: 0),
            ModArchiveEntryMetadata(path: "frameworks/Mod.framework/", kind: .directory, compressedSize: 0, uncompressedSize: 0)
        ]
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries)) { error in
            XCTAssertEqual(error as? ModArchivePreflightError, .caseInsensitivePathCollision("frameworks"))
        }
    }

    func testRejectsCaseInsensitiveFileDirectoryCollision() {
        let entries = [
            ModArchiveEntryMetadata(path: "Frameworks", kind: .file, compressedSize: 1, uncompressedSize: 1),
            ModArchiveEntryMetadata(path: "frameworks/Mod.framework", kind: .file, compressedSize: 1, uncompressedSize: 1)
        ]
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries)) { error in
            XCTAssertEqual(error as? ModArchivePreflightError, .fileDirectoryCollision("Frameworks"))
        }
    }

    func testRejectsCanonicallyEquivalentUnicodePaths() {
        let entries = [
            ModArchiveEntryMetadata(path: "caf\u{00E9}.txt", kind: .file, compressedSize: 1, uncompressedSize: 1),
            ModArchiveEntryMetadata(path: "cafe\u{0301}.txt", kind: .file, compressedSize: 1, uncompressedSize: 1)
        ]
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries)) { error in
            XCTAssertEqual(error as? ModArchivePreflightError, .caseInsensitivePathCollision("cafe\u{0301}.txt"))
        }
    }

    func testRejectsCompressionBombMetadata() {
        let bomb = [ModArchiveEntryMetadata(path: "huge.bin", kind: .file, compressedSize: 1, uncompressedSize: 10_000_000)]
        XCTAssertThrowsError(try ModArchivePreflight.validate(bomb))
    }

    func testRejectsTooManyEntries() {
        let entries = (0...ModArchivePreflight.maximumEntryCount).map {
            ModArchiveEntryMetadata(path: "file-\($0).bin", kind: .file, compressedSize: 1, uncompressedSize: 1)
        }
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries))
    }

    func testCustomArchiveEntryAndByteLimitsAreApplied() {
        let entries = [
            ModArchiveEntryMetadata(path: "Resources/a.txt", kind: .file, compressedSize: 10, uncompressedSize: 100),
            ModArchiveEntryMetadata(path: "Resources/b.txt", kind: .file, compressedSize: 10, uncompressedSize: 100)
        ]
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries, maximumEntryCount: 1))
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries, maximumSingleFileBytes: 99))
        XCTAssertThrowsError(try ModArchivePreflight.validate(entries, maximumTotalUncompressedBytes: 199))
        XCTAssertNoThrow(try ModArchivePreflight.validate(
            entries,
            maximumEntryCount: 2,
            maximumSingleFileBytes: 100,
            maximumTotalUncompressedBytes: 200,
            maximumCompressionRatio: 20
        ))
    }

}
