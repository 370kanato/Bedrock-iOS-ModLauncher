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

    public init(modID: String, displayName: String, version: String, state: ModMenuRuntimeState, detail: String? = nil) {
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
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            return order == .orderedSame ? $0.modID < $1.modID : order == .orderedAscending
        }
    }

    public var activeCount: Int { entries.lazy.filter { $0.state == .active }.count }
    public var inactiveCount: Int { entries.lazy.filter { $0.state == .inactive }.count }
    public var failedCount: Int { entries.lazy.filter { $0.state == .failed }.count }
}

#if canImport(SwiftUI)
/// Runtime state is read-only. Switches save only a next-launch selection.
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
    @State private var searchText = ""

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
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        self.onSelectionChange = onSelectionChange
        self.configurationError = configurationError
        _requiredDependencyIDs = State(initialValue: requiredDependencyIDs)
        self.onClose = onClose
        _enabledForNextLaunch = State(initialValue: enabledForNextLaunch)
    }

    private var filteredNativeMods: [ModMenuEntry] {
        guard !searchText.isEmpty else { return snapshot.entries }
        return snapshot.entries.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText) ||
            $0.modID.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var filteredPackages: [InstallableModMenuEntry] {
        guard !searchText.isEmpty else { return installablePackages }
        return installablePackages.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText) ||
            $0.modID.localizedCaseInsensitiveContains(searchText)
        }
    }

    public var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 0) {
                        summary("Active", value: snapshot.activeCount)
                        Spacer(minLength: 8)
                        summary("Inactive", value: snapshot.inactiveCount)
                        Spacer(minLength: 8)
                        summary("Failed", value: snapshot.failedCount)
                    }
                    .accessibilityElement(children: .combine)
                }

                Section("Native MODs · \(filteredNativeMods.count)") {
                    if filteredNativeMods.isEmpty {
                        Text(searchText.isEmpty ? "No registered native MODs" : "No matching native MODs")
                            .foregroundColor(.secondary)
                    }
                    ForEach(filteredNativeMods) { entry in
                        nativeRow(entry)
                    }
                }

                Section("Installed packages · \(filteredPackages.count)") {
                    if filteredPackages.isEmpty {
                        Text(searchText.isEmpty ? "No installable packages" : "No matching packages")
                            .foregroundColor(.secondary)
                    }
                    ForEach(filteredPackages) { package in
                        packageRow(package)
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
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, prompt: "Search MOD name or ID")
            .navigationTitle("Bedrock ModMenu")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("Done") { onClose?() }
                        .disabled(onClose == nil)
                }
            }
        }
    }

    private func nativeRow(_ entry: ModMenuEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.displayName).font(.headline).lineLimit(1)
                Spacer(minLength: 8)
                Text(entry.state.rawValue.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundColor(color(for: entry.state))
            }
            Text(entry.modID).font(.caption2.monospaced()).foregroundColor(.secondary).lineLimit(1)
            HStack(spacing: 8) {
                Text("v\(entry.version)")
                if requiredDependencyIDs.contains(entry.modID) {
                    Text("Required dependency")
                }
            }
            .font(.caption).foregroundColor(.secondary)
            Toggle("Enable next launch", isOn: Binding(
                get: { enabledForNextLaunch.contains(entry.modID) },
                set: { saveSelection($0, for: entry.modID) }
            ))
            .disabled(onSelectionChange == nil || requiredDependencyIDs.contains(entry.modID))
            if let detail = entry.detail, !detail.isEmpty {
                Text(detail).font(.caption).foregroundColor(.secondary).lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }

    private func packageRow(_ package: InstallableModMenuEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(package.displayName).font(.headline).lineLimit(1)
                Spacer(minLength: 8)
                Text("STORED").font(.caption2.weight(.bold)).foregroundColor(.secondary)
            }
            Text(package.modID).font(.caption2.monospaced()).foregroundColor(.secondary).lineLimit(1)
            Text("v\(package.version) · \(package.runtimeKind)")
                .font(.caption).foregroundColor(.secondary)
            Text("Validated and stored · Runtime not available yet")
                .font(.caption).foregroundColor(.orange)
        }
        .padding(.vertical, 2)
    }

    private func saveSelection(_ enabled: Bool, for modID: String) {
        guard let onSelectionChange else { return }
        do {
            requiredDependencyIDs = try onSelectionChange(modID, enabled)
            if enabled { enabledForNextLaunch.insert(modID) }
            else { enabledForNextLaunch.remove(modID) }
            saveError = nil
        } catch {
            saveError = String(describing: error)
        }
    }

    private func summary(_ title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(String(value)).font(.title3.weight(.semibold).monospacedDigit())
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
