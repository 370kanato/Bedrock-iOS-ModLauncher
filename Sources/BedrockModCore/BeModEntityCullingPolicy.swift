import Foundation

public struct BeModEntityCullingConfiguration: Equatable, Sendable {
    public let maximumDistance: Double
    public let protectedTypeIdentifiers: Set<String>

    public init(maximumDistance: Double = 48, protectedTypeIdentifiers: Set<String> = [
        "minecraft:player", "minecraft:item", "minecraft:xp_orb"
    ]) {
        self.maximumDistance = maximumDistance
        self.protectedTypeIdentifiers = protectedTypeIdentifiers
    }

    public var isValid: Bool {
        maximumDistance.isFinite && (4...512).contains(maximumDistance) &&
        protectedTypeIdentifiers.count <= 256 &&
        protectedTypeIdentifiers.allSatisfy {
            !$0.isEmpty && $0.utf8.count <= 256 &&
            $0.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }
    }
}

public enum BeModEntityCullingReason: Equatable, Sendable {
    case render
    case protectedEntity
    case localPlayer
    case targetedEntity
    case beyondDistance
    case invalidConfiguration
}

/// Pure decision policy only. It does not skip Minecraft draw calls; a verified
/// render-thread adapter must consume these decisions before culling is enabled.
public enum BeModEntityCullingPolicy {
    public static func decision(
        for entity: BeModEntitySnapshot,
        cameraPosition: BeModVector3,
        configuration: BeModEntityCullingConfiguration,
        localPlayer: BeModGameObjectHandle? = nil,
        targetedEntity: BeModGameObjectHandle? = nil
    ) -> BeModEntityCullingReason {
        guard configuration.isValid,
              cameraPosition.x.isFinite, cameraPosition.y.isFinite, cameraPosition.z.isFinite,
              entity.position.x.isFinite, entity.position.y.isFinite, entity.position.z.isFinite else {
            return .invalidConfiguration
        }
        if entity.handle == localPlayer { return .localPlayer }
        if entity.handle == targetedEntity { return .targetedEntity }
        if configuration.protectedTypeIdentifiers.contains(entity.typeIdentifier) { return .protectedEntity }

        let dx = entity.position.x - cameraPosition.x
        let dy = entity.position.y - cameraPosition.y
        let dz = entity.position.z - cameraPosition.z
        let squaredDistance = dx * dx + dy * dy + dz * dz
        guard squaredDistance.isFinite else { return .invalidConfiguration }
        return squaredDistance > configuration.maximumDistance * configuration.maximumDistance
            ? .beyondDistance
            : .render
    }

    public static func shouldRender(
        _ entity: BeModEntitySnapshot,
        cameraPosition: BeModVector3,
        configuration: BeModEntityCullingConfiguration,
        localPlayer: BeModGameObjectHandle? = nil,
        targetedEntity: BeModGameObjectHandle? = nil
    ) -> Bool {
        switch decision(
            for: entity,
            cameraPosition: cameraPosition,
            configuration: configuration,
            localPlayer: localPlayer,
            targetedEntity: targetedEntity
        ) {
        case .beyondDistance:
            return false
        case .render, .protectedEntity, .localPlayer, .targetedEntity, .invalidConfiguration:
            // Fail open on invalid or incomplete data.
            return true
        }
    }
}
