import XCTest
import BedrockModCore
@testable import BedrockModMenu

final class NativeModActivationOrderStoreTests: XCTestCase {
    func testWritesDependencyFirstOrderConsumedByBootstrap() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NativeModActivationOrderStore(
            fileURL: root.appendingPathComponent("activation-order.txt")
        )
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.0.0")
        let addon = ModManifest(
            id: "org.example.addon", name: "Addon", version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: "^1.0.0")]
        )

        let plan = try store.save(
            enabledRootModIDs: [addon.id],
            manifests: [core.id: core, addon.id: addon]
        )

        XCTAssertEqual(plan.enabledRootModIDs, [addon.id])
        XCTAssertEqual(plan.loadOrderModIDs, [core.id, addon.id])
        XCTAssertEqual(plan.requiredDependencyIDs, [core.id])
        XCTAssertEqual(
            try String(contentsOf: store.fileURL, encoding: .utf8),
            "org.example.core\norg.example.addon\n"
        )
    }

    func testInvalidDependencyGraphDoesNotReplacePreviousOrder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NativeModActivationOrderStore(
            fileURL: root.appendingPathComponent("activation-order.txt")
        )
        let good = ModManifest(id: "org.example.good", name: "Good", version: "1.0.0")
        _ = try store.save(enabledRootModIDs: [good.id], manifests: [good.id: good])
        let previous = try String(contentsOf: store.fileURL, encoding: .utf8)

        let broken = ModManifest(
            id: "org.example.broken", name: "Broken", version: "1.0.0",
            dependencies: [ModDependency(id: "org.example.missing", version: "1.0.0")]
        )
        XCTAssertThrowsError(try store.save(
            enabledRootModIDs: [broken.id], manifests: [broken.id: broken]
        ))
        XCTAssertEqual(try String(contentsOf: store.fileURL, encoding: .utf8), previous)
    }
}
