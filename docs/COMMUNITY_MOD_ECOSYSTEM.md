# BeMod Community MOD Ecosystem and Developer Platform

Status: product requirements and implementation contract. This document distinguishes the desired user experience from currently implemented code. It does not claim that Minecraft hooks or the game adapter exist.

## Product direction

BeMod is a reusable Minecraft Bedrock MOD platform, not a one-off collection of built-in tweaks. The signed host IPA contains the loader, Mod Menu, trusted runtime, and platform services. Ordinary MODs are independent installable packages that users can add, disable, enable, update, roll back, and remove without rebuilding or reinstalling the host IPA.

The platform should make safe MOD creation approachable to hobby developers while still supporting advanced authors. A MOD author should not need to reverse-engineer Minecraft internals, ship a dylib, or know private C++ object layouts to build useful features.

## 1. User-facing package lifecycle

- Import a `.bemod` from Files, a trusted catalogue, or a user-provided URL.
- Inspect publisher/signature, version, target Minecraft versions, loader/API requirements, dependencies, permissions, declared capabilities, and package size before installation.
- Install without activating; enable/disable each MOD independently.
- Update one MOD without changing other MODs or the BeMod host.
- Roll back to a retained previous version; uninstall without deleting user data unless the user explicitly chooses to remove it.
- Keep each MOD's settings, data, cache, logs, and update state in an isolated per-ID directory.
- Resolve dependencies and conflicts before activation. Prevent removal/downgrade of a dependency still required by an enabled MOD, unless the user also disables dependants.
- Make activation deterministic and recover safely after interruption or crash.
- Work offline with already-installed MODs. Catalogue and update checks are optional and foreground/manual by default.

The package store is the source of truth for installed versions; the activation store is the source of truth for desired enablement; runtime state is observed separately. A UI must never equate "enabled" with "currently running".

## 2. Package and trust model

- Keep the current strict `.bemod` archive boundary and extend its schema with dependency constraints, optional features, minimum/maximum loader API, compatibility declarations, settings schema, migrations, assets, and publisher identity.
- Use signed publisher metadata and signed release manifests. SHA-256 checksums alone are not publisher authentication.
- Verify signature, digest, archive structure, declared file set, compatibility, permissions, dependency graph, and resource budgets before activation.
- Do not download or execute arbitrary Mach-O, dylib, Framework, shell, or native code from a MOD package. The normal community path is sandboxed WASM and data-only resources. Native extensions, if ever supported, remain a separate host-build and signing process.
- Pin dependencies to explicit compatible ranges and reject cycles, ambiguous providers, and incompatible API majors.
- Migrations must be versioned, bounded, restart-safe, idempotent, and recoverable. Preserve old package/data until the new version passes health checks.

## 3. Java-like Debug (F3) experience

The built-in Debug screen should be a first-class BeMod feature and a reference MOD/API consumer. Its information architecture should feel familiar to Java Edition players, while accurately reflecting what Bedrock exposes.

### Display groups

- Game: Minecraft version/build, BeMod version, adapter version, world/session state.
- Position: XYZ, block coordinates, chunk coordinates, facing direction, rotation.
- World: dimension, world time/day, biome, targeted block and chunk state where available.
- Performance: FPS, frame time, rolling average and percentile frame-time summaries, memory footprint, CPU/thermal state where the platform exposes reliable values.
- Entities: total and visible entity counts, nearby entity summaries, targeted entity, only when backed by the adapter.
- Renderer: graphics mode, render distance, draw/visible counts, culling counters only when the engine provides trustworthy instrumentation.
- Diagnostics: active MODs, callback timings, capability availability, denied permissions, recent errors and adapter compatibility.

### UX requirements

- Toggle with a configurable gesture/key equivalent and a Settings entry.
- Compact overlay and expanded full-screen diagnostics page.
- Independently toggle information groups and individual lines.
- Drag, anchor, scale, opacity, text size, and safe-area positioning.
- Copy diagnostics and export a privacy-preserving report.
- Refresh at bounded rates; do not perform expensive world scans every render frame.
- Each field carries provenance/status: live, cached, unavailable, unsupported build, or permission denied.
- Missing values must display as unavailable, never fabricated as zero or guessed from host-only metrics.
- Do not copy Java-only values as if Bedrock provides them. Clearly label BeMod-derived estimates.

## 4. Community SDK and author workflow

A beginner should be able to create a working MOD from a template in a few commands:

