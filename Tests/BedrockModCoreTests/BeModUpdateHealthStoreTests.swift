import Foundation
import XCTest
@testable import BedrockModCore

final class BeModUpdateHealthStoreTests: XCTestCase {
    private func makeStore() throws -> (BeModUpdateHealthStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModUpdateHealthTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return (BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json")), root)
    }

    func testRequiresEveryHostHealthCheckBeforeConfirmation() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let transaction = UUID()
        _ = try store.begin(
            componentID: "bemod.host",
            previousVersion: "1.0.0",
            candidateVersion: "1.1.0",
            transactionID: transaction
        )

        for check in BeModUpdateHealthStore.requiredChecks {
            let record = try store.recordSuccessfulCheck(check, transactionID: transaction)
            if record.successfulChecks.count < BeModUpdateHealthStore.requiredChecks.count {
                XCTAssertEqual(record.status, .pending)
            }
        }
        XCTAssertEqual(try store.current()?.status, .healthy)
        try store.clearCompletedRecord()
        XCTAssertNil(try store.current())
    }

    func testPendingUpdateAfterRelaunchRequiresRollbackAndPersists() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let transaction = UUID()
        _ = try store.begin(
            componentID: "bemod.host",
            previousVersion: "1.0.0",
            candidateVersion: "1.1.0",
            transactionID: transaction
        )

        let recovery = try XCTUnwrap(store.recoverAfterRelaunch())
        XCTAssertEqual(recovery.status, .rollbackRequired)
        XCTAssertEqual(recovery.failureCode, "health.relaunch.before.confirmation")
        XCTAssertThrowsError(try store.begin(
            componentID: "bemod.host", previousVersion: "1.0.0", candidateVersion: "1.2.0"
        ))

        let rolledBack = try store.markRollbackCompleted(transactionID: transaction)
        XCTAssertEqual(rolledBack.status, .rolledBack)
        let reloaded = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        XCTAssertEqual(try reloaded.current()?.status, .rolledBack)
    }

    func testExplicitHealthFailureRequiresRollback() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let transaction = UUID()
        _ = try store.begin(
            componentID: "bemod.host",
            previousVersion: "1.0.0",
            candidateVersion: "1.1.0",
            transactionID: transaction
        )
        let record = try store.recordFailure("health.runtime.bridge", transactionID: transaction)
        XCTAssertEqual(record.status, .rollbackRequired)
        XCTAssertThrowsError(try store.recordSuccessfulCheck(.hostStarted, transactionID: transaction))
    }
}
