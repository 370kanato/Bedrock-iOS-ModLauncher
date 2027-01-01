import Foundation
import XCTest
@testable import BedrockModCore

private final class LockedSampleCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

private final class LockedErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedError: Error?
    func set(_ error: Error) { lock.lock(); storedError = error; lock.unlock() }
    var value: Error? { lock.lock(); defer { lock.unlock() }; return storedError }
}

private final class EventDispatcherFakeBridge: BeModWasmRuntimeBridge, @unchecked Sendable {
    private let lock = NSLock()
    private var storedSnapshot = Data()
    private var storedExports: [String] = []
    private let tickExpectation: XCTestExpectation?
    private var didFulfillTickExpectation = false
    private var didBlockTickCall = false
    var blockTickCall = false
    let tickCallEntered = DispatchSemaphore(value: 0)
    let releaseTickCall = DispatchSemaphore(value: 0)

    init(tickExpectation: XCTestExpectation? = nil) { self.tickExpectation = tickExpectation }
    var snapshot: Data { lock.lock(); defer { lock.unlock() }; return storedSnapshot }
    var exports: [String] { lock.lock(); defer { lock.unlock() }; return storedExports }

    func abiVersion() -> UInt32 { 3 }
    func create(module: Data, fuelPerCall: UInt64, hostAPIMask: UInt64, memoryLimitBytes: Int) -> (status: Int32, handle: UInt64) { (0, 1) }
    func call(handle: UInt64, exportName: String) -> (status: Int32, trapCode: UInt32) {
        lock.lock()
        storedExports.append(exportName)
        let shouldFulfillTickExpectation =
            exportName == "bemod_on_tick" && tickExpectation != nil && !didFulfillTickExpectation
        if shouldFulfillTickExpectation { didFulfillTickExpectation = true }
        // Block exactly one guest tick. A later queued tick must never consume
        // the test's single release signal and strand the serial dispatcher.
        let shouldBlockTickCall =
            exportName == "bemod_on_tick" && blockTickCall && !didBlockTickCall
        if shouldBlockTickCall { didBlockTickCall = true }
        lock.unlock()
        if exportName == "bemod_on_tick" {
            if shouldBlockTickCall {
                tickCallEntered.signal()
                // The test owns this gate and releases it with defer. Do not
                // use a wall-clock timeout: sanitizer instrumentation can delay
                // the permission-store assertions long enough to release the
                // guest call before the test verifies revocation is still waiting.
                releaseTickCall.wait()
            }
            if shouldFulfillTickExpectation { tickExpectation?.fulfill() }
        }
        return (0, 0)
    }
    func readLog(handle: UInt64, maximumBytes: Int) -> (status: Int32, data: Data) { (9, Data()) }
    func setGameSnapshot(handle: UInt64, data: Data) -> Int32 {
        lock.lock()
        storedSnapshot = data
        lock.unlock()
        return 0
    }
    func cancel(handle: UInt64) -> Int32 { 0 }
    func destroy(handle: UInt64) -> Int32 { 0 }
}

private final class EventDispatcherFakeAdapter: BeModGameAdapter, @unchecked Sendable {
    let evidence: BeModGameAdapterEvidence
    let capabilities: Set<BeModGameAdapterCapability> = [.gameTick, .renderFrame, .playerRead, .worldRead, .entityRead]
    let contract = BeModGameAdapterContract(
        tickCallbackThread: .game,
        renderCallbackThread: .render,
        callbacksMayReenter: false,
        callbacksMayBlock: false,
        snapshotReadsAreBounded: true,
        teardownWaitsForCallbacks: true,
        objectHandlesAreGenerationChecked: true
    )
    private let lock = NSLock()
    private var tickHandler: (@Sendable (BeModGameTickContext) -> Void)?
    private var renderHandler: (@Sendable (BeModRenderFrameContext) -> Void)?
    var throwAfterInstallingTickHandler = false
    var throwAfterInstallingRenderHandler = false
    var throwWhenClearingTickHandler = false
    var throwWhenClearingRenderHandler = false
    let deactivationFinished = DispatchSemaphore(value: 0)
    var hasTickHandler: Bool { lock.lock(); defer { lock.unlock() }; return tickHandler != nil }
    var hasRenderHandler: Bool { lock.lock(); defer { lock.unlock() }; return renderHandler != nil }

