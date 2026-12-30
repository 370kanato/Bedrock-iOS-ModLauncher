import Foundation

public enum BeModReleaseUpdateCoordinatorError: Error, Equatable {
    case unsupportedArtifactFormat
    case componentMismatch
    case versionMismatch
    case incompatibleMinecraftBuild
    case incompatibleHostVersion
    case incompatibleHostAPI
    case unsafeStagingDirectory
}

public struct BeModReleaseUpdateResult: Sendable {
    public let release: BeModReleaseManifest
    public let packageUpdate: InstallableModPackageUpdateResult
}

/// End-to-end signed-feed -> bounded download -> package validation ->
/// health-gated MOD activation. IPA/host-framework replacement is intentionally
/// not handled here because that requires a separate authorized signing/install backend.
public struct BeModReleaseUpdateCoordinator {
    private let feedClient: BeModReleaseFeedClient
    private let artifactDownloader: BeModArtifactDownloader
    private let fileManager: FileManager

    public init(
        feedClient: BeModReleaseFeedClient = BeModReleaseFeedClient(),
        artifactDownloader: BeModArtifactDownloader = BeModArtifactDownloader(allowGitHubArtifactRedirects: true),
        fileManager: FileManager = .default
    ) {
        self.feedClient = feedClient
        self.artifactDownloader = artifactDownloader
        self.fileManager = fileManager
    }

    public func updateMOD(
        from endpoint: URL,
        trustStore: BeModReleaseTrustStore,
        allowedChannels: Set<String> = ["stable"],
        currentHostVersion: String,
        currentHostAPIVersion: String,
        currentMinecraftBuild: String,
        stagingDirectory: URL,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        journalStore: InstallableModPackageUpdateJournalStore,
        healthCoordinator: BeModUpdateHealthCoordinator,
        permissionStore: ModPermissionStore? = nil,
        runHealthCheck: (BeModUpdateHealthCheck) throws -> Void
    ) async throws -> BeModReleaseUpdateResult {
        let release = try await feedClient.fetchLatest(
            from: endpoint,
            trustStore: trustStore,
            allowedChannels: allowedChannels,
            commitSequence: false
        )
        guard release.artifact.format == "bemod" else {
            throw BeModReleaseUpdateCoordinatorError.unsupportedArtifactFormat
        }
        guard Self.isVersion(currentHostVersion, atLeast: release.minimumHostVersion),
              Self.isVersion(currentHostVersion, atMost: release.maximumHostVersion) else {
            throw BeModReleaseUpdateCoordinatorError.incompatibleHostVersion
        }
        if let required = release.requiredAPIVersion, required != currentHostAPIVersion {
            throw BeModReleaseUpdateCoordinatorError.incompatibleHostAPI
        }
        guard !currentMinecraftBuild.isEmpty,
              release.supportedMinecraftBuilds.contains(currentMinecraftBuild) else {
            throw BeModReleaseUpdateCoordinatorError.incompatibleMinecraftBuild
        }

        let directory = stagingDirectory.standardizedFileURL
        let parent = directory.deletingLastPathComponent()
        guard let parentValues = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              parentValues.isDirectory == true, parentValues.isSymbolicLink != true,
              !fileManager.fileExists(atPath: directory.path),
              (try? fileManager.destinationOfSymbolicLink(atPath: directory.path)) == nil else {
            throw BeModReleaseUpdateCoordinatorError.unsafeStagingDirectory
        }

        do {
            let artifactURL = try await artifactDownloader.download(
                artifact: release.artifact,
                to: directory
            )
            defer { try? fileManager.removeItem(at: directory) }

            let preview = try packageStore.inspectArchive(at: artifactURL)
            guard release.componentID == "mod.\(preview.id)" else {
                throw BeModReleaseUpdateCoordinatorError.componentMismatch
            }
            guard release.version == preview.version else {
                throw BeModReleaseUpdateCoordinatorError.versionMismatch
            }
            guard preview.target.minecraftVersions.contains(currentMinecraftBuild) else {
                throw BeModReleaseUpdateCoordinatorError.incompatibleMinecraftBuild
            }

            guard !(try packageStore.containsInstalledPackage(modID: preview.id, version: preview.version)) else {
                throw InstallableModPackageStoreError.duplicatePackage(preview.id, preview.version)
            }
            let requestedPermissions = Set(preview.permissions.map(\.id))
            let grantedPermissions = try permissionStore?.grantedPermissions(for: preview.id) ?? []
            let missingPermissions = requestedPermissions.subtracting(grantedPermissions)
            guard missingPermissions.isEmpty else {
                throw InstallableModPackageUpdateError.permissionDenied(
                    modID: preview.id,
                    permissions: missingPermissions.sorted()
                )
            }

            let packageUpdate = try InstallableModPackageUpdateCoordinator.installAndActivateWithHealth(
                archiveAt: artifactURL,
                packageStore: packageStore,
                activationStore: activationStore,
                journalStore: journalStore,
                healthCoordinator: healthCoordinator,
                permissionStore: permissionStore,
                runHealthCheck: { check in
                    try runHealthCheck(check)
                    // Commit anti-replay sequence only after the candidate passed
                    // every host/package/runtime health check. If this write fails,
                    // the health coordinator rolls activation back as part of the
                    // same transaction.
                    if check == .releaseTrustReady {
                        try trustStore.commitAcceptedRelease(release)
                    }
                }
            )
            return BeModReleaseUpdateResult(release: release, packageUpdate: packageUpdate)
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
    }

    private static func isVersion(_ current: String, atLeast minimum: String?) -> Bool {
        guard let minimum else { return true }
        guard let currentParts = parseVersion(current), let minimumParts = parseVersion(minimum) else {
            return false
        }
        return currentParts.lexicographicallyPrecedes(minimumParts) == false
    }

    private static func isVersion(_ current: String, atMost maximum: String?) -> Bool {
        guard let maximum else { return true }
        guard let currentParts = parseVersion(current), let maximumParts = parseVersion(maximum) else {
            return false
        }
        return maximumParts.lexicographicallyPrecedes(currentParts) == false
    }

    private static func parseVersion(_ value: String) -> [UInt64]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { UInt64($0) }
        guard numbers.count == 3 else { return nil }
        return numbers
    }
}
