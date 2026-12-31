#if canImport(SwiftUI)
import Foundation
import SwiftUI
import BedrockModCore

public struct BeModHUDTelemetry: Equatable, Sendable {
    public let fps: Double?
    public let frameTimeMilliseconds: Double?
    public let playerPosition: BeModVector3?
    public let playerRotation: BeModVector3?
    public let dimensionIdentifier: String?
    public let worldTime: UInt64?
    public let entityCount: Int?
    public let entitySnapshotCount: Int?
    public let entitySnapshotTickIndex: UInt64?
    public let visibleEntityCount: Int?
    public let memoryFootprintBytes: UInt64?
    public let gameVersion: String?
    public let executableFingerprint: String?
    public let activeMODCount: Int?
    public let adapterStatus: String

    public init(
        fps: Double? = nil,
        frameTimeMilliseconds: Double? = nil,
        playerPosition: BeModVector3? = nil,
        playerRotation: BeModVector3? = nil,
        dimensionIdentifier: String? = nil,
        worldTime: UInt64? = nil,
        entityCount: Int? = nil,
        entitySnapshotCount: Int? = nil,
        entitySnapshotTickIndex: UInt64? = nil,
        visibleEntityCount: Int? = nil,
        memoryFootprintBytes: UInt64? = nil,
        gameVersion: String? = nil,
        executableFingerprint: String? = nil,
        activeMODCount: Int? = nil,
        adapterStatus: String = "Waiting for a verified Minecraft adapter"
    ) {
        self.fps = fps
        self.frameTimeMilliseconds = frameTimeMilliseconds
        self.playerPosition = playerPosition
        self.playerRotation = playerRotation
        self.dimensionIdentifier = dimensionIdentifier
        self.worldTime = worldTime
        self.entityCount = entityCount
        self.entitySnapshotCount = entitySnapshotCount
        self.entitySnapshotTickIndex = entitySnapshotTickIndex
        self.visibleEntityCount = visibleEntityCount
        self.memoryFootprintBytes = memoryFootprintBytes
        self.gameVersion = gameVersion
        self.executableFingerprint = executableFingerprint
        self.activeMODCount = activeMODCount
        self.adapterStatus = adapterStatus
    }

    public init(snapshot: BeModGameSnapshotPayload) {
        self.init(
            fps: snapshot.fps,
            frameTimeMilliseconds: snapshot.frameTimeMilliseconds,
            playerPosition: snapshot.player?.position,
            playerRotation: snapshot.player?.rotation,
            dimensionIdentifier: snapshot.world?.dimensionIdentifier,
            worldTime: snapshot.world?.gameTime,
            entitySnapshotCount: snapshot.entitySnapshotCount,
            entitySnapshotTickIndex: snapshot.entitySnapshotTickIndex,
            memoryFootprintBytes: snapshot.memoryFootprintBytes,
            gameVersion: snapshot.gameVersion,
            executableFingerprint: snapshot.executableFingerprint,
            activeMODCount: snapshot.activeMODCount,
            adapterStatus: snapshot.adapterStatus
        )
    }

    public func replacingMemoryFootprint(_ bytes: UInt64?) -> BeModHUDTelemetry {
        BeModHUDTelemetry(
            fps: fps,
            frameTimeMilliseconds: frameTimeMilliseconds,
            playerPosition: playerPosition,
            playerRotation: playerRotation,
            dimensionIdentifier: dimensionIdentifier,
            worldTime: worldTime,
            entityCount: entityCount,
            entitySnapshotCount: entitySnapshotCount,
            entitySnapshotTickIndex: entitySnapshotTickIndex,
            visibleEntityCount: visibleEntityCount,
            memoryFootprintBytes: bytes,
            gameVersion: gameVersion,
            executableFingerprint: executableFingerprint,
            activeMODCount: activeMODCount,
            adapterStatus: adapterStatus
        )
    }
}

@MainActor
public final class BeModHUDState: ObservableObject {
    public static let shared = BeModHUDState()

    @Published public private(set) var telemetry: BeModHUDTelemetry

    public init(initialValue: BeModHUDTelemetry = BeModHUDTelemetry()) {
        self.telemetry = initialValue
    }

    public func update(_ value: BeModHUDTelemetry) {
        telemetry = value
    }

    public func updateProcessMemoryFootprint(_ bytes: UInt64?) {
        telemetry = telemetry.replacingMemoryFootprint(bytes)
    }

    public func reset(adapterStatus: String = "Waiting for a verified Minecraft adapter") {
        telemetry = BeModHUDTelemetry(adapterStatus: adapterStatus)
    }
}

/// Lightweight transparent screen-space HUD. Values are displayed only when
/// supplied by a trusted host adapter; missing values are never fabricated.
@MainActor
public struct BeModHUDOverlayView: View {
    @ObservedObject private var state: BeModHUDState

