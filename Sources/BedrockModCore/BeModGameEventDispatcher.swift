import Foundation
import Dispatch

private struct BeModCapturedGameSnapshot: Sendable {
    let generation: UInt64
    let tick: BeModGameTickContext?
    let render: BeModRenderFrameContext?
    let player: BeModPlayerSnapshot?
    let world: BeModWorldSnapshot?
    let entities: [BeModEntitySnapshot]?
    let entitySnapshotTickIndex: UInt64?
    let fps: Double?
    let frameTimeMilliseconds: Double?
}

public struct BeModGameSnapshotPayload: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let event: String
    public let tick: BeModGameTickContext?
    public let renderFrame: BeModRenderFrameContext?
    public let player: BeModPlayerSnapshot?
    public let world: BeModWorldSnapshot?
    public let entities: [BeModEntitySnapshot]?
    public let gameVersion: String?
    public let executableFingerprint: String?
    public let activeMODCount: Int
    public let entitySnapshotCount: Int?
    public let entitySnapshotTickIndex: UInt64?
    public let fps: Double?
    public let frameTimeMilliseconds: Double?
    /// Public Darwin process physical footprint (Minecraft host process), not a
    /// fabricated estimate of guest MOD or Minecraft heap allocations.
    public let memoryFootprintBytes: UInt64?
    public let adapterStatus: String
}

/// Bridges verified adapter events to optional WASM lifecycle exports.
/// Guest execution and JSON encoding run on a serial worker queue; duplicate
/// pending tick/render events are coalesced. Player/world/entity values are
/// copied during the game-tick callback (never retained as engine pointers),
/// then exposed through the permission-gated bemod.game_snapshot import.
public final class BeModGameEventDispatcher: @unchecked Sendable {
    private let adapterRegistry: BeModGameAdapterRegistry
    private let runtimeManager: BeModWasmModRuntimeManager
    private let workQueue = DispatchQueue(label: "org.bedrockios.bemod.game-events", qos: .userInitiated)
    private let lifecycleLock = NSRecursiveLock()
    private let lock = NSLock()
    private let snapshotHandler: (@Sendable (BeModGameSnapshotPayload) -> Void)?
    private let gameVersion: String?
    private let executableFingerprint: String?
    private let processMemoryFootprintProvider: @Sendable () -> UInt64?
    private var lastRenderTimestamp: TimeInterval?
    private var lastTelemetryPublishTimestamp: TimeInterval?
    private var active = false
    private var deactivationPending = false
    private var generation: UInt64 = 0
    private var tickRegistered = false
    private var renderRegistered = false
    private var pendingEvents = Set<String>()
    private var pendingSnapshots: [String: BeModCapturedGameSnapshot] = [:]
    private var latestGameSnapshot: BeModCapturedGameSnapshot?
    private var cachedEntities: [BeModEntitySnapshot]?
    private var lastEntityRefreshTickIndex: UInt64?
    private var cachedEntityWorldGeneration: UInt64?

    public init(adapterRegistry: BeModGameAdapterRegistry, runtimeManager: BeModWasmModRuntimeManager,
                gameVersion: String? = nil, executableFingerprint: String? = nil,
                onSnapshot: (@Sendable (BeModGameSnapshotPayload) -> Void)? = nil,
                processMemoryFootprintProvider: @escaping @Sendable () -> UInt64? = {
                    BeModProcessMemoryMetrics.physicalFootprintBytes()
                }) {
        self.adapterRegistry = adapterRegistry
        self.runtimeManager = runtimeManager
        self.gameVersion = gameVersion
        self.executableFingerprint = executableFingerprint
        self.snapshotHandler = onSnapshot
        self.processMemoryFootprintProvider = processMemoryFootprintProvider
    }

