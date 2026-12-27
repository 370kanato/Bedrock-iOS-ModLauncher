#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI

/// Creates a UIKit host for the SwiftUI ModMenu. This is a presentation
/// adapter only; the Minecraft-specific entry point must be proven separately.
@available(macOS 12.0, *)
@MainActor
public enum ModMenuPresentation {
    public enum PresentationError: Error, Equatable {
        case presenterNotInWindowHierarchy
        case presenterAlreadyPresenting
    }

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

    /// Presents the bundled menu from a caller-supplied, currently visible host
    /// controller. This deliberately avoids global UIWindow/root-controller lookup:
    /// a Minecraft integration must supply a verified presenter from its own UI path.
    @discardableResult
    public static func presentBundledMenu(
        from presenter: UIViewController,
        animated: Bool = true,
        bundle: Bundle = EmbeddedModCatalog.frameworkBundle
    ) throws -> UIViewController {
        guard presenter.viewIfLoaded?.window != nil else {
            throw PresentationError.presenterNotInWindowHierarchy
        }
        guard presenter.presentedViewController == nil else {
            throw PresentationError.presenterAlreadyPresenting
        }

        let menu = try makeBundledViewController(bundle: bundle)
        presenter.present(menu, animated: animated)
        return menu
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
