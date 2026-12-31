import Foundation

/// A capability is usable only when an exact-build adapter has been registered
/// after external evidence verification and activated for the current process.
public enum BeModGameAdapterCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case gameTick
    case renderFrame
    case playerRead
    case worldRead
    case entityRead
}

public enum BeModGameThreadAffinity: String, Codable, Sendable {
    case main
    case game
    case render
    case worker
}

public struct BeModGameAdapterContract: Codable, Equatable, Sendable {
    public let tickCallbackThread: BeModGameThreadAffinity
    public let renderCallbackThread: BeModGameThreadAffinity?
    public let callbacksMayReenter: Bool
    public let callbacksMayBlock: Bool
    public let snapshotReadsAreBounded: Bool
    public let teardownWaitsForCallbacks: Bool
    public let objectHandlesAreGenerationChecked: Bool

    public init(tickCallbackThread: BeModGameThreadAffinity, renderCallbackThread: BeModGameThreadAffinity? = nil, callbacksMayReenter: Bool, callbacksMayBlock: Bool, snapshotReadsAreBounded: Bool, teardownWaitsForCallbacks: Bool, objectHandlesAreGenerationChecked: Bool) {
        self.tickCallbackThread = tickCallbackThread
        self.renderCallbackThread = renderCallbackThread
        self.callbacksMayReenter = callbacksMayReenter
        self.callbacksMayBlock = callbacksMayBlock
        self.snapshotReadsAreBounded = snapshotReadsAreBounded
        self.teardownWaitsForCallbacks = teardownWaitsForCallbacks
        self.objectHandlesAreGenerationChecked = objectHandlesAreGenerationChecked
    }

    public var isSafeForMODCallbacks: Bool {
        !callbacksMayBlock && !callbacksMayReenter && snapshotReadsAreBounded && teardownWaitsForCallbacks && objectHandlesAreGenerationChecked
    }
}

public struct BeModVector3: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
    fileprivate var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

/// Generation-checked opaque identity; never a raw Minecraft object pointer.
public struct BeModGameObjectHandle: Codable, Hashable, Sendable {
    public let slot: UInt64
    public let generation: UInt64
    public init(slot: UInt64, generation: UInt64) { self.slot = slot; self.generation = generation }
    fileprivate var isValid: Bool { slot > 0 && generation > 0 }
}

public struct BeModPlayerSnapshot: Codable, Equatable, Sendable {
    public let handle: BeModGameObjectHandle
    public let position: BeModVector3
    public let rotation: BeModVector3
    public let health: Double?
    public let isAlive: Bool
    public init(handle: BeModGameObjectHandle, position: BeModVector3, rotation: BeModVector3, health: Double?, isAlive: Bool) {
        self.handle = handle; self.position = position; self.rotation = rotation; self.health = health; self.isAlive = isAlive
    }
}

public struct BeModWorldSnapshot: Codable, Equatable, Sendable {
    public let generation: UInt64
    public let dimensionIdentifier: String
    public let gameTime: UInt64?
    public init(generation: UInt64, dimensionIdentifier: String, gameTime: UInt64?) {
        self.generation = generation; self.dimensionIdentifier = dimensionIdentifier; self.gameTime = gameTime
    }
}

public struct BeModEntitySnapshot: Codable, Equatable, Sendable {
    public let handle: BeModGameObjectHandle
    public let typeIdentifier: String
    public let position: BeModVector3
    public let isAlive: Bool
    public init(handle: BeModGameObjectHandle, typeIdentifier: String, position: BeModVector3, isAlive: Bool) {
        self.handle = handle; self.typeIdentifier = typeIdentifier; self.position = position; self.isAlive = isAlive
    }
}

public struct BeModGameTickContext: Codable, Equatable, Sendable {
    public let tickIndex: UInt64
    public let deltaSeconds: Double
    public let worldGeneration: UInt64
    public init(tickIndex: UInt64, deltaSeconds: Double, worldGeneration: UInt64) {
        self.tickIndex = tickIndex; self.deltaSeconds = deltaSeconds; self.worldGeneration = worldGeneration
    }
}

