import Foundation
import BedrockModCore

public enum ModMenuActivationError: Error, Equatable {
    case modNotEmbedded(String)
}

/// Persists next-launch selection inside the Minecraft app's own container.
/// This does not hot-toggle a running MOD; Bootstrap must consume the saved
/// selection on a future launch after validating it against embedded Frameworks.
public final class ModMenuActivationController {
    private let store: ModActivationStore
    private let embeddedModIDs: Set<String>

    public init(configurationURL: URL, embeddedModIDs: Set<String>) {
        self.store = ModActivationStore(fileURL: configurationURL)
        self.embeddedModIDs = embeddedModIDs
    }

    public static func defaultConfigurationURL(
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let support = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return support
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent("activation.json", isDirectory: false)
    }

    public func loadSelection() throws -> ModActivationConfiguration {
        let configuration = try store.load()
        try validateEmbedded(configuration.enabledModIDs)
        return configuration
    }

    /// Adapter for ModMenuView. Each successful change is persisted atomically;
    /// callers should initialize the view with loadSelection().enabledModIDs.
    public func selectionChangeHandler() -> (String, Bool) throws -> Void {
        { [self] modID, enabled in
            _ = try self.setEnabled(enabled, for: modID)
        }
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool, for modID: String) throws -> ModActivationConfiguration {
        try validateEmbedded([modID])
        return try store.setEnabled(enabled, for: modID)
    }

    @discardableResult
    public func replaceSelection(_ modIDs: [String]) throws -> ModActivationConfiguration {
        try validateEmbedded(modIDs)
        return try store.replaceEnabledModIDs(modIDs)
    }

    private func validateEmbedded(_ modIDs: [String]) throws {
        for id in modIDs where !embeddedModIDs.contains(id) {
            throw ModMenuActivationError.modNotEmbedded(id)
        }
    }
}
