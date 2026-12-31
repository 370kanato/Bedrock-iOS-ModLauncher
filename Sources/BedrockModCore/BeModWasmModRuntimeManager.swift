import Foundation

public enum BeModWasmModRuntimeManagerError: Error, Equatable {
    case alreadyRunning(String)
    case notRunning(String)
    case instanceLimitReached
}

/// Owns one active WASM instance per MOD ID and serializes lifecycle ownership.
/// All guest calls still pass through the session's persistent isolation boundary.
public final class BeModWasmModRuntimeManager: @unchecked Sendable {
    private let bridge: any BeModWasmRuntimeBridge
    private let isolationStore: BeModRuntimeIsolationStore
    private let permissionStore: ModPermissionStore?
    private let startupRecoveryGate: BeModHostStartupRecoveryGate
    private let policy: BeModWasmExecutionPolicy
    private let lock = NSRecursiveLock()
    private var sessions: [String: BeModWasmRuntimeSession] = [:]
    private var didRecoverInterruptedSessions = false

    public init(
        bridge: any BeModWasmRuntimeBridge,
        isolationStore: BeModRuntimeIsolationStore,
        permissionStore: ModPermissionStore? = nil,
        startupRecoveryGate: BeModHostStartupRecoveryGate,
        policy: BeModWasmExecutionPolicy = .conservativeDefault()
    ) {
        self.bridge = bridge
        self.isolationStore = isolationStore
        self.permissionStore = permissionStore
        self.startupRecoveryGate = startupRecoveryGate
        self.policy = policy
    }

    @discardableResult
    public func start(
        module: Data,
        identity: BeModRuntimeIdentity,
        apiRequirements: [BeModWasmAPIRequirement] = []
    ) throws -> BeModWasmRuntimeSession {
        try startupRecoveryGate.ensureRecovered()
        lock.lock()
        defer { lock.unlock() }
        if !didRecoverInterruptedSessions {
            // A fresh manager has no live handles. Convert process-local running
            // states left by a prior crash back to a startable durable state.
            _ = try isolationStore.recoverInterruptedSessions()
            didRecoverInterruptedSessions = true
        }
        let destroyedIDs = sessions.compactMap { $0.value.isDestroyed ? $0.key : nil }
        for modID in destroyedIDs {
            sessions.removeValue(forKey: modID)
        }
        guard sessions[identity.id] == nil else {
            throw BeModWasmModRuntimeManagerError.alreadyRunning(identity.id)
        }
        guard sessions.count < Int(policy.maximumInstances) else {
            throw BeModWasmModRuntimeManagerError.instanceLimitReached
        }
        let session = try BeModWasmRuntimeSession(
            module: module,
            identity: identity,
            bridge: bridge,
            isolationStore: isolationStore,
            permissionStore: permissionStore,
            apiRequirements: apiRequirements,
            policy: policy
        )
        do {
            try session.start()
        } catch {
            session.stop()
            throw error
        }
        sessions[identity.id] = session
        return session
    }

    public func invoke(modID: String, exportName: String) throws -> UInt32 {
        let session = try session(for: modID)
        do {
            return try session.invoke(exportName)
        } catch {
            pruneDestroyedSession(session, modID: modID)
            throw error
        }
    }

    /// Updates the instance's bounded game snapshot. The Rust bridge rejects
    /// this for MODs that did not negotiate the game.snapshot API bit.
    @discardableResult
    public func updateGameSnapshot(modID: String, data: Data) throws -> Bool {
        let session = try session(for: modID)
        do {
            return try session.updateGameSnapshot(data)
        } catch {
            pruneDestroyedSession(session, modID: modID)
            throw error
        }
    }

    /// Calls an optional lifecycle export. An absent export is not a runtime failure.
    @discardableResult
    public func invokeIfPresent(modID: String, exportName: String) throws -> UInt32? {
        let session = try session(for: modID)
        do {
            return try session.invokeIfPresent(exportName)
        } catch {
            pruneDestroyedSession(session, modID: modID)
            throw error
        }
    }

    public func drainLogs(modID: String, maximumRecords: Int = 16) throws -> [String] {
        let session = try session(for: modID)
        let logs = session.drainLogs(maximumRecords: maximumRecords)
        pruneDestroyedSession(session, modID: modID)
        return logs
    }

    public func preventNewCalls(modID: String) {
        lock.lock()
        let session = sessions[modID]
        lock.unlock()
        session?.preventNewCalls()
    }

    public func stop(modID: String) throws {
        guard stopIfRunning(modID: modID) else {
            throw BeModWasmModRuntimeManagerError.notRunning(modID)
        }
    }

    /// Stops a live instance when present. Teardown remains serialized against
    /// start() and is idempotent for callers coordinating permission revocation
    /// or host lifecycle races.
    @discardableResult
    public func stopIfRunning(modID: String, invokeStopExport: Bool = true) -> Bool {
        // Keep the session registered while teardown waits for an in-flight guest
        // call. This prevents a replacement instance from being admitted, while
        // allowing read-only manager queries for other MODs to proceed.
        lock.lock()
        guard let session = sessions[modID] else {
            lock.unlock()
            return false
        }
        lock.unlock()

        session.preventNewCalls()
        if invokeStopExport {
            session.stop()
        } else {
            session.destroy()
        }

        lock.lock()
        if sessions[modID] === session {
            sessions.removeValue(forKey: modID)
        }
        lock.unlock()
        return true
    }

    public func stopAll() {
        // Serialize teardown against start() so no replacement can be admitted
        // while the previous generation is still running its stop sequence.
        lock.lock()
        defer { lock.unlock() }
        let active = Array(sessions.values)
        active.forEach { $0.stop() }
        sessions.removeAll()
    }

    public var gameSnapshotMODIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return sessions.values.filter { !$0.isDestroyed && $0.requiresGameSnapshotAPI }.map { $0.identity.id }.sorted()
    }

    public var gameEventMODIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return sessions.values.filter { !$0.isDestroyed && $0.requiresGameEventsAPI }.map { $0.identity.id }.sorted()
    }

    public var activeMODIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return sessions.keys.filter { sessions[$0]?.isDestroyed == false }.sorted()
    }

    private func pruneDestroyedSession(_ session: BeModWasmRuntimeSession, modID: String) {
        guard session.isDestroyed else { return }
        lock.lock()
        if sessions[modID] === session {
            sessions.removeValue(forKey: modID)
        }
        lock.unlock()
    }

    private func session(for modID: String) throws -> BeModWasmRuntimeSession {
        lock.lock()
        defer { lock.unlock() }
        guard let session = sessions[modID] else {
            throw BeModWasmModRuntimeManagerError.notRunning(modID)
        }
        return session
    }
}
