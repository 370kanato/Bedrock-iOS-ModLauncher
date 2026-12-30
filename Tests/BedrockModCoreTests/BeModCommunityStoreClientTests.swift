import XCTest
@testable import BedrockModCore

final class BeModCommunityStoreClientTests: XCTestCase {
    func testDownloadDestinationRejectsExistingFileWithoutChangingIt() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: root) }

        let destination = root.appendingPathComponent("keep.bemod")
        let original = Data("keep this file".utf8)
        try original.write(to: destination)

        XCTAssertThrowsError(try BeModCommunityStoreClient.validateDownloadDestination(destination, fileManager: fileManager)) { error in
            XCTAssertEqual(error as? BeModCommunityStoreError, .destinationAlreadyExists)
        }
        XCTAssertEqual(try Data(contentsOf: destination), original)
    }

    func testDownloadDestinationRejectsExistingDirectoryWithoutDeletingIt() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destination = root.appendingPathComponent("preserve-directory", isDirectory: true)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let sentinel = destination.appendingPathComponent("sentinel.txt")
        try Data("preserve".utf8).write(to: sentinel)

        XCTAssertThrowsError(try BeModCommunityStoreClient.validateDownloadDestination(destination, fileManager: fileManager)) { error in
            XCTAssertEqual(error as? BeModCommunityStoreError, .destinationAlreadyExists)
        }
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "preserve")
    }

    func testDownloadDestinationRejectsSymbolicLink() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: root) }

        let target = root.appendingPathComponent("target.txt")
        try Data("target".utf8).write(to: target)
        let destination = root.appendingPathComponent("linked.bemod")
        try fileManager.createSymbolicLink(at: destination, withDestinationURL: target)

        XCTAssertThrowsError(try BeModCommunityStoreClient.validateDownloadDestination(destination, fileManager: fileManager)) { error in
            XCTAssertEqual(error as? BeModCommunityStoreError, .invalidArtifact)
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "target")
    }
}
