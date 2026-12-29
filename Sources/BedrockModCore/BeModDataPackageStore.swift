import Foundation

public struct InstalledBeModDataPackage: Equatable, Sendable {
    public let manifest: BeModDataPackageManifest
    public let packageURL: URL
    public let resourceURL: URL
}

public enum BeModDataPackageStoreError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case unsafeStoreDirectory
    case invalidIdentity
    case duplicatePackage(String, String)
    case invalidPackageDirectory

    public var description: String {
        switch self {
        case .unsafeStoreDirectory: return "The data package store is not a safe directory"
        case .invalidIdentity: return "The data package identity or version is invalid"
        case .duplicatePackage(let id, let version): return "Data package already installed: \(id)@\(version)"
        case .invalidPackageDirectory: return "The data package directory is invalid"
        }
    }
    public var errorDescription: String? { description }
}

/// Stores validated data-only packages. Stored packages are not activated or
/// applied to Minecraft; a verified game resource adapter is a separate layer.
public final class BeModDataPackageStore {
    public let rootURL: URL
    private let fileManager: FileManager
    private static let filesystemLock = NSRecursiveLock()

    public init(rootURL: URL, fileManager: FileManager = .default) {
        self.rootURL = rootURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public static func defaultRootURL(fileManager: FileManager = .default) throws -> URL {
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return documents
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("DataPackages", isDirectory: true)
    }

    public func install(archiveAt archiveURL: URL, progress: Progress? = nil) throws -> InstalledBeModDataPackage {
        Self.filesystemLock.lock()
        defer { Self.filesystemLock.unlock() }
        try prepareRoot()

        // Inspect once into a unique staging directory under the final ID directory.
        // The archive inspector validates all bytes before returning.
        let previewRoot = rootURL.deletingLastPathComponent().appendingPathComponent(
            ".bedatapack-preview-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: previewRoot, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: previewRoot) }

        let preview = previewRoot.appendingPathComponent("Package", isDirectory: true)
        let inspected = try BeModDataPackageArchiveInspector.inspect(
            archiveAt: archiveURL,
            extractingTo: preview,
            progress: progress,
            fileManager: fileManager
        )
        let id = inspected.manifest.id
        let version = inspected.manifest.version
        guard Self.isSafeComponent(id), Self.isSafeComponent(version) else {
            throw BeModDataPackageStoreError.invalidIdentity
        }

        let idDirectory = rootURL.appendingPathComponent(id, isDirectory: true)
        if fileManager.fileExists(atPath: idDirectory.path) {
            guard isSafeDirectory(idDirectory) else {
                throw BeModDataPackageStoreError.unsafeStoreDirectory
            }
        } else {
            try fileManager.createDirectory(at: idDirectory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
        }
        let destination = idDirectory.appendingPathComponent(version, isDirectory: true)
        let destinationValues = try? destination.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard destinationValues?.isSymbolicLink != true,
              !fileManager.fileExists(atPath: destination.path) else {
            throw BeModDataPackageStoreError.duplicatePackage(id, version)
        }

        let staging = idDirectory.appendingPathComponent(
            ".bedatapack-install-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.moveItem(at: preview, to: staging)
        do {
            try fileManager.moveItem(at: staging, to: destination)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
        return InstalledBeModDataPackage(
            manifest: inspected.manifest,
            packageURL: destination,
            resourceURL: destination.appendingPathComponent("Resources", isDirectory: true)
        )
    }

    /// Imports validated .bedatapack files from the shared Files-visible Incoming folder.
    /// Invalid files remain in Incoming; successful and duplicate files move to Imported.
    public func importIncomingArchivesBestEffort() throws -> [IncomingModArchiveIssue] {
        Self.filesystemLock.lock()
        do {
            try prepareRoot()
            Self.filesystemLock.unlock()
        } catch {
            Self.filesystemLock.unlock()
            throw error
        }
        // Match the MOD archive scanner lock order: never hold the package
        // filesystem lock while waiting for the shared Incoming scan lock.
        InstallableModPackageStore.incomingImportLock.lock()
        defer { InstallableModPackageStore.incomingImportLock.unlock() }

        let sharedRoot = rootURL.deletingLastPathComponent()
        let incoming = sharedRoot.appendingPathComponent("Incoming", isDirectory: true)
        guard isSafeDirectory(incoming),
              let files = try? fileManager.contentsOfDirectory(
                at: incoming,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }

        let imported = sharedRoot.appendingPathComponent("Imported", isDirectory: true)
        do {
            try createSafeDirectory(imported)
        } catch {
            return files.compactMap { url in
                guard url.pathExtension.lowercased() == "bedatapack" else { return nil }
                return IncomingModArchiveIssue(fileName: url.lastPathComponent, reason: error.localizedDescription)
            }
        }

        var issues: [IncomingModArchiveIssue] = []
        for archiveURL in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard archiveURL.pathExtension.lowercased() == "bedatapack" else { continue }
            guard let values = try? archiveURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else {
                issues.append(IncomingModArchiveIssue(
                    fileName: archiveURL.lastPathComponent,
                    reason: "Not a regular file or the file is a symbolic link."
                ))
                continue
            }

            do {
                _ = try install(archiveAt: archiveURL)
                try moveImportedArchive(archiveURL, into: imported)
            } catch BeModDataPackageStoreError.duplicatePackage(_, _) {
                do {
                    try moveImportedArchive(archiveURL, into: imported)
                } catch {
                    issues.append(IncomingModArchiveIssue(
                        fileName: archiveURL.lastPathComponent,
                        reason: error.localizedDescription
                    ))
                }
            } catch {
                // Invalid or unsupported archives remain available for user inspection.
                issues.append(IncomingModArchiveIssue(
                    fileName: archiveURL.lastPathComponent,
                    reason: error.localizedDescription
                ))
            }
        }
        return issues
    }

    private func moveImportedArchive(_ source: URL, into directory: URL) throws {
        var destination = directory.appendingPathComponent(source.lastPathComponent)
        if fileManager.fileExists(atPath: destination.path) {
            let stem = source.deletingPathExtension().lastPathComponent
            destination = directory.appendingPathComponent("\(stem)-\(UUID().uuidString).bedatapack")
        }
        try fileManager.moveItem(at: source, to: destination)
    }

    public func installedPackages() throws -> [InstalledBeModDataPackage] {
        Self.filesystemLock.lock()
        defer { Self.filesystemLock.unlock() }
        try prepareRoot()
        let idDirectories = try fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        var result: [InstalledBeModDataPackage] = []
        for idDirectory in idDirectories where isSafeDirectory(idDirectory) {
            let versions = try? fileManager.contentsOfDirectory(
                at: idDirectory,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
            for packageURL in versions ?? [] where isSafeDirectory(packageURL) {
                guard let inspected = try? BeModDataPackageInspector.inspect(extractedPackageAt: packageURL),
                      idDirectory.lastPathComponent == inspected.manifest.id,
                      packageURL.lastPathComponent == inspected.manifest.version else { continue }
                result.append(InstalledBeModDataPackage(
                    manifest: inspected.manifest,
                    packageURL: packageURL,
                    resourceURL: inspected.resourceURL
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

    public func remove(id: String, version: String) throws {
        Self.filesystemLock.lock()
        defer { Self.filesystemLock.unlock() }
        try prepareRoot()
        guard Self.isSafeComponent(id), Self.isSafeComponent(version) else {
            throw BeModDataPackageStoreError.invalidIdentity
        }
        let idDirectory = rootURL.appendingPathComponent(id, isDirectory: true)
        let packageURL = idDirectory.appendingPathComponent(version, isDirectory: true)
        guard isSafeDirectory(idDirectory), isSafeDirectory(packageURL),
              let inspected = try? BeModDataPackageInspector.inspect(extractedPackageAt: packageURL),
              inspected.manifest.id == id, inspected.manifest.version == version else {
            throw BeModDataPackageStoreError.invalidPackageDirectory
        }
        try fileManager.removeItem(at: packageURL)
        if (try? fileManager.contentsOfDirectory(atPath: idDirectory.path).isEmpty) == true {
            try fileManager.removeItem(at: idDirectory)
        }
    }

    private func prepareRoot() throws {
        // Create managed directories one level at a time so an existing symlink
        // cannot redirect writes outside the app's Documents container.
        let sharedRoot = rootURL.deletingLastPathComponent()
        let containerParent = sharedRoot.deletingLastPathComponent()
        guard isSafeDirectory(containerParent) else {
            throw BeModDataPackageStoreError.unsafeStoreDirectory
        }
        try createSafeDirectory(sharedRoot)
        try createSafeDirectory(rootURL)
        try createSafeDirectory(sharedRoot.appendingPathComponent("Incoming", isDirectory: true))
        try removeAbandonedInstallDirectories()
        try removeAbandonedPreviewDirectories(in: sharedRoot)
    }

    private func removeAbandonedPreviewDirectories(in directory: URL) throws {
        let staleBefore = Date().addingTimeInterval(-24 * 60 * 60)
        let children = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: []
        )
        for child in children where child.lastPathComponent.hasPrefix(".bedatapack-preview-") {
            guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let modifiedAt = values.contentModificationDate, modifiedAt < staleBefore else { continue }
            try fileManager.removeItem(at: child)
        }
    }

    private func removeAbandonedInstallDirectories() throws {
        let staleBefore = Date().addingTimeInterval(-24 * 60 * 60)
        let idDirectories = try fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        for idDirectory in idDirectories where isSafeDirectory(idDirectory) {
            let children = try fileManager.contentsOfDirectory(
                at: idDirectory,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
                options: []
            )
            for child in children where child.lastPathComponent.hasPrefix(".bedatapack-install-") {
                guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                      values.isDirectory == true, values.isSymbolicLink != true,
                      let modifiedAt = values.contentModificationDate, modifiedAt < staleBefore else { continue }
                try fileManager.removeItem(at: child)
            }
        }
    }

    private func createSafeDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
        }
        guard isSafeDirectory(url) else {
            throw BeModDataPackageStoreError.unsafeStoreDirectory
        }
    }

    private func isSafeDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true,
              let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeDirectory else {
            return false
        }
        return true
    }

    private static func isSafeComponent(_ value: String) -> Bool {
        guard !value.isEmpty, value != ".", value != "..",
              !value.contains("/"), !value.contains("\\"),
              value.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            return false
        }
        return true
    }
}
