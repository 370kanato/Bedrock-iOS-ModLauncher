import Foundation

/// Resource limits required by every WASM engine adapter. The current Wasmi backend
/// has fixed 1 MiB stack, 4 KiB per-import payload, and 16-instance ceilings. A
/// zero wall-clock value explicitly means that no wall-clock deadline is enforced.
public struct BeModWasmExecutionPolicy: Equatable, Sendable {
    public let maximumLinearMemoryBytes: UInt64
    public let maximumStackBytes: UInt64
    public let fuelPerInvocation: UInt64
    public let wallClockLimitMilliseconds: UInt64
    public let maximumHostCallPayloadBytes: UInt64
    public let maximumInstances: UInt32

    public init(
        maximumLinearMemoryBytes: UInt64 = 64 * 1024 * 1024,
        maximumStackBytes: UInt64 = 1024 * 1024,
        fuelPerInvocation: UInt64 = 10_000_000,
        wallClockLimitMilliseconds: UInt64 = 0,
        maximumHostCallPayloadBytes: UInt64 = 4 * 1024,
        maximumInstances: UInt32 = 16
    ) throws {
        guard maximumLinearMemoryBytes > 0,
              maximumLinearMemoryBytes <= 256 * 1024 * 1024,
              maximumStackBytes > 0,
              maximumStackBytes == 1024 * 1024,
              fuelPerInvocation > 0,
              fuelPerInvocation <= 100_000_000,
              wallClockLimitMilliseconds <= 10_000,
              wallClockLimitMilliseconds <= 10_000,
              maximumHostCallPayloadBytes > 0,
              maximumHostCallPayloadBytes <= 4 * 1024,
              maximumInstances > 0,
              maximumInstances <= 16 else {
            throw BeModWasmPolicyError.invalidLimits
        }
        self.maximumLinearMemoryBytes = maximumLinearMemoryBytes
        self.maximumStackBytes = maximumStackBytes
        self.fuelPerInvocation = fuelPerInvocation
        self.wallClockLimitMilliseconds = wallClockLimitMilliseconds
        self.maximumHostCallPayloadBytes = maximumHostCallPayloadBytes
        self.maximumInstances = maximumInstances
    }

    private init(validatedLinearMemoryBytes: UInt64, stackBytes: UInt64, fuel: UInt64,
                 wallClockMilliseconds: UInt64, hostPayloadBytes: UInt64, instances: UInt32) {
        self.maximumLinearMemoryBytes = validatedLinearMemoryBytes
        self.maximumStackBytes = stackBytes
        self.fuelPerInvocation = fuel
        self.wallClockLimitMilliseconds = wallClockMilliseconds
        self.maximumHostCallPayloadBytes = hostPayloadBytes
        self.maximumInstances = instances
    }

    public static func conservativeDefault() -> BeModWasmExecutionPolicy {
        BeModWasmExecutionPolicy(
            validatedLinearMemoryBytes: 64 * 1024 * 1024,
            stackBytes: 1024 * 1024,
            fuel: 10_000_000,
            wallClockMilliseconds: 0,
            hostPayloadBytes: 4 * 1024,
            instances: 16
        )
    }
}

public enum BeModWasmPolicyError: Error, Equatable {
    case invalidLimits
    case invalidImportName(String)
    case duplicateImport(String)
    case importNotDeclared(String)
    case capabilityNotDeclared(String)
    case permissionNotDeclared(String)
    case permissionDenied(String)
    case permissionStoreUnavailable
    case hostPayloadTooLarge
    case hostBudgetExceeded
}

/// A host import is callable only when it is explicitly registered and the MOD
/// declares both its API requirement and any required permission.
public struct BeModHostImport: Equatable, Sendable {
    public let name: String
    public let capabilityID: String
    public let requiredPermissionID: String?

    public init(name: String, capabilityID: String, requiredPermissionID: String? = nil) throws {
        guard name.range(of: "^[a-z][a-z0-9_.]{0,95}$", options: .regularExpression) != nil else {
            throw BeModWasmPolicyError.invalidImportName(name)
        }
        guard capabilityID.range(of: "^[a-z][a-z0-9.-]{0,95}$", options: .regularExpression) != nil else {
            throw BeModWasmPolicyError.capabilityNotDeclared(capabilityID)
        }
        if let requiredPermissionID, !ModPermissionID.all.contains(requiredPermissionID) {
            throw BeModWasmPolicyError.permissionNotDeclared(requiredPermissionID)
        }
        self.name = name
        self.capabilityID = capabilityID
        self.requiredPermissionID = requiredPermissionID
    }
}

