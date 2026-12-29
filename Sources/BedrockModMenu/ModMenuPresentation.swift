#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI

@available(macOS 12.0, *)
@MainActor
public enum ModMenuPresentation {
    public static func makeViewController(
        snapshot: ModMenuSnapshot,
        installablePackages: [InstallableModMenuEntry] = [],
        enabledForNextLaunch: Set<String>,
        onSelectionChange: ((String, Bool) throws -> Set<String>)?,
        onLoadPackages: (@Sendable () throws -> [InstallableModMenuEntry])? = nil,
        onImportPackage: (@Sendable (URL) throws -> InstallableModMenuEntry)? = nil,
        onRemovePackage: (@Sendable (InstallableModMenuEntry) throws -> Void)? = nil,
        configurationError: String? = nil,
        packageRecoveryError: String? = nil,
        requiredDependencyIDs: Set<String> = [],
        onClose: (() -> Void)? = nil
    ) -> UIViewController {
        UIHostingController(
            rootView: ModMenuView(
                snapshot: snapshot,
                installablePackages: installablePackages,
                enabledForNextLaunch: enabledForNextLaunch,
                onSelectionChange: onSelectionChange,
                onLoadPackages: onLoadPackages,
                onImportPackage: onImportPackage,
                onRemovePackage: onRemovePackage,
                configurationError: configurationError,
                packageRecoveryError: packageRecoveryError,
                requiredDependencyIDs: requiredDependencyIDs,
                onClose: onClose
            )
        )
    }
}
#endif
