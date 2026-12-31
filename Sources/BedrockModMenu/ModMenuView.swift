import Foundation
import BedrockModCore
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
    public var id: String { "\(isDataPackage ? "data" : "mod"):\(modID)@\(version)" }
    public let modID: String
    public let displayName: String
    public let version: String
    public let runtimeKind: String
    public let enabledForNextLaunch: Bool
    public let isDataPackage: Bool

    public init(
        modID: String,
        displayName: String,
        version: String,
        runtimeKind: String,
        enabledForNextLaunch: Bool = false,
        isDataPackage: Bool = false
    ) {
        self.modID = modID
        self.displayName = displayName
        self.version = version
        self.runtimeKind = runtimeKind
        self.enabledForNextLaunch = enabledForNextLaunch
        self.isDataPackage = isDataPackage
    }
}
public struct ModMenuStoreEntry: Identifiable, Equatable, Sendable {
    public var id: String { modID }
    public let modID: String
    public let name: String
    public let description: String
    public let version: String
    public let publisher: String
    public let repositoryURL: URL
    public let artifactURL: URL
    public let artifactSize: UInt64
    public let sha256: String
    public let minecraftVersions: [String]
    public let requiredAPIVersion: String?
    public let isCompatibleWithHost: Bool

    public init(_ entry: BeModCommunityStoreEntry, isCompatibleWithHost: Bool = false) {
        modID = entry.id
        name = entry.name
        description = entry.description
        version = entry.version
        publisher = entry.publisher
        repositoryURL = entry.repositoryURL
        artifactURL = entry.artifactURL
        artifactSize = entry.artifactSize
        sha256 = entry.sha256
        minecraftVersions = entry.minecraftVersions
        requiredAPIVersion = entry.requiredAPIVersion
        self.isCompatibleWithHost = isCompatibleWithHost
    }

    public var coreEntry: BeModCommunityStoreEntry {
        BeModCommunityStoreEntry(
            id: modID, name: name, description: description, version: version,
            publisher: publisher, repositoryURL: repositoryURL, artifactURL: artifactURL,
            artifactSize: artifactSize, sha256: sha256, minecraftVersions: minecraftVersions,
            requiredAPIVersion: requiredAPIVersion
        )
    }
}

public struct InstallableModPermissionPrompt: Identifiable, Equatable, Sendable {
    public var id: String { "\(modID)@\(version)" }
    public struct RequestedPermission: Identifiable, Equatable, Sendable {
        public var id: String { permissionID }
        public let permissionID: String
        public let reason: String

        public init(permissionID: String, reason: String) {
            self.permissionID = permissionID
            self.reason = reason
        }
    }

    public let modID: String
    public let displayName: String
    public let version: String
    public let permissions: [RequestedPermission]
    public let minecraftVersions: [String]

    public init(modID: String, displayName: String, version: String, permissions: [RequestedPermission],
                minecraftVersions: [String] = []) {
        self.modID = modID
        self.displayName = displayName
        self.version = version
        self.permissions = permissions
        self.minecraftVersions = minecraftVersions
    }
}

public struct InstallableModPermissionGrantMenuEntry: Identifiable, Equatable, Sendable {
    public var id: String { "\(modID)|\(permissionID)" }
    public let modID: String
    public let permissionID: String

