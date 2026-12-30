import Foundation

public struct IncomingModArchiveIssue: Equatable, Sendable {
    public let fileName: String
    public let reason: String

    public init(fileName: String, reason: String) {
        self.fileName = fileName
        self.reason = reason
    }
}

public struct InstallableModPackageScanResult: Equatable, Sendable {
    public let packages: [InstalledModPackage]
    public let incomingIssues: [IncomingModArchiveIssue]

    public init(packages: [InstalledModPackage], incomingIssues: [IncomingModArchiveIssue]) {
        self.packages = packages
        self.incomingIssues = incomingIssues
    }
}

public struct InstalledModPackage: Equatable, Sendable {
    public let manifest: InstallableModManifest
    public let packageURL: URL
    public let payloadURL: URL
}

public enum InstallableModPackageStoreError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case unsafeStoreDirectory
    case duplicatePackage(String, String)
    case invalidPackageDirectory

    public var description: String {
        switch self {
        case .unsafeStoreDirectory: return "The MOD package store is not a safe directory"
        case .duplicatePackage(let id, let version): return "MOD package already installed: \(id)@\(version)"
        case .invalidPackageDirectory: return "The MOD package directory is invalid"
        }
    }
    public var errorDescription: String? { description }
}

/// File-app-visible storage facade for installable v2 packages.
/// Package files are validated before discovery; runtime execution remains separate.
public final class InstallableModPackageStore {
    public let rootURL: URL
    let fileManager: FileManager

    // Shared by every store instance in this process. Recursive because the
    // coordinator holds this lock across a transaction and calls store methods.
    private static let filesystemLock = NSRecursiveLock()
    // Incoming-folder scans/moves are serialized separately so they never race
    // while filesystemLock is deliberately released before coordinator entry.
    static let incomingImportLock = NSLock()

    func withExclusiveAccess<T>(_ operation: () throws -> T) rethrows -> T {
        Self.filesystemLock.lock()
        defer { Self.filesystemLock.unlock() }
        return try operation()
    }

    public init(rootURL: URL, fileManager: FileManager = .default) {
        self.rootURL = rootURL.standardizedFileURL
        self.fileManager = fileManager
    }

    /// The app's Documents directory is exposed by iOS Files when file sharing is enabled.
    /// Users can drop .bemod archives into Documents/BedrockIOSMods/Incoming.
    public static func defaultRootURL(fileManager: FileManager = .default) throws -> URL {
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return documents
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("Packages", isDirectory: true)
    }

    /// Returns valid installed packages. Incoming .bemod files are imported first.
    /// Invalid archives are left in Incoming for the user to inspect or remove.
    public func installedPackages() throws -> [InstalledModPackage] {
        try installedPackagesWithImportReport().packages
    }

    public func installedPackagesWithImportReport() throws -> InstallableModPackageScanResult {
        try withExclusiveAccess { try prepareRoot() }
        // Do not hold filesystemLock while importing: the coordinator acquires
        // its transaction lock before entering withExclusiveAccess.
        let incomingIssues = importIncomingArchivesBestEffort()
        let packages = try withExclusiveAccess { try discoverInstalledPackagesUnlocked() }
        return InstallableModPackageScanResult(packages: packages, incomingIssues: incomingIssues)
    }

    /// Returns installed packages without importing Incoming files. Transaction
    /// coordinators use this after Incoming processing so filesystem scans can be
    /// serialized without reversing the incoming-import/transaction lock order.
    func installedPackagesWithoutIncomingImport() throws -> [InstalledModPackage] {
        try withExclusiveAccess {
            try prepareRoot()
            return try discoverInstalledPackagesUnlocked()
        }
    }

    /// Returns current installed package identities without importing Incoming files.
    /// The coordinator uses this while holding its transaction lock so activation
    /// reconciliation cannot apply a stale package snapshot.
    func installedPackageReferencesWithoutIncomingImport() throws -> Set<InstallableModPackageReference> {
        Set(try installedPackagesWithoutIncomingImport().map {
            InstallableModPackageReference(modID: $0.manifest.id, version: $0.manifest.version)
        })
    }