public struct BeModRenderFrameContext: Codable, Equatable, Sendable {
    public let frameIndex: UInt64
    public let interpolationAlpha: Double
    public let worldGeneration: UInt64
    public init(frameIndex: UInt64, interpolationAlpha: Double, worldGeneration: UInt64) {
        self.frameIndex = frameIndex; self.interpolationAlpha = interpolationAlpha; self.worldGeneration = worldGeneration
    }
}

/// Adapter contract. Implementations marshal callbacks onto the documented
/// thread and return copied snapshots only; no borrowed engine pointers escape.
/// Adapter lifecycle methods must not synchronously wait for work that reenters
/// registry lifecycle APIs. The registry rejects nested and cross-thread
/// concurrent transitions rather than blocking on an adapter-owned call.
public protocol BeModGameAdapter: AnyObject, Sendable {
    var evidence: BeModGameAdapterEvidence { get }
    var capabilities: Set<BeModGameAdapterCapability> { get }
    var contract: BeModGameAdapterContract { get }
    func activate() throws
    func deactivate()
    func setTickHandler(_ handler: (@Sendable (BeModGameTickContext) -> Void)?) throws
    func setRenderFrameHandler(_ handler: (@Sendable (BeModRenderFrameContext) -> Void)?) throws
    func readPlayerSnapshot() throws -> BeModPlayerSnapshot?
    func readWorldSnapshot() throws -> BeModWorldSnapshot?
    func readEntitySnapshots(maximumCount: Int) throws -> [BeModEntitySnapshot]
}

/// The verifier must check referenced symbol/layout/thread/lifetime artifacts,
/// not merely the presence or syntax of their IDs. No adapter is accepted by
/// default; the host supplies a verifier backed by its reviewed evidence bundle.
public final class BeModGameAdapterRegistry: @unchecked Sendable {
    public typealias EvidenceVerifier = @Sendable (BeModGameAdapterEvidence) -> Bool
    private let verifier: EvidenceVerifier
    // State locks are never held while invoking adapter-owned code. Lifecycle
    // transitions acquire this gate nonblockingly: concurrent callers are rejected
    // rather than waiting on an adapter call that may itself be waiting for them.
    // The condition tracks in-flight adapter leases so teardown cannot invalidate borrowed state.
    private let condition = NSCondition()
    private let transitionLock = NSRecursiveLock()
    private static let adapterOperationThreadKey = "org.bedrockios.bemod.adapter-operation"
    private var adapters: [BeModGameBuildFingerprint: any BeModGameAdapter] = [:]
    private var activeFingerprint: BeModGameBuildFingerprint?
    private var inFlightAdapterOperations = 0
    private var isTransitioning = false

    public init(evidenceVerifier: @escaping EvidenceVerifier) { self.verifier = evidenceVerifier }

    public func register(_ adapter: any BeModGameAdapter, for candidate: BeModGameBuildFingerprint) throws {
        guard adapter.evidence.isComplete else { throw BeModGameAdapterRegistryError.incompleteEvidence }
        guard adapter.evidence.fingerprint == candidate, candidate.isComplete else { throw BeModGameAdapterRegistryError.fingerprintMismatch }
        guard verifier(adapter.evidence) else { throw BeModGameAdapterRegistryError.evidenceNotVerified }
        guard adapter.contract.isSafeForMODCallbacks else { throw BeModGameAdapterRegistryError.unsafeCallbackContract }
        guard transitionLock.try() else { throw BeModGameAdapterRegistryError.transitionInProgress }
        defer { transitionLock.unlock() }
        condition.lock()
        defer { condition.unlock() }
        guard !isTransitioning, !isInsideAdapterOperationOnCurrentThread else {
            throw BeModGameAdapterRegistryError.transitionInProgress
        }
        guard adapters[candidate] == nil else { throw BeModGameAdapterRegistryError.duplicateAdapter }
        adapters[candidate] = adapter
    }

