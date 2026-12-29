#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI
import BedrockBootstrap
import BedrockModCore

/// Installs a small UIKit control above the active game window. This is a
/// host-window integration, not a Minecraft-specific UI or input API.
@MainActor
private final class ModMenuOverlayController: NSObject {
    static let shared = ModMenuOverlayController()

    private weak var attachedWindow: UIWindow?
    private var button: UIButton?
    private var didRegisterObservers = false
    private var didAttemptPackageRecovery = false
    private var packageRecoveryError: String?

    func installWhenReady() {
        recoverPackageUpdatesIfNeeded()
        guard let window = activeWindow() else {
            registerForWindowAvailability()
            return
        }

        if attachedWindow === window, button?.superview === window { return }
        button?.removeFromSuperview()

        let control = UIButton(type: .system)
        control.setTitle("Mods", for: .normal)
        control.setTitleColor(.white, for: .normal)
        control.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        control.backgroundColor = UIColor.systemIndigo.withAlphaComponent(0.94)
        control.layer.cornerRadius = 18
        control.layer.masksToBounds = true
        control.accessibilityLabel = "Open Bedrock ModMenu"
        control.accessibilityHint = "Opens the built-in mod list"
        control.addTarget(self, action: #selector(openMenu), for: .touchUpInside)
        control.translatesAutoresizingMaskIntoConstraints = false

        window.addSubview(control)
        NSLayoutConstraint.activate([
            control.trailingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            control.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 14),
            control.widthAnchor.constraint(greaterThanOrEqualToConstant: 58),
            control.heightAnchor.constraint(equalToConstant: 36)
        ])
        attachedWindow = window
        button = control
    }


    private func recoverPackageUpdatesIfNeeded() {
        guard !didAttemptPackageRecovery else { return }
        do {
            let packageRoot = try InstallableModPackageStore.defaultRootURL()
            let packageStore = InstallableModPackageStore(rootURL: packageRoot)
            let activationStore = InstallableModPackageActivationStore(
                fileURL: try InstallableModPackageActivationStore.defaultFileURL()
            )
            let journalStore = InstallableModPackageUpdateJournalStore(
                fileURL: try InstallableModPackageUpdateJournalStore.defaultFileURL()
            )
            _ = try InstallableModPackageUpdateCoordinator.recoverIfNeeded(
                journalStore: journalStore,
                packageStore: packageStore,
                activationStore: activationStore
            )
            didAttemptPackageRecovery = true
            packageRecoveryError = nil
        } catch {
            // Keep retrying on the next app/window activation. A transient file
            // access failure must not permanently disable crash recovery.
            packageRecoveryError = String(describing: error)
        }
    }