    public init(state: BeModHUDState) {
        self.state = state
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("BeMod")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                Text(state.telemetry.adapterStatus)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
            }
            metric("FPS", state.telemetry.fps.map { String(format: "%.1f", $0) })
            metric("Frame", state.telemetry.frameTimeMilliseconds.map { String(format: "%.2f ms", $0) })
            if let position = state.telemetry.playerPosition {
                metric("XYZ", String(format: "%.1f  %.1f  %.1f", position.x, position.y, position.z))
            }
            metric("Dimension", state.telemetry.dimensionIdentifier)
            metric("Entities", state.telemetry.entityCount.map { String($0) })
            metric("Entity sample", state.telemetry.entitySnapshotCount.map { String($0) })
            metric("Memory", state.telemetry.memoryFootprintBytes.map(Self.memoryString))
        }
        .padding(8)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .fixedSize(horizontal: true, vertical: true)
    }

    @ViewBuilder
    private func metric(_ name: String, _ value: String?) -> some View {
        if let value {
            HStack(spacing: 6) {
                Text(name).foregroundStyle(.white.opacity(0.65))
                Text(value).foregroundStyle(.white)
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
        }
    }

    private static func memoryString(_ bytes: UInt64) -> String {
        String(format: "%.1f MiB", Double(bytes) / 1_048_576)
    }
}

/// Expanded Java-style diagnostic page. It deliberately shows unavailable
/// values instead of synthesizing Minecraft data when the adapter is absent.
@MainActor
public struct BeModDebugScreenView: View {
    @ObservedObject private var state: BeModHUDState
    @Environment(\.dismiss) private var dismiss

    public init(state: BeModHUDState) {
        self.state = state
    }

    private var telemetry: BeModHUDTelemetry { state.telemetry }

    public var body: some View {
        NavigationView {
            List {
                Section("Minecraft / BeMod") {
                    debugRow("Minecraft", telemetry.gameVersion)
                    debugRow("Executable", telemetry.executableFingerprint.map { String($0.prefix(16)) })
                    debugRow("Adapter", telemetry.adapterStatus)
                    debugRow("Active MODs", telemetry.activeMODCount.map { String($0) })
                }
                Section("Player") {
                    debugRow("XYZ", telemetry.playerPosition.map {
                        String(format: "%.3f, %.3f, %.3f", $0.x, $0.y, $0.z)
                    })
                    debugRow("Block", telemetry.playerPosition.map {
                        "\(Int(floor($0.x))), \(Int(floor($0.y))), \(Int(floor($0.z)))"
                    })
                    debugRow("Chunk", telemetry.playerPosition.map {
                        "\(Int(floor($0.x / 16))), \(Int(floor($0.z / 16)))"
                    })
                    debugRow("Rotation", telemetry.playerRotation.map {
                        String(format: "%.2f, %.2f, %.2f", $0.x, $0.y, $0.z)
                    })
                    debugRow("Dimension", telemetry.dimensionIdentifier)
                }
                Section("World") {
                    debugRow("World time", telemetry.worldTime.map { String($0) })
                    debugRow("Biome", nil)
                    debugRow("Targeted block", nil)
                    debugRow("Targeted entity", nil)
                }
                Section("Performance") {
                    debugRow("FPS", telemetry.fps.map { String(format: "%.1f", $0) })
                    debugRow("Frame time", telemetry.frameTimeMilliseconds.map { String(format: "%.2f ms", $0) })
                    debugRow("Entities", telemetry.entityCount.map { String($0) })
                    debugRow("Entity snapshots", telemetry.entitySnapshotCount.map { String($0) })
                    debugRow("Entity sample tick", telemetry.entitySnapshotTickIndex.map { String($0) })
                    debugRow("Visible entities", telemetry.visibleEntityCount.map { String($0) })
                    debugRow("Memory", telemetry.memoryFootprintBytes.map(Self.memoryString))
                }
                Section("Availability") {
                    Text("Values are shown only when supplied by a verified Minecraft adapter or a documented public iOS metric. Missing game values are not guessed.")
                        .font(.footnote).foregroundColor(.secondary)
                    Text(telemetry.adapterStatus)
                        .font(.caption.monospaced()).foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("F3 Debug")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func debugRow(_ name: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundColor(.secondary)
            Spacer(minLength: 12)
            Text(value ?? "Unavailable")
                .font(.system(.body, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .foregroundColor(value == nil ? .secondary : .primary)
                .textSelection(.enabled)
        }
    }

    private static func memoryString(_ bytes: UInt64) -> String {
        String(format: "%.1f MiB", Double(bytes) / 1_048_576)
    }
}
#endif
