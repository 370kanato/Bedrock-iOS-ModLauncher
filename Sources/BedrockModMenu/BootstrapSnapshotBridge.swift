import Foundation
import BedrockBootstrap
import BedrockModCore

/// Reads the Bootstrap registry on the process main thread and copies all borrowed
/// C strings into Swift-owned values before returning to the caller.
public enum BootstrapSnapshotBridge {
    /// Combines the embedded IPA catalog with the runtime registry.
    ///
    /// A catalog entry absent from the registry is shown as unavailable, not failed:
    /// the current C ABI exposes successful registrations only and cannot identify
    /// the exact reason an embedded MOD was not registered.
    public static func readSnapshot(
        embeddedManifests: [ModManifest] = []
    ) -> ModMenuSnapshot {
        precondition(Thread.isMainThread, "Bootstrap registry access is main-thread-only")

        let count = BIModBootstrapRegisteredCount()
        var registered: [ModMenuEntry] = []
        registered.reserveCapacity(Int(count))

        if count > 0 {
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
                registered.append(
                    ModMenuEntry(
                        modID: String(cString: rawID),
                        displayName: String(cString: rawName),
                        version: String(cString: rawVersion),
                        state: state
                    )
                )
            }
        }

        return makeSnapshot(registeredEntries: registered, embeddedManifests: embeddedManifests)
    }

    /// Pure merge function so catalog/runtime reconciliation can be tested without
    /// requiring a live Bootstrap registration.
    public static func makeSnapshot(
        registeredEntries: [ModMenuEntry],
        embeddedManifests: [ModManifest]
    ) -> ModMenuSnapshot {
        var entriesByID = Dictionary(
            registeredEntries.map { ($0.modID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for manifest in embeddedManifests where entriesByID[manifest.id] == nil {
            entriesByID[manifest.id] = ModMenuEntry(
                modID: manifest.id,
                displayName: manifest.name,
                version: manifest.version,
                state: .unavailable,
                detail: "Embedded in this IPA, but not registered by Bootstrap."
            )
        }

        return ModMenuSnapshot(entries: Array(entriesByID.values))
    }
}
