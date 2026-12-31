import Foundation
import Dispatch
import XCTest
@testable import BedrockModCore

private final class FakeWasmBridge: BeModWasmRuntimeBridge, @unchecked Sendable {
    var callStatus: Int32 = BeModWasmRuntimeStatus.success.rawValue
    var calls = 0
    var createCount = 0
    var lastHostAPIMask: UInt64 = 0
    var lastExportName: String?
    var lastGameSnapshot = Data()
    var onSetGameSnapshot: (() -> Void)?
    var destroyed = false

    func abiVersion() -> UInt32 { 3 }
    func create(module: Data, fuelPerCall: UInt64, hostAPIMask: UInt64, memoryLimitBytes: Int) -> (status: Int32, handle: UInt64) {
        createCount += 1
        lastHostAPIMask = hostAPIMask
        return (BeModWasmRuntimeStatus.success.rawValue, 7)
    }
    func call(handle: UInt64, exportName: String) -> (status: Int32, trapCode: UInt32) {
        calls += 1
        lastExportName = exportName
        return (callStatus, callStatus == BeModWasmRuntimeStatus.exportOrTrap.rawValue ? 1 : 0)
    }
    func readLog(handle: UInt64, maximumBytes: Int) -> (status: Int32, data: Data) {
        (BeModWasmRuntimeStatus.noLog.rawValue, Data())
    }
    func setGameSnapshot(handle: UInt64, data: Data) -> Int32 {
        onSetGameSnapshot?()
        guard lastHostAPIMask & 2 != 0 else { return BeModWasmRuntimeStatus.importRejected.rawValue }
        lastGameSnapshot = data
        return BeModWasmRuntimeStatus.success.rawValue
    }
    func cancel(handle: UInt64) -> Int32 { 0 }
    func destroy(handle: UInt64) -> Int32 { destroyed = true; return 0 }
}

