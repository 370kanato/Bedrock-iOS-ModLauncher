# Litematica-style Schematic MOD — Feasibility and Integration Spec

Status: specification only. No schematic parser, world adapter, ghost renderer, or placement assistant is implemented yet.

## Product goal
Deliver a Bedrock/iOS-native schematic workflow inspired by useful Litematica concepts: import files, inspect dimensions and materials, render a translucent ghost preview, transform/rotate/mirror/anchor it, filter layers, compare blocks, and show material/progress lists. Guided placement is a later optional feature.

This is a compatible reimplementation of user-facing concepts, not a promise to run Java Litematica or its Fabric/Minecraft Java bytecode on Bedrock.

## Why direct porting is not the route
Litematica targets Java Edition, its Java runtime, Fabric hooks, and Java game internals. Bedrock on iOS has a different engine, runtime, rendering path, sandbox, and extension surface. Java bytecode and Fabric mixins cannot be loaded as native Bedrock MODs. The practical path is a standalone schematic parser/model plus verified Bedrock-specific adapters. Reuse of upstream code or assets requires separate license review.

## Initial formats and parser
- First import target: .litematic, subject to parser fixtures and format/license review.
- Normalize imported data into a BeMod-owned schematic model; later consider .schem and .schematic.
- Bound compressed and expanded size, dimensions, region count, palette size, block count, nesting depth, and allocation.
- Validate NBT types, array lengths, palette indices, coordinate arithmetic, and truncation before allocation.
- Parse off the game thread; preserve metadata as untrusted data; produce deterministic normalized output and checksum.
- Parser success proves only safe data import, not in-game rendering or placement.

## Staged implementation and acceptance
### S0 — Import and inspect
Use the iOS document picker/share workflow; parse to dimensions, regions, palette, and block indices; show metadata and material counts. Test valid, malformed, oversized, compressed, and adversarial fixtures. Acceptance: safe import without touching Minecraft world state.

### S1 — Transforms and material tools
Implement 90-degree rotations, mirrors, anchors, offsets, layer selection, region visibility, and material totals. Test deterministic coordinate transforms and material counts against fixtures. This stage can be useful without Minecraft hooks.

### S2 — Read-only world comparison
Requires a verified per-build world/block query API. Compare only loaded/accessible blocks; distinguish matching, missing, different, unknown/unloaded, and unsupported states. Never treat unloaded chunks as air. Throttle and cancel stale scans. Acceptance: controlled-world real-device test with known expected results.

### S3 — Ghost renderer and HUD
Requires a verified render-thread adapter and safe overlay. Implement translucent ghost blocks, bounds, opacity, layer controls, batching, culling, and a strict frame-time budget. Do not expose private engine pointers through public ABI. Acceptance: stable real-device rendering per declared Minecraft build and measured performance impact.

### S4 — Guided placement
Requires verified input/game-thread and world interaction APIs. Provide hints first; any action assistance requires explicit permission and confirmation, respects server authority, and never bypasses anti-cheat or multiplayer restrictions. Acceptance: controlled local-world tests and documented multiplayer limitations.

## Required general-purpose platform capabilities
Document import and MOD storage; background scheduler/cancellation; versioned block ID/state mapping; stable read-only world/chunk snapshots; coordinate/dimension APIs; render-thread scheduling and batched geometry; HUD/input abstraction; capability discovery and permissions; per-build compatibility declarations; diagnostics and performance budgets.

These capabilities are not present in the verified host ABI today. They must be implemented as reusable SDK/game-adapter services, not as a one-off hard-coded Litematica feature.

## Compatibility and safety
Unsupported block IDs/states must be shown as unsupported, never silently substituted. Resource packs do not guarantee gameplay mappings. Distinguish unloaded from empty chunks. Do not modify worlds silently or override server authority. Partition large schematics and avoid unbounded full-world allocations. Keep parser, transforms, material accounting, adapter, renderer, and UI independently testable.

## Delivery order
1. Host-only parser, normalized model, and fixture tests.
2. Material list and transform UI without Minecraft hooks.
3. Read-only block adapter.
4. Ghost rendering adapter.
5. Guided placement assistance.
6. Additional format converters and interoperability.

Do not market full Litematica parity until S3/S4 acceptance tests pass.