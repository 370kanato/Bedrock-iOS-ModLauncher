import Foundation
import XCTest
@testable import BedrockModCore

final class BeModUpdateHealthCoordinatorTests: XCTestCase {
    private func makeCoordinator() throws -> (BeModUpdateHealthCoordinator, BeModUpdateHealthStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModUpdateCoordinator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let store = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        return (BeModUpdateHealthCoordinator(store: store), store, root)
    }

    func testFailedHealthCheckRestoresPreviousVersionAndRecordsRollback() throws {
        let (coordinator, store, root) = try makeCoordinator()
        defer { try? FileManager.default.removeItem(at: root) }
        var activated = false
        var restored: String?
        XCTAssertThrowsError(try coordinator.apply(
            componentID: "bemod.host",
            previousVersion: "1.0.0",
            candidateVersion: "1.1.0",
            activateCandidate: { activated = true },
            runHealthCheck: { check in
                if check == .runtimeBridgeReady { throw NSError(domain: "test", code: 1) }
            },
            restorePrevious: { restored = $0 }
        ))
        XCTAssertTrue(activated)
        XCTAssertEqual(restored, "1.0.0")
        XCTAssertEqual(try store.current()?.status, .rolledBack)
    }

    func testAllHealthChecksMustPassToRetainCandidate() throws {
        let (coordinator, store, root) = try makeCoordinator()
        defer { try? FileManager.default.removeItem(at: root) }
        var restored = false
        let record = try coordinator.apply(
            componentID: "bemod.host",
            previousVersion: "1.0.0",
            candidateVersion: "1.1.0",
            activateCandidate: {},
            runHealthCheck: { _ in },
            restorePrevious: { _ in restored = true }
        )
        XCTAssertEqual(record.status, .healthy)
        XCTAssertFalse(restored)
        XCTAssertEqual(record.successfulChecks, BeModUpdateHealthStore.requiredChecks)
    }

    func testRelaunchRecoveryRestoresPreviousVersionBeforeStartup() throws {
        let (coordinator, store, root) = try makeCoordinator()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try store.begin(componentID: "bemod.host", previousVersion: "1.0.0", candidateVersion: "1.1.0")
        var restored: String?
        let recovered = try coordinator.recoverBeforeHostStartup { restored = $0.previousVersion }
        XCTAssertEqual(restored, "1.0.0")
        XCTAssertEqual(recovered?.status, .rolledBack)
    }

    func testRollbackFailureLeavesRecoveryRequired() throws {
        let (coordinator, store, root) = try makeCoordinator()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try coordinator.apply(
            componentID: "bemod.host",
            previousVersion: "1.0.0",
            candidateVersion: "1.1.0",
            activateCandidate: { throw NSError(domain: "test", code: 2) },
            runHealthCheck: { _ in },
            restorePrevious: { _ in throw NSError(domain: "restore", code: 3) }
        ))
        XCTAssertEqual(try store.current()?.status, .rollbackRequired)
    }
}
