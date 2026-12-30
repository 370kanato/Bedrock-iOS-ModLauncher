import Foundation

public enum BeModUpdateHealthCoordinatorError: Error, Equatable {
    case rollbackFailed
}

/// Coordinates candidate activation, host health proof, and restoration of the
/// previous known-good version. The supplied restore closure must be the same
/// atomic activation primitive used by the concrete installer.
public final class BeModUpdateHealthCoordinator {
    private let store: BeModUpdateHealthStore
    private let lock = NSRecursiveLock()

    public init(store: BeModUpdateHealthStore) {
        self.store = store
    }

    @discardableResult
    public func apply(
        componentID: String,
        previousVersion: String,
        candidateVersion: String,
        transactionID: UUID = UUID(),
        activateCandidate: () throws -> Void,
        runHealthCheck: (BeModUpdateHealthCheck) throws -> Void,
        restorePrevious: (_ previousVersion: String) throws -> Void
    ) throws -> BeModUpdateHealthRecord {
        lock.lock()
        defer { lock.unlock() }

        _ = try store.begin(
            componentID: componentID,
            previousVersion: previousVersion,
            candidateVersion: candidateVersion,
            transactionID: transactionID
        )
        do {
            try activateCandidate()
            for check in BeModUpdateHealthCheck.allCases {
                try runHealthCheck(check)
                _ = try store.recordSuccessfulCheck(check, transactionID: transactionID)
            }
            guard let healthy = try store.current(), healthy.transactionID == transactionID,
                  healthy.status == .healthy else {
                throw BeModUpdateHealthError.incompleteHealthChecks
            }
            return healthy
        } catch {
            let updateError = error
            let record = try? store.current()
            if record?.transactionID == transactionID, record?.status == .pending {
                _ = try? store.recordFailure("health.candidate.failed", transactionID: transactionID)
            }
            do {
                try restorePrevious(previousVersion)
                if let latest = try? store.current(), latest?.transactionID == transactionID,
                   latest?.status == .rollbackRequired {
                    _ = try store.markRollbackCompleted(transactionID: transactionID)
                }
            } catch {
                throw BeModUpdateHealthCoordinatorError.rollbackFailed
            }
            throw updateError
        }
    }

    /// Must run before the host consumes candidate configuration or exposes MOD APIs.
    /// A process death before health confirmation forces restoration of the previous version.
    @discardableResult
    public func recoverBeforeHostStartup(
        restorePrevious: (_ previousVersion: String) throws -> Void
    ) throws -> BeModUpdateHealthRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let record = try store.recoverAfterRelaunch(),
              record.status == .rollbackRequired else {
            return try store.current()
        }
        do {
            try restorePrevious(record.previousVersion)
            return try store.markRollbackCompleted(transactionID: record.transactionID)
        } catch {
            throw BeModUpdateHealthCoordinatorError.rollbackFailed
        }
    }
}
