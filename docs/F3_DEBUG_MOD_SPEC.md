# F3-style Debug MOD — Functional Specification (Draft)

Status: design only. No Minecraft player/world/render debug API is currently exposed by the host. This document defines the first game-adapter integration target; it does not claim Java Edition's F3 screen can be copied byte-for-byte into Bedrock.

## Goal

Provide a configurable, low-overhead in-game diagnostic overlay inspired by Java Edition F3. Prefer equivalent Bedrock/runtime information where available, and clearly label unavailable values rather than inventing or approximating them.

## Display groups

### Runtime / build
- Minecraft product version and exact executable/build fingerprint
- BeMod loader / Core ABI / Game Adapter versions
- iOS version, device model, CPU architecture
- active MOD count, MOD IDs and lifecycle state
- adapter compatibility and missing capability warnings

### Player / location
- dimension / world identifier (where safe)
- position X/Y/Z with configurable precision
- chunk coordinates and local block coordinates
- facing direction / yaw / pitch
- movement velocity and grounded/flying state, only if exposed by verified API
- game mode, effects and relevant player status, only if available

### World / block
- biome and dimension metadata
- world time / day count / weather
- targeted block/entity information
- block light / sky light if the engine exposes reliable values
- chunk load state and chunk coordinates
- server/session metadata only where available and permitted

### Performance
- current FPS and rolling average
- frame time in milliseconds, 1% low and percentile summaries
- CPU/GPU/memory metrics only where the platform exposes meaningful measurements
- entity count / visible entity count if a verified adapter can supply them
- chunk and render timing if the engine exposes stable instrumentation
- thermal / low-power state where available through public iOS APIs

### Diagnostics
- recent BeMod loader events and per-MOD errors
- active capabilities and denied permissions
- copy/export diagnostic report
- toggle individual information groups and overlay visibility

## Capability mapping

| Display group | Planned capability | Current state |
|---|---|---|
| Loader / MOD status | `core.lifecycle`, `core.compatibility` | partial host-side registry; device MOD lifecycle unverified |
| Game build | `game.info.read` | unavailable; host currently returns NULL |
| Player position / direction | `game.player.read` | not implemented |
| World / chunk / biome | `game.world.read`, `game.chunk.read` | not implemented |
| Entity / targeted block | `game.entity.read`, `game.block.read` | not implemented |
| FPS / frame time | `performance.metrics` | not implemented |
| HUD overlay | `ui.hud` | SwiftUI screen-space overlay mount/toggle exists; live telemetry and guest MOD HUD API are not connected |
| F3 Debug page | `game.player.read`, `game.world.read`, `game.entity.read`, `performance.metrics` | expanded Java-style page shell exists; values remain unavailable until a verified adapter feeds telemetry |

## UI requirements

- Overlay must be movable, scalable, hideable, and safe-area aware.
- Provide compact and expanded layouts.
- Avoid blocking touch controls or important game UI.
- Refresh rates must be configurable and bounded; expensive sampling must not run every frame by default.
- Each metric must have a provenance/availability state: live, cached, unavailable, unsupported build, or permission denied.
- No private Minecraft pointer or object reference may escape the build-specific adapter.

## Acceptance tests

1. Every displayed metric is sourced from a documented API and carries an availability state.
2. Unsupported Minecraft builds show an explicit compatibility warning and do not call unverified offsets.
3. Overlay enable/disable and screen transitions do not leak observers or retain game objects.
4. Sampling overhead is measured against a no-overlay baseline.
5. The overlay never reports fake FPS, entity counts, positions, or memory numbers.
6. A sample F3 MOD can be built and validated without modifying the loader itself.

## Implementation order

1. Establish a verified game build fingerprint.
2. Expose a read-only Game Adapter snapshot API.
3. Add public iOS performance metrics where possible.
4. Build a simple text HUD through a supported host-owned overlay surface.
5. Add player/world/entity metrics one verified capability at a time.
6. Add advanced engine metrics only after a stable instrumentation point is demonstrated.