    private func activeWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        for scene in scenes {
            if let key = scene.windows.first(where: { $0.isKeyWindow }) { return key }
            if let visible = scene.windows.first(where: { !$0.isHidden && $0.alpha > 0 }) { return visible }
        }
        return nil
    }

    private func registerForWindowAvailability() {
        guard !didRegisterObservers else { return }
        didRegisterObservers = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidBecomeVisible),
            name: UIWindow.didBecomeVisibleNotification, object: nil
        )
    }

    @objc private func appDidBecomeActive() { installWhenReady() }
    @objc private func windowDidBecomeVisible() { installWhenReady() }

    @objc private func openMenu() {
        guard let window = attachedWindow, let root = window.rootViewController else { return }
        let presenter = topViewController(from: root)
        guard presenter.presentedViewController == nil else { return }

        let runtimeSnapshot = BootstrapSnapshotBridge.readSnapshot()
        // Match Bootstrap's primary resolver exactly: <App>.app/Frameworks.
        let frameworksDirectory = Bundle.main.bundleURL.appendingPathComponent("Frameworks", isDirectory: true)
        let catalog = EmbeddedModCatalog.load(frameworksDirectory: frameworksDirectory)
        let runtimeByID = Dictionary(
            runtimeSnapshot.entries.map { ($0.modID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let catalogEntries = catalog.manifests.values.map { manifest in
            let runtime = runtimeByID[manifest.id]
            return ModMenuEntry(
                modID: manifest.id,
                displayName: manifest.name,
                version: manifest.version,
                state: runtime?.state ?? .inactive,
                detail: runtime?.detail
            )
        }
        let catalogIDs = Set(catalog.manifests.keys)
        let runtimeOnlyEntries = runtimeSnapshot.entries.filter { !catalogIDs.contains($0.modID) }
        let entries = catalogEntries + runtimeOnlyEntries
        let snapshot = ModMenuSnapshot(entries: entries)

        var activationController: ModMenuActivationController?
        var enabledForNextLaunch: Set<String> = []
        var selectionHandler: ((String, Bool) throws -> Set<String>)?
        var requiredDependencyIDs: Set<String> = []
        var activationConfigurationError: String?
        do {
            let configurationURL = try ModMenuActivationController.defaultConfigurationURL()
            let permissionStore = ModPermissionStore(
                fileURL: try ModPermissionStore.defaultFileURL()
            )
            let activation = ModMenuActivationController(
                configurationURL: configurationURL,
                embeddedModIDs: Set(catalog.manifests.keys),
                installedManifests: catalog.manifests,
                permissionStore: permissionStore
            )
            activationController = activation
            let rootSelection = try activation.loadSelection().enabledModIDs
            enabledForNextLaunch = Set(rootSelection)
            requiredDependencyIDs = try activation.loadRequiredDependencyIDs()
            selectionHandler = activation.selectionChangeHandler()
        } catch {
            activationController = nil
            enabledForNextLaunch = []
            selectionHandler = nil
            activationConfigurationError = String(describing: error)
        }

        // Retain the controller for as long as the presented view is alive.
        let retainedActivationController = activationController
        let onSelectionChange: ((String, Bool) throws -> Set<String>)?
        if let selectionHandler {
            onSelectionChange = { modID, enabled in
                _ = retainedActivationController
                return try selectionHandler(modID, enabled)
            }
        } else {
            onSelectionChange = nil
        }
        let packageRootURL: URL?
        do {
            packageRootURL = try InstallableModPackageStore.defaultRootURL()
        } catch {
            packageRootURL = nil
        }
        let onLoadPackages: (@Sendable () throws -> (packages: [InstallableModMenuEntry], incomingIssues: [IncomingModArchiveIssue]))?
        if let packageRootURL {
            onLoadPackages = {
                let store = InstallableModPackageStore(rootURL: packageRootURL)
                let stateRoot = packageRootURL.deletingLastPathComponent()
                    .appendingPathComponent("State", isDirectory: true)
                let activationStore = InstallableModPackageActivationStore(
                    fileURL: stateRoot.appendingPathComponent("package-activation.json")
                )
                // Discovery may import Incoming archives and update activation state,
                // so read enablement only after discovery has completed.
                let scan = try store.installedPackagesWithImportReport()
                let packages = scan.packages
                // Re-read the canonical package store under the coordinator's
                // transaction lock. A stale scan snapshot must not deactivate a
                // package installed concurrently after discovery completed.
                let activation = try InstallableModPackageUpdateCoordinator.reconcileActivation(
                    packageStore: store,
                    activationStore: activationStore
                )
                let enabled = Set(activation.enabledPackages)
                let menuPackages = packages.map { package in
                    let reference = InstallableModPackageReference(
                        modID: package.manifest.id,
                        version: package.manifest.version
                    )
                    return InstallableModMenuEntry(
                        modID: package.manifest.id,
                        displayName: package.manifest.name,
                        version: package.manifest.version,
                        runtimeKind: package.manifest.runtime.kind.rawValue,
                        enabledForNextLaunch: enabled.contains(reference)
                    )
                }
                return (packages: menuPackages, incomingIssues: scan.incomingIssues)
            }
        } else {
            onLoadPackages = nil
        }

        let onInspectPackage: (@Sendable (URL) throws -> InstallableModPermissionPrompt)?
        let onImportPackage: (@Sendable (URL, Set<String>) throws -> InstallableModMenuEntry)?
        let onLoadPermissionGrants: (@Sendable () throws -> [InstallableModPermissionGrantMenuEntry])?
        let onRevokePermission: (@Sendable (String, String) throws -> Void)?
        let onRemovePackage: (@Sendable (InstallableModMenuEntry) throws -> Void)?
        if let packageRootURL {
            onInspectPackage = { archiveURL in
                let didAccess = archiveURL.startAccessingSecurityScopedResource()
                defer { if didAccess { archiveURL.stopAccessingSecurityScopedResource() } }
                let manifest = try InstallableModPackageStore(rootURL: packageRootURL).inspectArchive(at: archiveURL)
                return InstallableModPermissionPrompt(
                    modID: manifest.id,
                    displayName: manifest.name,
                    version: manifest.version,
                    permissions: manifest.permissions.map {
                        InstallableModPermissionPrompt.RequestedPermission(permissionID: $0.id, reason: $0.reason)
                    }
                )
            }
            onImportPackage = { archiveURL, consentedPermissions in
                let didAccess = archiveURL.startAccessingSecurityScopedResource()
                defer { if didAccess { archiveURL.stopAccessingSecurityScopedResource() } }
                let store = InstallableModPackageStore(rootURL: packageRootURL)
                let manifest = try store.inspectArchive(at: archiveURL)
                let requestedPermissions = Set(manifest.permissions.map(\\.id))
                let permissionStore = ModPermissionStore(fileURL: try ModPermissionStore.defaultFileURL())
                let previousGrants = try permissionStore.grantedPermissions(for: manifest.id)
                guard consentedPermissions.isSubset(of: requestedPermissions) else {
                    throw NSError(
                        domain: "org.bedrockios.bemod.permission-consent",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "The consent response included permissions that this package did not request."]
                    )
                }
                let nextGrants = previousGrants.union(consentedPermissions)
                guard requestedPermissions.isSubset(of: nextGrants) else {
                    throw ModPermissionError.denied(
                        modID: manifest.id,
                        permissions: requestedPermissions.subtracting(nextGrants).sorted()
                    )
                }
                do {
                    if nextGrants != previousGrants {
                        try permissionStore.setGrantedPermissions(nextGrants, for: manifest.id)
                    }
                    let stateRoot = packageRootURL.deletingLastPathComponent()
                        .appendingPathComponent("State", isDirectory: true)
                    let activationStore = InstallableModPackageActivationStore(
                        fileURL: stateRoot.appendingPathComponent("package-activation.json")
                    )
                    let journalStore = InstallableModPackageUpdateJournalStore(
                        fileURL: stateRoot.appendingPathComponent("package-update-journal.json")
                    )
                    let update = try InstallableModPackageUpdateCoordinator.installAndActivate(
                        archiveAt: archiveURL,
                        packageStore: store,
                        activationStore: activationStore,
                        journalStore: journalStore,
                        permissionStore: permissionStore
                    )
                    guard update.installed.modID == manifest.id, update.installed.version == manifest.version else {
                        throw InstallableModPackageStoreError.invalidPackageDirectory
                    }
                    return InstallableModMenuEntry(
                        modID: manifest.id,
                        displayName: manifest.name,
                        version: manifest.version,
                        runtimeKind: manifest.runtime.kind.rawValue,
                        enabledForNextLaunch: true
                    )
                } catch {
                    let importError = error
                    do {
                        try permissionStore.setGrantedPermissions(previousGrants, for: manifest.id)
                    } catch {
                        throw NSError(
                            domain: "org.bedrockios.bemod.permission-rollback",
                            code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "Import failed (\\(importError.localizedDescription)) and previous permission grants could not be restored (\\(error.localizedDescription)). The MOD remains denied until its grants are reviewed in Settings."]
                        )
                    }
                    throw importError
                }
            }
            onLoadPermissionGrants = {
                let permissionStore = ModPermissionStore(fileURL: try ModPermissionStore.defaultFileURL())
                let grants = try permissionStore.allGrantedPermissions()
                return grants.flatMap { modID, permissions in
                    permissions.map { InstallableModPermissionGrantMenuEntry(modID: modID, permissionID: $0) }
                }
            }
            onRevokePermission = { modID, permissionID in
                let stateRoot = packageRootURL.deletingLastPathComponent()
                    .appendingPathComponent("State", isDirectory: true)
                let activationStore = InstallableModPackageActivationStore(
                    fileURL: stateRoot.appendingPathComponent("package-activation.json")
                )
                let permissionStore = ModPermissionStore(fileURL: try ModPermissionStore.defaultFileURL())
                let packageStore = InstallableModPackageStore(rootURL: packageRootURL)
                try InstallableModPackageUpdateCoordinator.deactivate(
                    modID: modID,
                    packageStore: packageStore,
                    activationStore: activationStore
                )
                try permissionStore.revoke(permissionID, from: modID)
            }
            onRemovePackage = { package in
                let store = InstallableModPackageStore(rootURL: packageRootURL)
                let stateRoot = packageRootURL.deletingLastPathComponent()
                    .appendingPathComponent("State", isDirectory: true)
                let activationStore = InstallableModPackageActivationStore(
                    fileURL: stateRoot.appendingPathComponent("package-activation.json")
                )
                try InstallableModPackageUpdateCoordinator.removeAndDeactivate(
                    modID: package.modID,
                    version: package.version,
                    packageStore: store,
                    activationStore: activationStore
                )
            }
        } else {
            onInspectPackage = nil
            onImportPackage = nil
            onLoadPermissionGrants = nil
            onRevokePermission = nil
            onRemovePackage = nil
        }

        let controller = ModMenuPresentation.makeViewController(
            snapshot: snapshot,
            installablePackages: [],
            enabledForNextLaunch: enabledForNextLaunch,
            onSelectionChange: onSelectionChange,
            onLoadPackages: onLoadPackages,
            onInspectPackage: onInspectPackage,
            onImportPackage: onImportPackage,
            onLoadPermissionGrants: onLoadPermissionGrants,
            onRevokePermission: onRevokePermission,
            onRemovePackage: onRemovePackage,
            configurationError: activationConfigurationError,
            packageRecoveryError: packageRecoveryError,
            requiredDependencyIDs: requiredDependencyIDs,
            onClose: { [weak presenter] in presenter?.dismiss(animated: true) }
        )
        controller.modalPresentationStyle = .pageSheet
        presenter.present(controller, animated: true)
    }

    private func topViewController(from root: UIViewController) -> UIViewController {
        if let presented = root.presentedViewController { return topViewController(from: presented) }
        if let navigation = root as? UINavigationController,
           let visible = navigation.visibleViewController { return topViewController(from: visible) }
        if let tabs = root as? UITabBarController,
           let selected = tabs.selectedViewController { return topViewController(from: selected) }
        return root
    }
}

/// C ABI entry point resolved by Bootstrap after its startup scan.
@_cdecl("BIModMenuInstallOverlay")
public func BIModMenuInstallOverlay() {
    Task { @MainActor in ModMenuOverlayController.shared.installWhenReady() }
}
#else
@_cdecl("BIModMenuInstallOverlay")
public func BIModMenuInstallOverlay() {}
#endif