    init(evidence: BeModGameAdapterEvidence) { self.evidence = evidence }
    func activate() throws {}
    func deactivate() { lock.lock(); tickHandler = nil; renderHandler = nil; lock.unlock(); deactivationFinished.signal() }
    func setTickHandler(_ handler: (@Sendable (BeModGameTickContext) -> Void)?) throws {
        lock.lock()
        let rejectClear = handler == nil && throwWhenClearingTickHandler
        if !rejectClear { tickHandler = handler }
        let shouldThrow = (handler != nil && throwAfterInstallingTickHandler) || rejectClear
        lock.unlock()
        if shouldThrow { throw NSError(domain: "EventDispatcherFakeAdapter", code: 1) }
    }
    func setRenderFrameHandler(_ handler: (@Sendable (BeModRenderFrameContext) -> Void)?) throws {
        lock.lock()
        let rejectClear = handler == nil && throwWhenClearingRenderHandler
        if !rejectClear { renderHandler = handler }
        let shouldThrow = (handler != nil && throwAfterInstallingRenderHandler) || rejectClear
        lock.unlock()
        if shouldThrow { throw NSError(domain: "EventDispatcherFakeAdapter", code: 2) }
    }
    func readPlayerSnapshot() throws -> BeModPlayerSnapshot? {
        BeModPlayerSnapshot(
            handle: BeModGameObjectHandle(slot: 1, generation: 4),
            position: BeModVector3(x: 1, y: 64, z: 2),
            rotation: BeModVector3(x: 0, y: 90, z: 0),
            health: 20,
            isAlive: true
        )
    }
    func readWorldSnapshot() throws -> BeModWorldSnapshot? {
        BeModWorldSnapshot(generation: 4, dimensionIdentifier: "minecraft:overworld", gameTime: 900)
    }
    func readEntitySnapshots(maximumCount: Int) throws -> [BeModEntitySnapshot] {
        [BeModEntitySnapshot(
            handle: BeModGameObjectHandle(slot: 2, generation: 4),
            typeIdentifier: "minecraft:zombie",
            position: BeModVector3(x: 3, y: 64, z: 5),
            isAlive: true
        )]
    }
    func emitTick() {
        lock.lock()
        let handler = tickHandler
        lock.unlock()
        handler?(BeModGameTickContext(tickIndex: 12, deltaSeconds: 0.05, worldGeneration: 4))
    }
}