    public func activate(for candidate: BeModGameBuildFingerprint) throws {
        guard transitionLock.try() else { throw BeModGameAdapterRegistryError.transitionInProgress }
        defer { transitionLock.unlock() }

        condition.lock()
        // The recursive transition lock lets same-thread reentrancy be rejected
        // explicitly instead of deadlocking or allowing nested adapter activation.
        guard !isTransitioning, !isInsideAdapterOperationOnCurrentThread else {
            condition.unlock()
            throw BeModGameAdapterRegistryError.transitionInProgress
        }
        guard let adapter = adapters[candidate] else {
            condition.unlock()
            throw BeModGameAdapterRegistryError.adapterUnavailable
        }
        if activeFingerprint == candidate {
            condition.unlock()
            return
        }
        let previousFingerprint = activeFingerprint
        let previousAdapter = previousFingerprint.flatMap { adapters[$0] }
        activeFingerprint = nil
        isTransitioning = true
        while inFlightAdapterOperations > 0 {
            condition.wait()
        }
        condition.unlock()

        // Never call adapter-owned code while holding the registry state lock.
        previousAdapter?.deactivate()
        do {
            try adapter.activate()
            condition.lock()
            activeFingerprint = candidate
            isTransitioning = false
            condition.broadcast()
            condition.unlock()
        } catch {
            var restoredFingerprint: BeModGameBuildFingerprint?
            if let previousAdapter, let previousFingerprint {
                do {
                    try previousAdapter.activate()
                    restoredFingerprint = previousFingerprint
                } catch {
                    restoredFingerprint = nil
                }
            }
            condition.lock()
            activeFingerprint = restoredFingerprint
            isTransitioning = false
            condition.broadcast()
            condition.unlock()
            throw error
        }
    }

    @discardableResult
    public func deactivate() -> Bool {
        guard transitionLock.try() else { return false }
        defer { transitionLock.unlock() }

        condition.lock()
        // A lifecycle method must not recursively transition the registry while
        // another adapter-owned activate/deactivate call is in progress.
        guard !isTransitioning, !isInsideAdapterOperationOnCurrentThread else {
            condition.unlock()
            return false
        }
        let current = activeFingerprint.flatMap { adapters[$0] }
        activeFingerprint = nil
        isTransitioning = true
        while inFlightAdapterOperations > 0 {
            condition.wait()
        }
        condition.unlock()

        // Adapter teardown may wait for its own callback drain. The registry
        // lock is free so callbacks can finish any already-started read lease.
        current?.deactivate()

        condition.lock()
        isTransitioning = false
        condition.broadcast()
        condition.unlock()
        return true
    }

    public func registerTickHandler(_ handler: (@Sendable (BeModGameTickContext) -> Void)?) throws {
        try withActiveAdapter(required: .gameTick) {
            guard $0.contract.tickCallbackThread == .game else {
                throw BeModGameAdapterRegistryError.invalidThreadContract
            }
            let wrapped: (@Sendable (BeModGameTickContext) -> Void)?
            if let handler {
                wrapped = { context in
                    guard context.worldGeneration > 0,
                          context.deltaSeconds.isFinite,
                          (0.0...10.0).contains(context.deltaSeconds) else { return }
                    handler(context)
                }
            } else {
                wrapped = nil
            }
            try $0.setTickHandler(wrapped)
        }
    }

    public func registerRenderFrameHandler(_ handler: (@Sendable (BeModRenderFrameContext) -> Void)?) throws {
        try withActiveAdapter(required: .renderFrame) {
            guard $0.contract.renderCallbackThread == .render else {
                throw BeModGameAdapterRegistryError.invalidThreadContract
            }
            let wrapped: (@Sendable (BeModRenderFrameContext) -> Void)?
            if let handler {
                wrapped = { context in
                    guard context.worldGeneration > 0,
                          context.interpolationAlpha.isFinite,
                          (0.0...1.0).contains(context.interpolationAlpha) else { return }
                    handler(context)
                }
            } else {
                wrapped = nil
            }
            try $0.setRenderFrameHandler(wrapped)
        }
    }

    public func playerSnapshot() throws -> BeModPlayerSnapshot? {
        let snapshot = try withActiveAdapter(required: .playerRead) { try $0.readPlayerSnapshot() }
        if let snapshot {
            guard snapshot.handle.isValid, snapshot.position.isFinite,
                  snapshot.rotation.isFinite,
                  snapshot.health.map({ $0.isFinite && $0 >= 0 && $0 <= 100_000 }) ?? true else {
                throw BeModGameAdapterRegistryError.invalidSnapshot
            }
        }
        return snapshot
    }