1. Install the BeMod SDK/CLI for a supported desktop development environment.
2. Run `bemod init` to create a project with manifest, source, tests, and documentation.
3. Select the target Minecraft version and required API capabilities.
4. Implement lifecycle callbacks and capability/event handlers using stable SDK types.
5. Run formatting, static checks, manifest validation, unit tests, and Mock Host simulation.
6. Run `bemod build` and `bemod pack` to produce a reproducible `.bemod`.
7. Run `bemod inspect` to see signature, compatibility, dependency, permission, and size results.
8. Install the package in a development host, inspect logs/metrics, and iterate.
9. Publish signed release metadata and artifacts to a catalogue or repository.

The CLI should eventually provide:
- `init`, `build`, `pack`, `inspect`, `validate`, `test`, `sign`, `publish`, `doctor`, `docs`.
- JSON machine-readable output and stable exit codes for CI.
- Reproducible build metadata, dependency lockfile, SBOM, and artifact hashes.
- Manifest schema validation and capability/permission linting.
- Mock Host tests for lifecycle, API discovery, permission denial/revocation, event ordering, time/fuel budgets, storage quotas, and failure recovery.
- Starter examples: Hello, HUD, F3 diagnostics, settings UI, read-only world inspector, performance observer, resource pack.
- API reference generated from the canonical capability registry and ABI declarations.

## 5. Stable API surface

Expose capabilities by explicit versioned IDs; permissions remain separate from capabilities. A MOD declaring an API does not grant itself access. Every call is authorized at the host boundary and constrained by quotas.

### Planned capability families

- Core: lifecycle, logging, MOD metadata, settings, per-MOD storage, localization, diagnostics.
- Events: tick, render-frame notification, world load/unload, player/world/entity change notifications.
- Game read: game info, player, world, dimension, block, chunk, entity, inventory snapshots.
- UI: HUD panels, text/texture drawing through a host-owned compositing surface, menus, settings schemas.
- Performance: frame timing, counters, resource telemetry.
- Render extensions: render observation, safe overlay draw commands, entity visibility decisions.
- Input: configurable actions and input events with explicit focus/consent.
- Mutations: separate, opt-in, permissioned game-thread commands; no arbitrary memory writes.
- Resources: namespaced assets, localization, recipes/content only where an implemented Bedrock adapter supports them.

Only APIs with a real dispatcher and a verified backing implementation may be advertised as available. The current implementation only has logging and a bounded game-snapshot ABI contract; live game data is unavailable until the exact-build adapter is implemented. Tick/render callback exports are not evidence of actual hooks.

### ABI and runtime requirements

- Stable C/WASM ABI, explicit API major/minor compatibility, bounded strings/buffers, and schema-versioned copied snapshots.
- No raw engine pointers, C++ objects, STL containers, or borrowed references cross into guest code.
- Every handle is opaque, generation-checked, and invalidated on world/session teardown.
- Every callback has documented thread affinity, reentrancy, blocking prohibition, ordering, cancellation, and teardown semantics.
- Fuel/instruction budgets, memory/table/stack/instance limits, bounded host-call frequency, and per-MOD quotas.
- Permission checks on every privileged host call, including immediate revocation.
- Trap isolation and per-MOD quarantine; one broken MOD must not crash or disable unrelated MODs.
- Event queues are bounded with documented overflow/coalescing behavior. Render callbacks must never wait on disk/network or unbounded guest work.

## 6. Minecraft adapter and hook implementation gates

The adapter is version-specific and selected only by exact executable fingerprint. It must be disabled by default for unknown builds.

Before exposing Tick:
- establish the actual callback location and call contract;
- prove game-thread affinity, callback frequency, world lifetime, reentrancy, and teardown;
- demonstrate clean registration/unregistration and no callback after unload.

Before exposing Render:
- establish the actual render callback and render-thread contract;
- prove frame context, ordering, reentrancy, and safe non-blocking execution;
- provide a reversible hook and prove removal during shutdown/world transition.

Before exposing player/world/entity reads:
- establish layouts and ownership from evidence;
- copy bounded values into host-owned snapshots;
- generation-check all handles and invalidate them at lifecycle boundaries;
- reject stale pointers and malformed/out-of-range values.

For the target Minecraft 1.26.71.01 binary, existing static evidence identifies lifecycle-owned `_minecraftGame` and an unresolved platform virtual dispatch, but does not prove a safe Tick or Render hook. Do not hook the unresolved dispatch or retain the borrowed game pointer. Continue static evidence recovery and request only focused device-side evidence when the next specific question requires it.

## 7. Entity Culling and rendering extensions

The current distance policy is a pure decision helper, not a renderer integration. Actual culling requires a verified render-thread interception point and trustworthy camera/frustum/entity bounds. Start with observation-only counters; then add an opt-in distance mode. Preserve local player, targeted entities, UI, interaction-critical objects, and protected types. Fail open on stale/invalid snapshots. Never suppress entity simulation, AI, collision, networking, or server-authoritative state.

