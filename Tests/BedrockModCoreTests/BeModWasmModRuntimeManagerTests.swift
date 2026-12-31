import Foundation
import XCTest
@testable import BedrockModCore

private final class ManagerFakeBridge: BeModWasmRuntimeBridge, @unchecked Sendable {
    var trapTick = false
    var missingExports = Set<String>()
    var onCreate: (() -> Void)?
    var nextHandle: UInt64 = 1
    var destroyedHandles = Set<UInt64>()
    var blockNextCall = false
    let callEntered = DispatchSemaphore(value: 0)
    let releaseCall = DispatchSemaphore(value: 0)

    func abiVersion() -> UInt32 { 3 }
    func create(module: Data, fuelPerCall: UInt64, hostAPIMask: UInt64, memoryLimitBytes: Int) -> (status: Int32, handle: UInt64) {
        onCreate?()
        let handle = nextHandle
        nextHandle += 1
        return (0, handle)
    }
    func call(handle: UInt64, exportName: String) -> (status: Int32, trapCode: UInt32) {
        if blockNextCall {
            callEntered.signal()
            _ = releaseCall.wait(timeout: .now() + 5)
            blockNextCall = false
        }
        if missingExports.contains(exportName) { return (11, 0) }
        if trapTick && exportName == "on_tick" { return (7, 1) }
        return (0, 0)
    }
    func readLog(handle: UInt64, maximumBytes: Int) -> (status: Int32, data: Data) { (9, Data()) }
    func setGameSnapshot(handle: UInt64, data: Data) -> Int32 { 0 }
    func cancel(handle: UInt64) -> Int32 { 0 }
    func destroy(handle: UInt64) -> Int32 { destroyedHandles.insert(handle); return 0 }
}

