#if canImport(SwiftUI)
import Foundation
import SwiftUI
import BedrockModCore

public struct BeModHUDTelemetry: Equatable, Sendable {
    public let fps: Double?
    public let frameTimeMilliseconds: Double?
    public let playerPosition: BeModVector3?
    public let dimensionIdentifier: String?
    public let entityCount: Int?
    public let memoryFootprintBytes: UInt64?
    public let adapterStatus: String

    public init(
        fps: Double? = nil,
        frameTimeMilliseconds: Double? = nil,
        playerPosition: BeModVector3? = nil,
        dimensionIdentifier: String? = nil,
        entityCount: Int? = nil,
        memoryFootprintBytes: UInt64? = nil,
        adapterStatus: String = "Waiting for a verified Minecraft adapter"
    ) {
        self.fps = fps
        self.frameTimeMilliseconds = frameTimeMilliseconds
        self.playerPosition = playerPosition
        self.dimensionIdentifier = dimensionIdentifier
        self.entityCount = entityCount
        self.memoryFootprintBytes = memoryFootprintBytes
        self.adapterStatus = adapterStatus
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
            metric("Entities", state.telemetry.entityCount.map(String.init))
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
#endif
