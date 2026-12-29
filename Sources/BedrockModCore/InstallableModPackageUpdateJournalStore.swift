import Foundation

public struct InstallableModPackageUpdateJournalRecord: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case activationPending
        case committed
    }

    public let transactionID: UUID
    public let installedPackage: InstallableModPackageReference
    public let previousEnabledPackages: [InstallableModPackageReference]
    /// True when the exact package version existed before the transaction began.
    /// Recovery must never delete a package it did not create.
    public var packageExistedBeforeTransaction: Bool
    /// False only for journals written by older versions that did not record ownership.
    /// Unknown ownership must fail safe: recovery may restore activation, but never delete.
    public let packageOwnershipWasRecorded: Bool
    public var phase: Phase

    private enum CodingKeys: String, CodingKey {
        case transactionID, installedPackage, previousEnabledPackages, packageExistedBeforeTransaction, phase
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        transactionID = try values.decode(UUID.self, forKey: .transactionID)
        installedPackage = try values.decode(InstallableModPackageReference.self, forKey: .installedPackage)
        previousEnabledPackages = try values.decode([InstallableModPackageReference].self, forKey: .previousEnabledPackages)
        packageOwnershipWasRecorded = values.contains(.packageExistedBeforeTransaction)
        packageExistedBeforeTransaction = try values.decodeIfPresent(Bool.self, forKey: .packageExistedBeforeTransaction) ?? true
        phase = try values.decode(Phase.self, forKey: .phase)
    }

    public init(
        transactionID: UUID = UUID(),
        installedPackage: InstallableModPackageReference,
        previousEnabledPackages: [InstallableModPackageReference],
        packageExistedBeforeTransaction: Bool = false,
        phase: Phase = .activationPending
    ) {
        self.transactionID = transactionID
        self.installedPackage = installedPackage
        self.previousEnabledPackages = previousEnabledPackages
        self.packageExistedBeforeTransaction = packageExistedBeforeTransaction
        self.packageOwnershipWasRecorded = true
        self.phase = phase
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(transactionID, forKey: .transactionID)
        try values.encode(installedPackage, forKey: .installedPackage)
        try values.encode(previousEnabledPackages, forKey: .previousEnabledPackages)
        try values.encode(packageExistedBeforeTransaction, forKey: .packageExistedBeforeTransaction)
        try values.encode(phase, forKey: .phase)
    }
}

public enum InstallableModPackageUpdateJournalError: Error, Equatable {
    case journalAlreadyExists
    case missingJournal
    case transactionMismatch
    case invalidJournal
    case unsafeJournalPath
    case journalTooLarge
}

/// A single-record, atomic journal for the install/activation boundary.
/// Pending transactions restore the complete previous enablement set on recovery.
public final class InstallableModPackageUpdateJournalStore {
    private static let modIDExpression = try! NSRegularExpression(pattern: "^[a-z0-9]+([.-][a-z0-9]+)+$")
    public static let maximumJournalBytes = 64 * 1024
    public let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public static func defaultFileURL(fileManager: FileManager = .default) throws -> URL {
        let packageRoot = try InstallableModPackageStore.defaultRootURL(fileManager: fileManager)
        return packageRoot.deletingLastPathComponent()
            .appendingPathComponent("State", isDirectory: true)
            .appendingPathComponent("package-update-journal.json", isDirectory: false)
    }

    public func load() throws -> InstallableModPackageUpdateJournalRecord? {
        lock.lock()
        defer { lock.unlock() }
        return try loadUnlocked()
    }

    public func begin(_ record: InstallableModPackageUpdateJournalRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        guard try loadUnlocked() == nil else {
            throw InstallableModPackageUpdateJournalError.journalAlreadyExists
        }
        try validate(record)
        try writeUnlocked(record)
    }

    public func markCommitted(transactionID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        guard var record = try loadUnlocked() else {
            throw InstallableModPackageUpdateJournalError.missingJournal
        }
        guard record.transactionID == transactionID else {
            throw InstallableModPackageUpdateJournalError.transactionMismatch
        }
        record.phase = .committed
        try writeUnlocked(record)
    }

    /// Records package ownership only after install returns successfully. A crash
    /// before this write conservatively preserves the package during recovery.
    public func recordPackageOwnership(
        transactionID: UUID,
        packageExistedBeforeTransaction: Bool
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        guard var record = try loadUnlocked() else {
            throw InstallableModPackageUpdateJournalError.missingJournal
        }
        guard record.transactionID == transactionID,
              record.phase == .activationPending else {
            throw InstallableModPackageUpdateJournalError.transactionMismatch
        }
        record.packageExistedBeforeTransaction = packageExistedBeforeTransaction
        try writeUnlocked(record)
    }

    public func clear() throws {
        lock.lock()
        defer { lock.unlock() }
        try rejectSymlink(at: fileURL)
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try validateExistingFile()
        try fileManager.removeItem(at: fileURL)
    }

