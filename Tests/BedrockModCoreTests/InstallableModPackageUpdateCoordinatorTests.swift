import XCTest
@testable import BedrockModCore

final class InstallableModPackageUpdateCoordinatorTests: XCTestCase {
    func testRollbackRestoresPreviousVersionAndPreservesOtherMods() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("state/packages.json"))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let unrelated = InstallableModPackageReference(modID: "org.example.other", version: "2.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "1.1.0")
        _ = try activation.replaceEnabledPackages([previous, unrelated, installed])

        let update = InstallableModPackageUpdateResult(
            installed: installed,
            previousEnabledPackages: [previous],
            activated: true
        )
        let restored = try InstallableModPackageUpdateCoordinator.rollback(update, activationStore: activation)

        XCTAssertEqual(Set(restored.enabledPackages), Set([previous, unrelated]))
        XCTAssertFalse(restored.enabledPackages.contains(installed))
    }

    func testRollbackWithNoPreviousVersionDisablesNewVersionOnly() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("state/packages.json"))
        let unrelated = InstallableModPackageReference(modID: "org.example.other", version: "2.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "1.1.0")
        _ = try activation.replaceEnabledPackages([unrelated, installed])

        let update = InstallableModPackageUpdateResult(
            installed: installed,
            previousEnabledPackages: [],
            activated: true
        )
        let restored = try InstallableModPackageUpdateCoordinator.rollback(update, activationStore: activation)

        XCTAssertEqual(restored.enabledPackages, [unrelated])
    }
}
