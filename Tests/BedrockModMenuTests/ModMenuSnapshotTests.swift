import Foundation
import XCTest
@testable import BedrockModMenu

final class ModMenuSnapshotTests: XCTestCase {
    func testSnapshotSortsEntriesAndCountsRuntimeStates() {
        let snapshot = ModMenuSnapshot(entries: [
            ModMenuEntry(modID: "org.example.z", displayName: "Zulu", version: "1.0", state: .active),
            ModMenuEntry(modID: "org.example.a", displayName: "Alpha", version: "2.0", state: .inactive),
            ModMenuEntry(modID: "org.example.f", displayName: "Failed", version: "0.1", state: .failed)
        ])

        XCTAssertEqual(snapshot.entries.map(\.displayName), ["Alpha", "Failed", "Zulu"])
        XCTAssertEqual(snapshot.activeCount, 1)
        XCTAssertEqual(snapshot.inactiveCount, 1)
        XCTAssertEqual(snapshot.failedCount, 1)
    }

    func testBootstrapBridgeReturnsEmptySnapshotWhenNoMODsAreRegistered() {
        let snapshot = BootstrapSnapshotBridge.readSnapshot()
        XCTAssertTrue(snapshot.entries.isEmpty)
        XCTAssertEqual(snapshot.activeCount, 0)
    }

    func testActivationControllerPersistsNextLaunchSelection() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("activation.json")
        let controller = ModMenuActivationController(
            configurationURL: fileURL,
            embeddedModIDs: ["org.example.hellomod"]
        )

        let saved = try controller.setEnabled(true, for: "org.example.hellomod")
        XCTAssertEqual(saved.enabledModIDs, ["org.example.hellomod"])
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, ["org.example.hellomod"])
    }

    func testViewSelectionHandlerPersistsOnlyEmbeddedMODs() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: ["org.example.hellomod"]
        )

        let handler = controller.selectionChangeHandler()
        try handler("org.example.hellomod", true)
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, ["org.example.hellomod"])
        XCTAssertThrowsError(try handler("org.example.notembedded", true))
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, ["org.example.hellomod"])
    }

    func testActivationControllerRejectsMODNotEmbeddedInIPA() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: []
        )

        XCTAssertThrowsError(try controller.setEnabled(true, for: "org.example.external")) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .modNotEmbedded("org.example.external"))
        }
    }

    func testEmptySnapshotHasZeroCounts() {
        let snapshot = ModMenuSnapshot(entries: [])
        XCTAssertTrue(snapshot.entries.isEmpty)
        XCTAssertEqual(snapshot.activeCount, 0)
        XCTAssertEqual(snapshot.inactiveCount, 0)
        XCTAssertEqual(snapshot.failedCount, 0)
    }
}
