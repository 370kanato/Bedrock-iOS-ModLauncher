import Foundation
#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers
#endif

public enum ModMenuRuntimeState: String, Codable, Equatable, Sendable {
    case active, inactive, failed, unavailable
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
    public let enabledForNextLaunch: Bool

    public init(
        modID: String,
        displayName: String,
        version: String,
        runtimeKind: String,
        enabledForNextLaunch: Bool = false
    ) {
        self.modID = modID
        self.displayName = displayName
        self.version = version
        self.runtimeKind = runtimeKind
        self.enabledForNextLaunch = enabledForNextLaunch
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
/// Runtime state is read-only. Native MOD switches save only a next-launch selection.
/// Installable packages are stored and validated; they are not executed by this UI.
@available(macOS 12.0, *)
public struct ModMenuView: View {
    public let snapshot: ModMenuSnapshot
    private let onSelectionChange: ((String, Bool) throws -> Set<String>)?
    private let onLoadPackages: (@Sendable () throws -> [InstallableModMenuEntry])?
    private let onImportPackage: (@Sendable (URL) throws -> InstallableModMenuEntry)?
    private let onRemovePackage: (@Sendable (InstallableModMenuEntry) throws -> Void)?
    private let onClose: (() -> Void)?
    private let configurationError: String?
    private let packageRecoveryError: String?

    @State private var installedPackages: [InstallableModMenuEntry]
    @State private var requiredDependencyIDs: Set<String>
    @State private var enabledForNextLaunch: Set<String>
    @State private var saveError: String?
    @State private var actionError: String?
    @State private var searchText = ""
    @State private var isImporterPresented = false
    @State private var isWorking = false
    @State private var isLoadingPackages: Bool
    @State private var hasStartedPackageLoad = false
    @State private var packagePendingRemoval: InstallableModMenuEntry?
    @State private var selectedSection: ModMenuSection = .mods
    @State private var isPackageLoadInFlight = false
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("org.bedrockios.bemod.settings.showAdvancedDiagnostics") private var showAdvancedDiagnostics = false
    @AppStorage("org.bedrockios.bemod.settings.confirmPackageRemoval") private var confirmPackageRemoval = true

    private enum ModMenuSection: String, CaseIterable {
        case mods = "Mods"
        case settings = "Settings"
        var symbol: String { self == .mods ? "square.grid.2x2" : "gearshape" }
    }

    public init(
        snapshot: ModMenuSnapshot,
        installablePackages: [InstallableModMenuEntry] = [],
        enabledForNextLaunch: Set<String> = [],
        onSelectionChange: ((String, Bool) throws -> Set<String>)? = nil,
        onLoadPackages: (@Sendable () throws -> [InstallableModMenuEntry])? = nil,
        onImportPackage: (@Sendable (URL) throws -> InstallableModMenuEntry)? = nil,
        onRemovePackage: (@Sendable (InstallableModMenuEntry) throws -> Void)? = nil,
        configurationError: String? = nil,
        packageRecoveryError: String? = nil,
        requiredDependencyIDs: Set<String> = [],
        onClose: (() -> Void)? = nil
    ) {
        self.snapshot = snapshot
        _installedPackages = State(initialValue: Self.sortedPackages(installablePackages))
        self.onSelectionChange = onSelectionChange
        self.onLoadPackages = onLoadPackages
        _isLoadingPackages = State(initialValue: onLoadPackages != nil)
        self.onImportPackage = onImportPackage
        self.onRemovePackage = onRemovePackage
        self.configurationError = configurationError
        self.packageRecoveryError = packageRecoveryError
        _requiredDependencyIDs = State(initialValue: requiredDependencyIDs)
        self.onClose = onClose
        _enabledForNextLaunch = State(initialValue: enabledForNextLaunch)
    }

    private static func sortedPackages(_ packages: [InstallableModMenuEntry]) -> [InstallableModMenuEntry] {
        packages.sorted {
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private var filteredNativeMods: [ModMenuEntry] {
        guard !searchText.isEmpty else { return snapshot.entries }
        return snapshot.entries.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText) ||
            $0.modID.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var filteredPackages: [InstallableModMenuEntry] {
        guard !searchText.isEmpty else { return installedPackages }
        return installedPackages.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText) ||
            $0.modID.localizedCaseInsensitiveContains(searchText)
        }
    }

    public var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebar
                    Divider()
                    Group {
                        if selectedSection == .mods { modsContent }
                        else { settingsContent }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { onClose?() }
                        .disabled(onClose == nil || isWorking)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
            .navigationBarHidden(true)
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: [UTType(filenameExtension: "bemod") ?? .data, .zip],
                allowsMultipleSelection: false,
                onCompletion: handleImport
            )
            .confirmationDialog(
                "Remove \(packagePendingRemoval?.displayName ?? "package")?",
                isPresented: Binding(
                    get: { confirmPackageRemoval && packagePendingRemoval != nil },
                    set: { if !$0 { packagePendingRemoval = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove package", role: .destructive) { confirmRemoval() }
                Button("Cancel", role: .cancel) { packagePendingRemoval = nil }
            } message: {
                Text("This removes the stored package files. It does not affect embedded native MODs.")
            }
            .onChange(of: scenePhase) { phase in
                guard phase == .active else { return }
                hasStartedPackageLoad = false
                Task { await loadInstalledPackages() }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            Text("BeMod").font(.headline).padding(.top, 18).padding(.bottom, 12)
            ForEach(ModMenuSection.allCases, id: \.self) { section in
                Button { selectedSection = section } label: {
                    VStack(spacing: 5) {
                        Image(systemName: section.symbol).font(.system(size: 19, weight: .semibold))
                        Text(section.rawValue).font(.caption.weight(.medium))
                    }
                    .foregroundColor(selectedSection == section ? .white : .primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(selectedSection == section ? Color.accentColor : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedSection == section ? .isSelected : [])
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 7)
        .frame(width: 88)
        #if os(iOS)
        .background(Color(.secondarySystemBackground))
        #else
        .background(Color.secondary.opacity(0.08))
        #endif
    }

    private var modsContent: some View {
        List {
            Section {
                HStack(spacing: 0) {
                    summary("Active", value: snapshot.activeCount)
                    Spacer(minLength: 6)
                    summary("Inactive", value: snapshot.inactiveCount)
                    Spacer(minLength: 6)
                    summary("Failed", value: snapshot.failedCount)
                }
                .accessibilityElement(children: .combine)
            }
            Section("Native MODs · \(filteredNativeMods.count)") {
                if filteredNativeMods.isEmpty {
                    Text(searchText.isEmpty ? "No registered native MODs" : "No matching native MODs")
                        .foregroundColor(.secondary)
                }
                ForEach(filteredNativeMods) { entry in nativeRow(entry) }
            }
            Section {
                HStack {
                    Text("Installed packages · \(filteredPackages.count)")
                    Spacer()
                    Button {
                        hasStartedPackageLoad = false
                        Task { await loadInstalledPackages() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoadingPackages || isWorking)
                    .accessibilityLabel("Refresh installed packages")
                    if onImportPackage != nil {
                        Button { isImporterPresented = true } label: {
                            Label("Import", systemImage: "plus.circle")
                        }
                        .disabled(isWorking)
                    }
                }
                if isLoadingPackages {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading installed packages…").font(.caption).foregroundColor(.secondary)
                    }
                } else if filteredPackages.isEmpty {
                    Text(searchText.isEmpty ? "No installable packages" : "No matching packages")
                        .foregroundColor(.secondary)
                }
                ForEach(filteredPackages) { package in packageRow(package) }
            }
            if isWorking {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Validating and installing package…").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            if let configurationError {
                Section("Activation configuration error") {
                    Text(configurationError).foregroundColor(.red)
                    Text("Selection is disabled until this configuration problem is corrected.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            if let packageRecoveryError {
                Section("Package update recovery error") {
                    Text(packageRecoveryError).foregroundColor(.red)
                    Text("The pending package update could not be recovered. Package activation was not assumed successful.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            if let saveError { Section("Save error") { Text(saveError).foregroundColor(.red) } }
            if let actionError { Section("Package operation error") { Text(actionError).foregroundColor(.red) } }
            Section {
                Text("Changes are saved for the next launch. The running MOD is not hot-toggled.")
                    .font(.footnote).foregroundColor(.secondary)
                Text("WASM packages are validated and stored only. Runtime execution is not available yet.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.automatic)
        #endif
        .task { await loadInstalledPackages() }
        .searchable(text: $searchText, prompt: "Search MOD name or ID")
        .navigationTitle("Mods")
    }

    private var settingsContent: some View {
        List {
            Section("General") {
                Toggle("Show advanced diagnostics", isOn: $showAdvancedDiagnostics)
                Toggle("Confirm before removing a package", isOn: $confirmPackageRemoval)
            }
            Section("Package storage") {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Installed packages").font(.subheadline.weight(.semibold))
                    Text(packageDirectoryDescription(for: "Packages"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    Text("Drop new .bemod files here").font(.subheadline.weight(.semibold))
                        .padding(.top, 5)
                    Text(packageDirectoryDescription(for: "Incoming"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    Text("Successfully imported archives").font(.subheadline.weight(.semibold))
                        .padding(.top, 5)
                    Text(packageDirectoryDescription(for: "Imported"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                }
                Label("The IPA packager enables Files document sharing. Actual visibility must be confirmed on the installed iPhone app.", systemImage: "info.circle")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Updates") {
                Label("Update feed is not connected yet", systemImage: "clock")
                Text("Automatic update checks and channel selection will be enabled when the signed update client is integrated.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Runtime and compatibility") {
                settingsValueRow("WASM runtime", value: "Not available")
                settingsValueRow("Minecraft Game API", value: "Draft / not available")
                settingsValueRow("External package execution", value: "Not available")
            }
            Section("Diagnostics") {
                settingsValueRow("Native MODs", value: String(snapshot.entries.count))
                settingsValueRow("Stored packages", value: String(installedPackages.count))
                if showAdvancedDiagnostics {
                    settingsValueRow("Active", value: String(snapshot.activeCount))
                    settingsValueRow("Failed", value: String(snapshot.failedCount))
                    Text("Stored package files are validated but are not proof of runtime execution.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            Section("About") {
                settingsValueRow("BeMod", value: "iOS Mod Platform")
                settingsValueRow("Package format", value: ".bemod")
                settingsValueRow("Data package format", value: ".bedatapack · planned")
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.automatic)
        #endif
        .navigationTitle("Settings")
    }

    private func settingsValueRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 8)
            Text(value).foregroundColor(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func packageDirectoryDescription(for folder: String) -> String {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return "Documents directory unavailable"
        }
        return documents
            .appendingPathComponent("BedrockIOSMods", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
            .path
    }

    private func nativeRow(_ entry: ModMenuEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.displayName).font(.headline).lineLimit(1)
                Spacer(minLength: 8)
                Text(entry.state.rawValue.uppercased())
                    .font(.caption2.weight(.bold)).foregroundColor(color(for: entry.state))
            }
            Text(entry.modID).font(.caption2.monospaced()).foregroundColor(.secondary).lineLimit(1)
            HStack(spacing: 8) {
                Text("v\(entry.version)")
                if requiredDependencyIDs.contains(entry.modID) { Text("Required dependency") }
            }.font(.caption).foregroundColor(.secondary)
            Toggle("Enable next launch", isOn: Binding(
                get: { enabledForNextLaunch.contains(entry.modID) },
                set: { saveSelection($0, for: entry.modID) }
            )).disabled(onSelectionChange == nil || requiredDependencyIDs.contains(entry.modID))
            if let detail = entry.detail, !detail.isEmpty {
                Text(detail).font(.caption).foregroundColor(.secondary).lineLimit(3)
            }
        }.padding(.vertical, 2)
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
            HStack {
                Text(package.enabledForNextLaunch ? "Enabled next launch · Runtime unavailable" : "Stored · Not enabled · Runtime unavailable")
                    .font(.caption)
                    .foregroundColor(package.enabledForNextLaunch ? .secondary : .orange)
                Spacer()
                if onRemovePackage != nil {
                    Button("Remove", role: .destructive) {
                        requestRemoval(package)
                    }
                    .font(.caption)
                    .disabled(isWorking)
                }
            }
        }.padding(.vertical, 2)
    }

    private func loadInstalledPackages() async {
        guard !hasStartedPackageLoad, !isPackageLoadInFlight else { return }
        hasStartedPackageLoad = true
        guard let loader = onLoadPackages else {
            isLoadingPackages = false
            return
        }
        isPackageLoadInFlight = true
        isLoadingPackages = true
        defer {
            isPackageLoadInFlight = false
            isLoadingPackages = false
        }
        do {
            let packages = try await Task.detached(priority: .utility) { try loader() }.value
            installedPackages = Self.sortedPackages(packages)
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first, let importer = onImportPackage else {
            if case .failure(let error) = result { actionError = error.localizedDescription }
            return
        }
        isWorking = true
        actionError = nil
        Task {
            do {
                let package = try await Task.detached(priority: .userInitiated) {
                    try importer(url)
                }.value
                installedPackages = Self.sortedPackages(installedPackages + [package])
            } catch {
                actionError = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func requestRemoval(_ package: InstallableModMenuEntry) {
        packagePendingRemoval = package
        if !confirmPackageRemoval { confirmRemoval() }
    }

    private func confirmRemoval() {
        guard let package = packagePendingRemoval, let remover = onRemovePackage else { return }
        packagePendingRemoval = nil
        isWorking = true
        actionError = nil
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try remover(package)
                }.value
                installedPackages.removeAll { $0.id == package.id }
            } catch {
                actionError = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func saveSelection(_ enabled: Bool, for modID: String) {
        guard let onSelectionChange else { return }
        do {
            requiredDependencyIDs = try onSelectionChange(modID, enabled)
            if enabled { enabledForNextLaunch.insert(modID) }
            else { enabledForNextLaunch.remove(modID) }
            saveError = nil
        } catch { saveError = String(describing: error) }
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
