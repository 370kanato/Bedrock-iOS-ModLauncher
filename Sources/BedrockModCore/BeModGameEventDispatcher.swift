import Foundation
import Dispatch

/// Bridges verified adapter events to optional WASM lifecycle exports.
/// Guest execution is serialized off the game/render threads; duplicate pending
/// tick/render events are coalesced so slow MOD callbacks cannot build an
/// unbounded queue. This version dispatches event notifications only; snapshot
/// imports and event payload marshalling are separate API work and are not
/// advertised to guests yet.
public final class BeModGameEventDispatcher: @unchecked Sendable {
    private let adapterRegistry: BeModGameAdapterRegistry
    private let runtimeManager: BeModWasmModRuntimeManager
    private let workQueue = DispatchQueue(label: "org.bedrockios.bemod.game-events", qos: .userInitiated)
    private let lock = NSLock()
    private var active = false
    private var tickRegistered = false
    private var renderRegistered = false
    private var pendingEvents = Set<String>()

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
                try adapterRegistry.registerTickHandler { [weak self] _ in
                    self?.enqueue(exportName: "bemod_on_tick")
                }
                lock.lock()
                tickRegistered = true
                lock.unlock()
            }
            if capabilities.contains(.renderFrame) {
                try adapterRegistry.registerRenderFrameHandler { [weak self] _ in
                    self?.enqueue(exportName: "bemod_on_render")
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
        lock.unlock()

        if removeTick { try? adapterRegistry.registerTickHandler(nil) }
        if removeRender { try? adapterRegistry.registerRenderFrameHandler(nil) }
    }

    /// Enqueues runtime teardown after all previously accepted event callbacks.
    /// This avoids blocking the UIKit/main thread while a bounded WASM call ends.
    public func stopAllAfterPendingEvents() {
        workQueue.async { [runtimeManager] in runtimeManager.stopAll() }
    }

    private func enqueue(exportName: String) {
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
            for modID in self.runtimeManager.activeMODIDs {
                guard self.isActive else { break }
                _ = try? self.runtimeManager.invokeIfPresent(modID: modID, exportName: exportName)
            }
        }
    }

    private var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }
}
