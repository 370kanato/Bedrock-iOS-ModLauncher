import XCTest
@testable import BedrockModCore

final class BeModEntityCullingPolicyTests: XCTestCase {
    private func entity(
        slot: UInt64 = 2,
        type: String = "minecraft:zombie",
        position: BeModVector3 = BeModVector3(x: 100, y: 64, z: 0)
    ) -> BeModEntitySnapshot {
        BeModEntitySnapshot(
            handle: BeModGameObjectHandle(slot: slot, generation: 1),
            typeIdentifier: type,
            position: position,
            isAlive: true
        )
    }

    func testDistantEntitiesAreCulledByPolicy() {
        XCTAssertFalse(BeModEntityCullingPolicy.shouldRender(
            entity(),
            cameraPosition: BeModVector3(x: 0, y: 64, z: 0),
            configuration: BeModEntityCullingConfiguration(maximumDistance: 48)
        ))
    }

    func testLocalPlayerAndTargetedEntityAreNeverCulled() {
        let player = entity(slot: 1, type: "minecraft:player")
        let targeted = entity(slot: 3)
        let camera = BeModVector3(x: 0, y: 64, z: 0)
        let configuration = BeModEntityCullingConfiguration(maximumDistance: 4)
        XCTAssertTrue(BeModEntityCullingPolicy.shouldRender(
            player, cameraPosition: camera, configuration: configuration,
            localPlayer: player.handle
        ))
        XCTAssertTrue(BeModEntityCullingPolicy.shouldRender(
            targeted, cameraPosition: camera, configuration: configuration,
            targetedEntity: targeted.handle
        ))
    }

    func testProtectedEntityTypesRemainVisible() {
        XCTAssertEqual(
            BeModEntityCullingPolicy.decision(
                for: entity(type: "minecraft:item"),
                cameraPosition: BeModVector3(x: 0, y: 64, z: 0),
                configuration: BeModEntityCullingConfiguration(maximumDistance: 4)
            ),
            .protectedEntity
        )
    }

    func testInvalidConfigurationFailsOpen() {
        let invalid = BeModEntityCullingConfiguration(maximumDistance: .infinity)
        XCTAssertTrue(BeModEntityCullingPolicy.shouldRender(
            entity(),
            cameraPosition: BeModVector3(x: 0, y: 64, z: 0),
            configuration: invalid
        ))
    }
}
