#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI

/// Creates a UIKit host for the SwiftUI ModMenu. This is a presentation
/// adapter only; the Minecraft-specific entry point must be proven separately.
@available(macOS 12.0, *)
@MainActor
public enum ModMenuPresentation {
    public static func makeViewController(
        snapshot: ModMenuSnapshot,
        enabledForNextLaunch: Set<String>,
        onSelectionChange: ((String, Bool) throws -> Void)?
    ) -> UIViewController {
        UIHostingController(
            rootView: ModMenuView(
                snapshot: snapshot,
                enabledForNextLaunch: enabledForNextLaunch,
                onSelectionChange: onSelectionChange
            )
        )
    }

    /// Builds the menu from the signed app-bundle catalog and the live Bootstrap
    /// registry. The caller still owns the Minecraft-specific presentation action.
    public static func makeBundledViewController(
        bundle: Bundle = EmbeddedModCatalog.frameworkBundle
    ) throws -> UIViewController {
        let manifests = try EmbeddedModCatalog.load(from: bundle)
        let configurationURL = try ModMenuActivationController.defaultConfigurationURL()
        let controller = ModMenuActivationController(
            configurationURL: configurationURL,
            embeddedModIDs: Set(manifests.map(\.id)),
            installedManifests: Dictionary(
                uniqueKeysWithValues: manifests.map { ($0.id, $0) }
            )
        )
        let snapshot = BootstrapSnapshotBridge.readSnapshot(embeddedManifests: manifests)
        let selection = try controller.loadEffectiveSelection()
        return makeViewController(
            snapshot: snapshot,
            enabledForNextLaunch: selection,
            onSelectionChange: controller.selectionChangeHandler()
        )
    }
}
#endif
