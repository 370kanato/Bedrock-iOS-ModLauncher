# Entity Culling and Performance MOD — Functional Specification (Draft)

Status: policy and HUD presentation scaffolding added; actual render integration remains blocked. A pure distance-culling decision policy and transparent screen-space HUD view exist in source; the HUD can be mounted/unmounted through the Settings toggle but receives no live game telemetry until an exact-build adapter is registered. No Minecraft render hook, entity visibility API, camera frustum/bounds feed, or engine-level performance API is available. Do not expose a toggle that claims to cull entities until the render workload is actually changed.

## Goals

- Measure performance before attempting optimization.
- Separate host/device metrics from Minecraft engine metrics.
- Make each optimization independently switchable and measurable.
- Preserve visual correctness and multiplayer/gameplay behavior.
- Fall back to observation-only mode on unsupported Minecraft builds.

## Metrics

Required where available:
- FPS and frame-time distribution (median, 95th percentile, 99th percentile)
- frame pacing / missed-frame ratio
- CPU and memory measurements through public iOS APIs
- thermal state and low-power mode
- entity counts and render-visible entity counts only from a verified engine adapter
- chunk load/render activity only if the engine exposes reliable events

A single FPS number is not enough to prove an optimization. Benchmark reports must include device, iOS version, Minecraft build, world/scene, graphics settings, thermal state, sample duration, and enabled MOD set.

## Culling modes to investigate

1. Distance culling: skip eligible distant entity rendering.
2. Frustum culling: skip objects outside the camera frustum.
3. Occlusion culling: skip objects reliably hidden behind opaque geometry.
4. LOD: reduce model/animation cost for distant entities.
5. Particle culling: cap or skip low-priority particle work.
6. Update throttling: reduce nonessential animation/AI updates only when safe and supported.
7. Adaptive budget: scale optional effects based on measured frame-time pressure.

These techniques are not interchangeable. A render-only culling feature must not suppress collision, AI, entity ticking, server synchronization, hitboxes, or interaction logic.

## Safety and correctness constraints

- Never cull the local player, first-person hands, UI, targeted objects, or objects required for gameplay correctness.
- Do not alter server-authoritative state from a client rendering optimization.
- Do not use stale entity pointers across frames; use adapter-owned handles/snapshots with validity checks.
- Keep all engine access on the verified render/game thread scheduler.
- Disable the optimization automatically if the adapter fingerprint or required capability does not match.
- Provide a one-tap restore-defaults path and automatic disable after a detected rendering failure.

## Benchmark protocol

For every optimization:
1. Capture a baseline with the feature disabled.
2. Run the same scene, route, camera, graphics settings, and duration.
3. Repeat enough times to account for thermal variance.
4. Compare frame-time percentiles and missed frames, not only average FPS.
5. Record CPU/memory/thermal context.
6. Inspect visual correctness, entity interactions, targeting, and multiplayer behavior.
7. Report results as measured for the tested device/build only.

## Acceptance criteria

- No measurable correctness regressions in tested scenarios.
- A statistically meaningful improvement in frame-time distribution or resource usage; otherwise do not ship as a performance improvement.
- No increase in crash rate or memory growth during long sessions.
- Unsupported builds remain in observation-only mode.
- UI clearly distinguishes "available", "unsupported", "disabled", and "failed".


## Source implementation status (2026-12-30)

- `BeModEntityCullingPolicy` computes fail-open distance decisions from copied entity snapshots. It never culls the local player, targeted entity, or configured protected types. Invalid configuration/data renders rather than culls. It does not intercept or skip a Minecraft draw call.
- `BeModHUDOverlayView` renders FPS, frame time, player coordinates, dimension, entity count, memory, and adapter status only when a trusted host supplies those values. Missing values are omitted; the default state says it is waiting for a verified adapter.
- Still blocked: exact render-thread callback and draw-call interception, camera/frustum/bounds data, live telemetry feed, culling policy invocation from Minecraft's renderer, visual correctness and performance benchmarks.
