import Foundation

public enum BeModUpdateHealthCheck: String, Codable, CaseIterable, Hashable, Sendable {
    case hostStarted
    case settingsStoreReadable
    case packageStoreReadable
    case modMenuReady
    case runtimeBridgeReady
    case releaseTrustReady
}

public enum BeModUpdateHealthStatus: String, Codable, Sendable {
    case pending
    case healthy
    case rollbackRequired
    case rolledBack
}

public struct BeModUpdateHealthRecord: Codable, Equatable, Sendable {
    public let transactionID: UUID
    public let componentID: String
    public let previousVersion: String
    public let candidateVersion: String
    public let startedAt: Date
    public var status: BeModUpdateHealthStatus
    public var successfulChecks: Set<BeModUpdateHealthCheck>
    public var failureCode: String?
    public var completedAt: Date?
}

public enum BeModUpdateHealthError: Error, Equatable {
    case invalidIdentity
    case unsafeStorePath
    case corruptStore
    case noPendingUpdate
    case updateAlreadyPending
    case invalidFailureCode
    case incompleteHealthChecks
    case invalidTransition
}

/// Durable post-update health gate. It records proof of required host checks but
/// does not perform installation or rollback itself; the update coordinator must
/// restore the previous known-good package when rollbackRequired is returned.
public final class BeModUpdateHealthStore {
    private struct FileFormat: Codable {
        let schemaVersion: Int
        var record: BeModUpdateHealthRecord?
    }

