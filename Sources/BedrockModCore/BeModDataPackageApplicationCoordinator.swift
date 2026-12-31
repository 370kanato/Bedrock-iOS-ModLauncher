import Foundation

public enum BeModDataPackageApplicationStatus: String, Codable, Sendable {
    case stored
    case validated
    case compatible
    case staged
    case applied
    case active
    case failed
}

public struct BeModDataPackageApplicationReceipt: Codable, Equatable, Sendable {
    public let packageID: String
    public let packageVersion: String
    public let gameFingerprint: BeModGameBuildFingerprint
    public let adapterEvidence: BeModGameAdapterEvidence?
    public var status: BeModDataPackageApplicationStatus
    public var adapterToken: String?
    public var failureCode: String?
    public var updatedAt: Date
}

public enum BeModDataPackageApplicationError: Error, Equatable {
    case incompatibleGameBuild
    case invalidAdapterToken
    case adapterDidNotActivate
    case unsafeReceiptStore
    case corruptReceiptStore
    case adapterUnavailable
}

/// Implemented only by trusted, build-specific host code. A .bedatapack cannot
/// provide or replace this adapter. The adapter must use the game's verified
/// resource registration path and must not expose guessed offsets or hooks.
public protocol BeModDataPackageResourceAdapter: Sendable {
    var evidence: BeModGameAdapterEvidence { get }
    func stage(package: InstalledBeModDataPackage) throws -> String
    func apply(stagingToken: String, package: InstalledBeModDataPackage) throws
    func isActive(package: InstalledBeModDataPackage) throws -> Bool
    func rollback(stagingToken: String) throws
}

/// Persists the last known application phase. A receipt is evidence of what the
/// host adapter reported, not proof that Minecraft consumed the resources.
public final class BeModDataPackageApplicationReceiptStore {
    private struct FileFormat: Codable {
        let schemaVersion: Int
        var receipts: [String: BeModDataPackageApplicationReceipt]
    }