    public init(modID: String, permissionID: String) {
        self.modID = modID
        self.permissionID = permissionID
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
/// Native MOD switches and installable-package switches persist next-launch selection.
/// The host lifecycle, not this SwiftUI view, owns WASM session creation and teardown.
@available(macOS 12.0, *)
public struct ModMenuView: View {
    public let snapshot: ModMenuSnapshot
    private let onSelectionChange: (@Sendable (String, Bool) throws -> Set<String>)?
    private let onLoadPackages: (@Sendable () throws -> (packages: [InstallableModMenuEntry], incomingIssues: [IncomingModArchiveIssue]))?
    private let onInspectPackage: (@Sendable (URL) throws -> InstallableModPermissionPrompt)?
    private let onImportPackage: (@Sendable (URL, Set<String>) throws -> InstallableModMenuEntry)?
    private let onSetPackageEnabled: (@Sendable (String, String, Bool) throws -> Void)?
    private let onImportDataPackage: (@Sendable (URL) throws -> InstallableModMenuEntry)?
    private let onLoadPermissionGrants: (@Sendable () throws -> [InstallableModPermissionGrantMenuEntry])?
    private let onRevokePermission: (@Sendable (String, String) throws -> Void)?
    private let onResolveStartupRecovery: (@Sendable () throws -> Void)?
    private let onRemovePackage: (@Sendable (InstallableModMenuEntry) throws -> Void)?
    private let onClose: (() -> Void)?
    private let configurationError: String?
    private let packageRecoveryError: String?
    private let runtimeStatusMessage: String?
    private let onCheckForUpdates: ((String) async throws -> String)?
    private let onApplyMODUpdate: ((String) async throws -> String)?
    private let onSetHUDVisible: ((Bool) -> Void)?
    private let onLoadCommunityStore: ((String) async throws -> [ModMenuStoreEntry])?
    private let onDownloadCommunityMOD: ((ModMenuStoreEntry) async throws -> URL)?
    private let onDownloadHostUpdate: ((String) async throws -> String)?

    @State private var installedPackages: [InstallableModMenuEntry]
    @State private var requiredDependencyIDs: Set<String>
    @State private var enabledForNextLaunch: Set<String>
    @State private var saveError: String?
    @State private var actionError: String?
    @State private var packageScanError: String?
    @State private var incomingImportIssues: [IncomingModArchiveIssue] = []
    @State private var searchText = ""
    @State private var isImporterPresented = false
    @State private var pendingPermissionPrompt: InstallableModPermissionPrompt?
    @State private var pendingPermissionArchiveURL: URL?
    @State private var permissionGrants: [InstallableModPermissionGrantMenuEntry] = []
    @State private var startupRecoveryMessage: String?
    @State private var isWorking = false
    @State private var isLoadingPackages: Bool
    @State private var hasStartedPackageLoad = false
    @State private var packagePendingRemoval: InstallableModMenuEntry?
    @State private var showResetSettingsConfirmation = false
    @State private var selectedSection: ModMenuSection = .mods
    @State private var isPackageLoadInFlight = false
    @State private var packageReloadRequested = false
    @State private var updateCheckMessage: String?
    @State private var isCheckingForUpdates = false
    @State private var isApplyingMODUpdate = false
    @State private var hasPerformedAutomaticUpdateCheck = false
    @State private var communityStoreEntries: [ModMenuStoreEntry] = []
    @State private var isLoadingCommunityStore = false
    @State private var hasLoadedCommunityStore = false
    @State private var communityStoreMessage: String?
    @State private var downloadingStoreMODID: String?
    @State private var downloadedArchiveURLs: Set<URL> = []
    @State private var hostUpdateMessage: String?
    @State private var isDownloadingHostUpdate = false
    @State private var isDebugPresented = false
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("org.bedrockios.bemod.settings.showAdvancedDiagnostics") private var showAdvancedDiagnostics = false
    @AppStorage("org.bedrockios.bemod.settings.confirmPackageRemoval") private var confirmPackageRemoval = true
    @AppStorage("org.bedrockios.bemod.settings.compactModRows") private var compactModRows = false
    @AppStorage("org.bedrockios.bemod.settings.showModIdentifiers") private var showModIdentifiers = true
    @AppStorage("org.bedrockios.bemod.settings.appearance") private var appearance = "system"
    @AppStorage("org.bedrockios.bemod.updates.channel") private var updateChannel = "stable"
    @AppStorage("org.bedrockios.bemod.updates.automaticCheck") private var automaticUpdateCheck = true
    @AppStorage("org.bedrockios.bemod.hud.enabled") private var showHUD = false

    private enum ModMenuSection: String, CaseIterable {
        case mods = "Mods"
        case store = "MOD Store"
        case settings = "Settings"
        var symbol: String {
            switch self {
            case .mods: return "square.grid.2x2"
            case .store: return "bag"
            case .settings: return "gearshape"
            }
        }
    }

    public init(
        snapshot: ModMenuSnapshot,
        installablePackages: [InstallableModMenuEntry] = [],
        enabledForNextLaunch: Set<String> = [],
        onSelectionChange: (@Sendable (String, Bool) throws -> Set<String>)? = nil,
        onLoadPackages: (@Sendable () throws -> (packages: [InstallableModMenuEntry], incomingIssues: [IncomingModArchiveIssue]))? = nil,
        onInspectPackage: (@Sendable (URL) throws -> InstallableModPermissionPrompt)? = nil,
        onImportPackage: (@Sendable (URL, Set<String>) throws -> InstallableModMenuEntry)? = nil,
        onSetPackageEnabled: (@Sendable (String, String, Bool) throws -> Void)? = nil,
        onImportDataPackage: (@Sendable (URL) throws -> InstallableModMenuEntry)? = nil,
        onLoadPermissionGrants: (@Sendable () throws -> [InstallableModPermissionGrantMenuEntry])? = nil,
        onRevokePermission: (@Sendable (String, String) throws -> Void)? = nil,
        startupRecoveryMessage: String? = nil,
        onResolveStartupRecovery: (@Sendable () throws -> Void)? = nil,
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
    ) {
        self.snapshot = snapshot
        _installedPackages = State(initialValue: Self.sortedPackages(installablePackages))
        self.onSelectionChange = onSelectionChange
        self.onLoadPackages = onLoadPackages
        _isLoadingPackages = State(initialValue: onLoadPackages != nil)
        self.onInspectPackage = onInspectPackage
        self.onImportPackage = onImportPackage
        self.onSetPackageEnabled = onSetPackageEnabled
        self.onImportDataPackage = onImportDataPackage
        self.onLoadPermissionGrants = onLoadPermissionGrants
        self.onRevokePermission = onRevokePermission
        self.onResolveStartupRecovery = onResolveStartupRecovery
        self.onRemovePackage = onRemovePackage
        _startupRecoveryMessage = State(initialValue: startupRecoveryMessage)
        self.configurationError = configurationError
        self.packageRecoveryError = packageRecoveryError
        self.runtimeStatusMessage = runtimeStatusMessage
        self.onCheckForUpdates = onCheckForUpdates
        self.onApplyMODUpdate = onApplyMODUpdate
        self.onSetHUDVisible = onSetHUDVisible
        self.onLoadCommunityStore = onLoadCommunityStore
        self.onDownloadCommunityMOD = onDownloadCommunityMOD
        self.onDownloadHostUpdate = onDownloadHostUpdate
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

    private var filteredCommunityStoreEntries: [ModMenuStoreEntry] {
        guard !searchText.isEmpty else { return communityStoreEntries }
        return communityStoreEntries.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.modID.localizedCaseInsensitiveContains(searchText) ||
            $0.publisher.localizedCaseInsensitiveContains(searchText)
        }
    }

    public var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebar
                    Divider()
                    Group {
                        switch selectedSection {
                        case .mods: modsContent
                        case .store: communityStoreContent
                        case .settings: settingsContent
                        }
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
            #if os(iOS)
            .navigationBarHidden(true)
            #endif
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: [UTType(filenameExtension: "bemod") ?? .data, UTType(filenameExtension: "bedatapack") ?? .data, .zip],
                allowsMultipleSelection: false,
                onCompletion: handleImport
            )
            .sheet(
                isPresented: Binding(
                    get: { pendingPermissionPrompt != nil },
                    set: {
                        if !$0 {
                            if let url = pendingPermissionArchiveURL { cleanupDownloadedArchive(url) }
                            pendingPermissionPrompt = nil
                            pendingPermissionArchiveURL = nil
                        }
                    }
                )
            ) {
                permissionConsentSheet
            }
            .alert(isPresented: $showResetSettingsConfirmation) {
                Alert(
                    title: Text("Reset display preferences?"),
                    message: Text("Appearance, card density, MOD identifier visibility, diagnostics visibility and removal confirmation will return to their defaults."),
                    primaryButton: .destructive(Text("Reset")) { resetDisplayPreferences() },
                    secondaryButton: .cancel()
                )
            }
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
        #if os(iOS)
        #if os(iOS)
        #if os(iOS)
        #if os(iOS)
        .navigationViewStyle(StackNavigationViewStyle())
        #endif
        #endif
        #endif
        #endif
        .sheet(isPresented: $isDebugPresented) {
            BeModDebugScreenView(state: BeModHUDState.shared)
        }
        .preferredColorScheme(selectedColorScheme)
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
            if let startupRecoveryMessage {
                Section("Startup recovery") {
                    Label("Native MODs skipped in safe mode", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundColor(.orange)
                    Text(startupRecoveryMessage)
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    Button("Disable all selected native MODs and clear recovery", role: .destructive) {
                        resolveStartupRecovery()
                    }
                    .disabled(isWorking || onResolveStartupRecovery == nil)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your MODs").font(.title3.weight(.bold))
                            Text("\(snapshot.entries.count) registered native MODs")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.title2).foregroundColor(.accentColor)
                    }
                    HStack(spacing: 8) {
                        summaryTile("Active", value: snapshot.activeCount, symbol: "checkmark.circle.fill")
                        summaryTile("Inactive", value: snapshot.inactiveCount, symbol: "pause.circle")
                        summaryTile("Failed", value: snapshot.failedCount, symbol: "exclamationmark.circle.fill")
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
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
                    if onImportPackage != nil || onImportDataPackage != nil {
                        Button { isImporterPresented = true } label: {
                            Label("Import", systemImage: "plus.circle")
                        }
                        .disabled(isWorking || isLoadingPackages)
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
                if !incomingImportIssues.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Label("\(incomingImportIssues.count) Incoming archive(s) need attention", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundColor(.orange)
                        Text("These files remain in Incoming. Use Import to review and approve requested permissions; fix or remove invalid files in Files, then rescan.")
                            .font(.caption).foregroundColor(.secondary)
                        if incomingImportIssues.count > 20 {
                            Text("Showing the first 20 issues. Move or fix files in Incoming, then rescan.")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                        ForEach(Array(incomingImportIssues.prefix(20)), id: \.fileName) { issue in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.fileName).font(.caption.weight(.semibold)).textSelection(.enabled)
                                Text(issue.reason).font(.caption2).foregroundColor(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.vertical, 5)
                }
                if let packageScanError {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Package scan failed", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.red)
                        Text(packageScanError)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                        Button {
                            hasStartedPackageLoad = false
                            Task { await loadInstalledPackages() }
                        } label: {
                            Label("Retry scan", systemImage: "arrow.clockwise")
                        }
                        .disabled(isLoadingPackages || isWorking)
                    }
                    .padding(.vertical, 4)
                }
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
                Section("Package transaction recovery") {
                    Text(packageRecoveryError).foregroundColor(.red)
                    Text("Package import, activation, and removal remain disabled until transaction recovery completes successfully.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            if let saveError { Section("Save error") { Text(saveError).foregroundColor(.red) } }
            if let actionError { Section("Package operation error") { Text(actionError).foregroundColor(.red) } }
            Section {
                Text("Changes are saved for the next launch. The running MOD is not hot-toggled.")
                    .font(.footnote).foregroundColor(.secondary)
                Text("WASM packages execute only when the native runtime is linked and the host accepts the package's API and permission requirements.")
                    .font(.footnote).foregroundColor(.secondary)
                Text("Data-only packages are stored and checksum-verified but are not applied to Minecraft yet.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.automatic)
        #endif
        .task {
            await loadInstalledPackages()
            if automaticUpdateCheck && !hasPerformedAutomaticUpdateCheck {
                hasPerformedAutomaticUpdateCheck = true
                await checkForUpdates()
            }
        }
        .searchable(text: $searchText, prompt: "Search MOD name or ID")
        .navigationTitle("Mods")
    }

    private var communityStoreContent: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Community MOD Store").font(.title3.weight(.bold))
                        Text("Signed catalogue · verified package downloads").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        hasLoadedCommunityStore = false
                        Task { await loadCommunityStore() }
                    } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(isLoadingCommunityStore || isWorking)
                    .accessibilityLabel("Refresh MOD Store")
                }
                Text("You can also download a .bemod release from a MOD creator's GitHub page and import it from Files in the Mods tab. Both methods use the same package manager.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            if isLoadingCommunityStore {
                Section { HStack { ProgressView(); Text("Loading signed catalogue…").font(.caption).foregroundColor(.secondary) } }
            }
            if let communityStoreMessage {
                Section("Store status") { Text(communityStoreMessage).font(.caption).foregroundColor(.secondary).textSelection(.enabled) }
            }
            Section("Available MODs · \(filteredCommunityStoreEntries.count)") {
                if filteredCommunityStoreEntries.isEmpty && !isLoadingCommunityStore {
                    Text("No MODs are currently listed. The host must be configured with a signed catalogue URL and pinned publisher key.")
                        .font(.caption).foregroundColor(.secondary)
                }
                ForEach(filteredCommunityStoreEntries) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.name).font(.headline)
                            Spacer()
                            Text("v\(entry.version)").font(.caption.monospaced()).foregroundColor(.secondary)
                        }
                        Text(entry.description).font(.caption).foregroundColor(.secondary)
                        HStack(spacing: 8) {
                            Text(entry.publisher).font(.caption2).foregroundColor(.secondary)
                            Text("·").foregroundColor(.secondary)
                            Text("Minecraft \(entry.minecraftVersions.joined(separator: ", "))")
                                .font(.caption2).foregroundColor(.secondary)
                            Text(entry.isCompatibleWithHost ? "Compatible" : "Not compatible")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(entry.isCompatibleWithHost ? .green : .orange)
                        }
                        HStack {
                            Link(destination: entry.repositoryURL) {
                                Label("GitHub", systemImage: "link").font(.caption.weight(.semibold))
                            }
                            Spacer()
                            Button { downloadCommunityMOD(entry) } label: {
                                HStack(spacing: 5) {
                                    if downloadingStoreMODID == entry.modID { ProgressView() }
                                    Label("Download & review", systemImage: "arrow.down.circle")
                                }
                                .font(.caption.weight(.semibold))
                            }
                            .disabled(!entry.isCompatibleWithHost || isWorking || downloadingStoreMODID != nil || onDownloadCommunityMOD == nil)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
            Section("Safety") {
                Text("Only entries in the host-pinned signed catalogue are shown. Each downloaded archive is size- and SHA-256-checked, then inspected by the normal package importer. Requested permissions still require your approval.")
                    .font(.caption).foregroundColor(.secondary)
                Text("A catalogue signature proves who published the listing, not that a MOD is bug-free. Install only MODs from publishers you trust.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.automatic)
        #endif
        .task { await loadCommunityStore() }
        .onChange(of: updateChannel) { _ in
            hasLoadedCommunityStore = false
            communityStoreEntries = []
            Task { await loadCommunityStore() }
        }
        .searchable(text: $searchText, prompt: "Search store MODs")
        .navigationTitle("MOD Store")
    }

    @MainActor
    private func loadCommunityStore() async {
        guard !isLoadingCommunityStore, !hasLoadedCommunityStore else { return }
        hasLoadedCommunityStore = true
        guard let loader = onLoadCommunityStore else {
            communityStoreMessage = "The signed MOD Store is not configured in this host IPA yet. Use Mods → Import to select a .bemod downloaded from GitHub."
            return
        }
        isLoadingCommunityStore = true
        defer { isLoadingCommunityStore = false }
        do {
            communityStoreEntries = try await loader(updateChannel).sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            communityStoreMessage = communityStoreEntries.isEmpty ? "The signed catalogue is valid but currently has no entries." : nil
        } catch {
            communityStoreMessage = "Could not load the signed MOD catalogue: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func downloadCommunityMOD(_ entry: ModMenuStoreEntry) {
        guard entry.isCompatibleWithHost else {
            actionError = "This MOD does not target the installed Minecraft build and BeMod API."
            return
        }
        guard let downloader = onDownloadCommunityMOD, downloadingStoreMODID == nil, !isWorking else { return }
        downloadingStoreMODID = entry.modID
        isWorking = true
        actionError = nil
        Task {
            var downloadedURL: URL?
            do {
                let archiveURL = try await downloader(entry)
                downloadedURL = archiveURL
                downloadedArchiveURLs.insert(archiveURL)
                guard let inspector = onInspectPackage, onImportPackage != nil else {
                    throw NSError(domain: "BeModCommunityStore", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "The package importer is unavailable."])
                }
                let prompt = try await Task.detached(priority: .userInitiated) {
                    try Self.withSecurityScopedAccess(to: archiveURL) { try inspector(archiveURL) }
                }.value
                isWorking = false
                downloadingStoreMODID = nil
                guard prompt.modID == entry.modID, prompt.version == entry.version,
                      entry.minecraftVersions.allSatisfy(prompt.minecraftVersions.contains) else {
                    downloadedArchiveURLs.remove(archiveURL)
                    Task.detached(priority: .utility) {
                        try? FileManager.default.removeItem(at: archiveURL)
                    }
                    throw NSError(domain: "BeModCommunityStore", code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "The downloaded package identity or Minecraft compatibility does not match the signed catalogue entry."])
                }
                if prompt.permissions.isEmpty {
                    importPackage(archiveURL, consentedPermissions: [])
                } else {
                    pendingPermissionArchiveURL = archiveURL
                    pendingPermissionPrompt = prompt
                }
            } catch {
                if let downloadedURL { cleanupDownloadedArchive(downloadedURL) }
                isWorking = false
                downloadingStoreMODID = nil
                actionError = "MOD download/import failed: \(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func applyMODUpdate() async {
        guard let onApplyMODUpdate, !isApplyingMODUpdate else { return }
        isApplyingMODUpdate = true
        updateCheckMessage = "Downloading, verifying, and health-checking the signed MOD update…"
        do {
            updateCheckMessage = try await onApplyMODUpdate(updateChannel)
            await loadInstalledPackages()
        } catch {
            updateCheckMessage = "MOD update was not applied: \(error.localizedDescription)"
        }
        isApplyingMODUpdate = false
    }

    @MainActor
    private func checkForUpdates() async {
        guard let onCheckForUpdates, !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        updateCheckMessage = "Checking the signed release feed…"
        do {
            updateCheckMessage = try await onCheckForUpdates(updateChannel)
        } catch {
            updateCheckMessage = "Update check failed: \(error.localizedDescription)"
        }
        isCheckingForUpdates = false
    }

    @MainActor
    private func downloadHostUpdate() async {
        guard let downloader = onDownloadHostUpdate, !isDownloadingHostUpdate else { return }
        isDownloadingHostUpdate = true
        hostUpdateMessage = "Downloading and verifying the signed host IPA…"
        defer { isDownloadingHostUpdate = false }
        do {
            hostUpdateMessage = try await downloader(updateChannel)
        } catch {
            hostUpdateMessage = "Host IPA download failed: \(error.localizedDescription)"
        }
    }

    private var settingsContent: some View {
        List {
            Section("Community MODs") {
                Button {
                    searchText = ""
                    selectedSection = .store
                } label: {
                    Label("Open MOD Store", systemImage: "bag")
                }
                Text("Browse signed community listings, or import a .bemod downloaded from a creator's GitHub Releases page.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Debug") {
                Button {
                    isDebugPresented = true
                } label: {
                    Label("Open Java-style F3 Debug", systemImage: "terminal")
                }
                Text("The screen displays verified telemetry only. Minecraft-specific values remain unavailable until the exact-build adapter supplies them.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Runtime status") {
                Toggle("Show BeMod HUD overlay", isOn: $showHUD)
                    .onChange(of: showHUD) { enabled in onSetHUDVisible?(enabled) }
                Text(runtimeStatusMessage ?? "Runtime status has not been checked in this session.")
                    .font(.footnote)
                    .foregroundColor(runtimeStatusMessage == nil ? .secondary : .primary)
                    .textSelection(.enabled)
                Text("Minecraft gameplay APIs are exposed only after an exact-build adapter and its thread/lifetime evidence are verified.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Appearance and behavior") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                Toggle("Compact MOD cards", isOn: $compactModRows)
                Toggle("Show MOD identifiers", isOn: $showModIdentifiers)
                Toggle("Show advanced diagnostics", isOn: $showAdvancedDiagnostics)
                Toggle("Confirm before removing a package", isOn: $confirmPackageRemoval)
                Text("These preferences are saved automatically and remain in effect after restarting Minecraft.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Package storage") {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Installed packages").font(.subheadline.weight(.semibold))
                    Text(packageDirectoryDescription(for: "Packages"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    Text("Stored data packages").font(.subheadline.weight(.semibold))
                        .padding(.top, 5)
                    Text(packageDirectoryDescription(for: "DataPackages"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    Text("Drop new .bemod files here").font(.subheadline.weight(.semibold))
                        .padding(.top, 5)
                    Text(packageDirectoryDescription(for: "Incoming"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    Text("Successfully imported archives").font(.subheadline.weight(.semibold))
                        .padding(.top, 5)
                    Text(packageDirectoryDescription(for: "Imported"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                    Text("Activation and update state").font(.subheadline.weight(.semibold))
                        .padding(.top, 5)
                    Text(packageDirectoryDescription(for: "State"))
                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                }
                Label("The IPA packager enables Files document sharing. Actual visibility must be confirmed on the installed iPhone app.", systemImage: "info.circle")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Updates") {
                Picker("Release channel", selection: $updateChannel) {
                    Text("Stable").tag("stable")
                    Text("Beta").tag("beta")
                }
                Toggle("Check when opening Mod Menu", isOn: $automaticUpdateCheck)
                Button {
                    Task { @MainActor in await checkForUpdates() }
                } label: {
                    HStack {
                        Label("Check for updates", systemImage: "arrow.clockwise")
                        Spacer()
                        if isCheckingForUpdates { ProgressView() }
                    }
                }
                .disabled(onCheckForUpdates == nil || isCheckingForUpdates)
                if let updateCheckMessage {
                    Text(updateCheckMessage)
                        .font(.caption).foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
                Button {
                    Task { @MainActor in await applyMODUpdate() }
                } label: {
                    HStack {
                        Label("Download and install signed MOD update", systemImage: "arrow.down.circle")
                        Spacer()
                        if isApplyingMODUpdate { ProgressView() }
                    }
                }
                .disabled(onApplyMODUpdate == nil || isApplyingMODUpdate || isCheckingForUpdates)
                Button {
                    Task { @MainActor in await downloadHostUpdate() }
                } label: {
                    HStack {
                        Label("Download signed BeMod IPA update", systemImage: "square.and.arrow.down")
                        Spacer()
                        if isDownloadingHostUpdate { ProgressView() }
                    }
                }
                .disabled(onDownloadHostUpdate == nil || isDownloadingHostUpdate || isCheckingForUpdates || isApplyingMODUpdate)
                if let hostUpdateMessage {
                    Text(hostUpdateMessage).font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                }
                Text("MOD updates install inside BeMod. Host updates download a signed IPA to Files; install that IPA explicitly with SideStore or another authorized installer. BeMod never overwrites its running app bundle.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Permissions") {
                Label("Deny by default", systemImage: "hand.raised")
                Text("Permissions are shown before a package import. Revoking a grant disables that MOD's next-launch package selection first.")
                    .font(.caption).foregroundColor(.secondary)
                if permissionGrants.isEmpty {
                    Text("No stored permission grants.").font(.caption).foregroundColor(.secondary)
                }
                ForEach(permissionGrants) { grant in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(grant.modID).font(.subheadline.weight(.semibold)).textSelection(.enabled)
                        Text(grant.permissionID).font(.caption.monospaced()).foregroundColor(.secondary).textSelection(.enabled)
                        Button("Revoke permission", role: .destructive) { revokePermission(grant) }
                            .font(.caption.weight(.semibold))
                            .disabled(isWorking || onRevokePermission == nil)
                    }
                    .padding(.vertical, 3)
                }
                if onLoadPermissionGrants != nil {
                    Button { Task { await loadPermissionGrants() } } label: {
                        Label("Refresh permission grants", systemImage: "arrow.clockwise")
                    }
                    .disabled(isWorking)
                }
                if let actionError {
                    Text(actionError).font(.caption).foregroundColor(.red).textSelection(.enabled)
                }
            }
            Section("Runtime and compatibility") {
                settingsValueRow("WASM runtime", value: runtimeStatusMessage ?? "Not checked this session")
                settingsValueRow("Minecraft Game API", value: "Unavailable until an exact-build adapter is verified")
                settingsValueRow("MOD execution", value: "WASM packages require the linked runtime; native MODs must be embedded in the IPA")
            }
            Section("Diagnostics") {
                settingsValueRow("Native MODs", value: String(snapshot.entries.count))
                settingsValueRow("Stored packages", value: String(installedPackages.count))
                settingsValueRow("Package scan", value: isLoadingPackages ? "Scanning…" : (packageScanError == nil ? "Last scan completed" : "Scan needs attention"))
                if showAdvancedDiagnostics {
                    settingsValueRow("Active native MODs", value: String(snapshot.activeCount))
                    settingsValueRow("Inactive native MODs", value: String(snapshot.inactiveCount))
                    settingsValueRow("Failed native MODs", value: String(snapshot.failedCount))
                    if let actionError {
                        Text(actionError).font(.caption).foregroundColor(.red).textSelection(.enabled)
                    }
                    Text("Stored package files are validated but are not proof of runtime execution.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Button {
                    hasStartedPackageLoad = false
                    Task { await loadInstalledPackages() }
                } label: {
                    Label("Rescan package folders", systemImage: "arrow.clockwise")
                }
                .disabled(isLoadingPackages || isWorking)
            }
            Section("Maintenance") {
                Button {
                    showResetSettingsConfirmation = true
                } label: {
                    Label("Reset display preferences", systemImage: "arrow.counterclockwise")
                }
            }
            Section("About") {
                settingsValueRow("BeMod", value: "iOS Mod Platform")
                settingsValueRow("App version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown")
                settingsValueRow("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown")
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
        .task { await loadPermissionGrants() }
    }

    private var permissionConsentSheet: some View {
        NavigationView {
            VStack(spacing: 0) {
                List {
                    if let prompt = pendingPermissionPrompt {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(prompt.displayName).font(.headline)
                                Text("\(prompt.modID) · v\(prompt.version)")
                                    .font(.caption.monospaced()).foregroundColor(.secondary)
                            }
                            Text("Review each requested capability. The reason is supplied by the package manifest and is not independently verified.")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Section("Requested permissions · \(prompt.permissions.count)") {
                            ForEach(prompt.permissions) { permission in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(permission.permissionID)
                                        .font(.subheadline.monospaced()).textSelection(.enabled)
                                    Text(permission.reason)
                                        .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                    Section {
                        Label("Only approve a MOD you trust. You can revoke grants later in Settings.", systemImage: "exclamationmark.shield")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                HStack {
                    Button("Cancel", role: .cancel) {
                        if let url = pendingPermissionArchiveURL { cleanupDownloadedArchive(url) }
                        pendingPermissionPrompt = nil
                        pendingPermissionArchiveURL = nil
                    }
                    Spacer()
                    Button("Allow and import") { approvePendingImport() }
                        .buttonStyle(.borderedProminent)
                        .disabled(pendingPermissionPrompt == nil || pendingPermissionArchiveURL == nil || isWorking)
                }
                .padding()
            }
            .navigationTitle("Review permissions")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        #if os(iOS)
        .navigationViewStyle(StackNavigationViewStyle())
        #endif
    }

    private func resetDisplayPreferences() {
        appearance = "system"
        compactModRows = false
        showModIdentifiers = true
        showAdvancedDiagnostics = false
        confirmPackageRemoval = true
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
        VStack(alignment: .leading, spacing: compactModRows ? 5 : 9) {
            HStack(spacing: 9) {
                Image(systemName: statusSymbol(for: entry.state))
                    .font(.title3.weight(.semibold))
                    .foregroundColor(color(for: entry.state))
                    .frame(width: 25)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName).font(.headline).lineLimit(1)
                    if showModIdentifiers {
                        Text(entry.modID).font(.caption2.monospaced()).foregroundColor(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Text(entry.state.rawValue.uppercased())
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(color(for: entry.state).opacity(0.12))
                    .foregroundColor(color(for: entry.state))
                    .clipShape(Capsule())
            }
            HStack {
                Label("v\(entry.version)", systemImage: "tag")
                if requiredDependencyIDs.contains(entry.modID) {
                    Label("Required", systemImage: "link")
                }
                Spacer(minLength: 4)
            }
            .font(.caption).foregroundColor(.secondary)
            Toggle("Enable next launch", isOn: Binding(
                get: { enabledForNextLaunch.contains(entry.modID) },
                set: { saveSelection($0, for: entry.modID) }
            ))
            .disabled(onSelectionChange == nil || requiredDependencyIDs.contains(entry.modID) || isWorking)
            .font(.subheadline)
            if let detail = entry.detail, !detail.isEmpty {
                Text(detail).font(.caption).foregroundColor(.secondary).lineLimit(3)
            }
        }
        .padding(compactModRows ? 9 : 13)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        #if os(iOS)
        .listRowSeparator(.hidden)
        #endif
        .listRowBackground(Color.clear)
        .padding(.vertical, compactModRows ? 1 : 3)
    }

    private func packageRow(_ package: InstallableModMenuEntry) -> some View {
        VStack(alignment: .leading, spacing: compactModRows ? 5 : 8) {
            HStack(spacing: 9) {
                Image(systemName: package.isDataPackage ? "doc" : "shippingbox")
                    .font(.title3.weight(.semibold)).foregroundColor(.secondary).frame(width: 25)
                VStack(alignment: .leading, spacing: 2) {
                    Text(package.displayName).font(.headline).lineLimit(1)
                    if showModIdentifiers {
                        Text(package.modID).font(.caption2.monospaced()).foregroundColor(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Text(package.isDataPackage ? "DATA ONLY" : "STORED")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
            }
            Text("v\(package.version) · \(package.runtimeKind)")
                .font(.caption).foregroundColor(.secondary)
            HStack(alignment: .center, spacing: 8) {
                if package.isDataPackage {
                    Label("Not applied to Minecraft", systemImage: "tray")
                        .font(.caption).foregroundColor(.secondary)
                } else if onSetPackageEnabled != nil {
                    Toggle("Enable next launch", isOn: Binding(
                        get: { package.enabledForNextLaunch },
                        set: { setPackageEnabled($0, for: package) }
                    ))
                    .font(.caption)
                    .disabled(isWorking || isLoadingPackages)
                } else {
                    Label(package.enabledForNextLaunch ? "Selected for next launch" : "Not selected", systemImage: package.enabledForNextLaunch ? "checkmark.circle" : "circle")
                        .font(.caption)
                        .foregroundColor(package.enabledForNextLaunch ? .secondary : .orange)
                }
                Spacer(minLength: 4)
                if onRemovePackage != nil {
                    Button("Remove", role: .destructive) { requestRemoval(package) }
                        .font(.caption.weight(.semibold))
                        .disabled(isWorking || isLoadingPackages)
                }
            }
            Text(package.isDataPackage ? "Data package stored and checksum-verified. No game resource adapter is active." : "Execution runtime unavailable")
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(compactModRows ? 9 : 13)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        #if os(iOS)
        .listRowSeparator(.hidden)
        #endif
        .listRowBackground(Color.clear)
        .padding(.vertical, compactModRows ? 1 : 3)
    }

    private func loadInstalledPackages() async {
        // If the app becomes active while a scan is still running, remember the
        // rescan request instead of dropping it behind the in-flight guard.
        if isPackageLoadInFlight {
            packageReloadRequested = true
            return
        }
        guard !hasStartedPackageLoad, !isWorking else { return }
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
            if packageReloadRequested && !isWorking {
                packageReloadRequested = false
                hasStartedPackageLoad = false
                Task { await loadInstalledPackages() }
            }
        }
        do {
            let result = try await Task.detached(priority: .utility) { try loader() }.value
            installedPackages = Self.sortedPackages(result.packages)
            incomingImportIssues = result.incomingIssues
            packageScanError = nil
            actionError = nil
        } catch {
            // Keep scan failures separate from import/remove errors so the UI
            // can explain exactly which operation needs attention.
            packageScanError = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard !isWorking else { return }
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure(let error) = result { actionError = error.localizedDescription }
            return
        }
        if url.pathExtension.lowercased() == "bedatapack" {
            importDataPackage(url)
            return
        }
        guard let inspector = onInspectPackage, onImportPackage != nil else {
            actionError = "MOD package preview or import is unavailable."
            return
        }
        isWorking = true
        actionError = nil
        Task {
            do {
                let prompt = try await Task.detached(priority: .userInitiated) {
                    try Self.withSecurityScopedAccess(to: url) { try inspector(url) }
                }.value
                isWorking = false
                if prompt.permissions.isEmpty {
                    importPackage(url, consentedPermissions: [])
                } else {
                    pendingPermissionArchiveURL = url
                    pendingPermissionPrompt = prompt
                }
            } catch {
                isWorking = false
                actionError = error.localizedDescription
            }
        }
    }

    private func importDataPackage(_ url: URL) {
        guard let importer = onImportDataPackage, !isWorking else {
            actionError = "Data package import is unavailable."
            return
        }
        isWorking = true
        actionError = nil
        Task {
            do {
                let package = try await Task.detached(priority: .userInitiated) {
                    try Self.withSecurityScopedAccess(to: url) { try importer(url) }
                }.value
                installedPackages = Self.sortedPackages(installedPackages.filter { $0.id != package.id } + [package])
            } catch {
                actionError = error.localizedDescription
            }
            isWorking = false
            hasStartedPackageLoad = false
            packageReloadRequested = false
            await loadInstalledPackages()
        }
    }

    private func approvePendingImport() {
        guard !isWorking, let url = pendingPermissionArchiveURL,
              let prompt = pendingPermissionPrompt else { return }
        pendingPermissionArchiveURL = nil
        pendingPermissionPrompt = nil
        importPackage(url, consentedPermissions: Set(prompt.permissions.map(\.permissionID)))
    }

    private func importPackage(_ url: URL, consentedPermissions: Set<String>) {
        guard let importer = onImportPackage, !isWorking else { return }
        isWorking = true
        actionError = nil
        Task {
            do {
                let package = try await Task.detached(priority: .userInitiated) {
                    try Self.withSecurityScopedAccess(to: url) { try importer(url, consentedPermissions) }
                }.value
                installedPackages = Self.sortedPackages(installedPackages.filter { $0.id != package.id } + [package])
                cleanupDownloadedArchive(url)
            } catch {
                cleanupDownloadedArchive(url)
                actionError = error.localizedDescription
            }
            isWorking = false
            hasStartedPackageLoad = false
            packageReloadRequested = false
            await loadInstalledPackages()
            await loadPermissionGrants()
        }
    }

    /// File-importer URLs carry a security scope. Acquire it on the worker that
    /// actually reads the archive and release it after inspection/import completes.
    /// App-owned download URLs simply return false and continue under the app sandbox.
    nonisolated private static func withSecurityScopedAccess<T>(to url: URL, operation: () throws -> T) rethrows -> T {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart { url.stopAccessingSecurityScopedResource() }
        }
        return try operation()
    }

    private func cleanupDownloadedArchive(_ url: URL) {
        guard downloadedArchiveURLs.remove(url) != nil else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func loadPermissionGrants() async {
        guard let loader = onLoadPermissionGrants else { permissionGrants = []; return }
        do {
            permissionGrants = try await Task.detached(priority: .utility) { try loader() }.value
                .sorted { $0.id < $1.id }
        } catch {
            actionError = "Could not load permission grants: \(error.localizedDescription)"
        }
    }

    private func revokePermission(_ grant: InstallableModPermissionGrantMenuEntry) {
        guard let revoker = onRevokePermission, !isWorking else { return }
        isWorking = true
        actionError = nil
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try revoker(grant.modID, grant.permissionID)
                }.value
                permissionGrants.removeAll { $0.id == grant.id }
                actionError = nil
            } catch {
                actionError = error.localizedDescription
            }
            isWorking = false
            hasStartedPackageLoad = false
            await loadInstalledPackages()
            await loadPermissionGrants()
        }
    }

    private func resolveStartupRecovery() {
        guard let resolver = onResolveStartupRecovery, !isWorking else { return }
        isWorking = true
        actionError = nil
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try resolver()
                }.value
                enabledForNextLaunch = []
                requiredDependencyIDs = []
                startupRecoveryMessage = nil
                actionError = nil
            } catch {
                actionError = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func requestRemoval(_ package: InstallableModMenuEntry) {
        guard !isWorking else { return }
        packagePendingRemoval = package
        if !confirmPackageRemoval { confirmRemoval() }
    }

    private func confirmRemoval() {
        guard let package = packagePendingRemoval, let remover = onRemovePackage, !isWorking else { return }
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
            hasStartedPackageLoad = false
            packageReloadRequested = false
            await loadInstalledPackages()
        }
    }

    private func setPackageEnabled(_ enabled: Bool, for package: InstallableModMenuEntry) {
        guard let handler = onSetPackageEnabled, !package.isDataPackage, !isWorking else { return }
        isWorking = true
        actionError = nil
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try handler(package.modID, package.version, enabled)
                }.value
                installedPackages = Self.sortedPackages(installedPackages.map { current in
                    guard current.id == package.id else { return current }
                    return InstallableModMenuEntry(
                        modID: current.modID,
                        displayName: current.displayName,
                        version: current.version,
                        runtimeKind: current.runtimeKind,
                        enabledForNextLaunch: enabled,
                        isDataPackage: current.isDataPackage
                    )
                })
            } catch {
                actionError = error.localizedDescription
                hasStartedPackageLoad = false
                packageReloadRequested = false
                await loadInstalledPackages()
            }
            isWorking = false
        }
    }

    private func saveSelection(_ enabled: Bool, for modID: String) {
        guard let onSelectionChange, !isWorking else { return }
        isWorking = true
        saveError = nil
        Task {
            do {
                let dependencies = try await Task.detached(priority: .userInitiated) {
                    try onSelectionChange(modID, enabled)
                }.value
                requiredDependencyIDs = dependencies
                if enabled { enabledForNextLaunch.insert(modID) }
                else { enabledForNextLaunch.remove(modID) }
                saveError = nil
            } catch {
                saveError = String(describing: error)
            }
            isWorking = false
        }
    }

    private var selectedColorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private func summaryTile(_ title: String, value: Int, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            Text(String(value)).font(.title3.weight(.bold).monospacedDigit())
            Text(title).font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func statusSymbol(for state: ModMenuRuntimeState) -> String {
        switch state {
        case .active: return "checkmark.circle.fill"
        case .inactive: return "pause.circle"
        case .failed: return "exclamationmark.circle.fill"
        case .unavailable: return "questionmark.circle"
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