    public func activate() throws {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lock.lock()
        if deactivationPending {
            lock.unlock()
            throw BeModGameAdapterRegistryError.transitionInProgress
        }
        if active {
            lock.unlock()
            return
        }
        generation &+= 1
        let activationGeneration = generation
        active = true
        lock.unlock()

        let capabilities = adapterRegistry.activeCapabilities
        guard capabilities.contains(.gameTick) || capabilities.contains(.renderFrame) else {
            lock.lock()
            active = false
            lock.unlock()
            throw BeModGameAdapterRegistryError.capabilityUnavailable(.gameTick)
        }

        do {
            if capabilities.contains(.gameTick) {
                // Mark the slot for cleanup before calling adapter-owned code.
                // A setter may install its callback and then throw; treating the
                // operation as registered ensures the catch path still attempts
                // an explicit nil-handler rollback.
                lock.lock()
                tickRegistered = true
                lock.unlock()
                try adapterRegistry.registerTickHandler { [weak self] context in
                    guard let self, self.isActive(generation: activationGeneration) else { return }
                    let needsSnapshot = self.snapshotHandler != nil || !self.runtimeManager.gameSnapshotMODIDs.isEmpty
                    let entitySnapshot: (entities: [BeModEntitySnapshot]?, tickIndex: UInt64?) = needsSnapshot ? self.cachedEntitySnapshot(at: context.tickIndex, worldGeneration: context.worldGeneration, generation: activationGeneration) : (nil, nil)
                    let snapshot = BeModCapturedGameSnapshot(
                        generation: activationGeneration,
                        tick: context,
                        render: nil,
                        player: needsSnapshot ? (try? self.adapterRegistry.playerSnapshot()) : nil,
                        world: needsSnapshot ? (try? self.adapterRegistry.worldSnapshot()) : nil,
                        entities: entitySnapshot.entities,
                        entitySnapshotTickIndex: entitySnapshot.tickIndex,
                        fps: nil,
                        frameTimeMilliseconds: nil
                    )
                    self.lock.lock()
                    guard self.active, self.generation == activationGeneration else {
                        self.lock.unlock()
                        return
                    }
                    self.latestGameSnapshot = snapshot
                    self.lock.unlock()
                    self.enqueue(exportName: "bemod_on_tick", snapshot: snapshot)
                }
            }
            if capabilities.contains(.renderFrame) {
                // See the tick registration above: setters are allowed to fail
                // after partial installation, so rollback must include this slot.
                lock.lock()
                renderRegistered = true
                lock.unlock()
                try adapterRegistry.registerRenderFrameHandler { [weak self] context in
                    guard let self, self.isActive(generation: activationGeneration) else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    self.lock.lock()
                    let previous = self.latestGameSnapshot
                    let frameTime = self.lastRenderTimestamp.map { (now - $0) * 1_000 }
                    self.lastRenderTimestamp = now
                    self.lock.unlock()
                    let validFrameTime = frameTime.flatMap { $0.isFinite && $0 > 0 && $0 <= 10_000 ? $0 : nil }
                    let snapshot = BeModCapturedGameSnapshot(
                        generation: activationGeneration,
                        tick: previous?.tick,
                        render: context,
                        player: previous?.player,
                        world: previous?.world,
                        entities: previous?.entities,
                        entitySnapshotTickIndex: previous?.entitySnapshotTickIndex,
                        fps: validFrameTime.map { 1_000 / $0 },
                        frameTimeMilliseconds: validFrameTime
                    )
                    self.enqueue(exportName: "bemod_on_render", snapshot: snapshot)
                }
            }
        } catch {
            deactivate()
            throw error
        }
    }

    /// Stops accepting events and unregisters adapter callbacks. Already-running
    /// guest calls are allowed to finish their bounded fuel slice.
    public func deactivate() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lock.lock()
        guard active || tickRegistered || renderRegistered else {
            lock.unlock()
            return
        }
        active = false
        generation &+= 1
        let removeTick = tickRegistered
        let removeRender = renderRegistered
        tickRegistered = false
        renderRegistered = false
        latestGameSnapshot = nil
        lastRenderTimestamp = nil
        lastTelemetryPublishTimestamp = nil
        cachedEntities = nil
        lastEntityRefreshTickIndex = nil
        cachedEntityWorldGeneration = nil
        pendingSnapshots.removeAll()
        pendingEvents.removeAll()
        lock.unlock()