final class BeModWasmModRuntimeManagerTests: XCTestCase {
    private func makeStore() throws -> (BeModRuntimeIsolationStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModRuntimeManager-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return (BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json")), root)
    }

    private func makeGate(in root: URL) -> BeModHostStartupRecoveryGate {
        let healthStore = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        return BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: healthStore),
            restorePrevious: { _ in }
        )
    }

    func testManagerOwnsOneSessionPerMODAndStopsCleanly() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.manager", packageVersion: "1.0.0",
            packageDigest: String(repeating: "a", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(bridge: bridge, isolationStore: store, startupRecoveryGate: makeGate(in: root))
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)
        XCTAssertEqual(manager.activeMODIDs, [identity.id])
        XCTAssertThrowsError(try manager.start(module: Data([0, 97, 115, 109]), identity: identity))
        try manager.stop(modID: identity.id)
        XCTAssertTrue(manager.activeMODIDs.isEmpty)
        XCTAssertFalse(manager.stopIfRunning(modID: identity.id), "Repeated coordinated teardown must be idempotent.")
        XCTAssertEqual(try store.record(for: identity)?.observedState, .ready)
    }

    func testStopWaitsForInFlightGuestCallBeforeDestroyingSession() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.stop-race", packageVersion: "1.0.0",
            packageDigest: String(repeating: "9", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: store,
            startupRecoveryGate: makeGate(in: root)
        )
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)
        // Arm the gate only after startup so an optional on_start export cannot
        // consume the single blocked call intended for the concurrent invoke.
        bridge.blockNextCall = true

        let invokeFinished = DispatchSemaphore(value: 0)
        let stopStarted = DispatchSemaphore(value: 0)
        let stopFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? manager.invoke(modID: identity.id, exportName: "on_tick")
            invokeFinished.signal()
        }
        XCTAssertEqual(bridge.callEntered.wait(timeout: .now() + 2), .success)

        DispatchQueue.global(qos: .userInitiated).async {
            stopStarted.signal()
            _ = manager.stopIfRunning(modID: identity.id)
            stopFinished.signal()
        }
        XCTAssertEqual(stopStarted.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(
            stopFinished.wait(timeout: .now() + .milliseconds(100)),
            .timedOut,
            "Teardown must not destroy the native handle while a guest export is executing."
        )

        bridge.releaseCall.signal()
        XCTAssertEqual(invokeFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(stopFinished.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(manager.activeMODIDs.isEmpty)
        XCTAssertTrue(bridge.destroyedHandles.contains(1))
    }

    func testStopAllSerializesNewStartsUntilInFlightExportAndTeardownFinish() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let oldIdentity = try BeModRuntimeIdentity(
            id: "org.example.stop-all-old", packageVersion: "1.0.0",
            packageDigest: String(repeating: "a", count: 64), runtimeABI: 3
        )
        let newIdentity = try BeModRuntimeIdentity(
            id: "org.example.stop-all-new", packageVersion: "1.0.0",
            packageDigest: String(repeating: "b", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: oldIdentity)
        try store.setDesiredEnabled(true, for: newIdentity)
        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: store,
            startupRecoveryGate: makeGate(in: root)
        )
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: oldIdentity)
        bridge.blockNextCall = true

        let invokeFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? manager.invoke(modID: oldIdentity.id, exportName: "on_tick")
            invokeFinished.signal()
        }
        XCTAssertEqual(bridge.callEntered.wait(timeout: .now() + 2), .success)

        let stopStarted = DispatchSemaphore(value: 0)
        let stopFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            stopStarted.signal()
            manager.stopAll()
            stopFinished.signal()
        }
        XCTAssertEqual(stopStarted.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(stopFinished.wait(timeout: .now() + .milliseconds(100)), .timedOut)

        // Probe a manager API that also needs the lifecycle lock. Its blocking
        // confirms stopAll has entered teardown while retaining that lock.
        let probeStarted = DispatchSemaphore(value: 0)
        let probeFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            probeStarted.signal()
            _ = manager.activeMODIDs
            probeFinished.signal()
        }
        XCTAssertEqual(probeStarted.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(probeFinished.wait(timeout: .now() + .milliseconds(100)), .timedOut)

        let startStarted = DispatchSemaphore(value: 0)
        let startFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            startStarted.signal()
            _ = try? manager.start(module: Data([0, 97, 115, 109]), identity: newIdentity)
            startFinished.signal()
        }
        XCTAssertEqual(startStarted.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(
            startFinished.wait(timeout: .now() + .milliseconds(100)),
            .timedOut,
            "A new session must not start while stopAll is waiting for an in-flight export and destroying old sessions."
        )

        bridge.releaseCall.signal()
        XCTAssertEqual(invokeFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(stopFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(probeFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(startFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(manager.activeMODIDs, [newIdentity.id])
        XCTAssertTrue(bridge.destroyedHandles.contains(1))
        manager.stopAll()
    }

    func testReplacementStartWaitsUntilPreviousSessionIsDestroyed() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.stop-start-race", packageVersion: "1.0.0",
            packageDigest: String(repeating: "8", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: store,
            startupRecoveryGate: makeGate(in: root)
        )
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)
        bridge.blockNextCall = true

        let invokeFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? manager.invoke(modID: identity.id, exportName: "on_tick")
            invokeFinished.signal()
        }
        XCTAssertEqual(bridge.callEntered.wait(timeout: .now() + 2), .success)

        let stopStarted = DispatchSemaphore(value: 0)
        let stopFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            stopStarted.signal()
            _ = manager.stopIfRunning(modID: identity.id)
            stopFinished.signal()
        }
        XCTAssertEqual(stopStarted.wait(timeout: .now() + 2), .success)

        let replacementStarted = DispatchSemaphore(value: 0)
        let replacementFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            replacementStarted.signal()
            _ = try? manager.start(module: Data([0, 97, 115, 109]), identity: identity)
            replacementFinished.signal()
        }
        XCTAssertEqual(replacementStarted.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(
            replacementFinished.wait(timeout: .now() + .milliseconds(100)),
            .timedOut,
            "A replacement session must not be admitted while the prior native handle is still stopping."
        )

        bridge.releaseCall.signal()
        XCTAssertEqual(invokeFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(stopFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(replacementFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(manager.activeMODIDs, [identity.id])
        XCTAssertTrue(bridge.destroyedHandles.contains(1))
        XCTAssertFalse(bridge.destroyedHandles.contains(2))
    }

    func testStoppingUpdatedLiveSessionPreservesNextLaunchActivation() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.updated-session", packageVersion: "2.0.0",
            packageDigest: String(repeating: "7", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: store,
            startupRecoveryGate: makeGate(in: root)
        )
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)

        let packageStore = InstallableModPackageStore(rootURL: root.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: root.appendingPathComponent("activation.json"))
        let permissionStore = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        let selected = InstallableModPackageReference(modID: identity.id, version: identity.packageVersion)
        _ = try activationStore.replaceEnabledPackages([selected])
        let coordinator = BeModInstallableWasmRuntimeCoordinator(
            packageStore: packageStore,
            activationStore: activationStore,
            isolationStore: store,
            runtimeManager: manager,
            permissionStore: permissionStore,
            minecraftVersion: "1.26.71"
        )

        try coordinator.stopLiveSessionPreservingActivation(modID: identity.id)

        XCTAssertTrue(manager.activeMODIDs.isEmpty)
        XCTAssertEqual(try activationStore.load().enabledPackages, [selected])
        XCTAssertFalse(try store.record(for: identity)?.desiredEnabled ?? true)
    }

    func testCoordinatorRevokeStopsLiveSessionWhenPermissionStoreWriteFails() throws {
        let (isolation, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.revoke-write-failure", packageVersion: "1.0.0",
            packageDigest: String(repeating: "6", count: 64), runtimeABI: 3
        )
        try isolation.setDesiredEnabled(true, for: identity)
        let permissionsURL = root.appendingPathComponent("permissions.json")
        let permissions = ModPermissionStore(fileURL: permissionsURL)
        try permissions.grant(ModPermissionID.gameSnapshotRead, to: identity.id)
        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: isolation, permissionStore: permissions,
            startupRecoveryGate: makeGate(in: root)
        )
        let snapshotAPI = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        _ = try manager.start(
            module: Data([0, 97, 115, 109]), identity: identity,
            apiRequirements: [snapshotAPI]
        )

        let packageStore = InstallableModPackageStore(rootURL: root.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: root.appendingPathComponent("activation.json"))
        _ = try activationStore.replaceEnabledPackages([
            InstallableModPackageReference(modID: identity.id, version: identity.packageVersion)
        ])
        try FileManager.default.removeItem(at: permissionsURL)
        try FileManager.default.createDirectory(at: permissionsURL, withIntermediateDirectories: false)

        let coordinator = BeModInstallableWasmRuntimeCoordinator(
            packageStore: packageStore,
            activationStore: activationStore,
            isolationStore: isolation,
            runtimeManager: manager,
            permissionStore: permissions,
            minecraftVersion: "1.26.71"
        )
        XCTAssertThrowsError(try coordinator.revokePermission(ModPermissionID.gameSnapshotRead, from: identity.id))
        XCTAssertTrue(manager.activeMODIDs.isEmpty)
        XCTAssertTrue(bridge.destroyedHandles.contains(1))
        XCTAssertTrue(try activationStore.load().enabledPackages.isEmpty)
        XCTAssertFalse(try isolation.record(for: identity)?.desiredEnabled ?? true)
    }

    func testCancelledPackageStartupReturnsBeforePackageStoreAccess() throws {
        let (isolation, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let invalidPackageRoot = root.appendingPathComponent("Packages", isDirectory: true)
        try Data([1]).write(to: invalidPackageRoot)
        let packageStore = InstallableModPackageStore(rootURL: invalidPackageRoot)
        let activationStore = InstallableModPackageActivationStore(fileURL: root.appendingPathComponent("activation.json"))
        let permissionStore = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        let manager = BeModWasmModRuntimeManager(
            bridge: ManagerFakeBridge(),
            isolationStore: isolation,
            startupRecoveryGate: makeGate(in: root)
        )
        let coordinator = BeModInstallableWasmRuntimeCoordinator(
            packageStore: packageStore,
            activationStore: activationStore,
            isolationStore: isolation,
            runtimeManager: manager,
            permissionStore: permissionStore,
            minecraftVersion: "1.26.71"
        )

        XCTAssertTrue(try coordinator.startEnabledPackages(shouldContinue: { false }).isEmpty)
        XCTAssertTrue(manager.activeMODIDs.isEmpty)
    }

    func testManagerRecoversInterruptedRunningRecordBeforeFirstStart() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.interrupted-start", packageVersion: "1.0.0",
            packageDigest: String(repeating: "8", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        try store.markRunning(identity) // persisted by the previous process before it crashed

        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: store,
            startupRecoveryGate: makeGate(in: root)
        )
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)
        XCTAssertEqual(try store.record(for: identity)?.observedState, .running)
        XCTAssertEqual(manager.activeMODIDs, [identity.id])

        XCTAssertTrue(manager.stopIfRunning(modID: identity.id))
        XCTAssertEqual(try store.record(for: identity)?.observedState, .ready)
    }

    func testManagerEnforcesConfiguredInstanceLimitAndReleasesSlotOnStop() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try BeModRuntimeIdentity(
            id: "org.example.first", packageVersion: "1.0.0",
            packageDigest: String(repeating: "d", count: 64), runtimeABI: 3
        )
        let second = try BeModRuntimeIdentity(
            id: "org.example.second", packageVersion: "1.0.0",
            packageDigest: String(repeating: "e", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: first)
        try store.setDesiredEnabled(true, for: second)
        let bridge = ManagerFakeBridge()
        let policy = try BeModWasmExecutionPolicy(maximumInstances: 1)
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: store,
            startupRecoveryGate: makeGate(in: root), policy: policy
        )

        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: first)
        XCTAssertThrowsError(try manager.start(module: Data([0, 97, 115, 109]), identity: second)) { error in
            XCTAssertEqual(error as? BeModWasmModRuntimeManagerError, .instanceLimitReached)
        }
        try manager.stop(modID: first.id)
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: second)
        try manager.stop(modID: second.id)
    }

    func testStartupRecoveryRunsBeforeAnyWasmInstanceCreation() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let healthStore = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        _ = try healthStore.begin(componentID: "bemod.host", previousVersion: "1.0.0", candidateVersion: "1.1.0")
        var restored = false
        let gate = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: healthStore),
            restorePrevious: { record in
                XCTAssertEqual(record.componentID, "bemod.host")
                restored = true
            }
        )
        let identity = try BeModRuntimeIdentity(
            id: "org.example.manager", packageVersion: "1.0.0",
            packageDigest: String(repeating: "c", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = ManagerFakeBridge()
        bridge.onCreate = { XCTAssertTrue(restored) }
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge,
            isolationStore: store,
            startupRecoveryGate: gate
        )
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)
        XCTAssertTrue(gate.isOpen)
        try manager.stop(modID: identity.id)
    }

    func testMissingOptionalLifecycleExportDoesNotQuarantineMOD() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.optional", packageVersion: "1.0.0",
            packageDigest: String(repeating: "f", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = ManagerFakeBridge()
        bridge.missingExports.insert("bemod_on_tick")
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge,
            isolationStore: store,
            startupRecoveryGate: makeGate(in: root)
        )
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)
        XCTAssertNil(try manager.invokeIfPresent(modID: identity.id, exportName: "bemod_on_tick"))
        XCTAssertEqual(manager.activeMODIDs, [identity.id])
        XCTAssertEqual(try store.record(for: identity)?.observedState, .running)
        try manager.stop(modID: identity.id)
    }

    func testManagerPrunesAndDestroysAQuarantinedSession() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.manager", packageVersion: "1.0.0",
            packageDigest: String(repeating: "b", count: 64), runtimeABI: 3
        )
        try store.setDesiredEnabled(true, for: identity)
        let bridge = ManagerFakeBridge()
        bridge.trapTick = true
        let manager = BeModWasmModRuntimeManager(bridge: bridge, isolationStore: store, startupRecoveryGate: makeGate(in: root))
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity)
        for _ in 0..<3 { XCTAssertThrowsError(try manager.invoke(modID: identity.id, exportName: "on_tick")) }
        XCTAssertTrue(manager.activeMODIDs.isEmpty)
        XCTAssertEqual(bridge.destroyedHandles, [1])
        XCTAssertEqual(try store.record(for: identity)?.observedState, .quarantined)
    }

    func testPermissionRevocationWaitsForInFlightGuestEventBeforeDestroyingSession() throws {
        let (isolation, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try BeModRuntimeIdentity(
            id: "org.example.revoke-event-race", packageVersion: "1.0.0",
            packageDigest: String(repeating: "b", count: 64), runtimeABI: 3
        )
        try isolation.setDesiredEnabled(true, for: identity)
        let permissionURL = root.appendingPathComponent("permissions.json")
        let permissions = ModPermissionStore(fileURL: permissionURL)
        try permissions.grant(ModPermissionID.gameSnapshotRead, to: identity.id)
        let bridge = ManagerFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: isolation, permissionStore: permissions,
            startupRecoveryGate: makeGate(in: root)
        )
        let snapshotAPI = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        _ = try manager.start(
            module: Data([0, 97, 115, 109]), identity: identity,
            apiRequirements: [snapshotAPI]
        )
        let packageStore = InstallableModPackageStore(
            rootURL: root.appendingPathComponent("Packages", isDirectory: true)
        )
        let activationStore = InstallableModPackageActivationStore(
            fileURL: root.appendingPathComponent("activation.json")
        )
        _ = try activationStore.replaceEnabledPackages([
            InstallableModPackageReference(modID: identity.id, version: identity.packageVersion)
        ])
        let coordinator = BeModInstallableWasmRuntimeCoordinator(
            packageStore: packageStore, activationStore: activationStore,
            isolationStore: isolation, runtimeManager: manager,
            permissionStore: permissions, minecraftVersion: "1.26.71"
        )

        bridge.blockNextCall = true
        let eventFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? manager.invoke(modID: identity.id, exportName: "on_tick")
            eventFinished.signal()
        }
        XCTAssertEqual(bridge.callEntered.wait(timeout: .now() + 2), .success)

        let revokeFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            try? coordinator.revokePermission(ModPermissionID.gameSnapshotRead, from: identity.id)
            revokeFinished.signal()
        }
        XCTAssertEqual(
            revokeFinished.wait(timeout: .now() + .milliseconds(100)),
            .timedOut,
            "Revocation must wait for the in-flight guest event before reporting completion."
        )
        bridge.releaseCall.signal()
        XCTAssertEqual(eventFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(revokeFinished.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(manager.activeMODIDs.isEmpty)
        XCTAssertTrue(bridge.destroyedHandles.contains(1))
        XCTAssertThrowsError(try permissions.authorize([ModPermissionID.gameSnapshotRead], for: identity.id))
        XCTAssertFalse(try activationStore.isEnabled(modID: identity.id, version: identity.packageVersion))
    }

}
