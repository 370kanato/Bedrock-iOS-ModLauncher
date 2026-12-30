import XCTest
import Dispatch
@testable import BedrockModCore

private final class RegistryTestAdapter: BeModGameAdapter, @unchecked Sendable {
    let evidence: BeModGameAdapterEvidence
    var onReadCapabilities: (() -> Void)?
    var capabilities: Set<BeModGameAdapterCapability> {
        onReadCapabilities?()
        return [.gameTick, .playerRead]
    }
    let contract = BeModGameAdapterContract(
        tickCallbackThread: .game,
        renderCallbackThread: .render,
        callbacksMayReenter: false,
        callbacksMayBlock: false,
        snapshotReadsAreBounded: true,
        teardownWaitsForCallbacks: true,
        objectHandlesAreGenerationChecked: true
    )
    private(set) var isActive = false
    var onSetTickHandler: (() -> Void)?
    var onActivate: (() -> Void)?

    init(evidence: BeModGameAdapterEvidence) { self.evidence = evidence }
    func activate() throws { isActive = true; onActivate?() }
    func deactivate() { isActive = false }
    func setTickHandler(_ handler: (@Sendable (BeModGameTickContext) -> Void)?) throws {
        onSetTickHandler?()
    }
    func setRenderFrameHandler(_ handler: (@Sendable (BeModRenderFrameContext) -> Void)?) throws {}
    func readPlayerSnapshot() throws -> BeModPlayerSnapshot? { nil }
    func readWorldSnapshot() throws -> BeModWorldSnapshot? { nil }
    func readEntitySnapshots(maximumCount: Int) throws -> [BeModEntitySnapshot] { [] }
}


private final class RegistryTransitionResult: @unchecked Sendable {
    private let lock = NSLock()
    private var storedError: BeModGameAdapterRegistryError?
    private var didFinish = false

    func record(_ error: BeModGameAdapterRegistryError?) {
        lock.lock()
        storedError = error
        didFinish = true
        lock.unlock()
    }

    func snapshot() -> (finished: Bool, error: BeModGameAdapterRegistryError?) {
        lock.lock()
        defer { lock.unlock() }
        return (didFinish, storedError)
    }
}


private final class RegistryDeactivationResult: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Bool?

    func record(_ value: Bool) {
        lock.lock()
        storedValue = value
        lock.unlock()
    }

    func snapshot() -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }
}

