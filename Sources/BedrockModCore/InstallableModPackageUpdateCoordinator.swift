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

/// Coordinates package installation with persisted enablement and crash recovery.
public enum InstallableModPackageUpdateCoordinator {
    private static let transactionLock = NSLock()

    @discardableResult
    public static func installAndActivate(
        archiveAt archiveURL: URL,
        packageStore: InstallableModPackageStore,
        activationStore: InstallableModPackageActivationStore,
        journalStore: InstallableModPackageUpdateJournalStore? = nil
    ) throws -> InstallableModPackageUpdateResult {
        transactionLock.lock()
        defer { transactionLock.unlock() }

        let previous = try activationStore.load().enabledPackages
        let installedPackage = try packageStore.install(archiveAt: archiveURL)
        let installed = InstallableModPackageReference(
            modID: installedPackage.manifest.id,
            version: installedPackage.manifest.version
        )
        let previousForMod = previous.filter { $0.modID == installed.modID }
        let next = previous.filter { $0.modID != installed.modID } + [installed]
        let transactionID = UUID()

        if let journalStore {
            do {
                try journalStore.begin(.init(
                    transactionID: transactionID,
                    installedPackage: installed,
                    previousEnabledPackages: previous
                ))
            } catch {
                try? packageStore.remove(modID: installed.modID, version: installed.version)
                throw error
            }
        }

        do {
            _ = try activationStore.replaceEnabledPackages(next)
            try journalStore?.markCommitted(transactionID: transactionID)
        } catch {
            let activationError = error
            do {
                _ = try activationStore.replaceEnabledPackages(previous)
                try packageStore.remove(modID: installed.modID, version: installed.version)
                try journalStore?.clear()
            } catch {
                // Keep a pending journal and the package if rollback itself cannot finish.
                throw error
            }
            throw activationError
        }

        // A committed journal left behind by a failed unlink is safe: startup recovery
        // recognizes the committed phase and only clears the journal.
        try? journalStore?.clear()
        return InstallableModPackageUpdateResult(
            installed: installed,
            previousEnabledPackages: previousForMod,
            activated: true
        )
    }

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
