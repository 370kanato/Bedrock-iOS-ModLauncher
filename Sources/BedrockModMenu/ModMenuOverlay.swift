#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI
import BedrockBootstrap
import BedrockModCore

/// Thread-safe indirection for menu actions created before asynchronous host
/// fingerprinting/runtime startup has completed. Actions always resolve the
/// current composition at execution time rather than retaining an early nil.
private final class RuntimeCompositionReference: @unchecked Sendable {
    private let lock = NSLock()
    private var value: BeModHostRuntimeComposition?

    func set(_ composition: BeModHostRuntimeComposition?) {
        lock.lock()
        value = composition
        lock.unlock()
    }

    func get() -> BeModHostRuntimeComposition? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class RuntimeStartupGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    func current() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func invalidate() {
        lock.lock()
        value &+= 1
        lock.unlock()
    }

    func isCurrent(_ token: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value == token
    }
}

/// Installs a small UIKit control above the active game window. This is a
/// host-window integration, not a Minecraft-specific UI or input API.
@MainActor
private final class ModMenuOverlayController: NSObject {
    static let shared = ModMenuOverlayController()

    private weak var attachedWindow: UIWindow?
    private var button: UIButton?
    private var didRegisterObservers = false
    private var didAttemptPackageRecovery = false
    private var isRecoveringPackageUpdates = false
    private var isPreparingMenu = false
    private var packageRecoveryError: String?
    private var runtimeComposition: BeModHostRuntimeComposition?
    private let runtimeCompositionReference = RuntimeCompositionReference()
    private let runtimeStartupGeneration = RuntimeStartupGeneration()
    private var runtimeStatusMessage = "WASM runtime startup has not been attempted."
    private var didAttemptRuntimeStartup = false
    private var isCheckingRuntimeStartup = false
    private var isStoppingRuntime = false
    private var runtimeSuspensionGeneration: UInt64 = 0
    private var hudHostingController: UIHostingController<BeModHUDOverlayView>?
    private weak var hudParentViewController: UIViewController?

    func installWhenReady() {
        startProcessMemoryTelemetryIfNeeded()
        registerForWindowAvailability()
        recoverPackageUpdatesIfNeeded()
        startInstallableWasmRuntimeIfPossible()
        guard let window = activeWindow() else {
            registerForWindowAvailability()
            return
        }

        if attachedWindow === window, button?.superview === window {
            setHUDVisible(UserDefaults.standard.bool(forKey: "org.bedrockios.bemod.hud.enabled"))
            return
        }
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
        setHUDVisible(UserDefaults.standard.bool(forKey: "org.bedrockios.bemod.hud.enabled"))
    }


    private func startProcessMemoryTelemetryIfNeeded() {
        guard processMemoryTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { _ in
            let footprint = BeModProcessMemoryMetrics.physicalFootprintBytes()
            Task { @MainActor in
                BeModHUDState.shared.updateProcessMemoryFootprint(footprint)
            }
        }
        processMemoryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        BeModHUDState.shared.updateProcessMemoryFootprint(
            BeModProcessMemoryMetrics.physicalFootprintBytes()
        )
    }

    private func recoverPackageUpdatesIfNeeded() {
        guard !didAttemptPackageRecovery, !isRecoveringPackageUpdates else { return }
        isRecoveringPackageUpdates = true
        packageRecoveryError = nil
        Task {
            do {
                try await Task.detached(priority: .utility) {
                    let packageRoot = try InstallableModPackageStore.defaultRootURL()
                    let packageStore = InstallableModPackageStore(rootURL: packageRoot)
                    let activationStore = InstallableModPackageActivationStore(
                        fileURL: try InstallableModPackageActivationStore.defaultFileURL()
                    )
                    let journalStore = InstallableModPackageUpdateJournalStore(
                        fileURL: try InstallableModPackageUpdateJournalStore.defaultFileURL()
                    )
                    let permissionStore = ModPermissionStore(
                        fileURL: try ModPermissionStore.defaultFileURL()
                    )
                    _ = try InstallableModPackageUpdateCoordinator.recoverIfNeeded(
                        journalStore: journalStore,
                        packageStore: packageStore,
                        activationStore: activationStore,
                        permissionStore: permissionStore
                    )
                }.value
                didAttemptPackageRecovery = true
                packageRecoveryError = nil
            } catch {
                // Retry on the next app/window activation. Never start packages
                // while a pending install/update transaction remains unresolved.
                packageRecoveryError = String(describing: error)
            }
            isRecoveringPackageUpdates = false
            if didAttemptPackageRecovery, UIApplication.shared.applicationState == .active {
                startInstallableWasmRuntimeIfPossible()
            }
        }
    }

