import Foundation

/// Single composition root for installable WASM MOD execution inside the host.
/// The host must provide a verified Minecraft version and the same atomic
/// rollback operation used by its package updater. Unknown identity must not
/// be replaced with a guessed version string.
public final class BeModHostRuntimeComposition: @unchecked Sendable {
    public let packageStore: InstallableModPackageStore
    public let activationStore: InstallableModPackageActivationStore
    public let permissionStore: ModPermissionStore
    public let isolationStore: BeModRuntimeIsolationStore
    public let runtimeManager: BeModWasmModRuntimeManager
    public let wasmCoordinator: BeModInstallableWasmRuntimeCoordinator
    public let gameAdapterRegistry: BeModGameAdapterRegistry
    public let gameEventDispatcher: BeModGameEventDispatcher
    public let gameFingerprint: BeModGameBuildFingerprint
    /// Canonical MOD compatibility version from CFBundleShortVersionString.
    /// The exact build version and executable hash remain part of gameFingerprint.
    public let minecraftVersion: String

    private let startupRecoveryGate: BeModHostStartupRecoveryGate

    public enum CompositionError: Error, Equatable {
        case invalidMinecraftVersion
        case invalidGameFingerprint
        case minecraftVersionFingerprintMismatch
        case runtimeUnavailable(String)
    }

