import Foundation
import BedrockBootstrap
import BedrockModCore


public enum EmbeddedModCatalogError: Error, Equatable {
    case missingCatalog
    case unsafeCatalog
    case catalogTooLarge
    case tooManyMODs
    case duplicateMODID(String)
    case invalidCatalog
}

/// Marker used to resolve resources from the embedded BedrockModMenu.framework,
/// rather than incorrectly assuming the catalog is in the Minecraft main bundle.
private final class EmbeddedModCatalogBundleToken: NSObject {}

/// Reads the signed, framework-embedded manifest catalog at
/// `BedrockIOSMods/catalog.json`. The catalog is metadata only: a manifest
/// never authorizes loading a Framework that is not separately embedded and validated.
public enum EmbeddedModCatalog {
    public static let maximumBytes = 64 * 1024
    public static let maximumMODs = 32
    public static var frameworkBundle: Bundle {
        Bundle(for: EmbeddedModCatalogBundleToken.self)
    }

    public static func load(from bundle: Bundle = EmbeddedModCatalog.frameworkBundle) throws -> [ModManifest] {
        guard let url = bundle.url(
            forResource: "catalog",
            withExtension: "json",
            subdirectory: "BedrockIOSMods"
        ) else {
            throw EmbeddedModCatalogError.missingCatalog
        }

        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            throw EmbeddedModCatalogError.unsafeCatalog
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber,
              size.uint64Value <= UInt64(maximumBytes) else {
            throw EmbeddedModCatalogError.unsafeCatalog
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw EmbeddedModCatalogError.invalidCatalog
        }
        return try decode(data)
    }

    public static func decode(_ data: Data) throws -> [ModManifest] {
        guard data.count <= maximumBytes else {
            throw EmbeddedModCatalogError.catalogTooLarge
        }

        let manifests: [ModManifest]
        do {
            manifests = try JSONDecoder().decode([ModManifest].self, from: data)
        } catch {
            throw EmbeddedModCatalogError.invalidCatalog
        }
        guard manifests.count <= maximumMODs else {
            throw EmbeddedModCatalogError.tooManyMODs
        }

        var catalog: [String: ModManifest] = [:]
        for manifest in manifests {
            guard catalog[manifest.id] == nil else {
                throw EmbeddedModCatalogError.duplicateMODID(manifest.id)
            }
            catalog[manifest.id] = manifest
        }
        do {
            try ModManifestValidator.validateCatalog(catalog)
        } catch {
            throw EmbeddedModCatalogError.invalidCatalog
        }

        return manifests.sorted { $0.id < $1.id }
    }
}

/// Reads the Bootstrap registry on the process main thread and copies all borrowed
/// C strings into Swift-owned values before returning to the caller.
public enum BootstrapSnapshotBridge {
    /// Loads the signed bundle catalog and merges it with the current runtime registry.
    public static func readBundleSnapshot(from bundle: Bundle = EmbeddedModCatalog.frameworkBundle) throws -> ModMenuSnapshot {
        let manifests = try EmbeddedModCatalog.load(from: bundle)
        return readSnapshot(embeddedManifests: manifests)
    }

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
