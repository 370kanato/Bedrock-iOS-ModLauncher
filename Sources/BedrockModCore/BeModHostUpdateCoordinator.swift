import Foundation

public enum BeModHostUpdateError: Error, Equatable, LocalizedError {
    case notAHostRelease
    case versionNotNewer
    case incompatibleMinecraftBuild
    case incompatibleHostAPI
    case unsafeOutputDirectory
    case artifactAlreadyDownloaded

    public var errorDescription: String? {
        switch self {
        case .notAHostRelease: return "The signed release is not a BeMod host IPA."
        case .versionNotNewer: return "The offered BeMod host version is not newer than the installed version."
        case .incompatibleMinecraftBuild: return "The host IPA does not support this Minecraft build."
        case .incompatibleHostAPI: return "The host IPA release requires a different MOD API version."
        case .unsafeOutputDirectory: return "The host update export directory is unsafe."
        case .artifactAlreadyDownloaded: return "This host IPA version has already been downloaded."
        }
    }
}

public struct BeModHostUpdateResult: Sendable {
    public let release: BeModReleaseManifest
    public let ipaURL: URL
}

/// Downloads and verifies a signed host IPA but never attempts to replace the
/// running application. Installation remains an explicit SideStore/authorized-installer action.
public struct BeModHostUpdateCoordinator {
    private let feedClient: BeModReleaseFeedClient
    private let artifactDownloader: BeModArtifactDownloader
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.feedClient = BeModReleaseFeedClient()
        self.artifactDownloader = BeModArtifactDownloader(fileManager: fileManager, allowGitHubArtifactRedirects: true)
    }

    public func downloadLatestIPA(
        from endpoint: URL,
        trustStore: BeModReleaseTrustStore,
        allowedChannels: Set<String> = ["stable"],
        currentHostVersion: String,
        currentHostAPIVersion: String,
        currentMinecraftBuild: String,
        exportDirectory: URL? = nil
    ) async throws -> BeModHostUpdateResult {
        let release = try await feedClient.fetchLatest(
            from: endpoint,
            trustStore: trustStore,
            allowedChannels: allowedChannels,
            commitSequence: false
        )
        guard release.componentID == "bemod.host", release.artifact.format == "ipa" else {
            throw BeModHostUpdateError.notAHostRelease
        }
        guard let offered = Self.parseVersion(release.version),
              let installed = Self.parseVersion(currentHostVersion),
              installed.lexicographicallyPrecedes(offered) else {
            throw BeModHostUpdateError.versionNotNewer
        }
        guard Self.isVersion(currentHostVersion, atLeast: release.minimumHostVersion),
              Self.isVersion(currentHostVersion, atMost: release.maximumHostVersion) else {
            throw BeModHostUpdateError.versionNotNewer
        }
        if let requiredAPI = release.requiredAPIVersion, requiredAPI != currentHostAPIVersion {
            throw BeModHostUpdateError.incompatibleHostAPI
        }
        guard release.supportedMinecraftBuilds.contains(currentMinecraftBuild) else {
            throw BeModHostUpdateError.incompatibleMinecraftBuild
        }

        let destinationDirectory: URL
        if let exportDirectory {
            destinationDirectory = exportDirectory
        } else {
            destinationDirectory = try Self.defaultExportDirectory(fileManager: fileManager)
        }
        try Self.prepareSafeDirectory(destinationDirectory, fileManager: fileManager)
        let destination = destinationDirectory.appendingPathComponent("BeMod-\(release.version).ipa")
        guard !fileManager.fileExists(atPath: destination.path),
              (try? fileManager.destinationOfSymbolicLink(atPath: destination.path)) == nil else {
            throw BeModHostUpdateError.artifactAlreadyDownloaded
        }

        let staging = fileManager.temporaryDirectory
            .appendingPathComponent("BeModHostIPA-\(UUID().uuidString)", isDirectory: true)
        do {
            let verified = try await artifactDownloader.download(artifact: release.artifact, to: staging)
            try fileManager.moveItem(at: verified, to: destination)
            do {
                try trustStore.commitAcceptedRelease(release)
            } catch {
                try? fileManager.removeItem(at: destination)
                throw error
            }
            try? fileManager.removeItem(at: staging)
            return BeModHostUpdateResult(release: release, ipaURL: destination)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    public static func defaultExportDirectory(fileManager: FileManager = .default) throws -> URL {
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw BeModHostUpdateError.unsafeOutputDirectory
        }
        return documents
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("HostUpdates", isDirectory: true)
    }

    private static func prepareSafeDirectory(_ directory: URL, fileManager: FileManager) throws {
        let target = directory.standardizedFileURL
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first?.standardizedFileURL
        guard let documents, target.path.hasPrefix(documents.path + "/") else {
            throw BeModHostUpdateError.unsafeOutputDirectory
        }
        let relative = target.pathComponents.dropFirst(documents.pathComponents.count)
        var current = documents
        for component in relative {
            current.appendPathComponent(component, isDirectory: true)
            if (try? fileManager.destinationOfSymbolicLink(atPath: current.path)) != nil {
                throw BeModHostUpdateError.unsafeOutputDirectory
            }
            if fileManager.fileExists(atPath: current.path) {
                let values = try current.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else {
                    throw BeModHostUpdateError.unsafeOutputDirectory
                }
            } else {
                try fileManager.createDirectory(at: current, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
            }
        }
    }

    private static func parseVersion(_ value: String) -> [UInt64]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { UInt64($0) }
        return numbers.count == 3 ? numbers : nil
    }

    private static func isVersion(_ current: String, atLeast bound: String?) -> Bool {
        guard let bound else { return true }
        guard let lhs = parseVersion(current), let rhs = parseVersion(bound) else { return false }
        return !lhs.lexicographicallyPrecedes(rhs)
    }

    private static func isVersion(_ current: String, atMost bound: String?) -> Bool {
        guard let bound else { return true }
        guard let lhs = parseVersion(current), let rhs = parseVersion(bound) else { return false }
        return !rhs.lexicographicallyPrecedes(lhs)
    }
}