        var handlerRemovalFailed = false
        if removeTick {
            do { try adapterRegistry.registerTickHandler(nil) }
            catch { handlerRemovalFailed = true }
        }
        if removeRender {
            do { try adapterRegistry.registerRenderFrameHandler(nil) }
            catch { handlerRemovalFailed = true }
        }
        if handlerRemovalFailed {
            // A setter may throw without removing the callback it previously
            // installed. Force adapter teardown so no callback can outlive us.
            lock.lock()
            deactivationPending = true
            lock.unlock()
            scheduleForcedAdapterTeardown(retryDelay: 0.01)
        }
    }

    private func scheduleForcedAdapterTeardown(retryDelay: TimeInterval) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + retryDelay) { [weak self] in
            guard let self else { return }
            guard self.adapterRegistry.deactivate() else {
                self.scheduleForcedAdapterTeardown(retryDelay: min(retryDelay * 2, 0.25))
                return
            }
            self.lock.lock()
            self.deactivationPending = false
            self.lock.unlock()
        }
    }

    /// Enqueues runtime teardown after all previously accepted event callbacks.
    /// This avoids blocking the UIKit/main thread while a bounded WASM call ends.
    public func stopAllAfterPendingEvents(
        stop: (@Sendable () -> Void)? = nil,
        completion: @escaping @Sendable () -> Void = {}
    ) {
        workQueue.async { [runtimeManager] in
            if let stop {
                stop()
            } else {
                runtimeManager.stopAll()
            }
            completion()
        }
    }

    private func enqueue(exportName: String, snapshot: BeModCapturedGameSnapshot) {
        lock.lock()
        guard active, snapshot.generation == generation else {
            lock.unlock()
            return
        }
        // Replace the queued payload with the newest event. One worker per
        // event type drains the latest snapshot, bounding backlog under load.
        pendingSnapshots[exportName] = snapshot
        let shouldSchedule = pendingEvents.insert(exportName).inserted
        lock.unlock()
        guard shouldSchedule else { return }

        workQueue.async { [weak self] in
            self?.drain(exportName: exportName)
        }
    }

    private func drain(exportName: String) {
        while true {
            lock.lock()
            guard active, let snapshot = pendingSnapshots.removeValue(forKey: exportName) else {
                pendingEvents.remove(exportName)
                lock.unlock()
                return
            }
            let currentGeneration = generation
            lock.unlock()
            guard snapshot.generation == currentGeneration else { continue }

            // Event subscription and game-data access are independent capabilities.
            // Avoid JSON encoding, entity-array trimming, and process-memory sampling
            // entirely when no HUD or permissioned snapshot consumer is active.
            let snapshotMODIDs = Set(runtimeManager.gameSnapshotMODIDs)
            let eventMODIDs = Set(runtimeManager.gameEventMODIDs)
            let boundedSnapshot: Data
            if snapshotHandler != nil || !snapshotMODIDs.isEmpty {
                boundedSnapshot = encodeBoundedSnapshot(
                    snapshot,
                    event: exportName == "bemod_on_tick" ? "tick" : "render"
                )
            } else {
                boundedSnapshot = Data()
            }
            for modID in snapshotMODIDs.union(eventMODIDs).sorted() {
                guard isActive(generation: snapshot.generation) else { break }
                if snapshotMODIDs.contains(modID) {
                    _ = try? runtimeManager.updateGameSnapshot(modID: modID, data: boundedSnapshot)
                }
                // Snapshot delivery can wait on a session lock. Re-check the
                // generation before the separate event callback so deactivation
                // cannot be followed by a stale guest invocation.
                guard isActive(generation: snapshot.generation) else { break }
                if eventMODIDs.contains(modID) {
                    _ = try? runtimeManager.invokeIfPresent(modID: modID, exportName: exportName)
                }
            }
        }
    }

    private func cachedEntitySnapshot(at tickIndex: UInt64, worldGeneration: UInt64,
                                       generation expectedGeneration: UInt64) -> (entities: [BeModEntitySnapshot]?, tickIndex: UInt64?) {
        guard adapterRegistry.activeCapabilities.contains(.entityRead) else { return (nil, nil) }
        lock.lock()
        let shouldRefresh = cachedEntityWorldGeneration != worldGeneration ||
            (lastEntityRefreshTickIndex.map { tickIndex >= $0 && tickIndex - $0 >= 10 } ?? true)
        lock.unlock()
        if shouldRefresh {
            let refreshed = try? adapterRegistry.entitySnapshots(maximumCount: 32)
            lock.lock()
            if active && generation == expectedGeneration {
                cachedEntities = refreshed
                lastEntityRefreshTickIndex = tickIndex
                cachedEntityWorldGeneration = worldGeneration
            }
            let result = (cachedEntities, lastEntityRefreshTickIndex)
            lock.unlock()
            return result
        }
        lock.lock()
        let result = (cachedEntities, lastEntityRefreshTickIndex)
        lock.unlock()
        return result
    }

    private func encodeBoundedSnapshot(_ snapshot: BeModCapturedGameSnapshot, event: String) -> Data {
        var entities = snapshot.entities
        while true {
            let payload = BeModGameSnapshotPayload(
                schemaVersion: 1,
                event: event,
                tick: snapshot.tick,
                renderFrame: snapshot.render,
                player: snapshot.player,
                world: snapshot.world,
                entities: entities,
                gameVersion: gameVersion,
                executableFingerprint: executableFingerprint,
                activeMODCount: runtimeManager.activeMODIDs.count,
                entitySnapshotCount: entities?.count,
                entitySnapshotTickIndex: snapshot.entitySnapshotTickIndex,
                fps: snapshot.fps,
                frameTimeMilliseconds: snapshot.frameTimeMilliseconds,
                memoryFootprintBytes: processMemoryFootprintProvider(),
                adapterStatus: "Verified exact-build adapter active"
            )
            if let encoded = try? JSONEncoder().encode(payload),
               encoded.count <= BeModWasmRuntimeSession.maximumGameSnapshotBytes {
                if let snapshotHandler, isActive(generation: snapshot.generation) {
                    let now = ProcessInfo.processInfo.systemUptime
                    lock.lock()
                    let shouldPublish = lastTelemetryPublishTimestamp.map { now - $0 >= 0.1 } ?? true
                    if shouldPublish { lastTelemetryPublishTimestamp = now }
                    lock.unlock()
                    if shouldPublish { snapshotHandler(payload) }
                }
                return encoded
            }
            guard let current = entities, !current.isEmpty else { return Data() }
            entities = Array(current.dropLast())
        }
    }

    private func isActive(generation expectedGeneration: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return active && generation == expectedGeneration
    }
}
