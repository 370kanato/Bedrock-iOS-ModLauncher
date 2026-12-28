import Foundation

public struct InstalledModPackage: Equatable, Sendable {
    public let manifest: InstallableModManifest
    public let packageURL: URL
    public let payloadURL: URL
}

public enum InstallableModPackageStoreError: Error, Equatable, CustomStringConvertible {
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
}

/// App-private storage facade for installable v2 packages.
/// It manages package files only; runtime execution and activation are deliberately separate.
public final class InstallableModPackageStore {
    public let rootURL: URL
    private let fileManager: FileManager

    public init(rootURL: URL, fileManager: FileManager = .default) {
        self.rootURL = rootURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public static func defaultRootURL(fileManager: FileManager = .default) throws -> URL {
        guard let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return support.appendingPathComponent("BedrockIOSMods/Packages", isDirectory: true)
    }

    /// Installs atomically under <root>/<mod-id>/<version>. Existing versions are never overwritten.
    @discardableResult
    public func install(archiveAt archiveURL: URL, progress: Progress? = nil) throws -> InstalledModPackage {
        try prepareRoot()
        let incoming = rootURL.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
        let inspection = try InstallableModArchiveInstaller.install(archiveAt: archiveURL, to: incoming, progress: progress)
        let idDirectory = rootURL.appendingPathComponent(inspection.manifest.id, isDirectory: true)
        try createSafeDirectory(idDirectory)
        let destination = idDirectory.appendingPathComponent(inspection.manifest.version, isDirectory: true)
        guard !fileManager.fileExists(atPath: destination.path) else {
            try? fileManager.removeItem(at: incoming)
            throw InstallableModPackageStoreError.duplicatePackage(inspection.manifest.id, inspection.manifest.version)
        }
        do {
            try fileManager.moveItem(at: incoming, to: destination)
        } catch {
            try? fileManager.removeItem(at: incoming)
            throw error
        }
        let relativePayload = String(inspection.payloadURL.path.dropFirst(incoming.path.count + 1))
        return InstalledModPackage(
            manifest: inspection.manifest,
            packageURL: destination,
            payloadURL: destination.appendingPathComponent(
                relativePayload,
                isDirectory: inspection.manifest.runtime.kind == .resources
            )
        )
    }

    /// Returns valid installed packages. Invalid or partially written directories are ignored, not executed.
    public func installedPackages() throws -> [InstalledModPackage] {
        try prepareRoot()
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
        try prepareRoot()
        let idDirectory = rootURL.appendingPathComponent(modID, isDirectory: true)
        let packageURL = idDirectory.appendingPathComponent(version, isDirectory: true)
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

    private func prepareRoot() throws {
        if !fileManager.fileExists(atPath: rootURL.path) {
            try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard isSafeDirectory(rootURL) else { throw InstallableModPackageStoreError.unsafeStoreDirectory }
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
