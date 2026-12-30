import Foundation
import Dispatch

private struct BeModCapturedGameSnapshot: Sendable {
    let tick: BeModGameTickContext?
    let render: BeModRenderFrameContext?
    let player: BeModPlayerSnapshot?
    let world: BeModWorldSnapshot?
    let entities: [BeModEntitySnapshot]
}

private struct BeModGuestGameSnapshot: Encodable {
    let schemaVersion: Int
    let event: String
    let tick: BeModGameTickContext?
    let render: BeModRenderFrameContext?
    let player: BeModPlayerSnapshot?
    let world: BeModWorldSnapshot?
    let entities: [BeModEntitySnapshot]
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
    private let lock = NSLock()
    private var active = false
    private var tickRegistered = false
    private var renderRegistered = false
    private var pendingEvents = Set<String>()
    private var latestGameSnapshot: BeModCapturedGameSnapshot?

    public init(adapterRegistry: BeModGameAdapterRegistry, runtimeManager: BeModWasmModRuntimeManager) {
        self.adapterRegistry = adapterRegistry
        self.runtimeManager = runtimeManager
    }

    public func activate() throws {
        lock.lock()
        if active {
            lock.unlock()
            return
        }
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
                try adapterRegistry.registerTickHandler { [weak self] context in
                    guard let self else { return }
                    let needsSnapshot = !self.runtimeManager.gameSnapshotMODIDs.isEmpty
                    let snapshot = BeModCapturedGameSnapshot(
                        tick: context,
                        render: nil,
                        player: needsSnapshot ? (try? self.adapterRegistry.playerSnapshot()) : nil,
                        world: needsSnapshot ? (try? self.adapterRegistry.worldSnapshot()) : nil,
                        entities: needsSnapshot ? ((try? self.adapterRegistry.entitySnapshots(maximumCount: 128)) ?? []) : []
                    )
                    self.lock.lock()
                    self.latestGameSnapshot = snapshot
                    self.lock.unlock()
                    self.enqueue(exportName: "bemod_on_tick", snapshot: snapshot)
                }
                lock.lock()
                tickRegistered = true
                lock.unlock()
            }
            if capabilities.contains(.renderFrame) {
                try adapterRegistry.registerRenderFrameHandler { [weak self] context in
                    guard let self else { return }
                    self.lock.lock()
                    let previous = self.latestGameSnapshot
                    self.lock.unlock()
                    let snapshot = BeModCapturedGameSnapshot(
                        tick: previous?.tick,
                        render: context,
                        player: previous?.player,
                        world: previous?.world,
                        entities: previous?.entities ?? []
                    )
                    self.enqueue(exportName: "bemod_on_render", snapshot: snapshot)
                }
                lock.lock()
                renderRegistered = true
                lock.unlock()
            }
        } catch {
            deactivate()
            throw error
        }
    }

    /// Stops accepting events and unregisters adapter callbacks. Already-running
    /// guest calls are allowed to finish their bounded fuel slice.
    public func deactivate() {
        lock.lock()
        guard active || tickRegistered || renderRegistered else {
            lock.unlock()
            return
        }
        active = false
        let removeTick = tickRegistered
        let removeRender = renderRegistered
        tickRegistered = false
        renderRegistered = false
        latestGameSnapshot = nil
        lock.unlock()

        if removeTick { try? adapterRegistry.registerTickHandler(nil) }
        if removeRender { try? adapterRegistry.registerRenderFrameHandler(nil) }
    }

    /// Enqueues runtime teardown after all previously accepted event callbacks.
    /// This avoids blocking the UIKit/main thread while a bounded WASM call ends.
    public func stopAllAfterPendingEvents(completion: @escaping @Sendable () -> Void = {}) {
        workQueue.async { [runtimeManager] in
            runtimeManager.stopAll()
            completion()
        }
    }

    private func enqueue(exportName: String, snapshot: BeModCapturedGameSnapshot) {
        lock.lock()
        guard active, pendingEvents.insert(exportName).inserted else {
            lock.unlock()
            return
        }
        lock.unlock()

        workQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.pendingEvents.remove(exportName)
                self.lock.unlock()
            }
            guard self.isActive else { return }

            let boundedSnapshot = encodeBoundedSnapshot(snapshot, event: exportName == "bemod_on_tick" ? "tick" : "render")

            // Tick/Render callbacks are delivered only to MODs that explicitly
            // negotiated the game snapshot API and currently retain its read grant.
            for modID in self.runtimeManager.gameSnapshotMODIDs {
                guard self.isActive else { break }
                guard (try? self.runtimeManager.updateGameSnapshot(modID: modID, data: boundedSnapshot)) == true else {
                    continue
                }
                _ = try? self.runtimeManager.invokeIfPresent(modID: modID, exportName: exportName)
            }
        }
    }

    private func encodeBoundedSnapshot(_ snapshot: BeModCapturedGameSnapshot, event: String) -> Data {
        var entities = snapshot.entities
        while true {
            let envelope = BeModGuestGameSnapshot(
                schemaVersion: 1,
                event: event,
                tick: snapshot.tick,
                render: snapshot.render,
                player: snapshot.player,
                world: snapshot.world,
                entities: entities
            )
            if let encoded = try? JSONEncoder().encode(envelope),
               encoded.count <= BeModWasmRuntimeSession.maximumGameSnapshotBytes {
                return encoded
            }
            guard !entities.isEmpty else { return Data() }
            entities.removeLast()
        }
    }

    private var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }
}
