import Foundation
import BedrockModCore

public struct NativeModActivationPlan: Equatable, Sendable {
    /// Explicit user-selected roots. Dependencies are included in loadOrderModIDs,
    /// but are not promoted to independent user selections.
    public let enabledRootModIDs: [String]
    /// Dependency-first order consumed by Bootstrap's activation-order.txt parser.
    public let loadOrderModIDs: [String]
    public let requiredDependencyIDs: Set<String>
}

/// Resolves native MOD dependencies and persists the exact order expected by
/// BedrockBootstrap. The caller supplies the complete installed native manifest
/// catalog and should invoke this from ModMenu's onSelectionChange callback.
public final class NativeModActivationOrderStore {
    public enum StoreError: Error, Equatable {
        case unsafeParentDirectory
        case unsafeDestination
        case writeFailed
    }

    public let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public static func defaultFileURL(fileManager: FileManager = .default) throws -> URL {
        guard let home = fileManager.homeDirectoryForCurrentUser as URL? else {
            throw CocoaError(.fileNoSuchFile)
        }
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("activation-order.txt", isDirectory: false)
    }

    @discardableResult
    public func save(
        enabledRootModIDs: Set<String>,
        manifests: [String: ModManifest]
    ) throws -> NativeModActivationPlan {
        lock.lock()
        defer { lock.unlock() }

        let roots = enabledRootModIDs.sorted()
        let resolved = try ModDependencyResolver.resolve(enabledModIDs: roots, manifests: manifests)
        let orderedIDs = resolved.map(\.id)
        let rootSet = Set(roots)
        let required = Set(orderedIDs.filter { !rootSet.contains($0) })
        let plan = NativeModActivationPlan(
            enabledRootModIDs: roots,
            loadOrderModIDs: orderedIDs,
            requiredDependencyIDs: required
        )

        try persist(orderedIDs)
        return plan
    }

    private func persist(_ orderedIDs: [String]) throws {
        let directory = fileURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let directoryValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard directoryValues.isDirectory == true, directoryValues.isSymbolicLink != true else {
                throw StoreError.unsafeParentDirectory
            }
            if fileManager.fileExists(atPath: fileURL.path) {
                let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw StoreError.unsafeDestination
                }
            }
            let text = orderedIDs.isEmpty ? "" : orderedIDs.joined(separator: "\n") + "\n"
            try Data(text.utf8).write(to: fileURL, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch let error as StoreError {
            throw error
        } catch {
            throw StoreError.writeFailed
        }
    }
}