    public func worldSnapshot() throws -> BeModWorldSnapshot? {
        let snapshot = try withActiveAdapter(required: .worldRead) { try $0.readWorldSnapshot() }
        if let snapshot {
            guard snapshot.generation > 0,
                  !snapshot.dimensionIdentifier.isEmpty,
                  snapshot.dimensionIdentifier.utf8.count <= 128,
                  snapshot.dimensionIdentifier.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                throw BeModGameAdapterRegistryError.invalidSnapshot
            }
        }
        return snapshot
    }

    public func entitySnapshots(maximumCount: Int = 256) throws -> [BeModEntitySnapshot] {
        guard (1...4096).contains(maximumCount) else { throw BeModGameAdapterRegistryError.invalidEntityLimit }
        return try withActiveAdapter(required: .entityRead) {
            let values = try $0.readEntitySnapshots(maximumCount: maximumCount)
            guard values.count <= maximumCount else { throw BeModGameAdapterRegistryError.invalidEntityLimit }
            guard values.allSatisfy({
                $0.handle.isValid && $0.position.isFinite &&
                !$0.typeIdentifier.isEmpty && $0.typeIdentifier.utf8.count <= 256 &&
                $0.typeIdentifier.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            }) else { throw BeModGameAdapterRegistryError.invalidSnapshot }
            return values
        }
    }

    public var activeCapabilities: Set<BeModGameAdapterCapability> {
        condition.lock()
        guard !isTransitioning,
              let fingerprint = activeFingerprint,
              let adapter = adapters[fingerprint] else {
            condition.unlock()
            return []
        }
        inFlightAdapterOperations += 1
        condition.unlock()

        let capabilities = withAdapterOperationContext { adapter.capabilities }
        condition.lock()
        inFlightAdapterOperations -= 1
        if inFlightAdapterOperations == 0 {
            condition.broadcast()
        }
        condition.unlock()
        return capabilities
    }

    private func withActiveAdapter<T>(
        required capability: BeModGameAdapterCapability,
        operation: (any BeModGameAdapter) throws -> T
    ) throws -> T {
        condition.lock()
        guard !isTransitioning,
              let fingerprint = activeFingerprint,
              let adapter = adapters[fingerprint] else {
            condition.unlock()
            throw BeModGameAdapterRegistryError.adapterUnavailable
        }
        inFlightAdapterOperations += 1
        condition.unlock()

        defer {
            condition.lock()
            inFlightAdapterOperations -= 1
            if inFlightAdapterOperations == 0 {
                condition.broadcast()
            }
            condition.unlock()
        }
        return try withAdapterOperationContext {
            // Capabilities is adapter-owned code just like the operation itself.
            // Read it only after releasing the state lock and after acquiring a
            // lease, so teardown cannot race the getter and reentry cannot deadlock.
            guard adapter.capabilities.contains(capability) else {
                throw BeModGameAdapterRegistryError.capabilityUnavailable(capability)
            }
            return try operation(adapter)
        }
    }

    private var isInsideAdapterOperationOnCurrentThread: Bool {
        Thread.current.threadDictionary[Self.adapterOperationThreadKey] as? Bool == true
    }

    private func withAdapterOperationContext<T>(_ operation: () throws -> T) rethrows -> T {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[Self.adapterOperationThreadKey]
        dictionary[Self.adapterOperationThreadKey] = true
        defer {
            if let previous {
                dictionary[Self.adapterOperationThreadKey] = previous
            } else {
                dictionary.removeObject(forKey: Self.adapterOperationThreadKey)
            }
        }
        return try operation()
    }
}

public enum BeModGameAdapterRegistryError: Error, Equatable {
    case incompleteEvidence
    case fingerprintMismatch
    case evidenceNotVerified
    case unsafeCallbackContract
    case duplicateAdapter
    case transitionInProgress
    case adapterUnavailable
    case capabilityUnavailable(BeModGameAdapterCapability)
    case invalidEntityLimit
    case invalidThreadContract
    case invalidSnapshot
}