    public static let requiredChecks = Set(BeModUpdateHealthCheck.allCases)
    public static let maximumFileBytes = 64 * 1024
    private static let lock = NSLock()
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
            .appendingPathComponent("update-health.json", isDirectory: false)
    }

    public func current() throws -> BeModUpdateHealthRecord? {
        try Self.lock.withBeModUpdateHealthLock { try loadUnlocked().record }
    }

    public func begin(
        componentID: String,
        previousVersion: String,
        candidateVersion: String,
        transactionID: UUID = UUID(),
        at date: Date = Date()
    ) throws -> BeModUpdateHealthRecord {
        try Self.lock.withBeModUpdateHealthLock {
            var file = try loadUnlocked()
            if let status = file.record?.status,
               status == .pending || status == .rollbackRequired {
                throw BeModUpdateHealthError.updateAlreadyPending
            }
            guard Self.validIdentifier(componentID),
                  BeModVersion(previousVersion) != nil,
                  BeModVersion(candidateVersion) != nil,
                  previousVersion != candidateVersion else {
                throw BeModUpdateHealthError.invalidIdentity
            }
            let record = BeModUpdateHealthRecord(
                transactionID: transactionID,
                componentID: componentID,
                previousVersion: previousVersion,
                candidateVersion: candidateVersion,
                startedAt: date,
                status: .pending,
                successfulChecks: [],
                failureCode: nil,
                completedAt: nil
            )
            file.record = record
            try saveUnlocked(file)
            return record
        }
    }

    @discardableResult
    public func recordSuccessfulCheck(
        _ check: BeModUpdateHealthCheck,
        transactionID: UUID
    ) throws -> BeModUpdateHealthRecord {
        try Self.lock.withBeModUpdateHealthLock {
            var file = try loadUnlocked()
            guard var record = file.record, record.transactionID == transactionID else {
                throw BeModUpdateHealthError.noPendingUpdate
            }
            guard record.status == .pending else { throw BeModUpdateHealthError.invalidTransition }
            record.successfulChecks.insert(check)
            if Self.requiredChecks.isSubset(of: record.successfulChecks) {
                record.status = .healthy
                record.completedAt = Date()
            }
            file.record = record
            try saveUnlocked(file)
            return record
        }
    }

    @discardableResult
    public func recordFailure(
        _ stableCode: String,
        transactionID: UUID,
        at date: Date = Date()
    ) throws -> BeModUpdateHealthRecord {
        try Self.lock.withBeModUpdateHealthLock {
            var file = try loadUnlocked()
            guard var record = file.record, record.transactionID == transactionID else {
                throw BeModUpdateHealthError.noPendingUpdate
            }
            guard record.status == .pending else {
                throw BeModUpdateHealthError.invalidTransition
            }
            guard stableCode.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil else {
                throw BeModUpdateHealthError.invalidFailureCode
            }
            record.status = .rollbackRequired
            record.failureCode = stableCode
            record.completedAt = date
            file.record = record
            try saveUnlocked(file)
            return record
        }
    }

    /// A pending update that survived process termination did not complete its
    /// health proof. Startup must roll it back before consuming candidate state.
    @discardableResult
    public func recoverAfterRelaunch(at date: Date = Date()) throws -> BeModUpdateHealthRecord? {
        try Self.lock.withBeModUpdateHealthLock {
            var file = try loadUnlocked()
            guard var record = file.record, record.status == .pending else {
                return file.record
            }
            record.status = .rollbackRequired
            record.failureCode = "health.relaunch.before.confirmation"
            record.completedAt = date
            file.record = record
            try saveUnlocked(file)
            return record
        }
    }

    @discardableResult
    public func markRollbackCompleted(transactionID: UUID, at date: Date = Date()) throws -> BeModUpdateHealthRecord {
        try Self.lock.withBeModUpdateHealthLock {
            var file = try loadUnlocked()
            guard var record = file.record, record.transactionID == transactionID else {
                throw BeModUpdateHealthError.noPendingUpdate
            }
            guard record.status == .rollbackRequired else {
                throw BeModUpdateHealthError.invalidTransition
            }
            record.status = .rolledBack
            record.completedAt = date
            file.record = record
            try saveUnlocked(file)
            return record
        }
    }

    public func clearCompletedRecord() throws {
        try Self.lock.withBeModUpdateHealthLock {
            var file = try loadUnlocked()
            guard let record = file.record,
                  record.status == .healthy || record.status == .rolledBack else {
                throw BeModUpdateHealthError.invalidTransition
            }
            file.record = nil
            try saveUnlocked(file)
        }
    }

    private static func validIdentifier(_ value: String) -> Bool {
        value.range(of: "^[a-z0-9][a-z0-9._-]{0,127}$", options: .regularExpression) != nil
    }

    private func loadUnlocked() throws -> FileFormat {
        let manager = FileManager.default
        let parent = fileURL.deletingLastPathComponent()
        let ancestor = parent.deletingLastPathComponent()
        for url in [ancestor, parent, fileURL] {
            if (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw BeModUpdateHealthError.unsafeStorePath
            }
        }
        if !manager.fileExists(atPath: parent.path) {
            try manager.createDirectory(at: parent, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
        }
        guard let parentValues = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              parentValues.isDirectory == true, parentValues.isSymbolicLink != true else {
            throw BeModUpdateHealthError.unsafeStorePath
        }
        guard manager.fileExists(atPath: fileURL.path) else {
            return FileFormat(schemaVersion: 1, record: nil)
        }
        guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BeModUpdateHealthError.unsafeStorePath
        }
        let attributes = try manager.attributesOfItem(atPath: fileURL.path)
        guard let size = attributes[.size] as? NSNumber,
              size.uint64Value <= UInt64(Self.maximumFileBytes) else {
            throw BeModUpdateHealthError.corruptStore
        }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(FileFormat.self, from: data),
              decoded.schemaVersion == 1 else {
            throw BeModUpdateHealthError.corruptStore
        }
        if let record = decoded.record {
            guard Self.validIdentifier(record.componentID),
                  BeModVersion(record.previousVersion) != nil,
                  BeModVersion(record.candidateVersion) != nil,
                  record.successfulChecks.count <= Self.requiredChecks.count,
                  record.status != .healthy || Self.requiredChecks.isSubset(of: record.successfulChecks),
                  (record.status == .rollbackRequired || record.status == .rolledBack) == (record.failureCode != nil),
                  record.failureCode == nil || record.failureCode!.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil else {
                throw BeModUpdateHealthError.corruptStore
            }
        }
        return decoded
    }

    private func saveUnlocked(_ file: FileFormat) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        guard data.count <= Self.maximumFileBytes else { throw BeModUpdateHealthError.corruptStore }
        try data.write(to: fileURL, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

private extension NSLock {
    func withBeModUpdateHealthLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
