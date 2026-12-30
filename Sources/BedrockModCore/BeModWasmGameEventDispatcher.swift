import Foundation

public struct BeModGameSnapshotPayload: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let tick: BeModGameTickContext?
    public let renderFrame: BeModRenderFrameContext?
    public let world: BeModWorldSnapshot?
    public let player: BeModPlayerSnapshot?
    public let entities: [BeModEntitySnapshot]?

    public init(tick: BeModGameTickContext? = nil, renderFrame: BeModRenderFrameContext? = nil,
                world: BeModWorldSnapshot? = nil, player: BeModPlayerSnapshot? = nil,
                entities: [BeModEntitySnapshot]? = nil) {
        self.schemaVersion = 1
        self.tick = tick
        self.renderFrame = renderFrame
        self.world = world
        self.player = player
        self.entities = entities
    }
}

public enum BeModWasmGameEventDispatcherError: Error, Equatable {
    case adapterTickUnavailable
}

/// Bridges verified adapter events to opted-in WASM MOD exports.
///
/// Adapter callbacks only copy bounded snapshots and enqueue work. Guest WASM
/// executes on a dedicated serial worker, never synchronously on Minecraft's
/// game or render thread. Under load, pending tick/frame notifications coalesce
/// to the newest event. bemod_on_render is a frame-observer notification; it
/// is not a drawing callback and exposes no renderer or engine pointers.
public final class BeModWasmGameEventDispatcher: @unchecked Sendable {
    private struct TickWork: Sendable {
        let generation: UInt64
        let context: BeModGameTickContext
        let world: BeModWorldSnapshot?
        let player: BeModPlayerSnapshot?
        let entities: [BeModEntitySnapshot]?
    }

    private struct RenderWork: Sendable {
        let generation: UInt64
        let context: BeModRenderFrameContext
    }

    private let adapterRegistry: BeModGameAdapterRegistry
    private let runtimeManager: BeModWasmModRuntimeManager
    private let snapshotHandler: (@Sendable (BeModGameSnapshotPayload) -> Void)?
    private let workerQueue = DispatchQueue(label: "org.bedrockios.bemod.game-events", qos: .userInitiated)
    private let lifecycleLock = NSRecursiveLock()
    private let lock = NSLock()
    private var isActive = false
    private var generation: UInt64 = 0
    private var workerScheduled = false
    private var pendingTick: TickWork?
    private var pendingRender: RenderWork?
    private var latestTickWork: TickWork?

    public init(adapterRegistry: BeModGameAdapterRegistry, runtimeManager: BeModWasmModRuntimeManager,
                onSnapshot: (@Sendable (BeModGameSnapshotPayload) -> Void)? = nil) {
        self.adapterRegistry = adapterRegistry
        self.runtimeManager = runtimeManager
        self.snapshotHandler = onSnapshot
    }

    /// Requires an activated exact-build adapter with a verified game Tick hook.
    /// Render-frame notifications are registered only when the adapter advertises
    /// a separately verified render capability.
    public func activate() throws {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lock.lock()
        if isActive {
            lock.unlock()
            return
        }
        generation &+= 1
        let currentGeneration = generation
        isActive = true
        lock.unlock()

        do {
            guard adapterRegistry.activeCapabilities.contains(.gameTick) else {
                throw BeModWasmGameEventDispatcherError.adapterTickUnavailable
            }
            try adapterRegistry.registerTickHandler { [weak self] context in
                self?.receiveTick(context, generation: currentGeneration)
            }
            if adapterRegistry.activeCapabilities.contains(.renderFrame) {
                try adapterRegistry.registerRenderFrameHandler { [weak self] context in
                    self?.receiveRender(context, generation: currentGeneration)
                }
            }
        } catch {
            lock.lock()
            isActive = false
            generation &+= 1
            pendingTick = nil
            pendingRender = nil
            latestTickWork = nil
            lock.unlock()
            try? adapterRegistry.registerTickHandler(nil)
            try? adapterRegistry.registerRenderFrameHandler(nil)
            throw error
        }
    }

