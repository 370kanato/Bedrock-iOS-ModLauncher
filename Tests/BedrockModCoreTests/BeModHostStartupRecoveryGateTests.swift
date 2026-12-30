import Foundation
import XCTest
@testable import BedrockModCore

final class BeModHostStartupRecoveryGateTests: XCTestCase {
    func testGateRestoresPendingComponentBeforeOpening() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModStartupGate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        _ = try store.begin(componentID: "bemod.host", previousVersion: "1.0.0", candidateVersion: "1.1.0")
        var restored: BeModUpdateHealthRecord?
        let gate = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: store),
            restorePrevious: { restored = $0 }
        )

        try gate.ensureRecovered()
        XCTAssertTrue(gate.isOpen)
        XCTAssertEqual(restored?.componentID, "bemod.host")
        XCTAssertEqual(restored?.previousVersion, "1.0.0")
        XCTAssertEqual(try store.current()?.status, .rolledBack)
    }

    func testGateRemainsClosedAndCanRetryIfRestoreFails() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModStartupGate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        _ = try store.begin(componentID: "bemod.host", previousVersion: "1.0.0", candidateVersion: "1.1.0")
        var attempts = 0
        let gate = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: store),
            restorePrevious: { _ in
                attempts += 1
                if attempts == 1 {
                    throw NSError(domain: "test.restore", code: attempts)
                }
            }
        )

        XCTAssertThrowsError(try gate.ensureRecovered())
        XCTAssertFalse(gate.isOpen)
        XCTAssertEqual(try store.current()?.status, .rollbackRequired)

        try gate.ensureRecovered()
        XCTAssertTrue(gate.isOpen)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(try store.current()?.status, .rolledBack)
    }
}
