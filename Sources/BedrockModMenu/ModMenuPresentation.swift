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
        installablePackages: [InstallableModMenuEntry] = [],
        enabledForNextLaunch: Set<String>,
        onSelectionChange: ((String, Bool) throws -> Set<String>)?,
        configurationError: String? = nil,
        requiredDependencyIDs: Set<String> = [],
        onClose: (() -> Void)? = nil
    ) -> UIViewController {
        UIHostingController(
            rootView: ModMenuView(
                snapshot: snapshot,
                installablePackages: installablePackages,
                enabledForNextLaunch: enabledForNextLaunch,
                onSelectionChange: onSelectionChange,
                configurationError: configurationError,
                requiredDependencyIDs: requiredDependencyIDs,
                onClose: onClose
            )
        )
    }
}
#endif
