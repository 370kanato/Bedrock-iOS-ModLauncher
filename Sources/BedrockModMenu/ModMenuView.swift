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
/// Read-only first UI slice. Runtime data must be supplied by the Bootstrap bridge;
/// this view does not guess that a packaged MOD has actually loaded.
public struct ModMenuView: View {
    public let snapshot: ModMenuSnapshot

    public init(snapshot: ModMenuSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        NavigationView {
            List {
                Section {
                    HStack {
                        summary("Active", value: snapshot.activeCount)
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
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.displayName).font(.headline)
                                Spacer()
                                Text(entry.state.rawValue.uppercased())
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(color(for: entry.state))
                            }
                            Text(entry.modID).font(.caption).foregroundColor(.secondary)
                            Text("Version " + entry.version).font(.caption).foregroundColor(.secondary)
                            if let detail = entry.detail, !detail.isEmpty {
                                Text(detail).font(.caption).foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .navigationTitle("Bedrock ModMenu")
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
