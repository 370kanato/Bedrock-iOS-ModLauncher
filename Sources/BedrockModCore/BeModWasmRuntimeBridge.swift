import Foundation

public enum BeModWasmRuntimeStatus: Int32, Sendable {
    case success = 0
    case invalidArgument = 1
    case invalidModule = 2
    case importRejected = 3
    case resourceLimit = 4
    case invalidHandle = 5
    case cancelled = 6
    case exportOrTrap = 7
    case busy = 8
    case noLog = 9
    case bufferTooSmall = 10
    case exportNotFound = 11
    case internalFailure = 255
}

/// Narrow Swift-facing contract for the versioned Rust C ABI.
/// The concrete native implementation is compiled only in app targets that link
/// Runtime/BeModWasmRuntime/BeModWasmRuntime.xcframework.
public protocol BeModWasmRuntimeBridge: Sendable {
    func abiVersion() -> UInt32
    func create(module: Data, fuelPerCall: UInt64, hostAPIMask: UInt64, memoryLimitBytes: Int) -> (status: Int32, handle: UInt64)
    func call(handle: UInt64, exportName: String) -> (status: Int32, trapCode: UInt32)
    func readLog(handle: UInt64, maximumBytes: Int) -> (status: Int32, data: Data)
    func setGameSnapshot(handle: UInt64, data: Data) -> Int32
    func cancel(handle: UInt64) -> Int32
    func destroy(handle: UInt64) -> Int32
}

public enum BeModWasmRuntimeSessionError: Error, Equatable {
    case abiMismatch(expected: UInt32, actual: UInt32)
    case runtime(status: Int32)
    case disabledOrQuarantined
    case invalidExportName
    case unsupportedHostAPI
    case unsupportedPolicy
    case permissionDenied
    case destroyed
}

public final class BeModWasmRuntimeSession {
    public static let supportedABIVersion: UInt32 = 3
    public static let maximumModuleBytes = 16 * 1024 * 1024
    public static let maximumLogBytes = 4 * 1024
    public static let maximumGameSnapshotBytes = 64 * 1024

    public let identity: BeModRuntimeIdentity
    private let bridge: any BeModWasmRuntimeBridge
    private let isolationStore: BeModRuntimeIsolationStore
    private let permissionStore: ModPermissionStore?
    private let requiredHostPermissions: Set<String>
    private let requiredHostAPIs: Set<String>
    private let handle: UInt64
    // Recursive because stop() holds the lifecycle lock while invoking the
    // stop export through invoke(); this makes stop atomic against new calls.
    private let lock = NSRecursiveLock()
    private let admissionLock = NSLock()
    private var acceptingCalls = true
    private var destroyed = false

    public func preventNewCalls() {
        admissionLock.lock()
        acceptingCalls = false
        admissionLock.unlock()
    }

    private func ensureCallsAccepted() throws {
        admissionLock.lock()
        let accepted = acceptingCalls
        admissionLock.unlock()
        guard accepted else { throw BeModWasmRuntimeSessionError.destroyed }
    }

