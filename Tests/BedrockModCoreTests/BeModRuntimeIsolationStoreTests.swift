import Foundation
import XCTest
@testable import BedrockModCore

final class BeModRuntimeIsolationStoreTests: XCTestCase {
    private func makeStore() throws -> (BeModRuntimeIsolationStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModRuntimeIsolationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return (BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json")), root)
    }

    private func identity(digest: String = String(repeating: "a", count: 64)) throws -> BeModRuntimeIdentity {
        try BeModRuntimeIdentity(id: "sample.test", packageVersion: "1.0.0",
                                 packageDigest: digest, runtimeABI: 1)
    }

    func testMarkAllStoppedAndDisabledNormalizesEveryIdentityAndPreservesQuarantine() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let running = try identity(digest: String(repeating: "a", count: 64))
        let ready = try identity(digest: String(repeating: "b", count: 64))
        let quarantined = try identity(digest: String(repeating: "c", count: 64))

        try store.setDesiredEnabled(true, for: running)
        try store.markRunning(running)
        try store.setDesiredEnabled(true, for: ready)
        try store.setDesiredEnabled(true, for: quarantined)
        _ = try store.recordFailure(
            BeModRuntimeFailure(failureClass: .resourceLimit, stableCode: "memory.limit"),
            for: quarantined
        )

        XCTAssertEqual(try store.markAllStoppedAndDisabled(forMODID: running.id), 3)
        for identity in [running, ready, quarantined] {
            XCTAssertEqual(try store.record(for: identity)?.desiredEnabled, false)
        }
        XCTAssertEqual(try store.record(for: running)?.observedState, .discovered)
        XCTAssertEqual(try store.record(for: ready)?.observedState, .discovered)
        XCTAssertEqual(try store.record(for: quarantined)?.observedState, .quarantined)
        XCTAssertEqual(try store.markAllStoppedAndDisabled(forMODID: running.id), 0)
    }

    func testRecoversInterruptedRunningAndStoppingRecordsAfterProcessRestart() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let enabled = try identity(digest: String(repeating: "a", count: 64))
        let disabled = try identity(digest: String(repeating: "b", count: 64))
        let quarantined = try identity(digest: String(repeating: "c", count: 64))

        try store.setDesiredEnabled(true, for: enabled)
        try store.markRunning(enabled)
        try store.setDesiredEnabled(true, for: disabled)
        try store.markRunning(disabled)
        try store.setDesiredEnabled(false, for: disabled)
        try store.setDesiredEnabled(true, for: quarantined)
        _ = try store.recordFailure(
            BeModRuntimeFailure(failureClass: .resourceLimit, stableCode: "memory.limit"),
            for: quarantined
        )

