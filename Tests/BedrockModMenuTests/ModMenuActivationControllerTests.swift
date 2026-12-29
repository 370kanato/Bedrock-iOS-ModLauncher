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
            installedManifests: manifests
        )
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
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
            activationOrderURL: linkedParent.appendingPathComponent("activation-order.txt")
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
            activationOrderURL: link
        )

        XCTAssertThrowsError(try controller.setEnabled(true, for: manifest.id)) { error in
            XCTAssertEqual(error as? ModMenuActivationError, .unsafeActivationOrderFile)
        }
        XCTAssertTrue(try FileManager.default.destinationOfSymbolicLink(atPath: link.path).hasSuffix(missingTarget.lastPathComponent))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTarget.path))
    }

}
