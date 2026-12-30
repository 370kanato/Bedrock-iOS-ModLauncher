import Foundation

public enum BeModWasmRuntimeAvailability: Equatable, Sendable {
    case linked(abiVersion: UInt32)
    case unavailable(reason: String)
}

/// Centralized runtime construction. A missing XCFramework is represented as
/// unavailable, never as a successful no-op runtime.
public enum BeModWasmRuntimeBridgeFactory {
    public static var availability: BeModWasmRuntimeAvailability {
        #if BEMOD_WASM_RUNTIME_LINKED
        let version = BeModWasmRuntimeNativeBridge().abiVersion()
        return version == BeModWasmRuntimeSession.supportedABIVersion
            ? .linked(abiVersion: version)
            : .unavailable(reason: "WASM runtime ABI mismatch (found \(version))")
        #else
        return .unavailable(reason: "iOS WASM runtime XCFramework is not linked into this host build")
        #endif
    }

    public static func makeBridge() -> any BeModWasmRuntimeBridge {
        #if BEMOD_WASM_RUNTIME_LINKED
        return BeModWasmRuntimeNativeBridge()
        #else
        return BeModWasmRuntimeUnavailableBridge()
        #endif
    }
}

private struct BeModWasmRuntimeUnavailableBridge: BeModWasmRuntimeBridge {
    func abiVersion() -> UInt32 { 0 }
    func create(module: Data, fuelPerCall: UInt64, hostAPIMask: UInt64, memoryLimitBytes: Int) -> (status: Int32, handle: UInt64) {
        (BeModWasmRuntimeStatus.internalFailure.rawValue, 0)
    }
    func call(handle: UInt64, exportName: String) -> (status: Int32, trapCode: UInt32) {
        (BeModWasmRuntimeStatus.internalFailure.rawValue, 0)
    }
    func readLog(handle: UInt64, maximumBytes: Int) -> (status: Int32, data: Data) {
        (BeModWasmRuntimeStatus.internalFailure.rawValue, Data())
    }
    func setGameSnapshot(handle: UInt64, data: Data) -> Int32 { BeModWasmRuntimeStatus.internalFailure.rawValue }
    func cancel(handle: UInt64) -> Int32 { BeModWasmRuntimeStatus.internalFailure.rawValue }
    func destroy(handle: UInt64) -> Int32 { BeModWasmRuntimeStatus.internalFailure.rawValue }
}