    private func setHUDVisible(_ visible: Bool) {
        guard visible else {
            guard let host = hudHostingController else { return }
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            hudHostingController = nil
            hudParentViewController = nil
            return
        }
        guard let window = activeWindow(), let parent = window.rootViewController else { return }
        if hudHostingController != nil, hudParentViewController === parent { return }
        if let oldHost = hudHostingController {
            oldHost.willMove(toParent: nil)
            oldHost.view.removeFromSuperview()
            oldHost.removeFromParent()
        }
        let host = UIHostingController(rootView: BeModHUDOverlayView(state: BeModHUDState.shared))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.isUserInteractionEnabled = false
        parent.addChild(host)
        parent.view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: parent.view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            host.view.topAnchor.constraint(equalTo: parent.view.safeAreaLayoutGuide.topAnchor, constant: 12)
        ])
        host.didMove(toParent: parent)
        hudHostingController = host
        hudParentViewController = parent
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
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil
        )
    }

    @objc private func appDidBecomeActive() { installWhenReady() }
    @objc private func windowDidBecomeVisible() { installWhenReady() }
    @objc private func appWillResignActive() {
        didAttemptRuntimeStartup = false
        runtimeStartupGeneration.invalidate()
        guard !isStoppingRuntime else { return }
        runtimeSuspensionGeneration &+= 1
        let generation = runtimeSuspensionGeneration
        guard let runtimeComposition else {
            isStoppingRuntime = false
            return
        }
        isStoppingRuntime = true
        runtimeComposition.stopForHostSuspension { [weak self] in
            Task { @MainActor in
                guard let self, self.runtimeSuspensionGeneration == generation else { return }
                self.isStoppingRuntime = false
                if UIApplication.shared.applicationState == .active {
                    self.startInstallableWasmRuntimeIfPossible()
                }
            }
        }
    }

    private func startInstallableWasmRuntimeIfPossible() {
        guard didAttemptPackageRecovery, !isRecoveringPackageUpdates,
              !didAttemptRuntimeStartup, !isCheckingRuntimeStartup, !isStoppingRuntime else { return }
        switch BeModWasmRuntimeBridgeFactory.availability {
        case .unavailable(let reason):
            runtimeStatusMessage = reason
            return
        case .linked(let abiVersion):
            guard abiVersion == BeModWasmRuntimeSession.supportedABIVersion else {
                runtimeStatusMessage = "WASM runtime ABI mismatch: expected \(BeModWasmRuntimeSession.supportedABIVersion), found \(abiVersion)."
                return
            }
        }

        // The host must explicitly provide a verified Minecraft version in its
        // Info.plist. Bundle version strings are not silently treated as a game version.
        guard let minecraftVersion = Bundle.main.object(forInfoDictionaryKey: "BeModMinecraftVersion") as? String,
              !minecraftVersion.isEmpty else {
            runtimeStatusMessage = "WASM runtime is linked, but this host has not supplied the verified BeModMinecraftVersion identity. Gameplay MODs remain disabled."
            return
        }

        let startupGenerationGate = runtimeStartupGeneration
        let startupToken = startupGenerationGate.current()
        isCheckingRuntimeStartup = true
        runtimeStatusMessage = "Checking the running Minecraft executable fingerprint…"
        Task { @MainActor in
            do {
                // Canonical hashing of the patched executable is intentionally off the main thread;
                // Minecraft's binary can be hundreds of megabytes.
                let fingerprint = try await Task.detached(priority: .utility) {
                    try BeModHostGameFingerprintProvider.currentHostFingerprint()
                }.value
                guard runtimeStartupGeneration.isCurrent(startupToken) else {
                    isCheckingRuntimeStartup = false
                    if UIApplication.shared.applicationState == .active && !isStoppingRuntime {
                        startInstallableWasmRuntimeIfPossible()
                    }
                    return
                }
                guard UIApplication.shared.applicationState == .active else {
                    isCheckingRuntimeStartup = false
                    return
                }

                let composition = try BeModHostRuntimeComposition(
                    minecraftVersion: minecraftVersion,
                    gameFingerprint: fingerprint,
                    restorePreviousUpdate: { record in
                        // Crash recovery supports only the MOD package transaction domain.
                        // Host IPA/framework rollback remains a user-installed signed IPA.
                        guard record.componentID.hasPrefix("mod.") else {
                            throw NSError(domain: "BeModHostRuntimeComposition", code: 2)
                        }
                        let modID = String(record.componentID.dropFirst(4))
                        guard !modID.isEmpty else {
                            throw NSError(domain: "BeModHostRuntimeComposition", code: 3)
                        }
                        let packageStore = InstallableModPackageStore(
                            rootURL: try InstallableModPackageStore.defaultRootURL()
                        )
                        let activationStore = InstallableModPackageActivationStore(
                            fileURL: try InstallableModPackageActivationStore.defaultFileURL()
                        )
                        let current = try activationStore.load().enabledPackages
                        let retained = current.filter { $0.modID != modID }
                        if try packageStore.containsInstalledPackage(
                            modID: modID,
                            version: record.previousVersion
                        ) {
                            let previous = InstallableModPackageReference(
                                modID: modID,
                                version: record.previousVersion
                            )
                            _ = try activationStore.replaceEnabledPackages(retained + [previous])
                        } else {
                            // No previous package existed: remove the candidate from
                            // desired enablement and leave the downloaded package inert.
                            _ = try activationStore.replaceEnabledPackages(retained)
                        }
                    },
                    onGameSnapshot: { payload in
                        Task { @MainActor in
                            BeModHUDState.shared.update(BeModHUDTelemetry(snapshot: payload))
                        }
                    }
                )
                guard runtimeStartupGeneration.isCurrent(startupToken) else {
                    isCheckingRuntimeStartup = false
                    if UIApplication.shared.applicationState == .active && !isStoppingRuntime {
                        startInstallableWasmRuntimeIfPossible()
                    }
                    return
                }

                // Publish before package scanning/startup so menu actions can resolve
                // the live composition. Package scanning and session creation are
                // deliberately off the main actor and cancellable by lifecycle generation.
                runtimeComposition = composition
                runtimeCompositionReference.set(composition)
                let failures = try await Task.detached(priority: .utility) {
                    try composition.startEnabledPackages(
                        shouldContinue: { startupGenerationGate.isCurrent(startupToken) }
                    )
                }.value

                guard runtimeStartupGeneration.isCurrent(startupToken) else {
                    isCheckingRuntimeStartup = false
                    if UIApplication.shared.applicationState == .active && !isStoppingRuntime {
                        startInstallableWasmRuntimeIfPossible()
                    }
                    return
                }
                didAttemptRuntimeStartup = true
                let active = composition.activeMODIDs
                let shortHash = String(fingerprint.executableSHA256.prefix(12))
                runtimeStatusMessage = "WASM ABI \(BeModWasmRuntimeSession.supportedABIVersion) linked. Minecraft \(fingerprint.shortVersion ?? minecraftVersion), executable \(shortHash)… verified. Active diagnostic MODs: \(active.count). Failed packages: \(failures.count). Gameplay APIs remain unavailable until an exact-build adapter is verified and registered."
                if !failures.isEmpty {
                    runtimeStatusMessage += " Errors: " + failures.keys.sorted().map { "\($0): \(failures[$0] ?? "unknown")" }.joined(separator: "; ")
                }
            } catch {
                if runtimeStartupGeneration.isCurrent(startupToken) {
                    runtimeComposition = nil
                    runtimeCompositionReference.set(nil)
                    runtimeStatusMessage = "WASM runtime startup was safely blocked: \(error)"
                }
            }
            isCheckingRuntimeStartup = false
            if !runtimeStartupGeneration.isCurrent(startupToken),
               UIApplication.shared.applicationState == .active,
               !isStoppingRuntime {
                startInstallableWasmRuntimeIfPossible()
            }
        }
    }

    @objc private func openMenu() {
        guard let window = attachedWindow, let root = window.rootViewController else { return }
        recoverPackageUpdatesIfNeeded()
        let presenter = topViewController(from: root)
        guard presenter.presentedViewController == nil, !isPreparingMenu else { return }
        isPreparingMenu = true

        // Bootstrap's C registry exposes borrowed pointers, so snapshot copying
        // stays on the main thread. Framework discovery and activation-file reads
        // are independent and run on a utility worker before the sheet is built.
        let runtimeSnapshot = BootstrapSnapshotBridge.readSnapshot()
        let frameworksDirectory = Bundle.main.bundleURL.appendingPathComponent("Frameworks", isDirectory: true)
        Task { @MainActor [weak self, weak presenter] in
            guard let self else { return }
            defer { self.isPreparingMenu = false }
            guard let presenter else { return }
            let prepared = await Task.detached(priority: .utility) {
                let catalog = EmbeddedModCatalog.load(frameworksDirectory: frameworksDirectory)
                var activationController: ModMenuActivationController?
                var enabledForNextLaunch: Set<String> = []
                var selectionHandler: (@Sendable (String, Bool) throws -> Set<String>)?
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
                return (
                    catalog: catalog,
                    activationController: activationController,
                    enabledForNextLaunch: enabledForNextLaunch,
                    selectionHandler: selectionHandler,
                    requiredDependencyIDs: requiredDependencyIDs,
                    activationConfigurationError: activationConfigurationError
                )
            }.value

            guard self.attachedWindow === window,
                  UIApplication.shared.applicationState == .active,
                  presenter.presentedViewController == nil else { return }
            let packageRecoveryReady = self.didAttemptPackageRecovery && self.packageRecoveryError == nil
            let packageRecoveryStatusMessage = self.packageRecoveryError ?? (
                packageRecoveryReady ? nil : "Package transaction recovery has not completed. Close and reopen the menu after recovery succeeds."
            )
            self.presentMenu(
                presenter: presenter,
                packageRecoveryReady: packageRecoveryReady,
                packageRecoveryStatusMessage: packageRecoveryStatusMessage,
                runtimeSnapshot: runtimeSnapshot,
                catalog: prepared.catalog,
                activationController: prepared.activationController,
                enabledForNextLaunch: prepared.enabledForNextLaunch,
                selectionHandler: prepared.selectionHandler,
                requiredDependencyIDs: prepared.requiredDependencyIDs,
                activationConfigurationError: prepared.activationConfigurationError
            )
        }
    }

    @MainActor
    private func presentMenu(
        presenter: UIViewController,
        packageRecoveryReady: Bool,
        packageRecoveryStatusMessage: String?,
        runtimeSnapshot: ModMenuSnapshot,
        catalog: EmbeddedModCatalog.Result,
        activationController: ModMenuActivationController?,
        enabledForNextLaunch: Set<String>,
        selectionHandler: (@Sendable (String, Bool) throws -> Set<String>)?,
        requiredDependencyIDs: Set<String>,
        activationConfigurationError: String?
    ) {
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

        // Retain the controller for as long as the presented view is alive.
        let retainedActivationController = activationController
        let onSelectionChange: (@Sendable (String, Bool) throws -> Set<String>)?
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
        let dataPackageRootURL: URL?
        do {
            dataPackageRootURL = try BeModDataPackageStore.defaultRootURL()
        } catch {
            dataPackageRootURL = nil
        }
        let onLoadPackages: (@Sendable () throws -> (packages: [InstallableModMenuEntry], incomingIssues: [IncomingModArchiveIssue]))?
        if packageRecoveryReady, let packageRootURL, let dataPackageRootURL {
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
                let dataStore = BeModDataPackageStore(rootURL: dataPackageRootURL)
                let dataIncomingIssues = try dataStore.importIncomingArchivesBestEffort()
                let dataPackages = try dataStore.installedPackages()
                let dataMenuPackages = dataPackages.map { package in
                    InstallableModMenuEntry(
                        modID: package.manifest.id,
                        displayName: package.manifest.name,
                        version: package.manifest.version,
                        runtimeKind: "data:\(package.manifest.content.kind)",
                        enabledForNextLaunch: false,
                        isDataPackage: true
                    )
                }
                return (packages: menuPackages + dataMenuPackages, incomingIssues: scan.incomingIssues + dataIncomingIssues)
            }
        } else {
            onLoadPackages = nil
        }

        let onInspectPackage: (@Sendable (URL) throws -> InstallableModPermissionPrompt)?
        let onImportPackage: (@Sendable (URL, Set<String>) throws -> InstallableModMenuEntry)?
        let onImportDataPackage: (@Sendable (URL) throws -> InstallableModMenuEntry)?
        let onLoadPermissionGrants: (@Sendable () throws -> [InstallableModPermissionGrantMenuEntry])?
        let onRevokePermission: (@Sendable (String, String) throws -> Void)?
        let onRemovePackage: (@Sendable (InstallableModMenuEntry) throws -> Void)?
        let onSetPackageEnabled: (@Sendable (String, String, Bool) throws -> Void)?
        if let packageRootURL, let dataPackageRootURL {
            let runtimeCompositionReference = self.runtimeCompositionReference
            let packageActivationFileURL = try? InstallableModPackageActivationStore.defaultFileURL()
            if packageRecoveryReady, let packageActivationFileURL {
                onSetPackageEnabled = { modID, version, enabled in
                    // Construct file-backed stores on the worker executing this
                    // Sendable callback; do not capture mutable store objects across
                    // the SwiftUI/main-actor boundary.
                    let store = InstallableModPackageStore(rootURL: packageRootURL)
                    let activationStore = InstallableModPackageActivationStore(fileURL: packageActivationFileURL)
                    // Serialize the durable user choice with package install/update
                    // transactions before applying any in-memory lifecycle change.
                    var firstError: Error?
                    do {
                        try InstallableModPackageUpdateCoordinator.setEnabled(
                            enabled,
                            modID: modID,
                            version: version,
                            packageStore: store,
                            activationStore: activationStore
                        )
                    } catch {
                        firstError = error
                    }
                    if !enabled {
                        // A disable request must stop live guest code even if the
                        // package directory or activation write has failed.
                        if let currentComposition = runtimeCompositionReference.get() {
                            do {
                                try currentComposition.stop(modID: modID)
                            } catch {
                                if firstError == nil { firstError = error }
                            }
                        } else {
                            do {
                                let isolationStore = BeModRuntimeIsolationStore(
                                    fileURL: try BeModRuntimeIsolationStore.defaultFileURL()
                                )
                                let records = try isolationStore.allRecords().filter {
                                    $0.identity.id == modID && $0.desiredEnabled
                                }
                                for record in records {
                                    try isolationStore.setDesiredEnabled(false, for: record.identity)
                                }
                            } catch {
                                if firstError == nil { firstError = error }
                            }
                        }
                        if firstError != nil {
                            do {
                                try InstallableModPackageUpdateCoordinator.withActivationTransaction {
                                    let retained = try activationStore.load().enabledPackages.filter { $0.modID != modID }
                                    _ = try activationStore.replaceEnabledPackages(retained)
                                }
                            } catch {
                                if firstError == nil { firstError = error }
                            }
                        }
                    }
                    if let firstError { throw firstError }
                }
            } else {
                onSetPackageEnabled = nil
            }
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
                    },
                    minecraftVersions: manifest.target.minecraftVersions
                )
            }
            if packageRecoveryReady {
                onImportPackage = { archiveURL, consentedPermissions in
                let didAccess = archiveURL.startAccessingSecurityScopedResource()
                defer { if didAccess { archiveURL.stopAccessingSecurityScopedResource() } }
                let store = InstallableModPackageStore(rootURL: packageRootURL)
                let permissionStore = ModPermissionStore(fileURL: try ModPermissionStore.defaultFileURL())
                let stateRoot = packageRootURL.deletingLastPathComponent()
                    .appendingPathComponent("State", isDirectory: true)
                let activationStore = InstallableModPackageActivationStore(
                    fileURL: stateRoot.appendingPathComponent("package-activation.json")
                )
                let journalStore = InstallableModPackageUpdateJournalStore(
                    fileURL: stateRoot.appendingPathComponent("package-update-journal.json")
                )
                let incomingManifest = try store.inspectArchive(at: archiveURL)
                if let currentComposition = runtimeCompositionReference.get() {
                    try currentComposition.wasmCoordinator.stopLiveSessionPreservingActivation(
                        modID: incomingManifest.id
                    )
                } else {
                    let isolationStore = BeModRuntimeIsolationStore(
                        fileURL: try BeModRuntimeIsolationStore.defaultFileURL()
                    )
                    let records = try isolationStore.allRecords().filter {
                        $0.identity.id == incomingManifest.id && $0.desiredEnabled
                    }
                    for record in records {
                        try isolationStore.setDesiredEnabled(false, for: record.identity)
                    }
                }
                let outcome: (update: InstallableModPackageUpdateResult, manifest: InstallableModManifest)
                do {
                    outcome = try InstallableModPackageUpdateCoordinator.installAndActivateWithConsent(
                        archiveAt: archiveURL,
                        packageStore: store,
                        activationStore: activationStore,
                        journalStore: journalStore,
                        permissionStore: permissionStore,
                        consentedPermissions: consentedPermissions
                    )
                } catch {
                    let importError = error
                    do {
                        _ = try InstallableModPackageUpdateCoordinator.recoverIfNeeded(
                            journalStore: journalStore,
                            packageStore: store,
                            activationStore: activationStore,
                            permissionStore: permissionStore
                        )
                        if let currentComposition = runtimeCompositionReference.get() {
                            _ = try? currentComposition.startEnabledPackages()
                        }
                    } catch let recoveryError {
                        throw NSError(
                            domain: "BeModPackageRecovery",
                            code: 2,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    "Package import failed: \(importError.localizedDescription). Recovery also failed: \(recoveryError.localizedDescription). Runtime startup remains blocked."
                            ]
                        )
                    }
                    throw importError
                }
                return InstallableModMenuEntry(
                    modID: outcome.manifest.id,
                    displayName: outcome.manifest.name,
                    version: outcome.manifest.version,
                    runtimeKind: outcome.manifest.runtime.kind.rawValue,
                    enabledForNextLaunch: true
                )
                }
            } else {
                onImportPackage = nil
            }
            if packageRecoveryReady {
                onImportDataPackage = { archiveURL in
                let didAccess = archiveURL.startAccessingSecurityScopedResource()
                defer { if didAccess { archiveURL.stopAccessingSecurityScopedResource() } }
                let installed = try BeModDataPackageStore(rootURL: dataPackageRootURL).install(archiveAt: archiveURL)
                return InstallableModMenuEntry(
                    modID: installed.manifest.id,
                    displayName: installed.manifest.name,
                    version: installed.manifest.version,
                    runtimeKind: "data:\(installed.manifest.content.kind)",
                    enabledForNextLaunch: false,
                    isDataPackage: true
                )
                }
            } else {
                onImportDataPackage = nil
            }
            onLoadPermissionGrants = {
                let permissionStore = ModPermissionStore(fileURL: try ModPermissionStore.defaultFileURL())
                let grants = try permissionStore.allGrantedPermissions()
                return grants.flatMap { modID, permissions in
                    permissions.map { InstallableModPermissionGrantMenuEntry(modID: modID, permissionID: $0) }
                }
            }
            onRevokePermission = { modID, permissionID in
                if let currentComposition = runtimeCompositionReference.get() {
                    // The composition serializes revocation with package startup,
                    // persists the deny, clears the live session snapshot, and
                    // destroys the affected WASM instance before returning.
                    try currentComposition.revokePermission(permissionID, from: modID)
                } else {
                    // No runtime composition means no BeMod WASM session can be
                    // live. Still persist the revocation and disable next launch.
                    try InstallableModPackageUpdateCoordinator.revokePermissionAndDeactivate(
                        permissionID,
                        from: modID,
                        packageStore: InstallableModPackageStore(rootURL: packageRootURL),
                        activationStore: InstallableModPackageActivationStore(
                            fileURL: InstallableModPackageActivationStore.defaultFileURL()
                        ),
                        permissionStore: ModPermissionStore(fileURL: try ModPermissionStore.defaultFileURL())
                    )
                }
            }
            onRemovePackage = { package in
                if !packageRecoveryReady {
                    throw NSError(
                        domain: "BeModPackageRecovery",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Resolve package transaction recovery before removing an executable MOD."]
                    )
                }
                if package.isDataPackage {
                    try BeModDataPackageStore(rootURL: dataPackageRootURL).remove(
                        id: package.modID,
                        version: package.version
                    )
                    return
                }
                try InstallableModPackageUpdateCoordinator.withActivationTransaction {
                    if let currentComposition = runtimeCompositionReference.get() {
                        // Also clear desired-enabled records for sessions stopped by
                        // suspension; an inactive removal must not leak identity slots.
                        try currentComposition.stop(modID: package.modID)
                    } else {
                        let isolationStore = BeModRuntimeIsolationStore(
                            fileURL: try BeModRuntimeIsolationStore.defaultFileURL()
                        )
                        let records = try isolationStore.allRecords().filter {
                            $0.identity.id == package.modID && $0.desiredEnabled
                        }
                        for record in records {
                            try isolationStore.setDesiredEnabled(false, for: record.identity)
                        }
                    }
                    let store = InstallableModPackageStore(rootURL: packageRootURL)
                    let stateRoot = packageRootURL.deletingLastPathComponent()
                        .appendingPathComponent("State", isDirectory: true)
                    let activationStore = InstallableModPackageActivationStore(
                        fileURL: stateRoot.appendingPathComponent("package-activation.json")
                    )
                    let permissionStore = ModPermissionStore(fileURL: try ModPermissionStore.defaultFileURL())
                    try InstallableModPackageUpdateCoordinator.removeAndDeactivate(
                        modID: package.modID,
                        version: package.version,
                        packageStore: store,
                        activationStore: activationStore,
                        permissionStore: permissionStore
                    )
                }
            }
        } else {
            onInspectPackage = nil
            onImportPackage = nil
            onImportDataPackage = nil
            onLoadPermissionGrants = nil
            onRevokePermission = nil
            onRemovePackage = nil
            onSetPackageEnabled = nil
        }

        let startupRecoveryURL = packageRootURL?.deletingLastPathComponent()
            .appendingPathComponent("bootstrap-startup-recovery.txt", isDirectory: false)
        let startupRecoveryMessage: String?
        if let recoveryURL = startupRecoveryURL,
           FileManager.default.fileExists(atPath: recoveryURL.path),
           let values = try? recoveryURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
           values.isRegularFile == true, values.isSymbolicLink != true {
            startupRecoveryMessage = "A previous native MOD startup did not finish. BeMod has skipped native MODs in safe mode to prevent a repeated startup failure. Disable all selected native MODs here, then re-enable them one at a time."
        } else {
            startupRecoveryMessage = nil
        }

        let onResolveStartupRecovery: (@Sendable () throws -> Void)?
        if let retainedActivationController, let recoveryURL = startupRecoveryURL {
            onResolveStartupRecovery = {
                _ = try retainedActivationController.replaceSelection([])
                if FileManager.default.fileExists(atPath: recoveryURL.path) {
                    let values = try recoveryURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true else {
                        throw NSError(
                            domain: "org.bedrockios.bemod.startup-recovery",
                            code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "The startup recovery marker is not a safe regular file."]
                        )
                    }
                    try FileManager.default.removeItem(at: recoveryURL)
                }
            }
        } else {
            onResolveStartupRecovery = nil
        }

        let onCheckForUpdates: ((String) async throws -> String)? = { channel in
            guard let endpointText = Bundle.main.object(forInfoDictionaryKey: "BeModReleaseFeedURL") as? String,
                  let endpoint = URL(string: endpointText),
                  let encodedKeys = Bundle.main.object(forInfoDictionaryKey: "BeModReleasePublicKeys") as? [String: String],
                  !encodedKeys.isEmpty else {
                throw NSError(
                    domain: "BeModReleaseConfiguration",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "The host has not configured BeModReleaseFeedURL and BeModReleasePublicKeys. Updates are safely disabled."]
                )
            }
            var pinnedKeys: [String: Data] = [:]
            for (keyID, value) in encodedKeys {
                guard let data = Data(base64Encoded: value), data.count == 32 else {
                    throw NSError(
                        domain: "BeModReleaseConfiguration",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "The pinned release key '\(keyID)' is invalid."]
                    )
                }
                pinnedKeys[keyID] = data
            }
            let pinnedPublicKeys = pinnedKeys
            let currentGameBuild = Bundle.main.object(forInfoDictionaryKey: "BeModMinecraftVersion") as? String ?? "unknown"
            let currentHostVersion = Bundle.main.object(forInfoDictionaryKey: "BeModHostVersion") as? String

            return try await Task.detached(priority: .utility) {
                let trustStore = try BeModReleaseTrustStore(
                    fileURL: BeModReleaseTrustStore.defaultFileURL(),
                    pinnedPublicKeys: pinnedPublicKeys
                )
                let manifest = try await BeModReleaseFeedClient().fetchLatest(
                    from: endpoint,
                    trustStore: trustStore,
                    allowedChannels: [channel],
                    commitSequence: false
                )
                let compatibility = manifest.supportedMinecraftBuilds.contains(currentGameBuild)
                    ? "Minecraft build compatible"
                    : "Minecraft build compatibility not confirmed"
                var availability = "Release verified"
                if manifest.artifact.format == "bemod", manifest.componentID.hasPrefix("mod.") {
                    let modID = String(manifest.componentID.dropFirst(4))
                    let packageRootURL = try InstallableModPackageStore.defaultRootURL()
                    let installedPackages = try InstallableModPackageStore(
                        rootURL: packageRootURL
                    ).installedPackages()
                    let installed = installedPackages.first { $0.manifest.id == modID }
                    if let installed,
                       let latest = BeModVersion(manifest.version),
                       let current = BeModVersion(installed.manifest.version),
                       latest <= current {
                        availability = "MOD is already up to date"
                    } else {
                        availability = "MOD update available"
                    }
                } else if manifest.artifact.format == "ipa",
                          let currentHostVersion,
                          let latest = BeModVersion(manifest.version),
                          let current = BeModVersion(currentHostVersion),
                          latest <= current {
                    availability = "BeMod host is already up to date"
                } else if manifest.artifact.format == "ipa" {
                    availability = "New BeMod host IPA available"
                }
                return "\(availability): \(manifest.componentID) v\(manifest.version) (\(manifest.channel), sequence \(manifest.sequence)). \(compatibility). Artifact: \(manifest.artifact.format), \(manifest.artifact.size) bytes. MOD releases can be applied here; host IPA releases require SideStore."
            }.value
        }

        let onApplyMODUpdate: ((String) async throws -> String)? = { [weak self] channel in
            guard let self, let runtimeComposition = self.runtimeComposition else {
                throw NSError(
                    domain: "BeModUpdate",
                    code: 10,
                    userInfo: [NSLocalizedDescriptionKey: "The WASM host is not active. Launch Minecraft with the linked runtime before applying a MOD update."]
                )
            }
            guard let endpointText = Bundle.main.object(forInfoDictionaryKey: "BeModReleaseFeedURL") as? String,
                  let endpoint = URL(string: endpointText),
                  let encodedKeys = Bundle.main.object(forInfoDictionaryKey: "BeModReleasePublicKeys") as? [String: String],
                  !encodedKeys.isEmpty,
                  let hostVersion = Bundle.main.object(forInfoDictionaryKey: "BeModHostVersion") as? String,
                  let hostAPIVersion = Bundle.main.object(forInfoDictionaryKey: "BeModHostAPIVersion") as? String,
                  let minecraftBuild = Bundle.main.object(forInfoDictionaryKey: "BeModMinecraftVersion") as? String else {
                throw NSError(
                    domain: "BeModUpdateConfiguration",
                    code: 11,
                    userInfo: [NSLocalizedDescriptionKey: "Signed MOD updates require the HTTPS feed, pinned keys, BeMod host/API versions, and explicit Minecraft build metadata in the host Info.plist."]
                )
            }
            var pinnedKeys: [String: Data] = [:]
            for (keyID, value) in encodedKeys {
                guard let data = Data(base64Encoded: value), data.count == 32 else {
                    throw NSError(
                        domain: "BeModUpdateConfiguration",
                        code: 12,
                        userInfo: [NSLocalizedDescriptionKey: "The pinned release key '\(keyID)' is invalid."]
                    )
                }
                pinnedKeys[keyID] = data
            }
            let pinnedPublicKeys = pinnedKeys
            let wasHostActive = UIApplication.shared.applicationState == .active
            let wasMenuReady = self.button?.window != nil

            // Feed verification, package scanning, archive installation, health
            // checks and rollback are all file/network work; keep them off the UI actor.
            return try await Task.detached(priority: .userInitiated) {
                let trustStore = try BeModReleaseTrustStore(
                    fileURL: BeModReleaseTrustStore.defaultFileURL(),
                    pinnedPublicKeys: pinnedPublicKeys
                )
                let preview = try await BeModReleaseFeedClient().fetchLatest(
                    from: endpoint,
                    trustStore: trustStore,
                    allowedChannels: [channel],
                    commitSequence: false
                )
                guard preview.artifact.format == "bemod" else {
                    return "The latest signed release is not a MOD package. Host/Bootstrap/ModMenu updates require a new signed IPA installed through SideStore."
                }
                guard preview.componentID.hasPrefix("mod.") else {
                    throw NSError(domain: "BeModUpdate", code: 14, userInfo: [NSLocalizedDescriptionKey: "The signed MOD release component ID must use the mod.<id> namespace."])
                }
                let modID = String(preview.componentID.dropFirst(4))
                guard !modID.isEmpty else {
                    throw NSError(domain: "BeModUpdate", code: 13, userInfo: [NSLocalizedDescriptionKey: "The signed release component ID is invalid."])
                }

                let installedPackages = try runtimeComposition.packageStore.installedPackages()
                if let installed = installedPackages.first(where: { $0.manifest.id == modID }),
                   let latest = BeModVersion(preview.version),
                   let current = BeModVersion(installed.manifest.version),
                   latest <= current {
                    return "MOD \(modID) is already up to date at v\(installed.manifest.version)."
                }

                let journalStore = InstallableModPackageUpdateJournalStore(
                    fileURL: try InstallableModPackageUpdateJournalStore.defaultFileURL()
                )
                let healthCoordinator = BeModUpdateHealthCoordinator(
                    store: BeModUpdateHealthStore(fileURL: try BeModUpdateHealthStore.defaultFileURL())
                )
                try runtimeComposition.wasmCoordinator.stopLiveSessionPreservingActivation(modID: modID)

                do {
                    let result = try await BeModReleaseUpdateCoordinator().updateMOD(
                        from: endpoint,
                        trustStore: trustStore,
                        allowedChannels: [channel],
                        currentHostVersion: hostVersion,
                        currentHostAPIVersion: hostAPIVersion,
                        currentMinecraftBuild: minecraftBuild,
                        stagingDirectory: FileManager.default.temporaryDirectory
                            .appendingPathComponent("BeModUpdate-\(UUID().uuidString)", isDirectory: true),
                        packageStore: runtimeComposition.packageStore,
                        activationStore: runtimeComposition.activationStore,
                        journalStore: journalStore,
                        healthCoordinator: healthCoordinator,
                        permissionStore: runtimeComposition.permissionStore,
                        runHealthCheck: { check in
                            switch check {
                            case .hostStarted:
                                guard wasHostActive else { throw NSError(domain: "BeModUpdateHealth", code: 1) }
                            case .settingsStoreReadable:
                                _ = UserDefaults.standard.dictionaryRepresentation()
                            case .packageStoreReadable:
                                guard try runtimeComposition.packageStore.containsInstalledPackage(
                                    modID: modID,
                                    version: preview.version
                                ) else { throw NSError(domain: "BeModUpdateHealth", code: 2) }
                            case .modMenuReady:
                                guard wasMenuReady else { throw NSError(domain: "BeModUpdateHealth", code: 3) }
                            case .runtimeBridgeReady:
                                guard case .linked(let abi) = BeModWasmRuntimeBridgeFactory.availability,
                                      abi == BeModWasmRuntimeSession.supportedABIVersion else {
                                    throw NSError(domain: "BeModUpdateHealth", code: 4)
                                }
                                let failures = try runtimeComposition.wasmCoordinator.startEnabledPackages()
                                guard failures[modID] == nil,
                                      runtimeComposition.runtimeManager.activeMODIDs.contains(modID) else {
                                    throw NSError(domain: "BeModUpdateHealth", code: 5)
                                }
                            case .releaseTrustReady:
                                guard !(try trustStore.currentKeyIDs()).isEmpty else {
                                    throw NSError(domain: "BeModUpdateHealth", code: 6)
                                }
                            }
                        }
                    )
                    return "Installed and health-checked MOD update: \(result.packageUpdate.installed.modID) v\(result.packageUpdate.installed.version). It is now active."
                } catch {
                    let updateError = error
                    var cleanupMessage: String?
                    do {
                        try runtimeComposition.wasmCoordinator.stopLiveSessionPreservingActivation(modID: modID)
                    } catch {
                        cleanupMessage = "Runtime identity cleanup failed: \(error.localizedDescription)"
                    }
                    do {
                        _ = try InstallableModPackageUpdateCoordinator.recoverIfNeeded(
                            journalStore: journalStore,
                            packageStore: runtimeComposition.packageStore,
                            activationStore: runtimeComposition.activationStore,
                            permissionStore: runtimeComposition.permissionStore
                        )
                    } catch {
                        throw NSError(
                            domain: "BeModUpdateRecovery",
                            code: 1,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    "MOD update failed: \(updateError.localizedDescription). Package recovery failed: \(error.localizedDescription)"
                            ]
                        )
                    }
                    if let cleanupMessage {
                        throw NSError(
                            domain: "BeModUpdateRecovery",
                            code: 2,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    "MOD update failed: \(updateError.localizedDescription). \(cleanupMessage)"
                            ]
                        )
                    }
                    _ = try? runtimeComposition.startEnabledPackages()
                    throw updateError
                }
            }.value
        }

        let onLoadCommunityStore: ((String) async throws -> [ModMenuStoreEntry])? = { channel in
            guard let endpointText = Bundle.main.object(forInfoDictionaryKey: "BeModCommunityStoreCatalogURL") as? String,
                  let endpoint = URL(string: endpointText),
                  let encodedKeys = Bundle.main.object(forInfoDictionaryKey: "BeModCommunityStorePublicKeys") as? [String: String],
                  !encodedKeys.isEmpty else {
                throw NSError(domain: "BeModCommunityStoreConfiguration", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "The host IPA does not yet include BeModCommunityStoreCatalogURL and BeModCommunityStorePublicKeys. GitHub .bemod downloads through Files → Import remain available."])
            }
            var keys: [String: Data] = [:]
            for (keyID, encoded) in encodedKeys {
                guard let key = Data(base64Encoded: encoded), key.count == 32 else {
                    throw NSError(domain: "BeModCommunityStoreConfiguration", code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Invalid pinned community-store key: \(keyID)"])
                }
                keys[keyID] = key
            }
            let pinnedKeys = keys
            let minecraftBuild = Bundle.main.object(forInfoDictionaryKey: "BeModMinecraftVersion") as? String ?? ""
            let hostAPIVersion = Bundle.main.object(forInfoDictionaryKey: "BeModHostAPIVersion") as? String

            return try await Task.detached(priority: .utility) {
                let sequenceKey = "org.bedrockios.bemod.communityStore.sequence.\(channel)"
                let previous = UInt64(UserDefaults.standard.string(forKey: sequenceKey) ?? "0") ?? 0
                let client = try BeModCommunityStoreClient(trustedPublicKeys: pinnedKeys)
                let catalog = try await client.fetchCatalog(from: endpoint, minimumSequence: previous)
                guard catalog.channel == channel else {
                    throw NSError(domain: "BeModCommunityStoreConfiguration", code: 5,
                        userInfo: [NSLocalizedDescriptionKey: "The signed catalogue channel is \(catalog.channel), but \(channel) is selected."])
                }
                if catalog.sequence > previous {
                    UserDefaults.standard.set(String(catalog.sequence), forKey: sequenceKey)
                }
                return catalog.entries.map { entry in
                    let gameCompatible = entry.minecraftVersions.contains(minecraftBuild)
                    let apiCompatible = entry.requiredAPIVersion == nil || entry.requiredAPIVersion == hostAPIVersion
                    return ModMenuStoreEntry(entry, isCompatibleWithHost: gameCompatible && apiCompatible)
                }
            }.value
        }

        let onDownloadCommunityMOD: ((ModMenuStoreEntry) async throws -> URL)? = { entry in
            guard let encodedKeys = Bundle.main.object(forInfoDictionaryKey: "BeModCommunityStorePublicKeys") as? [String: String],
                  !encodedKeys.isEmpty else {
                throw NSError(domain: "BeModCommunityStoreConfiguration", code: 3)
            }
            var keys: [String: Data] = [:]
            for (keyID, encoded) in encodedKeys {
                guard let key = Data(base64Encoded: encoded), key.count == 32 else {
                    throw NSError(domain: "BeModCommunityStoreConfiguration", code: 4,
                        userInfo: [NSLocalizedDescriptionKey: "Invalid pinned community-store key: \(keyID)"])
                }
                keys[keyID] = key
            }
            let pinnedKeys = keys
            return try await Task.detached(priority: .utility) {
                let client = try BeModCommunityStoreClient(trustedPublicKeys: pinnedKeys)
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent("BeModStore-\(UUID().uuidString).bemod", isDirectory: false)
                return try await client.download(entry.coreEntry, to: destination)
            }.value
        }

        let onDownloadHostUpdate: ((String) async throws -> String)? = { channel in
            guard let endpointText = Bundle.main.object(forInfoDictionaryKey: "BeModHostReleaseFeedURL") as? String,
                  let endpoint = URL(string: endpointText),
                  let encodedKeys = Bundle.main.object(forInfoDictionaryKey: "BeModHostReleasePublicKeys") as? [String: String],
                  !encodedKeys.isEmpty,
                  let hostVersion = Bundle.main.object(forInfoDictionaryKey: "BeModHostVersion") as? String,
                  let hostAPIVersion = Bundle.main.object(forInfoDictionaryKey: "BeModHostAPIVersion") as? String,
                  let minecraftBuild = Bundle.main.object(forInfoDictionaryKey: "BeModMinecraftVersion") as? String else {
                throw NSError(domain: "BeModHostUpdateConfiguration", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Signed host updates require BeModHostReleaseFeedURL, BeModHostReleasePublicKeys, BeModHostVersion, BeModHostAPIVersion, and BeModMinecraftVersion in the host IPA."])
            }
            var keys: [String: Data] = [:]
            for (keyID, encoded) in encodedKeys {
                guard let key = Data(base64Encoded: encoded), key.count == 32 else {
                    throw NSError(domain: "BeModHostUpdateConfiguration", code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Invalid pinned host release key: \(keyID)"])
                }
                keys[keyID] = key
            }
            let pinnedKeys = keys
            return try await Task.detached(priority: .utility) {
                let defaultTrustURL = try BeModReleaseTrustStore.defaultFileURL()
                let hostTrustURL = defaultTrustURL.deletingLastPathComponent()
                    .appendingPathComponent("host-release-trust.json", isDirectory: false)
                let trustStore = try BeModReleaseTrustStore(
                    fileURL: hostTrustURL,
                    pinnedPublicKeys: pinnedKeys
                )
                let result = try await BeModHostUpdateCoordinator().downloadLatestIPA(
                    from: endpoint,
                    trustStore: trustStore,
                    allowedChannels: [channel],
                    currentHostVersion: hostVersion,
                    currentHostAPIVersion: hostAPIVersion,
                    currentMinecraftBuild: minecraftBuild
                )
                return "Verified BeMod v\(result.release.version) IPA downloaded. Open Files → On My iPhone → BedrockIOSMods → HostUpdates, then install it explicitly with SideStore. The running app was not modified."
            }.value
        }

        let controller = ModMenuPresentation.makeViewController(
            snapshot: snapshot,
            installablePackages: [],
            enabledForNextLaunch: enabledForNextLaunch,
            onSelectionChange: onSelectionChange,
            onLoadPackages: onLoadPackages,
            onInspectPackage: onInspectPackage,
            onImportPackage: onImportPackage,
            onSetPackageEnabled: onSetPackageEnabled,
            onImportDataPackage: onImportDataPackage,
            onLoadPermissionGrants: onLoadPermissionGrants,
            onRevokePermission: onRevokePermission,
            startupRecoveryMessage: startupRecoveryMessage,
            onResolveStartupRecovery: onResolveStartupRecovery,
            onRemovePackage: onRemovePackage,
            configurationError: activationConfigurationError,
            packageRecoveryError: packageRecoveryStatusMessage,
            runtimeStatusMessage: runtimeStatusMessage,
            onCheckForUpdates: onCheckForUpdates,
            onApplyMODUpdate: onApplyMODUpdate,
            onSetHUDVisible: { [weak self] visible in self?.setHUDVisible(visible) },
            onLoadCommunityStore: onLoadCommunityStore,
            onDownloadCommunityMOD: onDownloadCommunityMOD,
            onDownloadHostUpdate: onDownloadHostUpdate,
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
