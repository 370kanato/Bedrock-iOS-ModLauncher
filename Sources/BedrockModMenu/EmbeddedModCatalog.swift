import Foundation
import BedrockModCore

/// Discovers only native MOD Frameworks embedded in the host app.
/// A framework is exposed to the menu only when it carries a valid mod.json
/// whose ID matches its CFBundleIdentifier.
enum EmbeddedModCatalog {
    struct Result {
        let manifests: [String: ModManifest]
        let frameworkURLs: [String: URL]
    }

    static func load(
        frameworksDirectory: URL?,
        fileManager: FileManager = .default
    ) -> Result {
        guard let root = frameworksDirectory?.standardizedFileURL else {
            return Result(manifests: [:], frameworkURLs: [:])
        }
        let rootValues = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues?.isDirectory == true, rootValues?.isSymbolicLink != true,
              let children = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
              ) else {
            return Result(manifests: [:], frameworkURLs: [:])
        }

        var manifests: [String: ModManifest] = [:]
        var frameworkURLs: [String: URL] = [:]
        for frameworkURL in children where frameworkURL.pathExtension == "framework" {
            let values = try? frameworkURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true,
                  let manifest = readManifest(in: frameworkURL),
                  let info = NSDictionary(contentsOf: frameworkURL.appendingPathComponent("Info.plist")),
                  let bundleID = info["CFBundleIdentifier"] as? String,
                  bundleID == manifest.id,
                  manifests[manifest.id] == nil else {
                continue
            }
            manifests[manifest.id] = manifest
            frameworkURLs[manifest.id] = frameworkURL
        }
        return Result(manifests: manifests, frameworkURLs: frameworkURLs)
    }

    private static func readManifest(in frameworkURL: URL) -> ModManifest? {
        let candidates = [
            frameworkURL.appendingPathComponent("mod.json"),
            frameworkURL.appendingPathComponent("Resources/mod.json")
        ]
        for url in candidates {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? NSNumber,
                  size.uint64Value <= UInt64(ModPackageInspector.maximumManifestBytes),
                  let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
                  let manifest = try? ModManifestValidator.decode(data) else {
                continue
            }
            return manifest
        }
        return nil
    }
}
