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

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
