import Foundation
import XCTest
@testable import BedrockModCore

final class ModActivationStoreTests: XCTestCase {
    func testMissingConfigDefaultsToNoEnabledMods() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModActivationStore(fileURL: root.appendingPathComponent("config.json"))
        XCTAssertEqual(try store.load(), ModActivationConfiguration())
    }

    func testEnableDisablePersistsSortedIDs() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModActivationStore(fileURL: root.appendingPathComponent("config.json"))
        _ = try store.setEnabled(true, for: "org.example.z")
        let enabled = try store.setEnabled(true, for: "org.example.a")
        XCTAssertEqual(enabled.enabledModIDs, ["org.example.a", "org.example.z"])
        let disabled = try store.setEnabled(false, for: "org.example.z")
        XCTAssertEqual(disabled.enabledModIDs, ["org.example.a"])
        XCTAssertEqual(try store.load(), disabled)
    }

    func testReplaceRejectsDuplicateIDs() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModActivationStore(fileURL: root.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try store.replaceEnabledModIDs(["org.example.a", "org.example.a"])) { error in
            XCTAssertEqual(error as? ModActivationStoreError, .duplicateModID("org.example.a"))
        }
    }

    func testReplaceRejectsExistingSymlinkConfigFile() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("target.json")
        try Data("{}".utf8).write(to: target)
        let link = root.appendingPathComponent("config.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let store = ModActivationStore(fileURL: link)

        XCTAssertThrowsError(try store.replaceEnabledModIDs(["org.example.mod"])) { error in
            XCTAssertEqual(error as? ModActivationStoreError, .unsafeConfigurationFile)
        }
        XCTAssertEqual(try Data(contentsOf: target), Data("{}".utf8))
    }

    func testSavedConfigUsesPrivateFilePermissions() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("config.json")
        let store = ModActivationStore(fileURL: file)
        _ = try store.setEnabled(true, for: "org.example.mod")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(permissions.map { $0 & 0o777 }, 0o600)
    }

    func testRejectsInvalidID() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModActivationStore(fileURL: root.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try store.setEnabled(true, for: "../bad"))
    }

    func testDependenciesAreIncludedAutomatically() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModActivationStore(fileURL: root.appendingPathComponent("config.json"))
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.0.0")
        let addon = ModManifest(
            id: "org.example.addon", name: "Addon", version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0")]
        )
        _ = try store.setEnabled(true, for: addon.id)
        let result = try store.resolveEnabledMods(manifests: [core.id: core, addon.id: addon])
        XCTAssertEqual(result.map(\.id), [core.id, addon.id])
    }

    func testRejectsIdentifierWithTrailingNewline() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModActivationStore(fileURL: root.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try store.setEnabled(true, for: "org.example.mod\n")) { error in
            XCTAssertEqual(error as? ModActivationStoreError, .invalidModID("org.example.mod\n"))
        }
    }


    func testRejectsSymlinkedParentDirectoryBeforeCreatingConfig() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let linkedParent = root.appendingPathComponent("linked-parent", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkedParent, withDestinationURL: outside)
        let store = ModActivationStore(fileURL: linkedParent.appendingPathComponent("config.json"))

        XCTAssertThrowsError(try store.setEnabled(true, for: "org.example.mod")) { error in
            XCTAssertEqual(error as? ModActivationStoreError, .unsafeConfigurationFile)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("config.json").path))
    }

    func testRejectsDanglingSymlinkConfigFile() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let missingTarget = root.appendingPathComponent("missing-target.json")
        let link = root.appendingPathComponent("config.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: missingTarget)
        let store = ModActivationStore(fileURL: link)

        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? ModActivationStoreError, .unsafeConfigurationFile)
        }
        XCTAssertTrue(try FileManager.default.destinationOfSymbolicLink(atPath: link.path).hasSuffix(missingTarget.lastPathComponent))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTarget.path))
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
