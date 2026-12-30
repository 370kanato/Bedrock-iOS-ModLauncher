# BeMod Wasmi runtime boundary

This crate is the isolated Rust interpreter boundary. It pins Wasmi 2.0.6 and builds a Rust staticlib/rlib. SwiftPM now conditionally links its XCFramework into BedrockModCore when the artifact exists; the XCFramework has not yet been generated, so the current IPA does not contain the runtime.

## Deliberate ABI v3 admission policy

- No WASI and no ambient filesystem/network APIs.
- `bemod.log(ptr, len) -> i32` is admitted only when `bemod.logging@1.0.0` is negotiated.
- `bemod.game_snapshot(ptr, capacity) -> i32` is admitted only when `bemod.game.snapshot@1.0.0` is negotiated and the MOD declares and has a persisted user grant for `permission.game.snapshot.read`. The host replaces a per-instance JSON snapshot (maximum 64 KiB) before optional `bemod_on_tick` / `bemod_on_render` exports are invoked. The guest supplies an offset and capacity in its exported `memory`; the import checks bounds, enforces per-instance host-call/byte budgets, and returns the number of bytes copied (0 when no snapshot is available, negative status on error). No raw Minecraft pointers or mutable game objects cross the ABI.
- Unknown required APIs, version mismatches, imports without the negotiated mask bit, and every other import fail closed. WASI, arbitrary files, and network remain unavailable.
- Module bytes are copied at the FFI boundary and capped at 16 MiB; aggregate admitted module bytes are capped at 64 MiB.
- One memory per instance, capped at the caller-supplied value (maximum 256 MiB); aggregate reserved memory is capped at 512 MiB.
- At most 16 instances, 2 simultaneous module compilations and 4 simultaneous guest calls are admitted process-wide.
- Wasmi strict parser/compiler limits and eager deterministic translation are enabled; memory64, SIMD, bulk-memory, reference-types, multi-memory, tail-call and WASI are disabled; only the explicitly masked `bemod.log` function import is enabled.
- Fuel is reset for every exported lifecycle call; eager translation keeps compilation cost out of the first guest call.
- Start functions are disabled; host must explicitly call an exported lifecycle
  function after admission.
- Stack height, recursion, table, instance and memory limits are configured.
- Opaque handles only; no Rust reference or guest-memory pointer crosses FFI.
- Panic unwinding is caught at each exported boundary.
- Cancellation is between calls only; it cannot interrupt synchronous Wasmi.

## C ABI

See include/bemod_wasm_runtime.h. ABI v3 carries an explicit host API mask at instance creation. The only admitted import is `bemod.log(ptr,len)->i32`, and only when the manifest's exact `bemod.logging@1.0.0` requirement is accepted by the Swift registry and translated to the logging bit. The Swift package coordinator now checks every manifest-declared permission against the persisted user grant store before starting a package, and the API registry carries a permission policy per admitted API. This is an activation gate, not a per-import permission dispatcher. The only actual guest import remains permission-free logging; game/OS Host APIs and general guest input/output buffers are not implemented. Do not claim gameplay MOD execution until those imports are implemented and checked on every call.

## Toolchain and license

Rust is pinned in rust-toolchain.toml; Wasmi is exactly pinned in Cargo.toml.
Wasmi is dual-licensed MIT OR Apache-2.0. A generated Cargo.lock, full
transitive license inventory, reproducible XCFramework packaging and
arm64/simulator linking evidence are still release gates.


## SwiftPM linking

The Rust build script emits `dist/BeModWasmRuntime.xcframework` with the public C header and module map. `Package.swift` conditionally adds that XCFramework as the `BeModWasmRuntime` binary target, links it into `BedrockModCore` for iOS, and defines `BEMOD_WASM_RUNTIME_LINKED` only when the artifact exists. Set `BEMOD_REQUIRE_WASM_RUNTIME=1` for release host package resolution/builds; the manifest then fails rather than silently producing a host without WASM. The current repository still lacks Cargo.lock and the generated XCFramework. Neither has been generated during this source-only phase.


## Host integration (2026-12-30)

- `BeModWasmRuntimeBridgeFactory` selects the native ABI bridge only when `BEMOD_WASM_RUNTIME_LINKED` is defined and ABI v3 matches. Otherwise it reports an explicit unavailable state.
- `BeModHostRuntimeComposition` wires package/activation/permission/isolation stores, recovery gate, runtime manager, package coordinator, and fail-closed game-adapter registry.
- The built-in Mod Menu's host overlay invokes enabled-package startup on foreground and stops sessions on background. The host IPA must explicitly set `BeModMinecraftVersion`; the packager supports `--minecraft-version` and removes the key when omitted.
- Package API requirements and user grants are checked before session creation. The Rust import linker still admits only `bemod.log`; there are no player/world/entity/tick/render imports.
- The game adapter Swift contract now specifies evidence verification, thread/lifetime safety, Tick/Render callbacks, and copied read-only snapshots. No concrete adapter exists until exact executable callsites and object/thread contracts are proven.


## Game snapshot JSON schema (v1)

The snapshot import returns UTF-8 JSON with:
- `schemaVersion`: `1`
- `event`: `tick` or `render`
- `tick`: optional `tickIndex`, `deltaSeconds`, `worldGeneration`
- `render`: optional `frameIndex`, `interpolationAlpha`, `worldGeneration`
- `player`: optional copied handle, position, rotation, health, alive state
- `world`: optional copied generation, dimension identifier, game time
- `entities`: bounded array (up to 128) of copied generation-checked handles, type identifiers, positions, alive state

The actual contents depend on the registered exact-build adapter's verified read capabilities. Missing capabilities produce null/empty fields. No adapter is currently registered, so the host advertises no gameplay capability and does not start game-event dispatch.
