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
        onLoadPackages: (@Sendable () throws -> (packages: [InstallableModMenuEntry], incomingIssues: [IncomingModArchiveIssue]))? = nil,
        onInspectPackage: (@Sendable (URL) throws -> InstallableModPermissionPrompt)? = nil,
        onImportPackage: (@Sendable (URL, Set<String>) throws -> InstallableModMenuEntry)? = nil,
        onSetPackageEnabled: (@Sendable (String, String, Bool) throws -> Void)? = nil,
        onImportDataPackage: (@Sendable (URL) throws -> InstallableModMenuEntry)? = nil,
        onLoadPermissionGrants: (@Sendable () throws -> [InstallableModPermissionGrantMenuEntry])? = nil,
        onRevokePermission: (@Sendable (String, String) throws -> Void)? = nil,
        startupRecoveryMessage: String? = nil,
        onResolveStartupRecovery: (() throws -> Void)? = nil,
        onRemovePackage: (@Sendable (InstallableModMenuEntry) throws -> Void)? = nil,
        configurationError: String? = nil,
        packageRecoveryError: String? = nil,
        runtimeStatusMessage: String? = nil,
        onCheckForUpdates: ((String) async throws -> String)? = nil,
        onApplyMODUpdate: ((String) async throws -> String)? = nil,
        onSetHUDVisible: ((Bool) -> Void)? = nil,
        onLoadCommunityStore: ((String) async throws -> [ModMenuStoreEntry])? = nil,
        onDownloadCommunityMOD: ((ModMenuStoreEntry) async throws -> URL)? = nil,
        onDownloadHostUpdate: ((String) async throws -> String)? = nil,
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
                onInspectPackage: onInspectPackage,
                onImportPackage: onImportPackage,
                onSetPackageEnabled: onSetPackageEnabled,
                onImportDataPackage: onImportDataPackage,
                onLoadPermissionGrants: onLoadPermissionGrants,
                onRevokePermission: onRevokePermission,
                startupRecoveryMessage: startupRecoveryMessage,
                onResolveStartupRecovery: onResolveStartupRecovery,
                onRemovePackage: onRemovePackage,
                configurationError: configurationError,
                packageRecoveryError: packageRecoveryError,
                runtimeStatusMessage: runtimeStatusMessage,
                onCheckForUpdates: onCheckForUpdates,
                onApplyMODUpdate: onApplyMODUpdate,
                onSetHUDVisible: onSetHUDVisible,
                onLoadCommunityStore: onLoadCommunityStore,
                onDownloadCommunityMOD: onDownloadCommunityMOD,
                onDownloadHostUpdate: onDownloadHostUpdate,
                requiredDependencyIDs: requiredDependencyIDs,
                onClose: onClose
            )
        )
    }
}
#endif