Benchmark each feature against a repeatable baseline and report frame-time percentiles, missed frames, thermal state, memory, and correctness. Do not market an optimization until measured improvement is repeatable.

## 8. BeMod host update vs MOD update

These are separate release channels and transaction domains.

- MOD update: signed `.bemod` artifact, package signature verification, staged install, compatibility/permission review, activation, health check, rollback.
- BeMod host update: signed host release manifest plus a complete IPA artifact. Check host version, loader/API compatibility, Minecraft target, artifact digest, and publisher signature. Present release notes and backup/recovery guidance, then hand off to the supported signing/install workflow such as SideStore. Never overwrite the running app bundle or embedded frameworks from Documents.
- Host update must preserve user MOD packages, settings, data, and activation preferences. On first launch after upgrade, perform a schema migration and recovery check before starting MODs.
- Keep rollback/recovery instructions and previous signed IPA artifacts available according to release policy.
- Separate stable/beta channels; allow opt-in beta; protect against replay and downgrade attacks with monotonic release sequence and explicit rollback authorization.

## 9. Performance and quality goals

- No unbounded work on the main, game, or render thread.
- Snapshot and event payloads are bounded; batch reads instead of repeated per-property host calls.
- Cache immutable metadata; avoid repeated manifest parsing and hashing during steady-state gameplay.
- Use per-MOD quotas and backpressure; prioritize frame stability over optional MOD callbacks.
- Keep disk I/O, network, decompression, signature verification, and migrations off gameplay/render threads.
- Measure startup, menu latency, memory, callback cost, frame-time impact, and long-session stability.
- Provide diagnostics to identify which MOD/API caused resource pressure.

## 10. Delivery order and acceptance gates

1. Verify Cargo.lock and generate/link the iOS runtime XCFramework; prove ABI and host link state.
2. Finish static evidence for the target Minecraft build; establish reversible Tick and Render hook contracts.
3. Implement the exact-build adapter with read-only player/world/entity snapshots and lifecycle invalidation.
4. Feed real adapter and public iOS metrics into HUD; deliver the F3 Debug screen as the first flagship feature.
5. Connect MOD lifecycle exports to verified Tick/Render events and provide a working SDK sample MOD.
6. Connect Entity Culling policy to the verified render path, initially observation-only, then opt-in.
7. Complete community authoring CLI, generated API docs, examples, Mock Host and compatibility matrix.
8. Complete host IPA update feed/artifact handoff and migration/recovery.
9. Run the deferred source checks, Cargo verification, XCFramework generation, builds, tests, CI and device validation only after the user's existing build freeze gate is satisfied.

## Current honest status (2026-12-30)

Implemented in source: package install/activation/removal foundations, Mods/Settings UI, Wasm runtime manager and bridge contract, bounded game snapshot import contract, HUD presentation/mount toggle, pure distance-culling policy, signed MOD update coordinator and rollback scaffolding, Cargo.lock seed, XCFramework build script and manual workflow.

Not completed or verified: Cargo.lock with Cargo, actual XCFramework binary, live Minecraft Tick/Render hooks, concrete target-build game adapter, live HUD telemetry, F3 data source, renderer-integrated culling, public catalogue, complete developer CLI, signed host IPA update distribution, and end-to-end tests.

Build/test/CI/sign/package/install/device-validation freeze remains in force until source-side blockers and checks are complete.


## Runtime event and telemetry bridge checkpoint (2026-12-30)

The host API registry now includes:
- `bemod.game.events@1.0.0`: opt-in host-dispatched `bemod_on_tick` and `bemod_on_render` exports, with no direct game-data permission.
- `bemod.game.snapshot@1.0.0`: separate permission-gated copied JSON snapshot import.

The existing `BeModGameEventDispatcher` now dispatches only to MODs that declared the events API, refreshes snapshots only for MODs that declared the snapshot API and hold the user grant, coalesces pending events on a serial worker, and publishes copied snapshots to the built-in HUD/F3 telemetry sink. Render callbacks are frame-observer notifications on the worker, not draw calls. Snapshot data distinguishes unavailable entity data from an available empty list and includes build identity, active MOD count, entity sample count, and render-derived FPS/frame time when a verified render callback exists.

Added `SDK/Samples/f3-debug` with a manifest and C sample demonstrating both APIs. It logs the snapshot; it does not draw. This event bridge is source-integrated and host-composition-wired, but it is not a Minecraft hook. No concrete 1.26.71.01 adapter is registered, so it currently receives no real game events or telemetry.