    /// Internal construction keeps the manager as the single owner of the global instance cap.
    init(
        module: Data,
        identity: BeModRuntimeIdentity,
        bridge: any BeModWasmRuntimeBridge,
        isolationStore: BeModRuntimeIsolationStore,
        permissionStore: ModPermissionStore? = nil,
        apiRequirements: [BeModWasmAPIRequirement] = [],
        policy: BeModWasmExecutionPolicy = .conservativeDefault()
    ) throws {
        guard module.isEmpty == false, module.count <= Self.maximumModuleBytes else {
            throw BeModWasmRuntimeSessionError.runtime(status: BeModWasmRuntimeStatus.invalidArgument.rawValue)
        }
        // The current Wasmi backend has no interruptible wall-clock deadline.
        // Reject requested deadlines rather than silently pretending to enforce them.
        guard policy.wallClockLimitMilliseconds == 0 else {
            throw BeModWasmRuntimeSessionError.unsupportedPolicy
        }
        let hostAPIMask: UInt64
        let requiredHostPermissions: Set<String>
        let availableAPIs: Set<String>
        do {
            availableAPIs = try BeModWasmHostAPIVersionRegistry.validate(apiRequirements)
            hostAPIMask = try BeModWasmHostAPIVersionRegistry.mask(for: availableAPIs)
            requiredHostPermissions = try BeModWasmHostAPIVersionRegistry.requiredPermissions(for: availableAPIs)
        } catch {
            throw BeModWasmRuntimeSessionError.unsupportedHostAPI
        }
        if !requiredHostPermissions.isEmpty {
            guard let permissionStore else {
                throw BeModWasmRuntimeSessionError.permissionDenied
            }
            do {
                try permissionStore.authorize(Array(requiredHostPermissions), for: identity.id)
            } catch {
                throw BeModWasmRuntimeSessionError.permissionDenied
            }
        }
        guard let current = try isolationStore.record(for: identity),
              current.desiredEnabled, current.quarantinedAt == nil,
              (current.observedState == .ready || current.observedState == .starting) else {
            throw BeModWasmRuntimeSessionError.disabledOrQuarantined
        }
        let actualABI = bridge.abiVersion()
        guard actualABI == Self.supportedABIVersion, identity.runtimeABI == actualABI else {
            throw BeModWasmRuntimeSessionError.abiMismatch(
                expected: Self.supportedABIVersion,
                actual: actualABI
            )
        }
        let created = bridge.create(
            module: module,
            fuelPerCall: policy.fuelPerInvocation,
            hostAPIMask: hostAPIMask,
            memoryLimitBytes: Int(policy.maximumLinearMemoryBytes)
        )
        guard created.status == BeModWasmRuntimeStatus.success.rawValue, created.handle != 0 else {
            let failure = Self.failure(for: created.status)
            _ = try? isolationStore.recordFailure(failure, for: identity)
            throw BeModWasmRuntimeSessionError.runtime(status: created.status)
        }
        self.identity = identity
        self.bridge = bridge
        self.isolationStore = isolationStore
        self.permissionStore = permissionStore
        self.requiredHostPermissions = requiredHostPermissions
        self.requiredHostAPIs = availableAPIs
        self.handle = created.handle
        do {
            try isolationStore.markRunning(identity)
        } catch {
            _ = bridge.cancel(handle: created.handle)
            _ = bridge.destroy(handle: created.handle)
            try? isolationStore.markStopped(identity)
            throw error
        }
    }