    public init(
        minecraftVersion: String,
        gameFingerprint: BeModGameBuildFingerprint,
        restorePreviousUpdate: @escaping (BeModUpdateHealthRecord) throws -> Void,
        packageRootURL: URL? = nil,
        activationFileURL: URL? = nil,
        permissionFileURL: URL? = nil,
        isolationFileURL: URL? = nil,
        updateHealthFileURL: URL? = nil,
        bridge: (any BeModWasmRuntimeBridge)? = nil,
        gameAdapterEvidenceVerifier: @escaping BeModGameAdapterRegistry.EvidenceVerifier = { _ in false },
        onGameSnapshot: (@Sendable (BeModGameSnapshotPayload) -> Void)? = nil,
        policy: BeModWasmExecutionPolicy = .conservativeDefault()
    ) throws {
        guard minecraftVersion.range(
            of: "^[0-9]+\\.[0-9]+\\.[0-9]+(?:\\.[0-9]+)?$",
            options: .regularExpression
        ) != nil else {
            throw CompositionError.invalidMinecraftVersion
        }
        guard gameFingerprint.isComplete,
              gameFingerprint.bundleIdentifier == BeModHostGameFingerprintProvider.minecraftBundleIdentifier,
              let packageCompatibilityVersion = gameFingerprint.shortVersion,
              !packageCompatibilityVersion.isEmpty else {
            throw CompositionError.invalidGameFingerprint
        }
        // The caller may supply either bundle version field to prove identity,
        // but MOD target.minecraftVersions is always the canonical
        // CFBundleShortVersionString (for example 1.26.71), never CFBundleVersion
        // (for example 1.26.71.01). The full exact build remains pinned by UUID
        // and executable SHA-256 in gameFingerprint.
        guard minecraftVersion == gameFingerprint.shortVersion ||
              minecraftVersion == gameFingerprint.buildVersion else {
            throw CompositionError.minecraftVersionFingerprintMismatch
        }

        let packagesURL = try packageRootURL ?? InstallableModPackageStore.defaultRootURL()
        let activationURL = try activationFileURL ?? InstallableModPackageActivationStore.defaultFileURL()
        let permissionURL = try permissionFileURL ?? ModPermissionStore.defaultFileURL()
        let isolationURL = try isolationFileURL ?? BeModRuntimeIsolationStore.defaultFileURL()
        let healthURL = try updateHealthFileURL ?? BeModUpdateHealthStore.defaultFileURL()

        let packageStore = InstallableModPackageStore(rootURL: packagesURL)
        let activationStore = InstallableModPackageActivationStore(fileURL: activationURL)
        let permissionStore = ModPermissionStore(fileURL: permissionURL)
        let isolationStore = BeModRuntimeIsolationStore(fileURL: isolationURL)
        let healthStore = BeModUpdateHealthStore(fileURL: healthURL)
        let recoveryGate = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: healthStore),
            restorePrevious: restorePreviousUpdate
        )

        let selectedBridge = bridge ?? BeModWasmRuntimeBridgeFactory.makeBridge()
        let runtimeManager = BeModWasmModRuntimeManager(
            bridge: selectedBridge,
            isolationStore: isolationStore,
            permissionStore: permissionStore,
            startupRecoveryGate: recoveryGate,
            policy: policy
        )
        let wasmCoordinator = BeModInstallableWasmRuntimeCoordinator(
            packageStore: packageStore,
            activationStore: activationStore,
            isolationStore: isolationStore,
            runtimeManager: runtimeManager,
            permissionStore: permissionStore,
            minecraftVersion: packageCompatibilityVersion
        )

        self.packageStore = packageStore
        self.activationStore = activationStore
        self.permissionStore = permissionStore
        self.isolationStore = isolationStore
        self.runtimeManager = runtimeManager
        let gameAdapterRegistry = BeModGameAdapterRegistry(evidenceVerifier: gameAdapterEvidenceVerifier)
        self.wasmCoordinator = wasmCoordinator
        self.gameAdapterRegistry = gameAdapterRegistry
        self.gameEventDispatcher = BeModGameEventDispatcher(
            adapterRegistry: gameAdapterRegistry,
            runtimeManager: runtimeManager,
            gameVersion: packageCompatibilityVersion,
            executableFingerprint: gameFingerprint.executableSHA256,
            onSnapshot: onGameSnapshot
        )
        self.gameFingerprint = gameFingerprint
        self.minecraftVersion = packageCompatibilityVersion
        self.startupRecoveryGate = recoveryGate
    }

    /// Called once the host has completed its own startup recovery and the exact
    /// Minecraft version has been established by trusted host metadata.
    @discardableResult
    public func startEnabledPackages() throws -> [String: String] {
        try startupRecoveryGate.ensureRecovered()
        return try wasmCoordinator.startEnabledPackages()
    }

    /// Called for foreground/background and host termination. Preserves package
    /// selections while cancelling and releasing all current WASM instances.
    public func stopForHostSuspension(completion: @escaping @Sendable () -> Void = {}) {
        // Invalidate event generations immediately. If another adapter lifecycle
        // transition is in progress, retry teardown without blocking the main
        // thread; the registry's nonblocking gate prevents cross-thread reentry
        // from deadlocking the transition it is waiting on.
        gameEventDispatcher.deactivate()
        // Adapter deactivation waits for in-flight host leases to drain. Never
        // perform that wait on the UIKit/main thread during willResignActive.
        DispatchQueue.global(qos: .utility).async { [self] in
            deactivateAdapterAndStopRuntime(retryDelay: 0.01, completion: completion)
        }
    }

    private func deactivateAdapterAndStopRuntime(
        retryDelay: TimeInterval,
        completion: @escaping @Sendable () -> Void
    ) {
        guard gameAdapterRegistry.deactivate() else {
            // Keep waiting for callback quiescence, but back off rather than
            // polling the registry at 100 Hz if another lifecycle transition stalls.
            let nextDelay = min(retryDelay * 2, 0.25)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + retryDelay) { [self] in
                deactivateAdapterAndStopRuntime(retryDelay: nextDelay, completion: completion)
            }
            return
        }
        gameEventDispatcher.stopAllAfterPendingEvents(
            stop: { [weak self] in
                guard let self else { return }
                self.wasmCoordinator.stopAll()
            },
            completion: completion
        )
    }

    /// Activates only an adapter registered against a complete exact-build
    /// fingerprint and externally verified evidence bundle. The default
    /// verifier denies every adapter until the host wires its reviewed evidence.
    public func registerGameAdapter(_ adapter: any BeModGameAdapter) throws {
        try gameAdapterRegistry.register(adapter, for: gameFingerprint)
    }

    public func activateGameAdapter() throws {
        try gameAdapterRegistry.activate(for: gameFingerprint)
        do {
            try gameEventDispatcher.activate()
        } catch {
            gameAdapterRegistry.deactivate()
            throw error
        }
    }

    public func stop(modID: String) throws {
        try wasmCoordinator.stop(modID: modID)
    }

    public func stopLiveSessionPreservingActivation(modID: String) throws {
        try wasmCoordinator.stopLiveSessionPreservingActivation(modID: modID)
    }

    /// Revokes one grant and guarantees that the affected live WASM session
    /// has been stopped (including cached snapshot clearing) before returning.
    public func revokePermission(_ permissionID: String, from modID: String) throws {
        try wasmCoordinator.revokePermission(permissionID, from: modID)
    }

    public var activeMODIDs: [String] { wasmCoordinator.activeMODIDs }
    public var runtimeAvailability: BeModWasmRuntimeAvailability {
        BeModWasmRuntimeBridgeFactory.availability
    }
}