    public static let maximumFileBytes = 256 * 1024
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
            .appendingPathComponent("data-package-application-receipts.json", isDirectory: false)
    }

    public func receipt(packageID: String, version: String) throws -> BeModDataPackageApplicationReceipt? {
        try Self.lock.withDataPackageReceiptLock { try loadUnlocked().receipts[Self.key(packageID, version)] }
    }

    fileprivate func save(_ receipt: BeModDataPackageApplicationReceipt) throws {
        try Self.lock.withDataPackageReceiptLock {
            var file = try loadUnlocked()
            var updated = receipt
            updated.updatedAt = Date()
            file.receipts[Self.key(updated.packageID, updated.packageVersion)] = updated
            try saveUnlocked(file)
        }
    }

    private static func key(_ id: String, _ version: String) -> String { "\(id)|\(version)" }

    private func loadUnlocked() throws -> FileFormat {
        let manager = FileManager.default
        let parent = fileURL.deletingLastPathComponent()
        for url in [parent.deletingLastPathComponent(), parent, fileURL] {
            if (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw BeModDataPackageApplicationError.unsafeReceiptStore
            }
        }
        if !manager.fileExists(atPath: parent.path) {
            try manager.createDirectory(at: parent, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
        }
        guard let values = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else {
            throw BeModDataPackageApplicationError.unsafeReceiptStore
        }
        guard manager.fileExists(atPath: fileURL.path) else {
            return FileFormat(schemaVersion: 1, receipts: [:])
        }
        guard let fileValues = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              fileValues.isRegularFile == true, fileValues.isSymbolicLink != true,
              let attributes = try? manager.attributesOfItem(atPath: fileURL.path),
              let size = attributes[.size] as? NSNumber,
              size.uint64Value <= UInt64(Self.maximumFileBytes) else {
            throw BeModDataPackageApplicationError.unsafeReceiptStore
        }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        guard data.count <= Self.maximumFileBytes,
              let decoded = try? JSONDecoder().decode(FileFormat.self, from: data),
              decoded.schemaVersion == 1, decoded.receipts.count <= 256,
              decoded.receipts.allSatisfy({ key, receipt in
                  key == Self.key(receipt.packageID, receipt.packageVersion) &&
                  receipt.packageID.range(of: "^[a-z0-9]+([.-][a-z0-9]+)+$", options: .regularExpression) != nil &&
                  receipt.packageVersion.range(of: "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$", options: .regularExpression) != nil &&
                  (receipt.adapterToken == nil || (receipt.adapterToken!.utf8.count <= 128 && receipt.adapterToken!.range(of: "^[A-Za-z0-9._:-]+$", options: .regularExpression) != nil)) &&
                  (![.staged, .applied, .active].contains(receipt.status) || receipt.adapterToken != nil) &&
                  (receipt.failureCode == nil || receipt.failureCode!.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil) &&
                  ((receipt.status == .failed) == (receipt.failureCode != nil)) &&
                  (![.compatible, .staged, .applied, .active].contains(receipt.status) || (receipt.adapterEvidence?.isComplete == true && receipt.adapterEvidence?.fingerprint == receipt.gameFingerprint))
              }) else {
            throw BeModDataPackageApplicationError.corruptReceiptStore
        }
        return decoded
    }

    private func saveUnlocked(_ file: FileFormat) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(file)
        guard data.count <= Self.maximumFileBytes else {
            throw BeModDataPackageApplicationError.corruptReceiptStore
        }
        try data.write(to: fileURL, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

public final class BeModDataPackageApplicationCoordinator {
    private let receiptStore: BeModDataPackageApplicationReceiptStore
    private let lock = NSLock()

    public init(receiptStore: BeModDataPackageApplicationReceiptStore) {
        self.receiptStore = receiptStore
    }

    @discardableResult
    public func apply(
        package: InstalledBeModDataPackage,
        candidateFingerprint: BeModGameBuildFingerprint,
        adapter: any BeModDataPackageResourceAdapter
    ) throws -> BeModDataPackageApplicationReceipt {
        lock.lock()
        defer { lock.unlock() }

        let inspected = try BeModDataPackageInspector.inspect(extractedPackageAt: package.packageURL)
        guard inspected.manifest.id == package.manifest.id,
              inspected.manifest.version == package.manifest.version else {
            throw BeModDataPackageStoreError.invalidPackageDirectory
        }
        var receipt = BeModDataPackageApplicationReceipt(
            packageID: inspected.manifest.id,
            packageVersion: inspected.manifest.version,
            gameFingerprint: candidateFingerprint,
            adapterEvidence: adapter.evidence,
            status: .validated,
            adapterToken: nil,
            failureCode: nil,
            updatedAt: Date()
        )
        try receiptStore.save(receipt)

        guard (inspected.manifest.target.minecraftVersions ?? []).contains(candidateFingerprint.shortVersion ?? ""),
              BeModGameAdapterEvidenceGate(evidence: adapter.evidence).matches(candidateFingerprint) else {
            receipt.status = .failed
            receipt.failureCode = "game.build.incompatible"
            try receiptStore.save(receipt)
            throw BeModDataPackageApplicationError.incompatibleGameBuild
        }
        receipt.status = .compatible
        try receiptStore.save(receipt)

        let token: String
        do {
            token = try adapter.stage(package: package)
        } catch {
            receipt.status = .failed
            receipt.failureCode = "adapter.stage.failed"
            try? receiptStore.save(receipt)
            throw error
        }
        guard !token.isEmpty, token.utf8.count <= 128,
              token.range(of: "^[A-Za-z0-9._:-]+$", options: .regularExpression) != nil else {
            try? adapter.rollback(stagingToken: token)
            receipt.status = .failed
            receipt.failureCode = "adapter.token.invalid"
            try receiptStore.save(receipt)
            throw BeModDataPackageApplicationError.invalidAdapterToken
        }
        receipt.adapterToken = token
        receipt.status = .staged
        do {
            try receiptStore.save(receipt)
        } catch {
            try? adapter.rollback(stagingToken: token)
            throw error
        }

        do {
            try adapter.apply(stagingToken: token, package: package)
            receipt.status = .applied
            try receiptStore.save(receipt)
            guard try adapter.isActive(package: package) else {
                throw BeModDataPackageApplicationError.adapterDidNotActivate
            }
            receipt.status = .active
            try receiptStore.save(receipt)
            return receipt
        } catch {
            let applyError = error
            do {
                try adapter.rollback(stagingToken: token)
            } catch {
                receipt.status = .failed
                receipt.failureCode = "adapter.rollback.failed"
                try? receiptStore.save(receipt)
                throw error
            }
            receipt.status = .failed
            receipt.failureCode = "adapter.apply.failed"
            try receiptStore.save(receipt)
            throw applyError
        }
    }
}

private extension NSLock {
    func withDataPackageReceiptLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