    /// Stops accepting adapter events immediately. Work already executing is
    /// allowed to finish on the worker, but stale queued events are discarded.
    public func deactivate() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        isActive = false
        generation &+= 1
        pendingTick = nil
        pendingRender = nil
        latestTickWork = nil
        lock.unlock()
        try? adapterRegistry.registerTickHandler(nil)
        try? adapterRegistry.registerRenderFrameHandler(nil)
    }

    public var active: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isActive
    }

    private func receiveTick(_ context: BeModGameTickContext, generation expectedGeneration: UInt64) {
        lock.lock()
        let canRead = isActive && generation == expectedGeneration
        lock.unlock()
        guard canRead else { return }

        // Adapter methods return copied, bounded snapshots. No game pointer
        // escapes the adapter and no guest code runs on this callback thread.
        let world = try? adapterRegistry.worldSnapshot()
        let player = try? adapterRegistry.playerSnapshot()
        let entities = try? adapterRegistry.entitySnapshots(maximumCount: 32)
        let work = TickWork(
            generation: expectedGeneration,
            context: context,
            world: world ?? nil,
            player: player ?? nil,
            entities: entities
        )

        lock.lock()
        defer { lock.unlock() }
        guard isActive, generation == expectedGeneration else { return }
        pendingTick = work
        scheduleDrainLocked()
    }

    private func receiveRender(_ context: BeModRenderFrameContext, generation expectedGeneration: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard isActive, generation == expectedGeneration else { return }
        pendingRender = RenderWork(generation: expectedGeneration, context: context)
        scheduleDrainLocked()
    }

    /// Caller holds lock. One worker drains a one-slot-per-event-type queue;
    /// replacing a pending event is intentional backpressure/coalescing.
    private func scheduleDrainLocked() {
        guard !workerScheduled else { return }
        workerScheduled = true
        workerQueue.async { [weak self] in self?.drain() }
    }

    private func drain() {
        while true {
            lock.lock()
            let tick = pendingTick
            let render = pendingRender
            pendingTick = nil
            pendingRender = nil
            if tick == nil && render == nil {
                workerScheduled = false
                lock.unlock()
                return
            }
            lock.unlock()

            if let tick { processTick(tick) }
            if let render { processRender(render) }
        }
    }

    private func processTick(_ work: TickWork) {
        guard isCurrent(work.generation) else { return }
        lock.lock()
        latestTickWork = work
        lock.unlock()

        let payload = boundedSnapshot(tick: work.context, renderFrame: nil,
                                       world: work.world, player: work.player, entities: work.entities)
        if let payload, let snapshot = encodeSnapshot(payload) {
            snapshotHandler?(payload)
            for modID in runtimeManager.gameSnapshotMODIDs {
                guard isCurrent(work.generation) else { return }
                _ = try? runtimeManager.updateGameSnapshot(modID: modID, data: snapshot)
            }
        }

        for modID in runtimeManager.gameEventMODIDs {
            guard isCurrent(work.generation) else { return }
            _ = try? runtimeManager.invokeIfPresent(modID: modID, exportName: "bemod_on_tick")
        }
    }

    private func processRender(_ work: RenderWork) {
        guard isCurrent(work.generation) else { return }
        lock.lock()
        let latest = latestTickWork
        lock.unlock()
        if let latest,
           let payload = boundedSnapshot(tick: latest.context, renderFrame: work.context,
                                          world: latest.world, player: latest.player, entities: latest.entities),
           let snapshot = encodeSnapshot(payload) {
            snapshotHandler?(payload)
            for modID in runtimeManager.gameSnapshotMODIDs {
                guard isCurrent(work.generation) else { return }
                _ = try? runtimeManager.updateGameSnapshot(modID: modID, data: snapshot)
            }
        }
        for modID in runtimeManager.gameEventMODIDs {
            guard isCurrent(work.generation) else { return }
            _ = try? runtimeManager.invokeIfPresent(modID: modID, exportName: "bemod_on_render")
        }
    }

    private func isCurrent(_ expectedGeneration: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isActive && generation == expectedGeneration
    }

    private func boundedSnapshot(tick: BeModGameTickContext?, renderFrame: BeModRenderFrameContext?,
                                 world: BeModWorldSnapshot?, player: BeModPlayerSnapshot?,
                                 entities: [BeModEntitySnapshot]?) -> BeModGameSnapshotPayload? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var boundedEntities = entities
        while true {
            let payload = BeModGameSnapshotPayload(
                tick: tick, renderFrame: renderFrame, world: world, player: player,
                entities: boundedEntities
            )
            guard let data = try? encoder.encode(payload) else { return nil }
            if data.count <= BeModWasmRuntimeSession.maximumGameSnapshotBytes { return payload }
            guard let current = boundedEntities, !current.isEmpty else { return nil }
            boundedEntities = Array(current.prefix(max(0, current.count - max(1, current.count / 4))))
        }
    }

    private func encodeSnapshot(_ payload: BeModGameSnapshotPayload) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload),
              data.count <= BeModWasmRuntimeSession.maximumGameSnapshotBytes else { return nil }
        return data
    }

    deinit {
        deactivate()
    }
}
