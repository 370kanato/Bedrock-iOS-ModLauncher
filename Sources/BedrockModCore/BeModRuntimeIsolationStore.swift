import Foundation

/// A MOD identity includes its exact package bytes and runtime ABI. A replacement
/// package therefore never inherits quarantine from an older digest.
public struct BeModRuntimeIdentity: Codable, Hashable, Sendable {
    public let id: String
    public let packageVersion: String
    public let packageDigest: String
    public let runtimeABI: UInt32

    public init(id: String, packageVersion: String, packageDigest: String, runtimeABI: UInt32) throws {
        guard id.range(of: "^[a-z0-9]+([.-][a-z0-9]+)+$", options: .regularExpression) != nil,
              id.utf8.count <= 128,
              !packageVersion.isEmpty, packageVersion.utf8.count <= 64,
              packageVersion.range(of: "^[0-9A-Za-z.+-]+$", options: .regularExpression) != nil,
              packageDigest.utf8.count == 64,
              packageDigest.utf8.allSatisfy({
                  (48...57).contains($0) || (97...102).contains($0)
              }),
              runtimeABI > 0 else {
            throw BeModRuntimeIsolationError.invalidIdentity
        }
        self.id = id
        self.packageVersion = packageVersion
        self.packageDigest = packageDigest
        self.runtimeABI = runtimeABI
    }

    fileprivate var storageKey: String {
        "\(id)|\(packageVersion)|\(packageDigest)|\(runtimeABI)"
    }
}

public enum BeModRuntimeFailureClass: String, Codable, Sendable {
    case packageRejected
    case incompatibleTarget
    case permissionDenied
    case permissionRevoked
    case resourceLimit
    case wasmTrap
    case hostAPIError
    case lifecycleTimeout
    case hostIntegrityFailure
    case processInterrupted
}

public enum BeModRuntimeObservedState: String, Codable, Sendable {
    case discovered, validated, awaitingConsent, ready, starting, running
    case stopping, failed, quarantined, incompatible
}

public enum BeModRuntimeIsolationError: Error, Equatable {
    case invalidIdentity
    case unsafeStorePath
    case corruptStore
    case quarantined
    case identityNotFound
    case recordLimitReached
}

public struct BeModRuntimeFailure: Codable, Equatable, Sendable {
    public let failureClass: BeModRuntimeFailureClass
    public let stableCode: String
    public let callback: String?
    public let occurredAt: Date
    public let transient: Bool

    public init(
        failureClass: BeModRuntimeFailureClass,
        stableCode: String,
        callback: String? = nil,
        occurredAt: Date = Date(),
        transient: Bool = false
    ) throws {
        guard stableCode.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil,
              callback == nil || callback!.utf8.count <= 96 else {
            throw BeModRuntimeIsolationError.corruptStore
        }
        self.failureClass = failureClass
        self.stableCode = stableCode
        self.callback = callback
        self.occurredAt = occurredAt
        self.transient = transient
    }
}

public struct BeModRuntimeRecord: Codable, Equatable, Sendable {
    public let identity: BeModRuntimeIdentity
    public var desiredEnabled: Bool
    public var observedState: BeModRuntimeObservedState
    public var transitionSequence: UInt64
    public var lastFailure: BeModRuntimeFailure?
    public var recentFailures: [BeModRuntimeFailure]
    public var quarantineReason: String?
    public var quarantinedAt: Date?
    public var userClearedAt: Date?

    fileprivate init(identity: BeModRuntimeIdentity) {
        self.identity = identity
        self.desiredEnabled = false
        self.observedState = .discovered
        self.transitionSequence = 0
        self.lastFailure = nil
        self.recentFailures = []
        self.quarantineReason = nil
        self.quarantinedAt = nil
        self.userClearedAt = nil
    }

    public var mayScheduleCallbacks: Bool {
        desiredEnabled && observedState == .running && quarantinedAt == nil
    }

    /// The stop lifecycle callback is the only guest callback allowed after a
    /// disable request has moved a running MOD into the stopping state.
    public func mayInvokeCallback(_ callback: String) -> Bool {
        if callback == "bemod_on_stop" {
            return quarantinedAt == nil && (
                (desiredEnabled && observedState == .running) ||
                (!desiredEnabled && observedState == .stopping)
            )
        }
        return mayScheduleCallbacks
    }
}

