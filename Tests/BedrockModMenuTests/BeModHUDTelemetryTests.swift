import XCTest
@testable import BedrockModMenu
import BedrockModCore

final class BeModHUDTelemetryTests: XCTestCase {
    func testReplacingProcessMemoryPreservesGameTelemetry() {
        let position = BeModVector3(x: 12.5, y: 64, z: -8.25)
        let telemetry = BeModHUDTelemetry(
            fps: 59.9,
            frameTimeMilliseconds: 16.7,
            playerPosition: position,
            dimensionIdentifier: "minecraft:overworld",
            worldTime: 1200,
            entitySnapshotCount: 7,
            entitySnapshotTickIndex: 42,
            gameVersion: "1.26.71.01",
            executableFingerprint: String(repeating: "a", count: 64),
            activeMODCount: 3,
            adapterStatus: "Verified adapter active"
        )

        let updated = telemetry.replacingMemoryFootprint(123_456)

        XCTAssertEqual(updated.memoryFootprintBytes, 123_456)
        XCTAssertEqual(updated.fps, telemetry.fps)
        XCTAssertEqual(updated.frameTimeMilliseconds, telemetry.frameTimeMilliseconds)
        XCTAssertEqual(updated.playerPosition, position)
        XCTAssertEqual(updated.dimensionIdentifier, telemetry.dimensionIdentifier)
        XCTAssertEqual(updated.worldTime, telemetry.worldTime)
        XCTAssertEqual(updated.entitySnapshotCount, telemetry.entitySnapshotCount)
        XCTAssertEqual(updated.entitySnapshotTickIndex, telemetry.entitySnapshotTickIndex)
        XCTAssertEqual(updated.gameVersion, telemetry.gameVersion)
        XCTAssertEqual(updated.executableFingerprint, telemetry.executableFingerprint)
        XCTAssertEqual(updated.activeMODCount, telemetry.activeMODCount)
        XCTAssertEqual(updated.adapterStatus, telemetry.adapterStatus)
    }
}
