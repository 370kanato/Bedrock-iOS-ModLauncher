import Foundation
import XCTest
import BedrockModCore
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
        XCTAssertEqual(snapshot.unavailableCount, 0)
    }


    func testEmbeddedMODCatalogDecodesAndSortsValidatedManifests() throws {
        let manifests = [
            ModManifest(id: "org.example.z", name: "Zulu", version: "1.0.0"),
            ModManifest(id: "org.example.a", name: "Alpha", version: "1.2.3")
        ]
        let data = try JSONEncoder().encode(manifests)

        let decoded = try EmbeddedModCatalog.decode(data)

        XCTAssertEqual(decoded.map(\.id), ["org.example.a", "org.example.z"])
    }

    func testEmbeddedMODCatalogRejectsDuplicateIDs() throws {
        let manifest = ModManifest(id: "org.example.same", name: "Same", version: "1.0.0")
        let data = try JSONEncoder().encode([manifest, manifest])

        XCTAssertThrowsError(try EmbeddedModCatalog.decode(data)) { error in
            XCTAssertEqual(error as? EmbeddedModCatalogError, .duplicateMODID(manifest.id))
        }
    }

    func testEmbeddedMODCatalogRejectsOversizedAndExcessiveCatalogs() throws {
        XCTAssertThrowsError(
            try EmbeddedModCatalog.decode(Data(repeating: 0x20, count: EmbeddedModCatalog.maximumBytes + 1))
        ) { error in
            XCTAssertEqual(error as? EmbeddedModCatalogError, .catalogTooLarge)
        }

        let manifests = (0..<33).map { index in
            ModManifest(
                id: "org.example.mod\(index)",
                name: "MOD \(index)",
                version: "1.0.0"
            )
        }
        let data = try JSONEncoder().encode(manifests)
        XCTAssertThrowsError(try EmbeddedModCatalog.decode(data)) { error in
            XCTAssertEqual(error as? EmbeddedModCatalogError, .tooManyMODs)
        }
    }


    func testEmbeddedMODCatalogAcceptsEmptyCatalogAndRejectsInvalidManifest() throws {
        XCTAssertTrue(try EmbeddedModCatalog.decode(Data("[]".utf8)).isEmpty)

        let invalidManifest = ModManifest(
            schemaVersion: 2,
            id: "org.example.invalid",
            name: "Invalid",
            version: "1.0.0"
        )
        let data = try JSONEncoder().encode([invalidManifest])
        XCTAssertThrowsError(try EmbeddedModCatalog.decode(data)) { error in
            XCTAssertEqual(error as? EmbeddedModCatalogError, .invalidCatalog)
        }
        XCTAssertThrowsError(try EmbeddedModCatalog.decode(Data("{".utf8))) { error in
            XCTAssertEqual(error as? EmbeddedModCatalogError, .invalidCatalog)
        }
    }

    func testBootstrapBridgeReturnsEmptySnapshotWhenNoMODsAreRegistered() {
        let snapshot = BootstrapSnapshotBridge.readSnapshot()
        XCTAssertTrue(snapshot.entries.isEmpty)
        XCTAssertEqual(snapshot.activeCount, 0)
    }

    func testEmbeddedMODsMissingFromRuntimeAreShownAsUnavailable() {
        let manifest = ModManifest(
            id: "org.example.embedded",
            name: "Embedded MOD",
            version: "1.2.3"
        )

        let snapshot = BootstrapSnapshotBridge.makeSnapshot(
            registeredEntries: [],
            embeddedManifests: [manifest]
        )

        XCTAssertEqual(snapshot.entries.count, 1)
        XCTAssertEqual(snapshot.entries[0].modID, manifest.id)
        XCTAssertEqual(snapshot.entries[0].displayName, manifest.name)
        XCTAssertEqual(snapshot.entries[0].version, manifest.version)
        XCTAssertEqual(snapshot.entries[0].state, .unavailable)
        XCTAssertEqual(snapshot.unavailableCount, 1)
        XCTAssertEqual(
            snapshot.entries[0].detail,
            "Embedded in this IPA, but not registered by Bootstrap."
        )
    }

    func testRuntimeStateWinsOverEmbeddedCatalogAndUnknownRuntimeMODIsPreserved() {
        let manifest = ModManifest(
            id: "org.example.enabled",
            name: "Catalog Name",
            version: "1.0"
        )
        let active = ModMenuEntry(
            modID: manifest.id,
            displayName: "Runtime Name",
            version: "2.0",
            state: .active
        )
        let external = ModMenuEntry(
            modID: "org.example.runtime-only",
            displayName: "Runtime Only",
            version: "0.5",
            state: .inactive
        )

        let snapshot = BootstrapSnapshotBridge.makeSnapshot(
            registeredEntries: [active, external],
            embeddedManifests: [manifest]
        )

        XCTAssertEqual(snapshot.entries.count, 2)
        XCTAssertEqual(snapshot.entries.first { $0.modID == manifest.id }, active)
        XCTAssertEqual(snapshot.entries.first { $0.modID == external.modID }, external)
    }

    func testActivationControllerPersistsNextLaunchSelection() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("activation.json")
        let controller = ModMenuActivationController(
            configurationURL: fileURL,
            embeddedModIDs: ["org.example.hellomod"],
            installedManifests: [
                "org.example.hellomod": ModManifest(
                    id: "org.example.hellomod", name: "HelloMod", version: "0.2.0"
                )
            ]
        )

        let saved = try controller.setEnabled(true, for: "org.example.hellomod")
        XCTAssertEqual(saved.enabledModIDs, ["org.example.hellomod"])
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, ["org.example.hellomod"])
        XCTAssertEqual(
            try String(contentsOf: controller.activationOrderURL, encoding: .utf8),
            "org.example.hellomod\n"
        )
    }

    func testViewSelectionHandlerPersistsOnlyEmbeddedMODs() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: ["org.example.hellomod"],
            installedManifests: [
                "org.example.hellomod": ModManifest(
                    id: "org.example.hellomod", name: "HelloMod", version: "0.2.0"
                )
            ]
        )

        let handler = controller.selectionChangeHandler()
        try handler("org.example.hellomod", true)
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, ["org.example.hellomod"])
        XCTAssertThrowsError(try handler("org.example.notembedded", true))
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, ["org.example.hellomod"])
    }

    func testActivationOrderIncludesDependenciesBeforeSelectedMOD() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.0.0")
        let addon = ModManifest(
            id: "org.example.addon", name: "Addon", version: "1.2.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0")]
        )
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: [core.id, addon.id],
            installedManifests: [core.id: core, addon.id: addon]
        )

        try controller.setEnabled(true, for: addon.id)
        XCTAssertEqual(
            try String(contentsOf: controller.activationOrderURL, encoding: .utf8),
            "org.example.core\norg.example.addon\n"
        )
        XCTAssertEqual(try controller.loadEffectiveSelection(), [core.id, addon.id])
        XCTAssertThrowsError(try controller.setEnabled(false, for: core.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .requiredDependency(core.id))
        }
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [addon.id])
    }

    func testDisablingLastMODWritesEmptyOrderInsteadOfFallingBack() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifest = ModManifest(id: "org.example.hellomod", name: "HelloMod", version: "0.2.0")
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: [manifest.id],
            installedManifests: [manifest.id: manifest]
        )

        try controller.setEnabled(true, for: manifest.id)
        try controller.setEnabled(false, for: manifest.id)
        XCTAssertTrue(try controller.loadSelection().enabledModIDs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: controller.activationOrderURL), Data())
    }

    func testRejectsSelectedMODWhenRequiredDependencyIsNotEmbedded() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.0.0")
        let addon = ModManifest(
            id: "org.example.addon", name: "Addon", version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0")]
        )
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: [addon.id],
            installedManifests: [core.id: core, addon.id: addon]
        )

        XCTAssertThrowsError(try controller.setEnabled(true, for: addon.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .dependencyNotEmbedded(core.id))
        }
        XCTAssertTrue(try controller.loadSelection().enabledModIDs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: controller.activationOrderURL.path))
    }

    func testActivationControllerRejectsSymlinkedOrderFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent("target.txt")
        try Data("preserve".utf8).write(to: target)
        let order = directory.appendingPathComponent("activation-order.txt")
        try FileManager.default.createSymbolicLink(at: order, withDestinationURL: target)
        let manifest = ModManifest(id: "org.example.hellomod", name: "HelloMod", version: "0.2.0")
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: [manifest.id],
            installedManifests: [manifest.id: manifest]
        )

        XCTAssertThrowsError(try controller.setEnabled(true, for: manifest.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .unsafeActivationOrderFile)
        }
        XCTAssertEqual(try Data(contentsOf: target), Data("preserve".utf8))
        XCTAssertTrue(try controller.loadSelection().enabledModIDs.isEmpty)
    }

    func testActivationControllerRejectsMODNotEmbeddedInIPA() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = ModMenuActivationController(
            configurationURL: directory.appendingPathComponent("activation.json"),
            embeddedModIDs: [],
            installedManifests: [:]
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
        XCTAssertEqual(snapshot.unavailableCount, 0)
    }
}
