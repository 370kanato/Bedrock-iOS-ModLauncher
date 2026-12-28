import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

public enum ModMenuRuntimeState: String, Codable, Equatable, Sendable {
    case active
    case inactive
    case failed
    case unavailable
}

public struct ModMenuEntry: Identifiable, Equatable, Sendable {
    public var id: String { modID }
    public let modID: String
    public let displayName: String
    public let version: String
    public let state: ModMenuRuntimeState
    public let detail: String?

    public init(
        modID: String,
        displayName: String,
        version: String,
        state: ModMenuRuntimeState,
        detail: String? = nil
    ) {
        self.modID = modID
        self.displayName = displayName
        self.version = version
        self.state = state
        self.detail = detail
    }
}

public struct InstallableModMenuEntry: Identifiable, Equatable, Sendable {
    public var id: String { "\(modID)@\(version)" }
    public let modID: String
    public let displayName: String
    public let version: String
    public let runtimeKind: String

    public init(modID: String, displayName: String, version: String, runtimeKind: String) {
        self.modID = modID
        self.displayName = displayName
        self.version = version
        self.runtimeKind = runtimeKind
    }
}

public struct ModMenuSnapshot: Equatable, Sendable {
    public let entries: [ModMenuEntry]

    public init(entries: [ModMenuEntry]) {
        self.entries = entries.sorted {
            if $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedSame {
                return $0.modID < $1.modID
            }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    public var activeCount: Int { entries.filter { $0.state == .active }.count }
    public var inactiveCount: Int { entries.filter { $0.state == .inactive }.count }
    public var failedCount: Int { entries.filter { $0.state == .failed }.count }
}

#if canImport(SwiftUI)
/// Runtime state is read-only. The switches only save a next-launch selection;
/// they never claim to hot-toggle a MOD in the running game.
/// The package's macOS test build supports the SwiftUI APIs used below from macOS 12.
@available(macOS 12.0, *)
public struct ModMenuView: View {
    public let snapshot: ModMenuSnapshot
    public let installablePackages: [InstallableModMenuEntry]
    private let onSelectionChange: ((String, Bool) throws -> Set<String>)?
    private let onClose: (() -> Void)?
    private let configurationError: String?
    @State private var requiredDependencyIDs: Set<String>
    @State private var enabledForNextLaunch: Set<String>
    @State private var saveError: String?

    public init(
        snapshot: ModMenuSnapshot,
        installablePackages: [InstallableModMenuEntry] = [],
        enabledForNextLaunch: Set<String> = [],
        onSelectionChange: ((String, Bool) throws -> Set<String>)? = nil,
        configurationError: String? = nil,
        requiredDependencyIDs: Set<String> = [],
        onClose: (() -> Void)? = nil
    ) {
        self.snapshot = snapshot
        self.installablePackages = installablePackages.sorted {
            if $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedSame {
                return $0.id < $1.id
            }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        self.onSelectionChange = onSelectionChange
        self.configurationError = configurationError
        _requiredDependencyIDs = State(initialValue: requiredDependencyIDs)
        self.onClose = onClose
        _enabledForNextLaunch = State(initialValue: enabledForNextLaunch)
    }

    public var body: some View {
        NavigationView {
            List {
                Section {
                    HStack {
                        summary("Active now", value: snapshot.activeCount)
                        Spacer()
                        summary("Inactive", value: snapshot.inactiveCount)
                        Spacer()
                        summary("Failed", value: snapshot.failedCount)
                    }
                }
                Section("Native MODs") {
                    if snapshot.entries.isEmpty {
                        Text("No registered native MODs")
                            .foregroundColor(.secondary)
                    }
                    ForEach(snapshot.entries) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(entry.displayName).font(.headline)
                                Spacer()
                                Text(entry.state.rawValue.uppercased())
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(color(for: entry.state))
                            }
                            Text(entry.modID).font(.caption).foregroundColor(.secondary)
                            Text("Version " + entry.version).font(.caption).foregroundColor(.secondary)
                            if requiredDependencyIDs.contains(entry.modID) {
                                Text("Required automatically by another selected MOD")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Toggle(
                                "Enable next launch",
                                isOn: Binding(
                                    get: { enabledForNextLaunch.contains(entry.modID) },
                                    set: { newValue in saveSelection(newValue, for: entry.modID) }
                                )
                            )
                            .disabled(onSelectionChange == nil || requiredDependencyIDs.contains(entry.modID))
                            if let detail = entry.detail, !detail.isEmpty {
                                Text(detail).font(.caption).foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                Section("Installed packages") {
                    if installablePackages.isEmpty {
                        Text("No installable packages")
                            .foregroundColor(.secondary)
                    }
                    ForEach(installablePackages) { package in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(package.displayName).font(.headline)
                                Spacer()
                                Text("INSTALLED")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                            }
                            Text(package.modID).font(.caption).foregroundColor(.secondary)
                            Text("Version \(package.version) · \(package.runtimeKind)")
                                .font(.caption).foregroundColor(.secondary)
                            Text("Package is stored and validated. Runtime is not available yet.")
                                .font(.caption).foregroundColor(.orange)
                        }
                        .padding(.vertical, 3)
                    }
                }
                if let configurationError {
                    Section("Activation configuration error") {
                        Text(configurationError).foregroundColor(.red)
                        Text("Selection is disabled until this configuration problem is corrected.")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                if let saveError {
                    Section("Save error") {
                        Text(saveError).foregroundColor(.red)
                    }
                }
                Section {
                    Text("Changes are saved for the next launch. The running MOD is not hot-toggled.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Bedrock ModMenu")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("Done") {
                        onClose?()
                    }
                    .disabled(onClose == nil)
                }
            }
        }
    }

    private func saveSelection(_ enabled: Bool, for modID: String) {
        guard let onSelectionChange else { return }
        do {
            requiredDependencyIDs = try onSelectionChange(modID, enabled)
            if enabled {
                enabledForNextLaunch.insert(modID)
            } else {
                enabledForNextLaunch.remove(modID)
            }
            saveError = nil
        } catch {
            saveError = String(describing: error)
        }
    }

    private func summary(_ title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(String(value)).font(.title3.weight(.semibold))
        }
    }

    private func color(for state: ModMenuRuntimeState) -> Color {
        switch state {
        case .active: return .green
        case .inactive: return .secondary
        case .failed: return .red
        case .unavailable: return .orange
        }
    }
}
#endif