    /// Call once during host startup, before package enablement is consumed.
    /// A pending transaction is rolled back; a committed transaction is retained.
    @discardableResult
    public func recover(
        activationStore: InstallableModPackageActivationStore,
        packageStore: InstallableModPackageStore
    ) throws -> Bool {
        guard let record = try load() else { return false }
        let isInstalled = try packageStore.containsInstalledPackage(
            modID: record.installedPackage.modID,
            version: record.installedPackage.version
        )
        if record.phase == .activationPending || !isInstalled {
            // A committed activation whose package has disappeared is not usable.
            // Restore the previous known state instead of retaining a dangling reference.
            _ = try activationStore.replaceEnabledPackages(record.previousEnabledPackages)
        }
        if record.phase == .activationPending, isInstalled,
           record.packageOwnershipWasRecorded,
           !record.packageExistedBeforeTransaction {
            try packageStore.remove(
                modID: record.installedPackage.modID,
                version: record.installedPackage.version
            )
        }
        try clear()
        return true
    }

    private func loadUnlocked() throws -> InstallableModPackageUpdateJournalRecord? {
        try validateParentDirectoriesIfPresent()
        try rejectSymlink(at: fileURL)
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        try validateExistingFile()
        let data = try Data(contentsOf: fileURL)
        guard data.count <= Self.maximumJournalBytes else {
            throw InstallableModPackageUpdateJournalError.journalTooLarge
        }
        guard let record = try? JSONDecoder().decode(InstallableModPackageUpdateJournalRecord.self, from: data) else {
            throw InstallableModPackageUpdateJournalError.invalidJournal
        }
        try validate(record)
        return record
    }

    private func validateParentDirectoriesIfPresent() throws {
        let parent = fileURL.deletingLastPathComponent()
        for directory in [parent, parent.deletingLastPathComponent()] {
            try rejectSymlink(at: directory)
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw InstallableModPackageUpdateJournalError.unsafeJournalPath
            }
        }
    }

    private func writeUnlocked(_ record: InstallableModPackageUpdateJournalRecord) throws {
        try validate(record)
        let directory = fileURL.deletingLastPathComponent()
        // Check the existing state-root ancestor before creating the journal
        // directory; recursive creation could traverse a pre-existing symlink.
        let ancestor = directory.deletingLastPathComponent()
        try rejectSymlink(at: ancestor)
        try rejectSymlink(at: directory)
        try rejectSymlink(at: fileURL)
        let ancestorValues = try ancestor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard ancestorValues.isDirectory == true, ancestorValues.isSymbolicLink != true else {
            throw InstallableModPackageUpdateJournalError.unsafeJournalPath
        }
        if fileManager.fileExists(atPath: directory.path) {
            let existingValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard existingValues.isDirectory == true, existingValues.isSymbolicLink != true else {
                throw InstallableModPackageUpdateJournalError.unsafeJournalPath
            }
        } else {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw InstallableModPackageUpdateJournalError.unsafeJournalPath
        }
        if fileManager.fileExists(atPath: fileURL.path) {
            try validateExistingFile()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(record)
        guard data.count <= Self.maximumJournalBytes else {
            throw InstallableModPackageUpdateJournalError.journalTooLarge
        }
        try data.write(to: fileURL, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private func validateExistingFile() throws {
        try validateParentDirectoriesIfPresent()
        try rejectSymlink(at: fileURL)
        let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw InstallableModPackageUpdateJournalError.unsafeJournalPath
        }
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        guard let size = attributes[.size] as? NSNumber,
              size.uint64Value <= UInt64(Self.maximumJournalBytes) else {
            throw InstallableModPackageUpdateJournalError.journalTooLarge
        }
    }

    private func rejectSymlink(at url: URL) throws {
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw InstallableModPackageUpdateJournalError.unsafeJournalPath
        }
    }

    private static func isValidModID(_ value: String) -> Bool {
        guard value.utf8.count <= 128 else { return false }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return modIDExpression.firstMatch(in: value, range: range)?.range == range
    }

    private func validate(_ record: InstallableModPackageUpdateJournalRecord) throws {
        guard record.previousEnabledPackages.count <= InstallableModPackageActivationStore.maximumEnabledPackages,
              Set(record.previousEnabledPackages).count == record.previousEnabledPackages.count,
              Self.isValidModID(record.installedPackage.modID),
              BeModVersion(record.installedPackage.version) != nil else {
            throw InstallableModPackageUpdateJournalError.invalidJournal
        }
        var previousModIDs = Set<String>()
        for reference in record.previousEnabledPackages {
            guard Self.isValidModID(reference.modID),
                  BeModVersion(reference.version) != nil,
                  previousModIDs.insert(reference.modID).inserted else {
                throw InstallableModPackageUpdateJournalError.invalidJournal
            }
        }
    }
}