        XCTAssertEqual(try store.recoverInterruptedSessions(), 2)
        XCTAssertEqual(try store.record(for: enabled)?.observedState, .ready)
        XCTAssertEqual(try store.record(for: disabled)?.observedState, .discovered)
        XCTAssertEqual(try store.record(for: quarantined)?.observedState, .quarantined)
        XCTAssertEqual(try store.recoverInterruptedSessions(), 0, "Recovery must be idempotent.")
    }

    func testThreeAttributableFailuresQuarantineOnlyExactPackageIdentity() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try identity()
        let replacement = try identity(digest: String(repeating: "b", count: 64))
        try store.setDesiredEnabled(true, for: first)
        try store.markRunning(first)

        for index in 0..<2 {
            let failure = try BeModRuntimeFailure(
                failureClass: .wasmTrap, stableCode: "trap.\(index)",
                occurredAt: Date(timeIntervalSince1970: 1_000 + Double(index))
            )
            let record = try store.recordFailure(failure, for: first)
            XCTAssertNotEqual(record.observedState, .quarantined)
        }
        let third = try BeModRuntimeFailure(
            failureClass: .wasmTrap, stableCode: "trap.third",
            occurredAt: Date(timeIntervalSince1970: 1_002)
        )
        let quarantined = try store.recordFailure(third, for: first)
        XCTAssertEqual(quarantined.observedState, .quarantined)
        XCTAssertFalse(quarantined.mayScheduleCallbacks)
        XCTAssertNil(try store.record(for: replacement))
    }

    func testResourceLimitQuarantinesImmediatelyAndPersistsAcrossReload() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        let failure = try BeModRuntimeFailure(failureClass: .resourceLimit, stableCode: "fuel.exhausted")
        let record = try store.recordFailure(failure, for: id)
        XCTAssertEqual(record.observedState, .quarantined)

        let reloaded = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        XCTAssertEqual(try reloaded.record(for: id)?.quarantineReason, "fuel.exhausted")
    }

    func testTransientHostErrorDoesNotCountOrStopRunningMOD() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        try store.markRunning(id)
        let failure = try BeModRuntimeFailure(
            failureClass: .hostAPIError, stableCode: "storage.busy", transient: true
        )
        let record = try store.recordFailure(failure, for: id)
        XCTAssertEqual(record.observedState, .running)
        XCTAssertTrue(record.mayScheduleCallbacks)
        XCTAssertTrue(record.recentFailures.isEmpty)
    }

    func testClearingQuarantineDoesNotReenableMOD() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        _ = try store.recordFailure(
            BeModRuntimeFailure(failureClass: .resourceLimit, stableCode: "memory.limit"),
            for: id
        )
        try store.setDesiredEnabled(false, for: id)
        try store.clearQuarantine(for: id)
        let record = try XCTUnwrap(store.record(for: id))
        XCTAssertNil(record.quarantinedAt)
        XCTAssertFalse(record.desiredEnabled)
        XCTAssertEqual(record.observedState, .discovered)
        XCTAssertFalse(record.mayScheduleCallbacks)
    }

    func testInvokeRecordsThreeWasmTrapsAndBlocksSubsequentCallbacks() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        try store.markRunning(id)

        for _ in 0..<3 {
            XCTAssertThrowsError(try store.invoke(id, callback: "on_tick") {
                throw BeModRuntimeInvocationFailure(
                    failureClass: .wasmTrap,
                    stableCode: "wasm.trap.unreachable"
                )
            })
        }
        XCTAssertEqual(try store.record(for: id)?.observedState, .quarantined)
        XCTAssertThrowsError(try store.invoke(id, callback: "on_tick") { true })
    }

    func testOrdinaryStopReturnsEnabledMODToReadyAndDisabledMODToDiscovered() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        try store.markRunning(id)
        try store.markStopped(id)
        XCTAssertEqual(try store.record(for: id)?.observedState, .ready)

        try store.markRunning(id)
        try store.setDesiredEnabled(false, for: id)
        XCTAssertEqual(try store.record(for: id)?.observedState, .stopping)
        try store.markStopped(id)
        XCTAssertEqual(try store.record(for: id)?.observedState, .discovered)
        try store.setDesiredEnabled(true, for: id)
        XCTAssertEqual(try store.record(for: id)?.observedState, .ready)
    }

    func testStopCallbackRemainsAvailableDuringRequestedDisable() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        try store.markRunning(id)
        try store.setDesiredEnabled(false, for: id)

        XCTAssertEqual(try store.record(for: id)?.observedState, .stopping)
        XCTAssertThrowsError(try store.invoke(id, callback: "on_tick") { true })

        var stopCalled = false
        try store.invoke(id, callback: "bemod_on_stop") { stopCalled = true }
        XCTAssertTrue(stopCalled)
        try store.markStopped(id)
        XCTAssertEqual(try store.record(for: id)?.observedState, .discovered)
    }

    func testDisablingAReadyMODMovesItToDiscovered() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        XCTAssertEqual(try store.record(for: id)?.observedState, .ready)
        try store.setDesiredEnabled(false, for: id)
        XCTAssertEqual(try store.record(for: id)?.observedState, .discovered)
    }

    func testPackageRejectionDisablesTheExactMODIdentity() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        try store.markRunning(id)
        _ = try store.recordFailure(
            BeModRuntimeFailure(
                failureClass: .packageRejected,
                stableCode: "wasm.package.rejected"
            ),
            for: id
        )
        let record = try XCTUnwrap(store.record(for: id))
        XCTAssertFalse(record.desiredEnabled)
        XCTAssertEqual(record.observedState, .failed)
        XCTAssertThrowsError(try store.invoke(id, callback: "on_tick") { true })
    }

    func testInvokeRunsOnlyWhenExactIdentityIsRunning() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try identity()
        try store.setDesiredEnabled(true, for: id)
        XCTAssertThrowsError(try store.invoke(id, callback: "on_start") { true })
        try store.markRunning(id)
        XCTAssertTrue(try store.invoke(id, callback: "on_tick") { true })
    }

    func testInvalidIdentityIsRejected() {
        XCTAssertThrowsError(try BeModRuntimeIdentity(
            id: "../escape", packageVersion: "1.0.0",
            packageDigest: String(repeating: "a", count: 64), runtimeABI: 1
        ))
    }
}
