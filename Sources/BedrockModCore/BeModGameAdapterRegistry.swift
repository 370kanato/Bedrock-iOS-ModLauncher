import Foundation

/// Capabilities are descriptive contracts, not promises that an adapter exists.
/// A capability is usable only when an exact-build adapter has been registered
/// after external evidence verification.
public enum BeModGameAdapterCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case gameTick
    case renderFrame
    case playerRead
    case playerModify
    case worldRead
    case worldModify
    case entityRead
    case entityModify
    case inventoryRead
    case inventoryModify
    case input
    case chat
}

public enum BeModGameThreadAffinity: String, Codable, Sendable {
    case main
    case game
    case render
    case worker
}

/// Concrete adapter implementations must document these contracts in the
/// evidence bundle. The registry never infers a contract from a function offset.
public struct BeModGameAdapterContract: Codable, Equatable, Sendable {
    public let callbackThread: BeModGameThreadAffinity
    public let callbacksMayReenter: Bool
    public let callbacksMayBlock: Bool
    public let teardownWaitsForCallbacks: Bool
    public let objectHandlesAreGenerationChecked: Bool

    public init(
        callbackThread: BeModGameThreadAffinity,
        callbacksMayReenter: Bool,
        callbacksMayBlock: Bool,
        teardownWaitsForCallbacks: Bool,
        objectHandlesAreGenerationChecked: Bool
    ) {
        self.callbackThread = callbackThread
        self.callbacksMayReenter = callbacksMayReenter
        self.callbacksMayBlock = callbacksMayBlock
        self.teardownWaitsForCallbacks = teardownWaitsForCallbacks
        self.objectHandlesAreGenerationChecked = objectHandlesAreGenerationChecked
    }

    public var isSafeForMODCallbacks: Bool {
        !callbacksMayBlock && !callbacksMayReenter &&
        teardownWaitsForCallbacks && objectHandlesAreGenerationChecked
    }
}

/// Adapter interface deliberately contains no guessed Minecraft offsets or
/// direct game-object pointers. Implementations own their verified hooks and
/// expose only generation-checked opaque handles through later capability APIs.
public protocol BeModGameAdapter: AnyObject, Sendable {
    var evidence: BeModGameAdapterEvidence { get }
    var capabilities: Set<BeModGameAdapterCapability> { get }
    var contract: BeModGameAdapterContract { get }
    func activate() throws
    func deactivate()
}

public enum BeModGameAdapterRegistryError: Error, Equatable {
    case incompleteEvidence
    case fingerprintMismatch
    case evidenceNotVerified
    case unsafeCallbackContract
    case duplicateAdapter
}

/// The verifier must check referenced symbol/layout/thread/lifetime artifacts,
/// not merely the presence or syntax of their IDs. No adapter is accepted by
/// default; the host supplies a verifier backed by its reviewed evidence bundle.
public final class BeModGameAdapterRegistry: @unchecked Sendable {
    public typealias EvidenceVerifier = @Sendable (BeModGameAdapterEvidence) -> Bool

    private let verifier: EvidenceVerifier
    private let lock = NSLock()
    private var adapters: [BeModGameBuildFingerprint: any BeModGameAdapter] = [:]

    public init(evidenceVerifier: @escaping EvidenceVerifier) {
        self.verifier = evidenceVerifier
    }

    public func register(
        _ adapter: any BeModGameAdapter,
        for candidate: BeModGameBuildFingerprint
    ) throws {
        guard adapter.evidence.isComplete else {
            throw BeModGameAdapterRegistryError.incompleteEvidence
        }
        guard adapter.evidence.fingerprint == candidate,
              candidate.isComplete else {
            throw BeModGameAdapterRegistryError.fingerprintMismatch
        }
        guard verifier(adapter.evidence) else {
            throw BeModGameAdapterRegistryError.evidenceNotVerified
        }
        guard adapter.contract.isSafeForMODCallbacks else {
            throw BeModGameAdapterRegistryError.unsafeCallbackContract
        }
        lock.lock()
        defer { lock.unlock() }
        guard adapters[candidate] == nil else {
            throw BeModGameAdapterRegistryError.duplicateAdapter
        }
        adapters[candidate] = adapter
    }

    public func adapter(for candidate: BeModGameBuildFingerprint) -> (any BeModGameAdapter)? {
        lock.lock()
        defer { lock.unlock() }
        return adapters[candidate]
    }

    public func availableCapabilities(
        for candidate: BeModGameBuildFingerprint
    ) -> Set<BeModGameAdapterCapability> {
        adapter(for: candidate)?.capabilities ?? []
    }

    public func deactivateAll() {
        lock.lock()
        let values = Array(adapters.values)
        adapters.removeAll()
        lock.unlock()
        values.forEach { $0.deactivate() }
    }
}
