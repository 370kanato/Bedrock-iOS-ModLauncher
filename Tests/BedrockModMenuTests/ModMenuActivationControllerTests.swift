import Foundation
import XCTest
import BedrockModCore
@testable import BedrockModMenu

final class ModMenuActivationControllerTests: XCTestCase {
    func testSelectionHandlerPersistsDependencyFirstOrderAndRootSelection() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.2.0")
        let addon = ModManifest(
            id: "org.example.addon",
            name: "Addon",
            version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0")]
        )
        let controller = makeController(
            root: root,
            manifests: [core.id: core, addon.id: addon],
            embeddedIDs: [core.id, addon.id]
        )

        let handler = controller.selectionChangeHandler()
        let required = try handler(addon.id, true)

        XCTAssertEqual(required, [core.id])
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [addon.id])
        XCTAssertEqual(
            try String(contentsOf: controller.activationOrderURL, encoding: .utf8),
            "\(core.id)\n\(addon.id)\n"
        )
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("bootstrap-selection-pending.txt").path
        ))
    }

    func testUnembeddedDependencyRejectsSelectionWithoutWritingEitherFile() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.2.0")
        let addon = ModManifest(
            id: "org.example.addon",
            name: "Addon",
            version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0")]
        )
        let controller = makeController(
            root: root,
            manifests: [core.id: core, addon.id: addon],
            embeddedIDs: [addon.id]
        )

        XCTAssertThrowsError(try controller.setEnabled(true, for: addon.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .dependencyNotEmbedded(core.id))
        }
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: controller.activationOrderURL.path))
    }

    func testRequiredDependencyCannotBeDisabledIndependently() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.2.0")
        let addon = ModManifest(
            id: "org.example.addon",
            name: "Addon",
            version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0")]
        )
        let controller = makeController(
            root: root,
            manifests: [core.id: core, addon.id: addon],
            embeddedIDs: [core.id, addon.id]
        )
        _ = try controller.setEnabled(true, for: addon.id)
        let previousOrder = try Data(contentsOf: controller.activationOrderURL)

        XCTAssertThrowsError(try controller.setEnabled(false, for: core.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .requiredDependency(core.id))
        }
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [addon.id])
        XCTAssertEqual(try Data(contentsOf: controller.activationOrderURL), previousOrder)
    }

    func testIncompatibleOptionalDependencyIsNotReportedAsRequired() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let core = ModManifest(id: "org.example.core", name: "Core", version: "2.0.0")
        let addon = ModManifest(
            id: "org.example.addon",
            name: "Addon",
            version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: "<2.0.0", optional: true)]
        )
        let controller = makeController(
            root: root,
            manifests: [core.id: core, addon.id: addon],
            embeddedIDs: [core.id, addon.id]
        )

        _ = try controller.setEnabled(true, for: addon.id)
        XCTAssertEqual(try controller.loadRequiredDependencyIDs(), [])
        XCTAssertEqual(try controller.loadEffectiveSelection(), [addon.id])
    }

    func testReplaceSelectionWithEmptyDisablesAllNativeMODs() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let first = ModManifest(id: "org.example.first", name: "First", version: "1.0.0")
        let second = ModManifest(id: "org.example.second", name: "Second", version: "1.0.0")
        let controller = makeController(
            root: root,
            manifests: [first.id: first, second.id: second],
            embeddedIDs: [first.id, second.id]
        )
        _ = try controller.replaceSelection([first.id, second.id])
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [first.id, second.id])

        _ = try controller.replaceSelection([])
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [])
        XCTAssertEqual(try String(contentsOf: controller.activationOrderURL, encoding: .utf8), "")
    }

    func testInterruptedSelectionTransactionRepairsOrderFromDurableRootSelection() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = ModManifest(id: "org.example.recover-selection", name: "Recover", version: "1.0.0")
        let controller = makeController(
            root: root,
            manifests: [manifest.id: manifest],
            embeddedIDs: [manifest.id]
        )
        let store = ModActivationStore(fileURL: root.appendingPathComponent("activation.json"))
        let markerURL = root.appendingPathComponent("bootstrap-selection-pending.txt")

        // Simulate a crash after the load-order file changed but before root JSON committed.
        try Data("\(manifest.id)\n".utf8).write(to: controller.activationOrderURL)
        try Data("BEMOD_SELECTION_PENDING_V1\n".utf8).write(to: markerURL)
        XCTAssertEqual(try store.load().enabledModIDs, [])
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [])
        XCTAssertEqual(try Data(contentsOf: controller.activationOrderURL), Data())
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerURL.path))

        // Simulate a crash after root JSON committed but before the marker was removed.
        _ = try store.replaceEnabledModIDs([manifest.id])
        try Data("BEMOD_SELECTION_PENDING_V1\n".utf8).write(to: markerURL)
        try Data().write(to: controller.activationOrderURL)
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [manifest.id])
        XCTAssertEqual(
            try String(contentsOf: controller.activationOrderURL, encoding: .utf8),
            "\(manifest.id)\n"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerURL.path))
    }

    func testUnsafeSelectionTransactionMarkerFailsClosed() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = ModManifest(id: "org.example.marker-symlink", name: "Marker", version: "1.0.0")
        let markerURL = root.appendingPathComponent("bootstrap-selection-pending.txt")
        let targetURL = root.appendingPathComponent("outside.txt")
        try Data("BEMOD_SELECTION_PENDING_V1\n".utf8).write(to: targetURL)
        try FileManager.default.createSymbolicLink(at: markerURL, withDestinationURL: targetURL)
        let controller = ModMenuActivationController(
            configurationURL: root.appendingPathComponent("activation.json"),
            embeddedModIDs: [manifest.id],
            installedManifests: [manifest.id: manifest],
            activationOrderURL: root.appendingPathComponent("activation-order.txt"),
            selectionTransactionMarkerURL: markerURL
        )
        XCTAssertThrowsError(try controller.loadSelection()) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .unsafeActivationOrderFile)
        }
        XCTAssertEqual(try Data(contentsOf: targetURL), Data("BEMOD_SELECTION_PENDING_V1\n".utf8))
    }

    func testSelectionMarkerRejectsSharedParentDirectoryPermissions() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let markerDirectory = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(
            at: markerDirectory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o755]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: markerDirectory.path)
        let manifest = ModManifest(id: "org.example.shared-marker", name: "Shared", version: "1.0.0")
        let controller = ModMenuActivationController(
            configurationURL: root.appendingPathComponent("activation.json"),
            embeddedModIDs: [manifest.id],
            installedManifests: [manifest.id: manifest],
            activationOrderURL: root.appendingPathComponent("activation-order.txt"),
            selectionTransactionMarkerURL: markerDirectory.appendingPathComponent("bootstrap-selection-pending.txt")
        )
        XCTAssertThrowsError(try controller.loadSelection()) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .unsafeActivationOrderFile)
        }
    }

    func testInstallablePackageEntryExposesNextLaunchEnablement() {
        let enabled = InstallableModMenuEntry(
            modID: "org.example.package",
            displayName: "Package",
            version: "1.0.0",
            runtimeKind: "resources",
            enabledForNextLaunch: true
        )
        let disabled = InstallableModMenuEntry(
            modID: "org.example.other",
            displayName: "Other",
            version: "1.0.0",
            runtimeKind: "wasm"
        )

        XCTAssertTrue(enabled.enabledForNextLaunch)
        XCTAssertFalse(disabled.enabledForNextLaunch)
    }

    private func makeController(
        root: URL,
        manifests: [String: ModManifest],
        embeddedIDs: Set<String>
    ) -> ModMenuActivationController {
        ModMenuActivationController(
            configurationURL: root.appendingPathComponent("activation.json"),
            embeddedModIDs: embeddedIDs,
            installedManifests: manifests,
            selectionTransactionMarkerURL: root.appendingPathComponent("bootstrap-selection-pending.txt")
        )
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return url
    }

    func testActivationOrderRejectsSymlinkedParentBeforeWriting() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let linkedParent = root.appendingPathComponent("linked-parent", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkedParent, withDestinationURL: outside)

        let manifest = ModManifest(id: "org.example.symlink", name: "Symlink", version: "1.0.0")
        let controller = ModMenuActivationController(
            configurationURL: root.appendingPathComponent("activation.json"),
            embeddedModIDs: [manifest.id],
            installedManifests: [manifest.id: manifest],
            activationOrderURL: linkedParent.appendingPathComponent("activation-order.txt"),
            selectionTransactionMarkerURL: root.appendingPathComponent("bootstrap-selection-pending.txt")
        )

        XCTAssertThrowsError(try controller.setEnabled(true, for: manifest.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .unsafeActivationOrderFile)
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outside.appendingPathComponent("activation-order.txt").path
        ))
        XCTAssertEqual(try controller.loadSelection().enabledModIDs, [])
    }


    func testActivationOrderRejectsDanglingSymlinkFile() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let missingTarget = root.appendingPathComponent("outside-target.txt")
        let link = root.appendingPathComponent("activation-order.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: missingTarget)

        let manifest = ModManifest(id: "org.example.dangling", name: "Dangling", version: "1.0.0")
        let controller = ModMenuActivationController(
            configurationURL: root.appendingPathComponent("activation.json"),
            embeddedModIDs: [manifest.id],
            installedManifests: [manifest.id: manifest],
            activationOrderURL: link,
            selectionTransactionMarkerURL: root.appendingPathComponent("bootstrap-selection-pending.txt")
        )

        XCTAssertThrowsError(try controller.setEnabled(true, for: manifest.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .unsafeActivationOrderFile)
        }
        XCTAssertTrue(try FileManager.default.destinationOfSymbolicLink(atPath: link.path).hasSuffix(missingTarget.lastPathComponent))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTarget.path))
    }

}