final class BeModGameEventDispatcherTests: XCTestCase {
    func testPartialTickAndRenderRegistrationFailuresAreRolledBack() throws {
        for failingStage in ["tick", "render"] {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("BeModDispatcherRollback-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }

            let fingerprint = BeModGameBuildFingerprint(
                bundleIdentifier: "com.mojang.minecraftpe", shortVersion: "1.26.71.01",
                buildVersion: "1267101", minimumOSVersion: "15.0", architectures: ["arm64"],
                arm64BuildUUIDs: ["12345678-1234-1234-1234-1234567890AB"],
                executableSHA256: String(repeating: "a", count: 64)
            )
            let evidence = BeModGameAdapterEvidence(
                adapterVersion: "1.0.0", fingerprint: fingerprint,
                textSegmentSHA256: String(repeating: "a", count: 64),
                symbolEvidenceSHA256: String(repeating: "b", count: 64),
                layoutEvidenceSHA256: String(repeating: "c", count: 64),
                threadContractID: "thread.contract", lifetimeContractID: "lifetime.contract",
                reversibleTransactionTestID: "transaction.test",
                positiveCompatibilityTestID: "compat.positive",
                negativeCompatibilityTestID: "compat.negative"
            )
            let adapter = EventDispatcherFakeAdapter(evidence: evidence)
            adapter.throwAfterInstallingTickHandler = failingStage == "tick"
            adapter.throwAfterInstallingRenderHandler = failingStage == "render"
            let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
            try registry.register(adapter, for: fingerprint)
            try registry.activate(for: fingerprint)

            let isolation = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
            let permissions = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
            let health = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
            let recovery = BeModHostStartupRecoveryGate(
                coordinator: BeModUpdateHealthCoordinator(store: health), restorePrevious: { _ in }
            )
            let bridge = EventDispatcherFakeBridge()
            let manager = BeModWasmModRuntimeManager(
                bridge: bridge, isolationStore: isolation, permissionStore: permissions,
                startupRecoveryGate: recovery
            )
            let dispatcher = BeModGameEventDispatcher(adapterRegistry: registry, runtimeManager: manager)

            XCTAssertThrowsError(try dispatcher.activate(), "Expected the \(failingStage) setter to fail after installation")
            XCTAssertFalse(adapter.hasTickHandler, "Tick handler must be removed after \(failingStage) failure")
            XCTAssertFalse(adapter.hasRenderHandler, "Render handler must be removed after \(failingStage) failure")
            registry.deactivate()
            manager.stopAll()
        }
    }

    func testFailedHandlerUnregistrationForcesAdapterTeardown() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModDispatcherUnregisterFailure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let fingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe", shortVersion: "1.26.71",
            buildVersion: "1.26.71.01", minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["12345678-1234-1234-1234-1234567890AB"],
            executableSHA256: String(repeating: "a", count: 64)
        )
        let evidence = BeModGameAdapterEvidence(
            adapterVersion: "1.0.0", fingerprint: fingerprint,
            textSegmentSHA256: String(repeating: "a", count: 64),
            symbolEvidenceSHA256: String(repeating: "b", count: 64),
            layoutEvidenceSHA256: String(repeating: "c", count: 64),
            threadContractID: "thread.contract", lifetimeContractID: "lifetime.contract",
            reversibleTransactionTestID: "transaction.test",
            positiveCompatibilityTestID: "compat.positive",
            negativeCompatibilityTestID: "compat.negative"
        )
        let adapter = EventDispatcherFakeAdapter(evidence: evidence)
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        try registry.activate(for: fingerprint)
        let isolation = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let health = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        let recovery = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: health), restorePrevious: { _ in }
        )
        let bridge = EventDispatcherFakeBridge()
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: isolation, startupRecoveryGate: recovery
        )
        let dispatcher = BeModGameEventDispatcher(adapterRegistry: registry, runtimeManager: manager)
        try dispatcher.activate()
        XCTAssertTrue(adapter.hasTickHandler)
        XCTAssertTrue(adapter.hasRenderHandler)

        adapter.throwWhenClearingTickHandler = true
        dispatcher.deactivate()
        XCTAssertEqual(adapter.deactivationFinished.wait(timeout: .now() + 2), .success)

        XCTAssertFalse(adapter.hasTickHandler)
        XCTAssertFalse(adapter.hasRenderHandler)
        XCTAssertTrue(registry.activeCapabilities.isEmpty)
        manager.stopAll()
    }

    func testEventOnlyMODSkipsSnapshotEncodingAndMemorySampling() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModEventOnly-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let fingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe", shortVersion: "1.26.71.01",
            buildVersion: "1267101", minimumOSVersion: "15.0", architectures: ["arm64"],
            arm64BuildUUIDs: ["12345678-1234-1234-1234-1234567890AB"],
            executableSHA256: String(repeating: "a", count: 64)
        )
        let evidence = BeModGameAdapterEvidence(
            adapterVersion: "1.0.0", fingerprint: fingerprint,
            textSegmentSHA256: String(repeating: "a", count: 64),
            symbolEvidenceSHA256: String(repeating: "b", count: 64),
            layoutEvidenceSHA256: String(repeating: "c", count: 64),
            threadContractID: "thread.contract", lifetimeContractID: "lifetime.contract",
            reversibleTransactionTestID: "transaction.test",
            positiveCompatibilityTestID: "compat.positive",
            negativeCompatibilityTestID: "compat.negative"
        )
        let adapter = EventDispatcherFakeAdapter(evidence: evidence)
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        try registry.activate(for: fingerprint)

        let isolation = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let permissions = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        let health = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        let recovery = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: health), restorePrevious: { _ in }
        )
        let tickExpectation = expectation(description: "event-only MOD receives tick")
        let bridge = EventDispatcherFakeBridge(tickExpectation: tickExpectation)
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: isolation, permissionStore: permissions,
            startupRecoveryGate: recovery
        )
        let identity = try BeModRuntimeIdentity(
            id: "org.example.event-only", packageVersion: "1.0.0",
            packageDigest: String(repeating: "6", count: 64), runtimeABI: 3
        )
        try isolation.setDesiredEnabled(true, for: identity)
        let eventsAPI = try BeModWasmAPIRequirement(id: "bemod.game.events", version: "1.0.0")
        _ = try manager.start(module: Data([0, 97, 115, 109]), identity: identity, apiRequirements: [eventsAPI])

        let memorySamples = LockedSampleCounter()
        let dispatcher = BeModGameEventDispatcher(
            adapterRegistry: registry, runtimeManager: manager,
            processMemoryFootprintProvider: { memorySamples.increment(); return 123 }
        )
        try dispatcher.activate()
        adapter.emitTick()
        wait(for: [tickExpectation], timeout: 3)
        XCTAssertEqual(memorySamples.value, 0)
        XCTAssertTrue(bridge.exports.contains("bemod_on_tick"))
        dispatcher.deactivate()
        registry.deactivate()
        manager.stopAll()
    }

    func testPermissionRevocationStopsInFlightEventDeliveryBeforeReturning() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModRevokeEventRace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let fingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe", shortVersion: "1.26.71",
            buildVersion: "1.26.71.01", minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["12345678-1234-1234-1234-1234567890AB"],
            executableSHA256: String(repeating: "a", count: 64)
        )
        let evidence = BeModGameAdapterEvidence(
            adapterVersion: "1.0.0", fingerprint: fingerprint,
            textSegmentSHA256: String(repeating: "a", count: 64),
            symbolEvidenceSHA256: String(repeating: "b", count: 64),
            layoutEvidenceSHA256: String(repeating: "c", count: 64),
            threadContractID: "thread.contract", lifetimeContractID: "lifetime.contract",
            reversibleTransactionTestID: "transaction.test",
            positiveCompatibilityTestID: "compat.positive",
            negativeCompatibilityTestID: "compat.negative"
        )
        let adapter = EventDispatcherFakeAdapter(evidence: evidence)
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        try registry.activate(for: fingerprint)

        let isolation = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let permissions = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        let packageStore = InstallableModPackageStore(rootURL: root.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: root.appendingPathComponent("activation.json"))
        let health = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        let recovery = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: health), restorePrevious: { _ in }
        )
        let identity = try BeModRuntimeIdentity(
            id: "org.example.revoke-race", packageVersion: "1.0.0",
            packageDigest: String(repeating: "f", count: 64), runtimeABI: 3
        )
        try isolation.setDesiredEnabled(true, for: identity)
        try permissions.grant(ModPermissionID.gameSnapshotRead, to: identity.id)
        let callbackExpectation = expectation(description: "in-flight guest tick completes")
        let bridge = EventDispatcherFakeBridge(tickExpectation: callbackExpectation)
        bridge.blockTickCall = true
        // Ensure early assertion failures cannot leave the worker queue blocked.
        defer { bridge.releaseTickCall.signal() }
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge, isolationStore: isolation, permissionStore: permissions,
            startupRecoveryGate: recovery
        )
        let snapshotAPI = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        let eventsAPI = try BeModWasmAPIRequirement(id: "bemod.game.events", version: "1.0.0")
        _ = try manager.start(
            module: Data([0, 97, 115, 109]), identity: identity,
            apiRequirements: [snapshotAPI, eventsAPI]
        )
        let coordinator = BeModInstallableWasmRuntimeCoordinator(
            packageStore: packageStore,
            activationStore: activationStore,
            isolationStore: isolation,
            runtimeManager: manager,
            permissionStore: permissions,
            minecraftVersion: "1.26.71"
        )
        _ = try activationStore.replaceEnabledPackages([
            InstallableModPackageReference(modID: identity.id, version: identity.packageVersion)
        ])
        let dispatcher = BeModGameEventDispatcher(adapterRegistry: registry, runtimeManager: manager)
        try dispatcher.activate()

        adapter.emitTick()
        XCTAssertEqual(bridge.tickCallEntered.wait(timeout: .now() + 2), .success)
        // Queue another accepted host event behind the blocked guest export.
        // After revocation tears the session down, this stale queued event must
        // drain without invoking the revoked MOD.
        adapter.emitTick()

        // Exercise the production coordinator: it persists the deny/deactivation,
        // then blocks on session teardown until the already-running guest tick exits.
        let revokeFinished = DispatchSemaphore(value: 0)
        let revokeError = LockedErrorBox()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try coordinator.revokePermission(ModPermissionID.gameSnapshotRead, from: identity.id)
            } catch {
                revokeError.set(error)
            }
            revokeFinished.signal()
        }
        // Synchronize on the durable permission denial, which is written only
        // after the coordinator closes session admission. A fixed sleep here is
        // insufficient: the revocation worker may simply not have been scheduled.
        let permissionRevocationDeadline = Date().addingTimeInterval(2)
        var permissionWasRevoked = false
        while Date() < permissionRevocationDeadline {
            do {
                try permissions.authorize([ModPermissionID.gameSnapshotRead], for: identity.id)
            } catch {
                permissionWasRevoked = true
                break
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertTrue(permissionWasRevoked, "Revocation must persist permission denial before the in-flight guest call is released.")
        XCTAssertEqual(
            revokeFinished.wait(timeout: .now()),
            .timedOut,
            "Revocation must not report completion while a previously accepted guest event is still running."
        )

        bridge.releaseTickCall.signal()
        wait(for: [callbackExpectation], timeout: 2)
        XCTAssertEqual(revokeFinished.wait(timeout: .now() + 2), .success)
        XCTAssertNil(revokeError.value)
        XCTAssertThrowsError(try permissions.authorize([ModPermissionID.gameSnapshotRead], for: identity.id))
        XCTAssertFalse(manager.activeMODIDs.contains(identity.id))
        XCTAssertFalse(manager.gameSnapshotMODIDs.contains(identity.id),
                       "Revocation must remove the MOD from future game-snapshot delivery.")
        XCTAssertFalse(manager.gameEventMODIDs.contains(identity.id),
                       "Revocation must remove the MOD from future game-event delivery.")
        XCTAssertFalse(bridge.exports.contains("bemod_on_stop"), "Revocation must not execute another guest export.")
        XCTAssertTrue(try activationStore.load().enabledPackages.isEmpty)
        XCTAssertFalse(try isolation.record(for: identity)?.desiredEnabled ?? true)

        // A later host tick must not rediscover or deliver to the revoked session.
        adapter.emitTick()
        let drained = DispatchSemaphore(value: 0)
        dispatcher.stopAllAfterPendingEvents(completion: { drained.signal() })
        XCTAssertEqual(drained.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(bridge.exports.filter { $0 == "bemod_on_tick" }.count, 1)

        dispatcher.deactivate()
        registry.deactivate()
        manager.stopAll()
    }

    func testVerifiedTickSnapshotReachesPermissionedWasmCallback() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModGameEventDispatcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let fingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.71.01",
            buildVersion: "1267101",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["12345678-1234-1234-1234-1234567890AB"],
            executableSHA256: String(repeating: "a", count: 64)
        )
        let evidence = BeModGameAdapterEvidence(
            adapterVersion: "1.0.0",
            fingerprint: fingerprint,
            textSegmentSHA256: String(repeating: "a", count: 64),
            symbolEvidenceSHA256: String(repeating: "b", count: 64),
            layoutEvidenceSHA256: String(repeating: "c", count: 64),
            threadContractID: "thread.contract",
            lifetimeContractID: "lifetime.contract",
            reversibleTransactionTestID: "transaction.test",
            positiveCompatibilityTestID: "compat.positive",
            negativeCompatibilityTestID: "compat.negative"
        )
        let adapter = EventDispatcherFakeAdapter(evidence: evidence)
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        try registry.activate(for: fingerprint)

        let isolationStore = BeModRuntimeIsolationStore(fileURL: root.appendingPathComponent("runtime.json"))
        let permissionStore = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        let identity = try BeModRuntimeIdentity(
            id: "org.example.snapshot",
            packageVersion: "1.0.0",
            packageDigest: String(repeating: "d", count: 64),
            runtimeABI: 3
        )
        try isolationStore.setDesiredEnabled(true, for: identity)
        try permissionStore.grant(ModPermissionID.gameSnapshotRead, to: identity.id)

        let healthStore = BeModUpdateHealthStore(fileURL: root.appendingPathComponent("health.json"))
        let recoveryGate = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: healthStore),
            restorePrevious: { _ in }
        )
        let expectation = expectation(description: "WASM tick callback")
        let bridge = EventDispatcherFakeBridge(tickExpectation: expectation)
        let manager = BeModWasmModRuntimeManager(
            bridge: bridge,
            isolationStore: isolationStore,
            permissionStore: permissionStore,
            startupRecoveryGate: recoveryGate
        )
        let snapshotAPI = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        let eventsAPI = try BeModWasmAPIRequirement(id: "bemod.game.events", version: "1.0.0")
        _ = try manager.start(
            module: Data([0, 97, 115, 109]),
            identity: identity,
            apiRequirements: [snapshotAPI]
        )

        // A separate event-only MOD drives the callback expectation. The snapshot
        // MOD above intentionally does not declare bemod.game.events.
        let eventOnlyIdentity = try BeModRuntimeIdentity(
            id: "org.example.events-only",
            packageVersion: "1.0.0",
            packageDigest: String(repeating: "e", count: 64),
            runtimeABI: 3
        )
        try isolationStore.setDesiredEnabled(true, for: eventOnlyIdentity)
        _ = try manager.start(
            module: Data([0, 97, 115, 109]),
            identity: eventOnlyIdentity,
            apiRequirements: [eventsAPI]
        )

        let dispatcher = BeModGameEventDispatcher(adapterRegistry: registry, runtimeManager: manager, processMemoryFootprintProvider: { 12_345 })
        try dispatcher.activate()
        adapter.emitTick()
        wait(for: [expectation], timeout: 3)

        let json = String(decoding: bridge.snapshot, as: UTF8.self)
        XCTAssertTrue(json.contains("minecraft:overworld"))
        XCTAssertTrue(json.contains("minecraft:zombie"))
        XCTAssertTrue(json.contains("tickIndex"))
        XCTAssertTrue(json.contains("\"memoryFootprintBytes\":12345"))
        XCTAssertTrue(bridge.exports.contains("bemod_on_tick"))

        dispatcher.deactivate()
        registry.deactivate()
        manager.stopAll()
    }
}
