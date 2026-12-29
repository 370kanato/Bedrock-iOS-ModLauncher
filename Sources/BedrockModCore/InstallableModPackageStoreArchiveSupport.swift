import Foundation

/// ZIP-backed installation is kept out of the IPA-embedded Mod Menu build.
/// The package store may live in the app's Files-visible Documents directory;
/// SwiftPM clients can link ZIPFoundation and use this installation API.
public extension InstallableModPackageStore {
    @discardableResult
    func install(archiveAt archiveURL: URL, progress: Progress? = nil) throws -> InstalledModPackage {
        let fm = fileManager
        if !fm.fileExists(atPath: rootURL.path) {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard let rootValues = try? rootURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw InstallableModPackageStoreError.unsafeStoreDirectory
        }

        let incoming = rootURL.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
        defer {
            // A failure after extraction but before the final versioned move must
            // not leave an orphaned hidden package in the store.
            if fm.fileExists(atPath: incoming.path) {
                try? fm.removeItem(at: incoming)
            }
        }
        let inspection = try InstallableModArchiveInstaller.install(archiveAt: archiveURL, to: incoming, progress: progress, fileManager: fm)
        let idDirectory = rootURL.appendingPathComponent(inspection.manifest.id, isDirectory: true)
        if !fm.fileExists(atPath: idDirectory.path) {
            try fm.createDirectory(at: idDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        guard let idValues = try? idDirectory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              idValues.isDirectory == true, idValues.isSymbolicLink != true else {
            try? fm.removeItem(at: incoming)
            throw InstallableModPackageStoreError.unsafeStoreDirectory
        }
        let destination = idDirectory.appendingPathComponent(inspection.manifest.version, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else {
            try? fm.removeItem(at: incoming)
            throw InstallableModPackageStoreError.duplicatePackage(inspection.manifest.id, inspection.manifest.version)
        }
        do {
            try fm.moveItem(at: incoming, to: destination)
        } catch {
            try? fm.removeItem(at: incoming)
            throw error
        }
        let relativePayload = String(inspection.payloadURL.path.dropFirst(incoming.path.count + 1))
        return InstalledModPackage(
            manifest: inspection.manifest,
            packageURL: destination,
            payloadURL: destination.appendingPathComponent(relativePayload, isDirectory: inspection.manifest.runtime.kind == .resources)
        )
    }
}