final class BeModWasmRuntimeBridgeTests: XCTestCase {
    func testSessionRoutesEveryGuestCallbackThroughQuarantineStore() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.bridge", packageVersion: "1.0.0",
            packageDigest: String(repeating: "c", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = FakeWasmBridge()
        bridge.callStatus = BeModWasmRuntimeStatus.exportOrTrap.rawValue

        let session = try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store
        )
        for _ in 0..<3 { XCTAssertThrowsError(try session.invoke("on_tick")) }
        XCTAssertEqual(bridge.calls, 3)
        XCTAssertEqual(try store.record(for: identity)?.observedState, .quarantined)
        XCTAssertThrowsError(try session.invoke("on_tick"))
        XCTAssertEqual(bridge.calls, 3)
        session.destroy()
        XCTAssertTrue(bridge.destroyed)
        XCTAssertThrowsError(try session.invoke("on_tick"))
    }

    func testSessionPassesOnlyNegotiatedHostAPIsToRust() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.bridge", packageVersion: "1.0.0",
            packageDigest: String(repeating: "f", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = FakeWasmBridge()
        let logging = try BeModWasmAPIRequirement(id: "bemod.logging", version: "1.0.0")
        let session = try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store,
            apiRequirements: [logging]
        )
        XCTAssertEqual(bridge.lastHostAPIMask, 1)
        session.destroy()
    }

    func testSessionRunsStopHookAfterDisableRequest() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.bridge", packageVersion: "1.0.0",
            packageDigest: String(repeating: "b", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = FakeWasmBridge()
        let session = try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store
        )

        try session.start()
        try store.setDesiredEnabled(false, for: identity)
        session.stop()

        XCTAssertEqual(bridge.calls, 2)
        XCTAssertEqual(bridge.lastExportName, "bemod_on_stop")
        XCTAssertTrue(bridge.destroyed)
        XCTAssertEqual(try store.record(for: identity)?.observedState, .discovered)
    }

    func testStopExcludesConcurrentGuestCallsUntilHandleIsDestroyed() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmStopRaceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.stop-race", packageVersion: "1.0.0",
            packageDigest: String(repeating: "7", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let permissionStore = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        try permissionStore.grant(ModPermissionID.gameSnapshotRead, to: identity.id)
        let requirement = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        let bridge = FakeWasmBridge()
        let session = try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]), identity: identity, bridge: bridge,
            isolationStore: store, permissionStore: permissionStore, apiRequirements: [requirement]
        )
        try session.start()

        let clearStarted = DispatchSemaphore(value: 0)
        let allowClearToFinish = DispatchSemaphore(value: 0)
        bridge.onSetGameSnapshot = {
            clearStarted.signal()
            _ = allowClearToFinish.wait(timeout: .now() + 3)
        }
        let stopFinished = expectation(description: "stop finished")
        DispatchQueue.global(qos: .userInitiated).async {
            session.stop()
            stopFinished.fulfill()
        }
        XCTAssertEqual(clearStarted.wait(timeout: .now() + 2), .success)

        let invocationFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try session.invoke("on_tick")
                XCTFail("Invocation must be rejected while stop owns the lifecycle lock.")
            } catch {
                // Expected: the session is stopping or has been destroyed.
            }
            invocationFinished.signal()
        }
        // Admission closes before stop waits for the lifecycle lock, so a
        // queued caller is rejected immediately without touching the bridge.
        XCTAssertEqual(invocationFinished.wait(timeout: .now() + 0.05), .success)
        allowClearToFinish.signal()
        wait(for: [stopFinished], timeout: 3)
        XCTAssertEqual(invocationFinished.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(bridge.calls, 2) // on_start and on_stop only
        XCTAssertTrue(bridge.destroyed)
    }

    func testGameSnapshotAPIRequiresNegotiationAndUsesBoundedTransport() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmSnapshotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.snapshot", packageVersion: "1.0.0",
            packageDigest: String(repeating: "9", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = FakeWasmBridge()
        let permissionStore = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        try permissionStore.grant(ModPermissionID.gameSnapshotRead, to: identity.id)
        let requirement = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        let session = try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store,
            permissionStore: permissionStore,
            apiRequirements: [requirement]
        )
        let snapshot = Data(#"{"schemaVersion":1,"event":"tick"}"#.utf8)
        XCTAssertTrue(try session.updateGameSnapshot(snapshot))
        XCTAssertEqual(bridge.lastHostAPIMask, 2)
        XCTAssertEqual(bridge.lastGameSnapshot, snapshot)
        try permissionStore.revoke(ModPermissionID.gameSnapshotRead, from: identity.id)
        XCTAssertFalse(try session.updateGameSnapshot(snapshot))
        XCTAssertTrue(bridge.lastGameSnapshot.isEmpty)
        XCTAssertThrowsError(try session.updateGameSnapshot(Data(repeating: 0, count: 64 * 1024 + 1)))
        session.destroy()
    }

    func testGameSnapshotAPIRequiresPersistedGrantBeforeInstanceCreation() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmSnapshotGrantTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.snapshot", packageVersion: "1.0.0",
            packageDigest: String(repeating: "8", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = FakeWasmBridge()
        let requirement = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        XCTAssertThrowsError(try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store,
            apiRequirements: [requirement]
        )) { error in
            XCTAssertEqual(error as? BeModWasmRuntimeSessionError, .permissionDenied)
        }
        XCTAssertEqual(bridge.createCount, 0)
    }

    func testSessionRejectsUnsupportedWallClockDeadlineBeforeRuntimeCreation() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.wallclock", packageVersion: "1.0.0",
            packageDigest: String(repeating: "c", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = FakeWasmBridge()
        let policy = try BeModWasmExecutionPolicy(wallClockLimitMilliseconds: 1_000)

        XCTAssertThrowsError(try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store,
            policy: policy
        )) { error in
            XCTAssertEqual(error as? BeModWasmRuntimeSessionError, .unsupportedPolicy)
        }
        XCTAssertEqual(bridge.createCount, 0)
    }

    func testSessionRejectsUnknownRequiredHostAPIBeforeRuntimeCreation() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.bridge", packageVersion: "1.0.0",
            packageDigest: String(repeating: "e", count: 64), runtimeABI: 3
        )
        let bridge = FakeWasmBridge()
        let requirement = try BeModWasmAPIRequirement(id: "bemod.world", version: "1.0.0")
        XCTAssertThrowsError(try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store,
            apiRequirements: [requirement]
        ))
        XCTAssertEqual(bridge.createCount, 0)
    }

    func testSessionRejectsABIMismatchBeforeCreatingInstance() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModWasmBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let identity = try BeModRuntimeIdentity(
            id: "sample.bridge", packageVersion: "1.0.0",
            packageDigest: String(repeating: "d", count: 64), runtimeABI: 1
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = FakeWasmBridge()
        XCTAssertThrowsError(try BeModWasmRuntimeSession(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            bridge: bridge,
            isolationStore: store
        ))
        XCTAssertEqual(bridge.calls, 0)
    }
}
