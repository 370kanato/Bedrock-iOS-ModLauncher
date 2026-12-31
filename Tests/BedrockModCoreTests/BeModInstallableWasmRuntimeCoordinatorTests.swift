import Foundation
import XCTest
@testable import BedrockModCore

private struct CoordinatorNoopBridge: BeModWasmRuntimeBridge {
    func abiVersion() -> UInt32 { BeModWasmRuntimeSession.supportedABIVersion }
    func create(module: Data, fuelPerCall: UInt64, hostAPIMask: UInt64, memoryLimitBytes: Int) -> (status: Int32, handle: UInt64) {
        (0, 1)
    }
    func call(handle: UInt64, exportName: String) -> (status: Int32, trapCode: UInt32) { (0, 0) }
    func readLog(handle: UInt64, maximumBytes: Int) -> (status: Int32, data: Data) { (0, Data()) }
    func setGameSnapshot(handle: UInt64, data: Data) -> Int32 { 0 }
    func cancel(handle: UInt64) -> Int32 { 0 }
    func destroy(handle: UInt64) -> Int32 { 0 }
}

final class BeModInstallableWasmRuntimeCoordinatorTests: XCTestCase {
    func testStopLiveSessionPreservingActivationClearsInactiveIdentityRecords() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let stateRoot = root.appendingPathComponent("State", isDirectory: true)
        let activationStore = InstallableModPackageActivationStore(
            fileURL: stateRoot.appendingPathComponent("package-activation.json")
        )
        let isolationStore = BeModRuntimeIsolationStore(
            fileURL: stateRoot.appendingPathComponent("runtime-isolation.json")
        )
        let permissionStore = ModPermissionStore(
            fileURL: stateRoot.appendingPathComponent("permissions.json")
        )
        let identity = try BeModRuntimeIdentity(
            id: "org.example.inactive-cleanup",
            packageVersion: "1.0.0",
            packageDigest: String(repeating: "a", count: 64),
            runtimeABI: 3
        )
        let selection = InstallableModPackageReference(modID: identity.id, version: identity.packageVersion)
        try activationStore.replaceEnabledPackages([selection])
        try isolationStore.setDesiredEnabled(true, for: identity)
        try isolationStore.markRunning(identity) // Session was stopped by suspension before this operation.

        let healthStore = BeModUpdateHealthStore(
            fileURL: stateRoot.appendingPathComponent("update-health.json")
        )
        let gate = BeModHostStartupRecoveryGate(
            coordinator: BeModUpdateHealthCoordinator(store: healthStore),
            restorePrevious: { _ in }
        )
        let manager = BeModWasmModRuntimeManager(
            bridge: CoordinatorNoopBridge(),
            isolationStore: isolationStore,
            permissionStore: permissionStore,
            startupRecoveryGate: gate
        )
        let coordinator = BeModInstallableWasmRuntimeCoordinator(
            packageStore: InstallableModPackageStore(
                rootURL: root.appendingPathComponent("Packages", isDirectory: true)
            ),
            activationStore: activationStore,
            isolationStore: isolationStore,
            runtimeManager: manager,
            permissionStore: permissionStore,
            minecraftVersion: "1.26.71"
        )

        try coordinator.stopLiveSessionPreservingActivation(modID: identity.id)

        XCTAssertEqual(
            try isolationStore.record(for: identity)?.desiredEnabled,
            false,
            "Persisted identity must be disabled even when no live session remains."
        )
        XCTAssertEqual(
            try isolationStore.record(for: identity)?.observedState,
            .discovered,
            "A stale running marker must be normalized after the manager confirms no live session remains."
        )
        XCTAssertEqual(
            try activationStore.load().enabledPackages.map(\.modID),
            [identity.id],
            "The user's package activation selection must be preserved."
        )
    }
}
