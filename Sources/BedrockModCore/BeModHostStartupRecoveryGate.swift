import Foundation

/// One-shot barrier that must complete update recovery before the WASM manager
/// can start any MOD. A failed restoration leaves the barrier closed.
public final class BeModHostStartupRecoveryGate {
    private let coordinator: BeModUpdateHealthCoordinator
    private let restorePrevious: (BeModUpdateHealthRecord) throws -> Void
    private let lock = NSLock()
    private var completed = false

    public init(
        coordinator: BeModUpdateHealthCoordinator,
        restorePrevious: @escaping (BeModUpdateHealthRecord) throws -> Void
    ) {
        self.coordinator = coordinator
        self.restorePrevious = restorePrevious
    }

    public func ensureRecovered() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return }
        _ = try coordinator.recoverBeforeHostStartup(restorePrevious: restorePrevious)
        completed = true
    }

    public var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return completed
    }
}