    /// Every guest lifecycle callback is routed through the per-package isolation store.
    @discardableResult
    public func invoke(_ exportName: String) throws -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        try ensureCallsAccepted()
        guard !destroyed else { throw BeModWasmRuntimeSessionError.destroyed }
        guard Self.isValidExportName(exportName) else {
            throw BeModWasmRuntimeSessionError.invalidExportName
        }
        do {
            return try isolationStore.invoke(identity, callback: exportName) {
                let result = bridge.call(handle: handle, exportName: exportName)
                guard result.status == BeModWasmRuntimeStatus.success.rawValue else {
                    let failure = Self.failure(for: result.status)
                    throw BeModRuntimeInvocationFailure(
                        failureClass: failure.failureClass,
                        stableCode: failure.stableCode,
                        transient: failure.transient
                    )
                }
                return result.trapCode
            }
        } catch {
            if let current = try? isolationStore.record(for: identity),
               (current.observedState == .quarantined || current.observedState == .failed || !current.desiredEnabled) {
                destroyHandleLocked()
            }
            throw error
        }
    }

    /// Invokes an optional lifecycle callback. Missing exports are a normal
    /// capability absence and do not count as a MOD failure or trigger quarantine.
    @discardableResult
    public func invokeIfPresent(_ exportName: String) throws -> UInt32? {
        lock.lock()
        defer { lock.unlock() }
        try ensureCallsAccepted()
        guard !destroyed else { throw BeModWasmRuntimeSessionError.destroyed }
        guard Self.isValidExportName(exportName) else {
            throw BeModWasmRuntimeSessionError.invalidExportName
        }
        do {
            return try isolationStore.invoke(identity, callback: exportName) {
                let result = bridge.call(handle: handle, exportName: exportName)
                if result.status == BeModWasmRuntimeStatus.exportNotFound.rawValue {
                    return nil
                }
                guard result.status == BeModWasmRuntimeStatus.success.rawValue else {
                    let failure = Self.failure(for: result.status)
                    throw BeModRuntimeInvocationFailure(
                        failureClass: failure.failureClass,
                        stableCode: failure.stableCode,
                        transient: failure.transient
                    )
                }
                return result.trapCode
            }
        } catch {
            if let current = try? isolationStore.record(for: identity),
               (current.observedState == .quarantined || current.observedState == .failed || !current.desiredEnabled) {
                destroyHandleLocked()
            }
            throw error
        }
    }

    public var requiresGameSnapshotAPI: Bool {
        requiredHostAPIs.contains("bemod.game.snapshot")
    }

    public var requiresGameEventsAPI: Bool {
        requiredHostAPIs.contains("bemod.game.events")
    }

    public var isDestroyed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return destroyed
    }

    /// Replaces the bounded, per-instance read-only game snapshot. The native
    /// runtime rejects this operation unless the manifest negotiated
    /// bemod.game.snapshot@1.0.0 and its permission grant was accepted.
    @discardableResult
    public func updateGameSnapshot(_ data: Data) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        try ensureCallsAccepted()
        guard !destroyed else { throw BeModWasmRuntimeSessionError.destroyed }
        guard data.count <= Self.maximumGameSnapshotBytes else {
            throw BeModWasmRuntimeSessionError.runtime(status: BeModWasmRuntimeStatus.resourceLimit.rawValue)
        }
        guard let record = try isolationStore.record(for: identity), record.mayScheduleCallbacks else {
            throw BeModWasmRuntimeSessionError.disabledOrQuarantined
        }
        guard requiredHostPermissions.contains(ModPermissionID.gameSnapshotRead),
              let permissionStore else {
            return false
        }
        do {
            // Re-check durable consent on every snapshot update. Revocation clears
            // the previous snapshot before any subsequent guest callback can read it.
            try permissionStore.authorize([ModPermissionID.gameSnapshotRead], for: identity.id)
        } catch {
            let clearStatus = bridge.setGameSnapshot(handle: handle, data: Data())
            guard clearStatus == BeModWasmRuntimeStatus.success.rawValue else {
                destroyHandleLocked()
                throw BeModWasmRuntimeSessionError.runtime(status: clearStatus)
            }
            return false
        }
        let status = bridge.setGameSnapshot(handle: handle, data: data)
        if status == BeModWasmRuntimeStatus.importRejected.rawValue {
            // A negotiated API unexpectedly rejected its update; destroy the
            // instance rather than leave a previous authorized snapshot readable.
            destroyHandleLocked()
            throw BeModWasmRuntimeSessionError.unsupportedHostAPI
        }
        guard status == BeModWasmRuntimeStatus.success.rawValue else {
            destroyHandleLocked()
            throw BeModWasmRuntimeSessionError.runtime(status: status)
        }
        return true
    }

    /// Runs the SDK entry point after the host has marked this exact MOD identity running.
    public func start() throws {
        _ = try invoke("bemod_on_start")
    }

    /// Reads bounded UTF-8 diagnostic records. Log text is data, never interpreted as commands.
    public func drainLogs(maximumRecords: Int = 16) -> [String] {
        guard maximumRecords > 0 else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard !destroyed else { return [] }
        var result: [String] = []
        for _ in 0..<min(maximumRecords, 64) {
            let item = bridge.readLog(handle: handle, maximumBytes: Self.maximumLogBytes)
            if item.status == BeModWasmRuntimeStatus.noLog.rawValue { break }
            guard item.status == BeModWasmRuntimeStatus.success.rawValue,
                  item.data.count <= Self.maximumLogBytes else { break }
            result.append(String(decoding: item.data, as: UTF8.self))
        }
        return result
    }

    public func cancel() {
        lock.lock()
        defer { lock.unlock() }
        guard !destroyed else { return }
        _ = bridge.cancel(handle: handle)
    }

    /// Atomically prevents new guest calls, clears the last game snapshot,
    /// invokes the stop hook when safe, and releases the opaque runtime handle.
    /// The recursive lifecycle lock lets invoke() reuse the normal isolation
    /// boundary while excluding concurrent calls between snapshot clearing and
    /// destruction.
    public func stop() {
        preventNewCalls()
        lock.lock()
        defer { lock.unlock() }
        guard !destroyed else { return }
        let clearStatus = bridge.setGameSnapshot(handle: handle, data: Data())
        let snapshotWasCleared = !requiresGameSnapshotAPI ||
            clearStatus == BeModWasmRuntimeStatus.success.rawValue
        if snapshotWasCleared {
            _ = try? invokeStopHookLocked()
        }
        destroyHandleLocked()
    }

    public func destroy() {
        preventNewCalls()
        lock.lock()
        defer { lock.unlock() }
        guard !destroyed else { return }
        destroyHandleLocked()
    }

    private func invokeStopHookLocked() throws {
        try isolationStore.invoke(identity, callback: "bemod_on_stop") {
            let result = bridge.call(handle: handle, exportName: "bemod_on_stop")
            if result.status == BeModWasmRuntimeStatus.exportNotFound.rawValue { return () }
            guard result.status == BeModWasmRuntimeStatus.success.rawValue else {
                let failure = Self.failure(for: result.status)
                throw BeModRuntimeInvocationFailure(failureClass: failure.failureClass, stableCode: failure.stableCode, transient: failure.transient)
            }
        }
    }

    private func destroyHandleLocked() {
        guard !destroyed else { return }
        _ = bridge.cancel(handle: handle)
        _ = bridge.destroy(handle: handle)
        destroyed = true
        try? isolationStore.markStopped(identity)
    }

    deinit {
        stop()
    }

    private static func isValidExportName(_ name: String) -> Bool {
        let bytes = name.utf8
        guard (1...96).contains(bytes.count) else { return false }
        return bytes.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 95
        }
    }

    private static func failure(for status: Int32) -> BeModRuntimeFailure {
        switch BeModWasmRuntimeStatus(rawValue: status) {
        case .resourceLimit:
            return try! BeModRuntimeFailure(failureClass: .resourceLimit, stableCode: "runtime.resource.limit")
        case .exportOrTrap:
            return try! BeModRuntimeFailure(failureClass: .wasmTrap, stableCode: "wasm.callback.trap")
        case .invalidModule, .importRejected, .exportNotFound:
            return try! BeModRuntimeFailure(failureClass: .packageRejected, stableCode: "wasm.package.rejected")
        case .internalFailure:
            return try! BeModRuntimeFailure(failureClass: .hostIntegrityFailure, stableCode: "runtime.internal.failure")
        case .busy, .cancelled:
            return try! BeModRuntimeFailure(failureClass: .hostAPIError, stableCode: "runtime.temporarily.unavailable", transient: true)
        default:
            return try! BeModRuntimeFailure(failureClass: .hostAPIError, stableCode: "runtime.host.api.error", transient: true)
        }
    }
}

