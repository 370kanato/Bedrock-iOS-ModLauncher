# BeMod parallel runtime and Minecraft integration audit

Date: 2026-12-30
Branch: `feature/bemod-foundation-integration-20261230`

This audit separates what can be established from source/static evidence from what still requires a real Minecraft 1.26.71.01 hook and the later runtime validation gate. It intentionally does not invent game offsets or claim an unimplemented adapter.

## 1. WASM Cargo dependency and XCFramework

### Static findings
- `Cargo.toml` pins `wasmi = 2.0.6`, disables default features, and enables `std`, `validate`, `extra-checks`, `portable-dispatch`, and `deterministic`.
- The current Wasmi 2.0.6 crate exists; its published normal dependency set includes `spin ^0.9`, `wasmi_collections ^2.0.6`, `wasmi_core ^2.0.6`, `wasmi_ir ^2.0.6`, and `wasmparser ^0.228.0`. Its docs.rs feature listing includes all five features selected by this crate.
- The committed lockfile is format v4 and includes the direct Wasmi dependency closure and registry checksums. This is a static consistency review only; Cargo has not independently resolved or verified the lockfile.
- The XCFramework script pins Rust 1.86.0, requires iOS arm64 and iOS Simulator arm64 targets, uses `cargo build --locked --release` for both, then assembles and structurally checks the XCFramework.
- `Package.swift` conditionally adds the binary XCFramework and defines `BEMOD_WASM_RUNTIME_LINKED` when the artifact exists; `BEMOD_REQUIRE_WASM_RUNTIME=1` makes the package manifest fail closed if it is missing.

### Still blocked
- No `cargo metadata --locked`, `cargo check`, or `cargo build` has been run. The lockfile is not Cargo-verified.
- `Runtime/BeModWasmRuntime/dist/BeModWasmRuntime.xcframework` does not exist in the repository.
- The existing `BedrockBootstrap.xcodeproj` is a Bootstrap C framework target and does not itself list the Swift Package or WASM XCFramework. The Swift Package has the Core/Menu products, but the final host packaging path still needs a static integration/link audit.
- No XCFramework can be reported as generated or linked.

References: https://docs.rs/crate/wasmi/2.0.6 and https://docs.rs/crate/wasmi/2.0.6/features

## 2. Minecraft 1.26.71.01 Tick/Render hooks

### Exact-build evidence available
- Target executable identity is recorded in `docs/MINECRAFT_1_26_71_BINARY_EVIDENCE.md`: bundle `com.mojang.minecraftpe`, version/build `1.26.71 / 1.26.71.01`, arm64, executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`, UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73`.
- `getMinecraftGame` returns a borrowed pointer from `_minecraftGame`; it does not transfer ownership.
- `shutdownApp` clears the game pointer before destroying the owned game object. Any observer must invalidate its cached identity before teardown.
- `enqueueForMainThread:` and the `mMainQueue` path are scheduling candidates only. The queue consumer thread and its relationship to the actual game tick/render thread are unproven.
- The observed `_dispatch_async` import is a system dispatch trampoline, not proof of a Minecraft game-thread scheduler.
- `drawFrame` has unresolved rendering context/thread/reentrancy and virtual-call behavior; it is not a safe hook candidate on current evidence.

### Decision
No concrete Tick hook, Render hook, game-thread scheduler, or reversible draw-call interception is currently proven. Do not register an adapter or add guessed offsets. The next evidence gate is a call-path proof of a scheduler that executes on the owning game thread, plus callback ordering, reentrancy, teardown synchronization, and reversible install/remove behavior for this exact executable.

## 3. Game adapter and event pipeline

- The source has a versioned adapter protocol, exact executable fingerprint gate, evidence manifest, callback thread/lifetime contract, generation-checked opaque handles, adapter registry, and coalescing event dispatcher.
- ABI v3 supports bounded JSON snapshots and event exports. The dispatcher updates opted-in MODs on a serial worker queue.
- The registry's default evidence verifier rejects all adapters. No concrete Minecraft 1.26.71.01 adapter is implemented or registered.
- `ModMenuOverlay` creates `BeModHostRuntimeComposition` and starts enabled packages, but does not register or activate a game adapter. This is intentionally fail-closed, not a missing toggle to bypass.

## 4. HUD and F3 live data

- The snapshot callback from `BeModHostRuntimeComposition` to `BeModHUDState` is wired in `ModMenuOverlay`.
- The callback cannot receive live game data until a verified adapter is registered and `activateGameAdapter()` is called. That method is not called because there is no approved adapter.
- Added `BeModProcessMemoryMetrics`, using Darwin `TASK_VM_INFO.phys_footprint` to report the actual host-process physical footprint when snapshot events are available. It is explicitly not a per-MOD allocation figure.
- Added the measured footprint to the bounded game snapshot payload and HUD/F3 telemetry mapping, with an injectable provider and a regression assertion in the event-dispatcher test.
- Player coordinates, dimension, world time, entities, and render-callback FPS remain unavailable until the exact-build adapter is real. F3 continues to display unavailable rather than fabricated values.

## 5. Entity Culling

- `BeModEntityCullingPolicy` is a fail-open distance decision function. It protects local player, targeted entity, and configured critical types.
- There is no entity render callback or renderer draw-call interception in the current adapter protocol. The policy is not invoked by Minecraft's renderer.
- Camera position, frustum/bounds, render visibility, and entity-handle lifetime at the draw call are not proven for this build.
- Therefore actual entity draw-call culling remains blocked. Do not connect the policy to a generic frame callback; that would not establish a per-entity render decision point and could suppress correctness-critical rendering.

## Build/test freeze

The user's source-first build freeze remains active. No Cargo command, compilation, tests, CI, XCFramework generation, IPA packaging/signing, installation, or device validation was run. Source regression tests were added but remain unexecuted.

## Source commits in this parallel pass

- `ad952a393bde043aab01f7771a22d65b8b7f41ef`: Darwin process physical-footprint provider.
- `e546a4dae85e3f0d901a7ba51a38ed24aa8a5afe`: include process memory in dispatcher snapshot payload.
- `0248c29cab6997a6cb651f348b1e5dd552776944`: map measured process footprint into HUD/F3 telemetry.
- `94dde9825807ee0870bd195a09e3abfcdc66b0ae`: injectable footprint provider for deterministic source regression coverage.
- `6ac18df36d595f599a6eb24613426f54d069f1c4`: assert memory telemetry serialization in dispatcher regression test.


## HUD process-memory refresh follow-up

- The HUD/F3 state now refreshes the host process physical footprint once per second independently of Minecraft game hooks. This means the measured process memory remains available even while the game adapter is correctly blocked/unavailable.
- Game-derived values (player/world/entity and render-callback FPS) still require the verified adapter; the timer updates only the memory field and preserves every other telemetry field.
- Added a UI-model regression test verifying that a memory-only update preserves game telemetry.
- Engineering commits: `95c9222b84d599421ac4826b6c2c22448022edc2` (preserve HUD state while replacing memory), `2bb4e0b728dcc760518a90e50cb3995a7cf4a016` (one-second process memory refresh), `2e4cf5aba85815a1a39809a3306388b4fe9fc3c2` (state-preservation regression test).
- Test remains unexecuted under the source-first build/test freeze.