/// Immutable allowlist plus per-call authorization. Runtime engines must invoke
/// authorizeCall for every import, not only at module instantiation.
public struct BeModHostImportPolicy: Sendable {
    private let importsByName: [String: BeModHostImport]
    private let executionPolicy: BeModWasmExecutionPolicy

    public init(imports: [BeModHostImport], executionPolicy: BeModWasmExecutionPolicy = .conservativeDefault()) throws {
        var table: [String: BeModHostImport] = [:]
        for item in imports {
            guard table[item.name] == nil else {
                throw BeModWasmPolicyError.duplicateImport(item.name)
            }
            table[item.name] = item
        }
        self.importsByName = table
        self.executionPolicy = executionPolicy
    }

    public var allowedImportNames: [String] { importsByName.keys.sorted() }
    public var limits: BeModWasmExecutionPolicy { executionPolicy }

    public func authorizeCall(
        importName: String,
        payloadByteCount: UInt64,
        modID: String,
        declaredCapabilities: Set<String>,
        declaredPermissions: Set<String>,
        permissionStore: ModPermissionStore
    ) throws {
        guard payloadByteCount <= executionPolicy.maximumHostCallPayloadBytes else {
            throw BeModWasmPolicyError.hostPayloadTooLarge
        }
        guard let item = importsByName[importName] else {
            throw BeModWasmPolicyError.importNotDeclared(importName)
        }
        guard declaredCapabilities.contains(item.capabilityID) else {
            throw BeModWasmPolicyError.capabilityNotDeclared(item.capabilityID)
        }
        if let permission = item.requiredPermissionID,
           !declaredPermissions.contains(permission) {
            throw BeModWasmPolicyError.permissionNotDeclared(permission)
        }

        // Even permission-free imports must validate the MOD identity and read the
        // current grant store. This keeps malformed identities and a corrupt/
        // unavailable permission store from bypassing the common authorization path.
        do {
            try permissionStore.authorize(
                item.requiredPermissionID.map { [$0] } ?? [],
                for: modID
            )
        } catch let error as ModPermissionError {
            if case .denied(_, let permissions) = error,
               let permission = permissions.first {
                throw BeModWasmPolicyError.permissionDenied(permission)
            }
            throw BeModWasmPolicyError.permissionStoreUnavailable
        } catch {
            throw BeModWasmPolicyError.permissionStoreUnavailable
        }
    }
}


/// Thread-safe, per-invocation host callback budget. This bounds the number of
/// callbacks and the aggregate bytes/work units charged by the host adapter.
/// It is only effective when the eventual WASM dispatcher charges every callback
/// before doing work; it does not itself interrupt guest execution.
public final class BeModWasmHostCallBudget: @unchecked Sendable {
    public let maximumCalls: UInt64
    public let maximumPayloadBytes: UInt64
    public let maximumWorkUnits: UInt64

    private let lock = NSLock()
    private var calls: UInt64 = 0
    private var payloadBytes: UInt64 = 0
    private var workUnits: UInt64 = 0

    public init(
        maximumCalls: UInt64 = 128,
        maximumPayloadBytes: UInt64 = 1 * 1024 * 1024,
        maximumWorkUnits: UInt64 = 100_000
    ) throws {
        guard maximumCalls > 0, maximumCalls <= 100_000,
              maximumPayloadBytes > 0, maximumPayloadBytes <= 16 * 1024 * 1024,
              maximumWorkUnits > 0, maximumWorkUnits <= 10_000_000 else {
            throw BeModWasmPolicyError.invalidLimits
        }
        self.maximumCalls = maximumCalls
        self.maximumPayloadBytes = maximumPayloadBytes
        self.maximumWorkUnits = maximumWorkUnits
    }

    /// Charge a callback before copying guest memory or performing host work.
    /// Overflow is treated as exhaustion; no counter is advanced on rejection.
    public func charge(payloadBytes additionalBytes: UInt64, workUnits additionalWork: UInt64) throws {
        lock.lock()
        defer { lock.unlock() }
        let (nextCalls, callsOverflow) = calls.addingReportingOverflow(1)
        let (nextBytes, bytesOverflow) = payloadBytes.addingReportingOverflow(additionalBytes)
        let (nextWork, workOverflow) = workUnits.addingReportingOverflow(additionalWork)
        guard !callsOverflow, !bytesOverflow, !workOverflow,
              nextCalls <= maximumCalls,
              nextBytes <= maximumPayloadBytes,
              nextWork <= maximumWorkUnits else {
            throw BeModWasmPolicyError.hostBudgetExceeded
        }
        calls = nextCalls
        payloadBytes = nextBytes
        workUnits = nextWork
    }

    public func snapshot() -> (calls: UInt64, payloadBytes: UInt64, workUnits: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        return (calls, payloadBytes, workUnits)
    }
}