#if BEMOD_WASM_RUNTIME_LINKED
@_silgen_name("bemod_runtime_abi_version")
private func bemod_runtime_abi_version() -> UInt32
@_silgen_name("bemod_instance_create")
private func bemod_instance_create(
    _ wasm: UnsafePointer<UInt8>?, _ wasmLength: Int, _ fuel: UInt64,
    _ hostAPIMask: UInt64, _ memoryLimit: Int, _ outHandle: UnsafeMutablePointer<UInt64>?
) -> Int32
@_silgen_name("bemod_instance_call")
private func bemod_instance_call(
    _ handle: UInt64, _ exportName: UnsafePointer<UInt8>?, _ exportLength: Int,
    _ outTrapCode: UnsafeMutablePointer<UInt32>?
) -> Int32
@_silgen_name("bemod_instance_read_log")
private func bemod_instance_read_log(
    _ handle: UInt64, _ output: UnsafeMutablePointer<UInt8>?, _ capacity: Int,
    _ outputLength: UnsafeMutablePointer<Int>?
) -> Int32
@_silgen_name("bemod_instance_set_game_snapshot")
private func bemod_instance_set_game_snapshot(
    _ handle: UInt64, _ snapshot: UnsafePointer<UInt8>?, _ snapshotLength: Int
) -> Int32
@_silgen_name("bemod_instance_cancel_between_calls")
private func bemod_instance_cancel_between_calls(_ handle: UInt64) -> Int32
@_silgen_name("bemod_instance_destroy")
private func bemod_instance_destroy(_ handle: UInt64) -> Int32