final class BeModGameAdapterRegistryTests: XCTestCase {
    private func makeFingerprint() -> BeModGameBuildFingerprint {
        BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.71.01",
            buildVersion: "1267101",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["12345678-1234-1234-1234-1234567890AB"],
            executableSHA256: String(repeating: "a", count: 64)
        )
    }

    private func makeEvidence(_ fingerprint: BeModGameBuildFingerprint) -> BeModGameAdapterEvidence {
        BeModGameAdapterEvidence(
            adapterVersion: "1.0.0",
            fingerprint: fingerprint,
            textSegmentSHA256: String(repeating: "a", count: 64),
            symbolEvidenceSHA256: String(repeating: "b", count: 64),
            layoutEvidenceSHA256: String(repeating: "c", count: 64),
            threadContractID: "evidence.thread.contract",
            lifetimeContractID: "evidence.lifetime.contract",
            reversibleTransactionTestID: "evidence.transaction.test",
            positiveCompatibilityTestID: "evidence.compat.positive",
            negativeCompatibilityTestID: "evidence.compat.negative"
        )
    }

    func testAdapterRequiresExactFingerprintAndExternalEvidenceVerification() throws {
        let fingerprint = makeFingerprint()
        let adapter = RegistryTestAdapter(evidence: makeEvidence(fingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { _ in false })
        XCTAssertThrowsError(try registry.register(adapter, for: fingerprint)) { error in
            XCTAssertEqual(error as? BeModGameAdapterRegistryError, .evidenceNotVerified)
        }
        XCTAssertTrue(registry.activeCapabilities.isEmpty)
    }

    func testHandlerRegistrationDoesNotHoldRegistryLockAcrossAdapterCallbackWait() throws {
        let fingerprint = makeFingerprint()
        let adapter = RegistryTestAdapter(evidence: makeEvidence(fingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        try registry.activate(for: fingerprint)

        let callbackFinished = DispatchSemaphore(value: 0)
        var registrationWouldDeadlock = false
        adapter.onSetTickHandler = {
            DispatchQueue.global(qos: .userInitiated).async {
                _ = try? registry.playerSnapshot()
                callbackFinished.signal()
            }
            registrationWouldDeadlock = callbackFinished.wait(timeout: .now() + 1) == .timedOut
        }

        try registry.registerTickHandler(nil)
        XCTAssertFalse(registrationWouldDeadlock)
        registry.deactivate()
    }

    func testCapabilityGetterRunsWithoutRegistryStateLock() throws {
        let fingerprint = makeFingerprint()
        let adapter = RegistryTestAdapter(evidence: makeEvidence(fingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        try registry.activate(for: fingerprint)

        let callbackFinished = DispatchSemaphore(value: 0)
        let probeLock = NSLock()
        var didProbe = false
        var getterWouldDeadlock = false
        adapter.onReadCapabilities = {
            probeLock.lock()
            let shouldProbe = !didProbe
            didProbe = true
            probeLock.unlock()
            guard shouldProbe else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                _ = registry.activeCapabilities
                callbackFinished.signal()
            }
            getterWouldDeadlock = callbackFinished.wait(timeout: .now() + 1) == .timedOut
        }

        _ = try registry.playerSnapshot()
        XCTAssertFalse(getterWouldDeadlock, "Adapter capability getters must run outside the registry state lock")
        registry.deactivate()
    }

    func testAdapterOperationCannotReenterRegistryLifecycle() throws {
        let fingerprint = makeFingerprint()
        let adapter = RegistryTestAdapter(evidence: makeEvidence(fingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        try registry.activate(for: fingerprint)

        adapter.onSetTickHandler = {
            // A lifecycle request from inside an adapter lease must not wait
            // for the lease that is currently executing on this same thread.
            registry.deactivate()
        }
        try registry.registerTickHandler(nil)

        XCTAssertTrue(adapter.isActive)
        XCTAssertEqual(registry.activeCapabilities, [.gameTick, .playerRead])
        registry.deactivate()
        XCTAssertFalse(adapter.isActive)
    }

    func testNestedActivationDuringAdapterLifecycleIsRejected() throws {
        let firstFingerprint = makeFingerprint()
        let secondFingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.72",
            buildVersion: "1267200",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["87654321-4321-4321-4321-BA0987654321"],
            executableSHA256: String(repeating: "d", count: 64)
        )
        let first = RegistryTestAdapter(evidence: makeEvidence(firstFingerprint))
        let second = RegistryTestAdapter(evidence: makeEvidence(secondFingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(first, for: firstFingerprint)
        try registry.register(second, for: secondFingerprint)

        var nestedError: BeModGameAdapterRegistryError?
        first.onActivate = {
            do {
                try registry.activate(for: secondFingerprint)
            } catch {
                nestedError = error as? BeModGameAdapterRegistryError
            }
            registry.deactivate()
        }

        try registry.activate(for: firstFingerprint)
        XCTAssertEqual(nestedError, .transitionInProgress)
        XCTAssertTrue(first.isActive)
        XCTAssertFalse(second.isActive)
        XCTAssertEqual(registry.activeCapabilities, [.gameTick, .playerRead])
        registry.deactivate()
    }

    func testRegisteredAdapterExposesOnlyDeclaredCapabilitiesAfterActivation() throws {
        let fingerprint = makeFingerprint()
        let adapter = RegistryTestAdapter(evidence: makeEvidence(fingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)
        XCTAssertTrue(registry.activeCapabilities.isEmpty)
        try registry.activate(for: fingerprint)
        XCTAssertTrue(adapter.isActive)
        XCTAssertEqual(registry.activeCapabilities, [.gameTick, .playerRead])
        XCTAssertThrowsError(try registry.worldSnapshot())
        registry.deactivate()
        XCTAssertFalse(adapter.isActive)
        XCTAssertTrue(registry.activeCapabilities.isEmpty)
    }

    func testCrossThreadLifecycleReentryIsRejectedWithoutBlockingAdapterActivation() throws {
        let firstFingerprint = makeFingerprint()
        let secondFingerprint = BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.72",
            buildVersion: "1267200",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["87654321-4321-4321-4321-BA0987654321"],
            executableSHA256: String(repeating: "d", count: 64)
        )
        let first = RegistryTestAdapter(evidence: makeEvidence(firstFingerprint))
        let second = RegistryTestAdapter(evidence: makeEvidence(secondFingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(first, for: firstFingerprint)
        try registry.register(second, for: secondFingerprint)

        let callbackFinished = DispatchSemaphore(value: 0)
        let result = RegistryTransitionResult()
        var completedBeforeTimeout = false
        first.onActivate = {
            DispatchQueue.global(qos: .userInitiated).async {
                var capturedError: BeModGameAdapterRegistryError?
                do {
                    try registry.activate(for: secondFingerprint)
                } catch let caught {
                    capturedError = caught as? BeModGameAdapterRegistryError
                }
                result.record(capturedError)
                callbackFinished.signal()
            }
            completedBeforeTimeout = callbackFinished.wait(timeout: .now() + 1) == .success
        }

        try registry.activate(for: firstFingerprint)
        let observation = result.snapshot()
        XCTAssertTrue(completedBeforeTimeout, "Cross-thread lifecycle reentry must not block the adapter's activation callback")
        XCTAssertTrue(observation.finished)
        XCTAssertEqual(observation.error, .transitionInProgress)
        XCTAssertTrue(first.isActive)
        XCTAssertFalse(second.isActive)
        XCTAssertEqual(registry.activeCapabilities, [.gameTick, .playerRead])
        registry.deactivate()
    }


    func testCrossThreadDeactivationDuringActivationReturnsWithoutBlocking() throws {
        let fingerprint = makeFingerprint()
        let adapter = RegistryTestAdapter(evidence: makeEvidence(fingerprint))
        let registry = BeModGameAdapterRegistry(evidenceVerifier: { $0.isComplete })
        try registry.register(adapter, for: fingerprint)

        let callbackFinished = DispatchSemaphore(value: 0)
        let result = RegistryDeactivationResult()
        var completedBeforeTimeout = false
        adapter.onActivate = {
            DispatchQueue.global(qos: .userInitiated).async {
                result.record(registry.deactivate())
                callbackFinished.signal()
            }
            completedBeforeTimeout = callbackFinished.wait(timeout: .now() + 1) == .success
        }

        try registry.activate(for: fingerprint)
        XCTAssertTrue(completedBeforeTimeout, "Cross-thread deactivation must not block adapter activation")
        XCTAssertEqual(result.snapshot(), false)
        XCTAssertTrue(adapter.isActive)
        XCTAssertTrue(registry.deactivate())
        XCTAssertFalse(adapter.isActive)
    }

}