public struct BeModRuntimeInvocationFailure: Error, Sendable {
    public let failureClass: BeModRuntimeFailureClass
    public let stableCode: String
    public let transient: Bool

    public init(failureClass: BeModRuntimeFailureClass, stableCode: String, transient: Bool = false) {
        self.failureClass = failureClass
        self.stableCode = stableCode
        self.transient = transient
    }
}

/// Durable per-package failure isolation. The runtime dispatcher must route
/// every host-controlled guest callback through invoke(_:callback:operation:).
/// This store cannot attribute
/// process-fatal native crashes and is not a substitute for a Wasm sandbox.
public final class BeModRuntimeIsolationStore {
    private struct FileFormat: Codable {
        let schemaVersion: Int
        var records: [String: BeModRuntimeRecord]
    }

    public static let failureWindow: TimeInterval = 10 * 60
    public static let repeatedFailureThreshold = 3
    public static let maximumRecords = 256
    public static let maximumFileBytes = 1024 * 1024

    private static let processLock = NSLock()
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL.standardizedFileURL
    }

    public static func defaultFileURL(fileManager: FileManager = .default) throws -> URL {
        guard let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return support
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("runtime-isolation.json", isDirectory: false)
    }

    public func record(for identity: BeModRuntimeIdentity) throws -> BeModRuntimeRecord? {
        try withLock { try loadUnlocked().records[identity.storageKey] }
    }

    public func allRecords() throws -> [BeModRuntimeRecord] {
        try withLock {
            try loadUnlocked().records.values.sorted {
                $0.identity.storageKey < $1.identity.storageKey
            }
        }
    }

    public func setDesiredEnabled(_ enabled: Bool, for identity: BeModRuntimeIdentity) throws {
        try withLock {
            var file = try loadUnlocked()
            var record = file.records[identity.storageKey] ?? BeModRuntimeRecord(identity: identity)
            record.desiredEnabled = enabled
            if !enabled {
                if record.observedState == .running || record.observedState == .starting {
                    record.observedState = .stopping
                } else if record.observedState == .ready {
                    record.observedState = .discovered
                }
            } else if record.quarantinedAt == nil, record.observedState == .discovered {
                record.observedState = .ready
            }
            try advance(&record)
            file.records[identity.storageKey] = record
            try saveUnlocked(file)
        }
    }

    /// Runs one host-controlled guest callback only while this exact package identity
    /// is enabled and not quarantined. Every callback must pass through this method.
    /// WASM traps/timeouts are attributed to this package; unknown host errors are
    /// recorded as transient host API failures and do not trigger quarantine.
    public func invoke<T>(
        _ identity: BeModRuntimeIdentity,
        callback: String,
        operation: () throws -> T
    ) throws -> T {
        guard callback.range(of: "^[a-zA-Z0-9_]{1,96}$", options: .regularExpression) != nil else {
            throw BeModRuntimeIsolationError.invalidIdentity
        }
        guard let current = try record(for: identity), current.mayInvokeCallback(callback) else {
            throw BeModRuntimeIsolationError.quarantined
        }
        do {
            return try operation()
        } catch let failure as BeModRuntimeInvocationFailure {
            let recorded = try BeModRuntimeFailure(
                failureClass: failure.failureClass,
                stableCode: failure.stableCode,
                callback: callback,
                transient: failure.transient
            )
            _ = try recordFailure(recorded, for: identity)
            throw failure
        } catch {
            let recorded = try BeModRuntimeFailure(
                failureClass: .hostAPIError,
                stableCode: "host.callback.error",
                callback: callback,
                transient: true
            )
            _ = try recordFailure(recorded, for: identity)
            throw error
        }
    }

    /// Reconciles process-local states left behind by a previous app process.
    /// Call only once when creating a fresh runtime manager, before it admits any
    /// sessions; this must never run while this process has live guest handles.
    @discardableResult
    public func recoverInterruptedSessions() throws -> Int {
        try withLock {
            var file = try loadUnlocked()
            var recovered = 0
            for key in Array(file.records.keys) {
                guard var record = file.records[key] else { continue }
                guard record.observedState == .starting ||
                      record.observedState == .running ||
                      record.observedState == .stopping else {
                    continue
                }
                if record.quarantinedAt != nil {
                    record.observedState = .quarantined
                } else {
                    record.observedState = record.desiredEnabled ? .ready : .discovered
                }
                try advance(&record)
                file.records[key] = record
                recovered += 1
            }
            if recovered > 0 {
                try saveUnlocked(file)
            }
            return recovered
        }
    }

    /// Marks every stored identity for a MOD ID disabled and stopped.
    /// Call only after its manager has synchronously torn down any live session,
    /// or when no runtime composition exists and therefore no session can be live.
    @discardableResult
    public func markAllStoppedAndDisabled(forMODID modID: String) throws -> Int {
        try withLock {
            var file = try loadUnlocked()
            var updated = 0
            for key in Array(file.records.keys) {
                guard var record = file.records[key], record.identity.id == modID else { continue }
                let nextState: BeModRuntimeObservedState
                if record.quarantinedAt != nil || record.observedState == .quarantined {
                    nextState = .quarantined
                } else if record.observedState == .failed {
                    nextState = .failed
                } else {
                    nextState = .discovered
                }
                guard record.desiredEnabled || record.observedState != nextState else { continue }
                record.desiredEnabled = false
                record.observedState = nextState
                try advance(&record)
                file.records[key] = record
                updated += 1
            }
            if updated > 0 {
                try saveUnlocked(file)
            }
            return updated
        }
    }

    /// Marks a host-controlled instance as running only if it is enabled and not quarantined.
    public func markRunning(_ identity: BeModRuntimeIdentity) throws {
        try withLock {
            var file = try loadUnlocked()
            guard var record = file.records[identity.storageKey] else {
                throw BeModRuntimeIsolationError.identityNotFound
            }
            guard record.desiredEnabled, record.quarantinedAt == nil else {
                throw BeModRuntimeIsolationError.quarantined
            }
            record.observedState = .running
            try advance(&record)
            file.records[identity.storageKey] = record
            try saveUnlocked(file)
        }
    }

    /// Resource exhaustion and host-integrity failures quarantine immediately.
    /// Attributable Wasm traps and lifecycle timeouts quarantine after three events
    /// in the rolling ten-minute window.
    /// Transient host service failures are recorded but do not count toward quarantine.
    @discardableResult
    public func recordFailure(
        _ failure: BeModRuntimeFailure,
        for identity: BeModRuntimeIdentity
    ) throws -> BeModRuntimeRecord {
        try withLock {
            var file = try loadUnlocked()
            var record = file.records[identity.storageKey] ?? BeModRuntimeRecord(identity: identity)
            record.lastFailure = failure
            let attributable = !failure.transient &&
                (failure.failureClass == .wasmTrap || failure.failureClass == .lifecycleTimeout)
            if failure.failureClass == .packageRejected {
                record.desiredEnabled = false
                record.observedState = .failed
            }
            if attributable {
                if record.observedState != .running { record.observedState = .failed }
                record.recentFailures.append(failure)
            }
            let cutoff = failure.occurredAt.addingTimeInterval(-Self.failureWindow)
            record.recentFailures = Array(record.recentFailures
                .filter { $0.occurredAt >= cutoff }
                .sorted { $0.occurredAt < $1.occurredAt }
                .suffix(32))

            let immediate = failure.failureClass == .resourceLimit ||
                failure.failureClass == .hostIntegrityFailure
            let repeated = attributable && record.recentFailures.count >= Self.repeatedFailureThreshold
            if immediate || repeated {
                record.observedState = .quarantined
                record.quarantinedAt = failure.occurredAt
                record.quarantineReason = failure.stableCode
            }
            try advance(&record)
            file.records[identity.storageKey] = record
            try trim(&file)
            try saveUnlocked(file)
            return record
        }
    }

    /// Completes an ordinary host-controlled shutdown. Quarantined or failed
    /// identities are never reset by teardown; only an explicit recovery action may do so.
    public func markStopped(_ identity: BeModRuntimeIdentity) throws {
        try withLock {
            var file = try loadUnlocked()
            guard var record = file.records[identity.storageKey] else {
                throw BeModRuntimeIsolationError.identityNotFound
            }
            guard record.quarantinedAt == nil, record.observedState != .failed else { return }
            guard record.observedState == .running || record.observedState == .stopping else { return }
            record.observedState = record.desiredEnabled ? .ready : .discovered
            try advance(&record)
            file.records[identity.storageKey] = record
            try saveUnlocked(file)
        }
    }

    /// Clearing quarantine is an explicit user action. It never enables the MOD.
    public func clearQuarantine(for identity: BeModRuntimeIdentity, at date: Date = Date()) throws {
        try withLock {
            var file = try loadUnlocked()
            guard var record = file.records[identity.storageKey] else {
                throw BeModRuntimeIsolationError.identityNotFound
            }
            record.quarantinedAt = nil
            record.quarantineReason = nil
            record.userClearedAt = date
            record.recentFailures = []
            record.observedState = record.desiredEnabled ? .ready : .discovered
            try advance(&record)
            file.records[identity.storageKey] = record
            try saveUnlocked(file)
        }
    }

    private func advance(_ record: inout BeModRuntimeRecord) throws {
        let (next, overflow) = record.transitionSequence.addingReportingOverflow(1)
        guard !overflow else { throw BeModRuntimeIsolationError.corruptStore }
        record.transitionSequence = next
    }

    private func trim(_ file: inout FileFormat) throws {
        guard file.records.count <= Self.maximumRecords else {
            let removable = file.records
                .filter { $0.value.quarantinedAt == nil && !$0.value.desiredEnabled }
                .sorted { ($0.value.lastFailure?.occurredAt ?? .distantPast) <
                          ($1.value.lastFailure?.occurredAt ?? .distantPast) }
            let excess = file.records.count - Self.maximumRecords
            guard removable.count >= excess else { throw BeModRuntimeIsolationError.recordLimitReached }
            for item in removable.prefix(excess) { file.records.removeValue(forKey: item.key) }
        }
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        return try body()
    }

    private func loadUnlocked() throws -> FileFormat {
        let manager = FileManager.default
        let parent = fileURL.deletingLastPathComponent()
        let ancestor = parent.deletingLastPathComponent()
        for url in [ancestor, parent, fileURL] {
            if (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw BeModRuntimeIsolationError.unsafeStorePath
            }
        }
        if !manager.fileExists(atPath: parent.path) {
            try manager.createDirectory(at: parent, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
        }
        guard let parentValues = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              parentValues.isDirectory == true, parentValues.isSymbolicLink != true else {
            throw BeModRuntimeIsolationError.unsafeStorePath
        }
        guard manager.fileExists(atPath: fileURL.path) else {
            return FileFormat(schemaVersion: 1, records: [:])
        }
        guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BeModRuntimeIsolationError.unsafeStorePath
        }
        let attributes = try manager.attributesOfItem(atPath: fileURL.path)
        guard let storedSize = attributes[.size] as? NSNumber,
              storedSize.uint64Value <= UInt64(Self.maximumFileBytes) else {
            throw BeModRuntimeIsolationError.corruptStore
        }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard data.count <= Self.maximumFileBytes,
              let decoded = try? decoder.decode(FileFormat.self, from: data),
              decoded.schemaVersion == 1,
              decoded.records.count <= Self.maximumRecords else {
            throw BeModRuntimeIsolationError.corruptStore
        }
        for (key, record) in decoded.records {
            guard key == record.identity.storageKey,
                  (try? BeModRuntimeIdentity(
                    id: record.identity.id,
                    packageVersion: record.identity.packageVersion,
                    packageDigest: record.identity.packageDigest,
                    runtimeABI: record.identity.runtimeABI
                  )) == record.identity,
                  record.transitionSequence > 0,
                  record.recentFailures.count <= 32,
                  record.recentFailures.allSatisfy({
                      $0.stableCode.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil &&
                      ($0.callback == nil || $0.callback!.utf8.count <= 96)
                  }),
                  (record.quarantinedAt == nil) == (record.quarantineReason == nil),
                  (record.quarantinedAt != nil) == (record.observedState == .quarantined),
                  record.quarantineReason == nil || record.quarantineReason!.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil,
                  record.lastFailure == nil || record.lastFailure!.stableCode.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil else {
                throw BeModRuntimeIsolationError.corruptStore
            }
        }
        return decoded
    }

    private func saveUnlocked(_ file: FileFormat) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        guard data.count <= Self.maximumFileBytes else { throw BeModRuntimeIsolationError.recordLimitReached }
        try data.write(to: fileURL, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