    private func discoverInstalledPackagesUnlocked() throws -> [InstalledModPackage] {
        let ids = try fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        var result: [InstalledModPackage] = []
        for idDirectory in ids {
            guard isSafeDirectory(idDirectory),
                  let versions = try? fileManager.contentsOfDirectory(
                    at: idDirectory,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                  ) else { continue }
            for packageURL in versions where isSafeDirectory(packageURL) {
                guard let inspected = try? InstallableModPackageInspector.inspect(extractedPackageAt: packageURL),
                      idDirectory.lastPathComponent == inspected.manifest.id,
                      packageURL.lastPathComponent == inspected.manifest.version else { continue }
                result.append(InstalledModPackage(
                    manifest: inspected.manifest,
                    packageURL: packageURL,
                    payloadURL: inspected.payloadURL
                ))
            }
        }
        return result.sorted {
            if $0.manifest.id == $1.manifest.id {
                return $0.manifest.version < $1.manifest.version
            }
            return $0.manifest.id < $1.manifest.id
        }
    }

    /// Removes one exact package version after re-validating its manifest and path.
    public func remove(modID: String, version: String) throws {
        try withExclusiveAccess {
        try prepareRoot()
        let idComponents = try ModPackagePath.components(of: modID)
        let versionComponents = try ModPackagePath.components(of: version)
        guard idComponents.count == 1, versionComponents.count == 1 else {
            throw InstallableModPackageStoreError.invalidPackageDirectory
        }
        let idDirectory = rootURL.appendingPathComponent(idComponents[0], isDirectory: true)
        let packageURL = idDirectory.appendingPathComponent(versionComponents[0], isDirectory: true)
        guard isSafeDirectory(idDirectory), isSafeDirectory(packageURL),
              let inspected = try? InstallableModPackageInspector.inspect(extractedPackageAt: packageURL),
              inspected.manifest.id == modID, inspected.manifest.version == version else {
            throw InstallableModPackageStoreError.invalidPackageDirectory
        }
        try fileManager.removeItem(at: packageURL)
        if (try? fileManager.contentsOfDirectory(atPath: idDirectory.path).isEmpty) == true {
            try fileManager.removeItem(at: idDirectory)
        }
        }
    }
    /// Checks one exact installed package without importing or moving Incoming archives.
    public func containsInstalledPackage(modID: String, version: String) throws -> Bool {
        try withExclusiveAccess {
        try prepareRoot()
        let idComponents = try ModPackagePath.components(of: modID)
        let versionComponents = try ModPackagePath.components(of: version)
        guard idComponents.count == 1, versionComponents.count == 1 else {
            throw InstallableModPackageStoreError.invalidPackageDirectory
        }
        let idDirectory = rootURL.appendingPathComponent(idComponents[0], isDirectory: true)
        let packageURL = idDirectory.appendingPathComponent(versionComponents[0], isDirectory: true)
        guard fileManager.fileExists(atPath: idDirectory.path),
              fileManager.fileExists(atPath: packageURL.path) else { return false }
        guard isSafeDirectory(idDirectory), isSafeDirectory(packageURL),
              let inspected = try? InstallableModPackageInspector.inspect(extractedPackageAt: packageURL),
              inspected.manifest.id == modID,
              inspected.manifest.version == version else {
            throw InstallableModPackageStoreError.invalidPackageDirectory
        }
        return true
        }
    }
    /// Imports regular .bemod/.zip files dropped into the shared Incoming folder.
    /// Successful and duplicate archives are moved to Imported; invalid archives remain
    /// in Incoming so a failed package is never silently discarded.
    private func importIncomingArchivesBestEffort() -> [IncomingModArchiveIssue] {
        Self.incomingImportLock.lock()
        defer { Self.incomingImportLock.unlock() }

        let sharedRoot = rootURL.deletingLastPathComponent()
        let incoming = sharedRoot.appendingPathComponent("Incoming", isDirectory: true)
        guard isSafeDirectory(incoming),
              let files = try? fileManager.contentsOfDirectory(
                at: incoming,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }

        let imported = sharedRoot.appendingPathComponent("Imported", isDirectory: true)
        do { try createSafeDirectory(imported) } catch {
            return files.compactMap { url in
                let ext = url.pathExtension.lowercased()
                guard ext == "bemod" || ext == "zip" else { return nil }
                return IncomingModArchiveIssue(fileName: url.lastPathComponent, reason: error.localizedDescription)
            }
        }

        var issues: [IncomingModArchiveIssue] = []
        for archiveURL in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let ext = archiveURL.pathExtension.lowercased()
            guard ext == "bemod" || ext == "zip" else { continue }
            guard let values = try? archiveURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else {
                issues.append(IncomingModArchiveIssue(fileName: archiveURL.lastPathComponent, reason: "Not a regular file or the file is a symbolic link."))
                continue
            }

            do {
                // Incoming is a non-interactive Files drop. Never let an old
                // per-MOD grant silently authorize a new archive: permission-
                // bearing packages must be imported through the picker so the
                // user explicitly reviews the current package's requests.
                let preview = try inspectArchive(at: archiveURL)
                if !preview.permissions.isEmpty {
                    if try containsInstalledPackage(modID: preview.id, version: preview.version) {
                        try moveImportedArchive(archiveURL, importedDirectory: imported)
                        continue
                    }
                    issues.append(IncomingModArchiveIssue(
                        fileName: archiveURL.lastPathComponent,
                        reason: "This package requests permissions. Import it through the Mod Menu picker to review and approve them."
                    ))
                    continue
                }

                let stateRoot = sharedRoot.appendingPathComponent("State", isDirectory: true)
                let activationStore = InstallableModPackageActivationStore(
                    fileURL: stateRoot.appendingPathComponent("package-activation.json")
                )
                let journalStore = InstallableModPackageUpdateJournalStore(
                    fileURL: stateRoot.appendingPathComponent("package-update-journal.json")
                )
                let permissionStore = ModPermissionStore(
                    fileURL: try ModPermissionStore.defaultFileURL(fileManager: fileManager)
                )
                _ = try InstallableModPackageUpdateCoordinator.installAndActivate(
                    archiveAt: archiveURL,
                    packageStore: self,
                    activationStore: activationStore,
                    journalStore: journalStore,
                    permissionStore: permissionStore
                )
                try moveImportedArchive(archiveURL, into: imported)
            } catch InstallableModPackageStoreError.duplicatePackage(_, _) {
                do {
                    try moveImportedArchive(archiveURL, into: imported)
                } catch {
                    issues.append(IncomingModArchiveIssue(
                        fileName: archiveURL.lastPathComponent,
                        reason: error.localizedDescription
                    ))
                }
            } catch {
                // Keep invalid/unsupported archives in Incoming for user inspection.
                issues.append(IncomingModArchiveIssue(fileName: archiveURL.lastPathComponent, reason: error.localizedDescription))
            }
        }
        return issues
    }

    private func moveImportedArchive(_ source: URL, into directory: URL) throws {
        var destination = directory.appendingPathComponent(source.lastPathComponent)
        if fileManager.fileExists(atPath: destination.path) {
            let stem = source.deletingPathExtension().lastPathComponent
            let ext = source.pathExtension
            destination = directory.appendingPathComponent("\(stem)-\(UUID().uuidString).\(ext)")
        }
        try fileManager.moveItem(at: source, to: destination)
    }

    func prepareRoot() throws {
        // Create and validate each managed directory one level at a time. Using
        // intermediateDirectories here could silently traverse a pre-existing
        // symlink at BedrockIOSMods and redirect package writes outside Documents.
        let sharedRoot = rootURL.deletingLastPathComponent()
        try createSafeDirectory(sharedRoot)
        try createSafeDirectory(rootURL)
        try createSafeDirectory(sharedRoot.appendingPathComponent("Incoming", isDirectory: true))
        try removeAbandonedInstallDirectories()
    }

    /// A process termination can bypass the installer's defer cleanup. Remove only
    /// private, direct-child staging names while holding the package filesystem lock.
    private func removeAbandonedInstallDirectories() throws {
        let children = try fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: []
        )
        let staleBefore = Date().addingTimeInterval(-24 * 60 * 60)
        for child in children {
            let name = child.lastPathComponent
            guard name.hasPrefix(".bemod-staging-") || name.hasPrefix(".incoming-") else { continue }
            guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  values.isDirectory == true,
                  values.isSymbolicLink != true,
                  let modifiedAt = values.contentModificationDate,
                  modifiedAt < staleBefore else { continue }
            try fileManager.removeItem(at: child)
        }
    }

    private func createSafeDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        guard isSafeDirectory(url) else { throw InstallableModPackageStoreError.unsafeStoreDirectory }
    }

    private func isSafeDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
}
