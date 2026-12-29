import Foundation
import BedrockBootstrap

/// Reads the Bootstrap registry on the process main thread and copies all borrowed
/// C strings into Swift-owned values before returning to the caller.
public enum BootstrapSnapshotBridge {
    public static func readSnapshot() -> ModMenuSnapshot {
        precondition(Thread.isMainThread, "Bootstrap registry access is main-thread-only")

        let count = BIModBootstrapRegisteredCount()
        let failureCount = BIModBootstrapFailureCount()
        var entries: [ModMenuEntry] = []
        entries.reserveCapacity(Int(count + failureCount))

        for index in 0..<count {
            var info = BIModRuntimeModInfo()
            info.struct_size = UInt32(MemoryLayout<BIModRuntimeModInfo>.size)

            let result = BIModBootstrapGetModInfo(index, &info)
            guard result == BI_MOD_OK,
                  let rawID = info.mod_id,
                  let rawName = info.display_name,
                  let rawVersion = info.version else {
                continue
            }

            let state: ModMenuRuntimeState = info.is_active == 0 ? .inactive : .active
            entries.append(
                ModMenuEntry(
                    modID: String(cString: rawID),
                    displayName: String(cString: rawName),
                    version: String(cString: rawVersion),
                    state: state
                )
            )
        }

        if failureCount > 0 {
            for index in 0..<failureCount {
                var failure = BIModRuntimeFailureInfo()
                failure.struct_size = UInt32(MemoryLayout<BIModRuntimeFailureInfo>.size)
                guard BIModBootstrapGetFailureInfo(index, &failure) == BI_MOD_OK,
                      let rawID = failure.mod_id else {
                    continue
                }
                let modID = String(cString: rawID)
                let stageName: String
                switch failure.stage {
                case 1: stageName = "activation configuration"
                case 2: stageName = "Framework resolution"
                case 3: stageName = "native MOD load"
                case 4: stageName = "Framework executable load"
                case 5: stageName = "MOD registration validation"
                default: stageName = "unknown stage"
                }
                let detail = "\(stageName) failed (error code \(failure.result))"
                entries.append(
                    ModMenuEntry(
                        modID: modID,
                        displayName: modID == "<activation-config>" ? "MOD activation configuration" : "Failed MOD",
                        version: "—",
                        state: .failed,
                        detail: detail
                    )
                )
            }
        }

        return ModMenuSnapshot(entries: entries)
    }
}
