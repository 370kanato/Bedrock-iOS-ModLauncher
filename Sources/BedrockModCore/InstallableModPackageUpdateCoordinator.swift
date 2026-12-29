import Foundation

public struct InstallableModPackageUpdateResult: Equatable, Sendable {
    public let installed: InstallableModPackageReference
    public let previousEnabledPackages: [InstallableModPackageReference]
    public let activated: Bool

    public init(
        installed: InstallableModPackageReference,
        previousEnabledPackages: [InstallableModPackageReference],
        activated: Bool
    ) {
        self.installed = installed
        self.previousEnabledPackages = previousEnabledPackages
        self.activated = activated
    }
}

/// Coordinates package installation with the persisted enablement switch.
/// The old version is deliberately retained so a caller can roll back safely.
public enum InstallableModPackageUpdateCoordinator {
    /// Installs a validated archive, then atomically switches enablement to the new
    /// version. If the configuration write fails, the newly installed package is removed.
    @discardableResult
    public static func installAndActivate(
        archiveAt archiveURL: URL,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore
    ) throws -> InstallableModPackageUpdateResult {
        let previous = try activationStore.load().enabledPackages
        let installedPackage = try packageStore.install(archiveAt: archiveURL)
        let installed = InstallableModPackageReference(
            modID: installedPackage.manifest.id,
            version: installedPackage.manifest.version
        )
        let next = previous.filter { $0.modID != installed.modID } + [installed]

        do {
            _ = try activationStore.replaceEnabledPackages(next)
        } catch {
            // Do not leave an unreferenced package behind after a failed activation switch.
            try? packageStore.remove(modID: installed.modID, version: installed.version)
            throw error
        }

        return InstallableModPackageUpdateResult(
            installed: installed,
            previousEnabledPackages: previous.filter { $0.modID == installed.modID },
            activated: true
        )
    }

    /// Restores the previously enabled version(s) for this MOD ID.
    /// The new version remains installed, allowing a later retry without re-download.
    @discardableResult
    public static func rollback(
        _ update: InstallableModPackageUpdateResult,
        activationStore: InstallableModPackageActivationStore
    ) throws -> InstallableModActivationConfiguration {
        let current = try activationStore.load().enabledPackages
        let retained = current.filter { $0.modID != update.installed.modID }
        return try activationStore.replaceEnabledPackages(retained + update.previousEnabledPackages)
    }
}