public struct BeModWasmRuntimeNativeBridge: BeModWasmRuntimeBridge {
    public init() {}
    public func abiVersion() -> UInt32 { bemod_runtime_abi_version() }

    public func create(module: Data, fuelPerCall: UInt64, hostAPIMask: UInt64, memoryLimitBytes: Int) -> (status: Int32, handle: UInt64) {
        var handle: UInt64 = 0
        let status = module.withUnsafeBytes { bytes in
            bemod_instance_create(bytes.bindMemory(to: UInt8.self).baseAddress, module.count,
                                  fuelPerCall, hostAPIMask, memoryLimitBytes, &handle)
        }
        return (status, handle)
    }

    public func call(handle: UInt64, exportName: String) -> (status: Int32, trapCode: UInt32) {
        var trap: UInt32 = 0
        let status = exportName.utf8CString.withUnsafeBufferPointer { bytes in
            bemod_instance_call(handle, bytes.baseAddress, exportName.utf8.count, &trap)
        }
        return (status, trap)
    }

    public func readLog(handle: UInt64, maximumBytes: Int) -> (status: Int32, data: Data) {
        guard maximumBytes > 0, maximumBytes <= BeModWasmRuntimeSession.maximumLogBytes else {
            return (BeModWasmRuntimeStatus.invalidArgument.rawValue, Data())
        }
        var buffer = [UInt8](repeating: 0, count: maximumBytes)
        var count = 0
        let status = buffer.withUnsafeMutableBufferPointer {
            bemod_instance_read_log(handle, $0.baseAddress, $0.count, &count)
        }
        guard status == BeModWasmRuntimeStatus.success.rawValue, count >= 0, count <= maximumBytes else {
            return (status, Data())
        }
        return (status, Data(buffer.prefix(count)))
    }

    public func setGameSnapshot(handle: UInt64, data: Data) -> Int32 {
        guard data.count <= BeModWasmRuntimeSession.maximumGameSnapshotBytes else {
            return BeModWasmRuntimeStatus.resourceLimit.rawValue
        }
        return data.withUnsafeBytes { bytes in
            bemod_instance_set_game_snapshot(
                handle,
                bytes.bindMemory(to: UInt8.self).baseAddress,
                data.count
            )
        }
    }

    public func cancel(handle: UInt64) -> Int32 { bemod_instance_cancel_between_calls(handle) }
    public func destroy(handle: UInt64) -> Int32 { bemod_instance_destroy(handle) }
}
#endif
