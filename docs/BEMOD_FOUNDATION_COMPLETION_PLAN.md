# BeMod foundation completion plan

Date: 2026-12-30
Working branch: `feature/bemod-foundation-integration-20261230`
Base: `feature/bemod-settings-files-optimization-20261229`

## Direction
Complete the reusable BeMod foundation as a coherent system first, then iterate on Minecraft-version-specific adapter corrections. Do not keep the user blocked on repeated ad-hoc disassembly commands. Do not falsely label unknown Minecraft offsets or hooks as implemented.

## Product completion target
A foundation-complete build must provide:
1. Bootstrap startup, shutdown, recovery, and host identity.
2. Built-in Mod Menu with Mods and Settings navigation, package state, activation state, permission review, and clear runtime status.
3. Package ingestion, manifest validation, integrity checks, install/update/rollback/uninstall, data isolation, and safe file operations.
4. WASM runtime linked into the iOS host, with bounded fuel/memory/stack/instances, deterministic lifecycle, cancellation, trap handling, and per-import authorization.
5. A versioned game-adapter boundary with build fingerprint matching, capability negotiation, thread/lifetime contracts, and fail-closed behavior.
6. SDK lifecycle callbacks and capability APIs, initially logging plus adapter-provided game capabilities; never advertise a capability without an implementation.
7. Diagnostics, crash recovery/quarantine, structured logs, and performance/resource telemetry.
8. A repeatable packaging path that embeds Bootstrap, Mod Menu, and the runtime in a separate output IPA without modifying the source IPA.

## Required architecture boundaries
- Bootstrap owns process lifecycle and host-service discovery; it must not contain game-specific offsets.
- Mod Core owns package identity, permissions, runtime sessions, isolation, and API negotiation.
- WASM bridge owns only the versioned C ABI boundary; engine-specific code remains behind it.
- Game Adapter is a separately versioned module selected by exact executable/build fingerprint. No matching evidence means zero game-specific imports are exposed.
- Mod Menu is a presentation/controller layer over Core stores and runtime orchestration, not a second source of truth.
- Packaging is deterministic, path-safe, signature-aware, and separate from source IPA mutation.
- Every capability is registered in one authoritative registry with API version, permission, availability, thread contract, payload limits, and implementation status.

## Work packages (complete in this order, then revise together)
### A. Host lifecycle composition
- Define one composition root that creates stores, recovery gate, package manager, permission store, runtime bridge, runtime manager, adapter registry, and menu coordinator.
- Connect app/Bootstrap load, foreground/background, shutdown, and crash recovery to that root.
- Ensure idempotent start/stop and deterministic teardown.
- Expose host version and Minecraft fingerprint; fail closed on unknown build.

### B. Runtime delivery
- Make Rust Wasmi crate produce an iOS arm64 XCFramework through a reproducible script/workflow.
- Link it in the actual host target, not only conditionally in a package target.
- Provide a non-linked/unavailable bridge state that is visible in Settings and cannot falsely mark a MOD as running.
- Verify C ABI header, ABI version, memory accounting, cancellation, and Swift ownership contract before enabling it.

### C. Game adapter boundary
- Formalize adapter protocol: fingerprint, adapter version, declared capabilities, thread affinity, lifecycle, safe read/write operations, and teardown.
- Require evidence manifest and exact fingerprint match before registration.
- Add a disabled-by-default adapter for the current target until real callsite, object lifetime, and thread evidence is complete.
- First live adapter capabilities should be narrowly scoped and read-only where possible. Tick/render callbacks must be registered only after their actual contract is proven.
- Do not expose player/world/entity/render APIs as supported until each is implemented and reviewed.

### D. MOD execution orchestration
- Connect package installation/activation to runtime manager.
- Start only after package verification, consent, permission checks, adapter compatibility, and recovery gate.
- On disable/uninstall/update/background/shutdown, cancel and stop sessions safely.
- Ensure failed MODs are quarantined independently and do not disable other MODs.

### E. Mod Menu and Settings
- Mods screen: installed, enabled, compatibility, runtime state, errors, update state.
- Settings screen: runtime availability, host/game version, adapter status, permission management, diagnostics, resource limits, recovery status.
- All UI state must come from Core stores and live runtime events.
- Include explicit unavailable reasons; never show fake active states.

### F. SDK and capabilities
- Define stable C/WASM ABI and SDK package template.
- Keep logging as initial supported API.
- Add game APIs only through adapter-backed capability registrations.
- Add lifecycle callback semantics, version compatibility, and permission prompts.
- Document SDK examples and capability matrix.

### G. Packaging and release
- Build separate unsigned IPA from source IPA using validated embedded frameworks and load commands.
- Preserve original IPA; enforce path traversal, Mach-O architecture, install name, rpath, encryption, bundle metadata, and signing checks.
- Generate manifest/SBOM and reproducible report.
- User's build freeze remains in force: no build, test, CI, signing, packaging, installation, or device validation until source-side blockers and checks are complete. Once that condition is met, build use is authorized without asking again.

## Current facts / blockers
- Host lifecycle composition and package execution wiring have now been added: `BeModHostRuntimeComposition`, `BeModInstallableWasmRuntimeCoordinator`, and the built-in overlay's foreground/background lifecycle. Mod Menu exposes package enable/disable; live packages are stopped before disable, permission revoke, or removal.
- The host computes a fingerprint of the actual running Minecraft executable off the main thread (bundle ID, version/build metadata, architectures, arm64 UUIDs, SHA-256). The exact fingerprint is carried into the composition root and is the only registry key accepted for a game adapter.
- Bootstrap exposes the explicit `BeModMinecraftVersion` Info.plist key to native MODs; the IPA packager sets it only when the caller supplies `--minecraft-version`. It never infers the value from app bundle version metadata.
- A pinned Wasmi 2.0.6 Cargo.lock seed is now checked in. Its registry package checksums and transitive graph were sourced from the Wasmi v2.0.6 release lock and crates.io metadata; `cargo build --locked` verification is still pending and has deliberately not been run. The XCFramework build script now checks the pinned Rust toolchain, lockfile, both Apple targets, and resulting slices. A manual-dispatch-only macOS workflow packages the unsigned XCFramework artifact; it has not been run.
- The adapter registry defines Tick/Render callback and read-only player/world/entity snapshot contracts. ABI v3 carries bounded JSON snapshots through a permission-gated import; a serialized/coalescing dispatcher updates opted-in instances. These are source paths and fake-adapter tests only. The exact Minecraft 1.26.71 evidence still does not prove a safe game-thread scheduler, Tick/Render callback, draw-call interception, or retainable game object. No concrete Minecraft adapter or live hook is registered.
- Added `BeModInstallableWasmRuntimeCoordinator.swift` on this branch: exact enabled package versions are re-discovered, target-checked, bounded/read, identified by manifest+module digest, registered in the isolation store, and handed to the WASM session manager. Explicit disable updates both durable package selection and runtime desired state; host `stopAll` preserves the user's next-launch selection.
- The installable WASM coordinator is wired into the host composition root and Mod Menu lifecycle. Permissioned game snapshot access is checked at start and each update; revocation clears the guest snapshot or destroys the instance.
- Prior diagnostic IPA proved Minecraft starts and built-in Mod Menu can show Hello MOD. It did not prove gameplay API access or WASM gameplay execution.
- `BeModWasmRuntimeSession` and `BeModWasmModRuntimeManager` exist, but there is no confirmed app composition call path.
- Swift bridge has conditional native ABI v3 implementation and snapshot transport. The XCFramework is still not generated or linked in this branch because builds remain frozen.
- Rust Wasmi v3 accepts `bemod.log` and a permission-gated bounded game-snapshot import. It does not expose raw game objects or write/network/filesystem APIs.
- `BeModGameAdapterEvidenceGate` and `BeModGameAdapterRegistry` validate/activate an exact-build adapter only when an external evidence verifier approves it; there is still no concrete game adapter implementation.
- `BeModWasmHostAPIVersionRegistry` supports `bemod.logging@1.0.0` and `bemod.game.snapshot@1.0.0`.
- The existing Bootstrap Xcode project builds only the Bootstrap C source. The Swift Package contains Core/UI source but is not itself evidence of host app composition.
- The IPA's Minecraft-specific callback path remains unproven. Do not make up offsets, hooks, thread assumptions, or object ownership. The distance-culling policy and screen-space HUD view are UI/algorithm scaffolding only; neither is connected to a real render hook.

## Completion gates (source-only before build freeze lifts)
- All packages above have implementation, error paths, lifecycle teardown, and documentation.
- One composition root connects the components; no orphaned manager/protocol.
- No UI claims a runtime/capability is active unless the underlying bridge/adapter is present and enabled.
- Exact target game fingerprint and adapter evidence are checked fail-closed.
- Security review covers permissions on every host import, data isolation, package integrity, resource budgets, cancellation, and crash recovery.
- Static source review confirms project/package inclusion and link configuration.
- Build/test/device validation is deliberately deferred until the source-completion gate is satisfied.

## User-facing status rule
Report each area as implemented, partially implemented, or blocked. Never call the foundation complete merely because a diagnostic IPA launches. Prioritize shipping a coherent base over further standalone analysis reports.


## Additional foundation work (2026-12-30)

- Added a pinned Wasmi 2.0.6 lockfile seed for the exact runtime dependency graph. It is not yet Cargo-verified because the user's build/test freeze remains active.
- Hardened `build-xcframework.sh`: it refuses missing lockfiles, wrong Rust toolchain versions, missing iOS/simulator targets, existing output collisions, and missing output slices/headers. Release profile uses fat LTO and one codegen unit.
- Added a manually dispatched macOS workflow to create and upload the iOS + iOS Simulator XCFramework. It has not been run.
- Added Settings controls for Stable/Beta channel, opt-in check-on-menu-open, and manual signed-feed checking. The host reads the HTTPS endpoint and Ed25519 trust roots only from packager-provisioned Info.plist values. No production feed/key is configured in this branch, so checks correctly fail closed until release infrastructure is provisioned.
- The IPA packager accepts `--release-feed-url` and repeatable `--release-public-key KEY_ID=BASE64`, validates HTTPS and 32-byte Ed25519 keys, embeds the trust configuration in the host Info.plist, and verifies the output metadata. This is check/presentation wiring; one-tap update application UI is still pending.
- Added a fail-open distance-culling decision policy that protects local/targeted/critical entities, plus a transparent screen-space HUD renderer for trusted telemetry. These do not claim to intercept Minecraft rendering and are not yet attached to a real game adapter.
- Remaining hard blockers: Cargo lock verification, XCFramework generation/linking, real exact-build Minecraft Tick/Render/game-thread evidence, concrete adapter, render-call interception, HUD data feed, and actual culling integration.


## Signed update and HUD wiring follow-up (2026-12-30)

- Settings now exposes both a signed-feed check and a one-tap MOD update action. The apply path only accepts signed `.bemod` artifacts in the `mod.<id>` namespace; host IPA releases are explicitly routed to SideStore/manual installation.
- The one-tap path uses the Core release updater, checks host/API/Minecraft compatibility, validates the archive, refuses ungranted permissions, stops the current target MOD, installs/activates the candidate through the journal, starts the candidate runtime, and requires it to appear active before marking health success.
- Anti-replay sequence commit now happens at the final release-trust health check rather than before installation, so failed package/runtime health checks do not consume the release sequence.
- Crash recovery for pending `mod.<id>` update records restores the previous enabled package version when it is still installed; if no previous version existed, it removes the candidate from desired enablement. Unsupported component rollback remains fail-closed.
- HUD Settings toggle mounts/removes a transparent screen-space SwiftUI HUD over the Minecraft host controller. The HUD state remains empty by default and says it is waiting for a verified adapter. No fabricated FPS/player/entity values are shown.


## Community MOD ecosystem and Java-like Debug requirements (2026-12-30)

The product target is a community platform, not a fixed set of bundled MODs. Normal MODs must be independently installable `.bemod` packages: add, enable/disable, update, rollback, and remove without rebuilding the BeMod host IPA. Preserve per-MOD settings/data, dependency constraints, permission review, package signatures, crash isolation, and offline operation. The host IPA carries the trusted loader/runtime; arbitrary downloaded native code is not part of the normal MOD path.

The built-in Debug experience is a first-class Java-like F3 screen and reference consumer of the public API. It should expose game/build identity, XYZ and block/chunk coordinates, rotation, dimension/world data, targeted block/entity, FPS/frame-time percentiles, memory/performance, entity/render counters, active MODs, capability state, and diagnostics as the adapter can genuinely supply them. All fields need provenance/availability; unsupported values must remain unavailable rather than fabricated. Support compact HUD and expanded debug page, configurable groups/lines, placement, scale, opacity, refresh budget, and report export.

Community authoring is a product requirement. The SDK/CLI should provide `init/build/pack/inspect/validate/test/sign/publish/doctor/docs`, a reproducible project template, generated API reference, sample MODs, Mock Host, manifest/capability/permission linting, dependency lockfile, compatibility checks, and actionable diagnostics. MOD authors use stable copied snapshots and host-owned UI/render APIs, never raw Minecraft pointers or private C++ layouts.

BeMod host updates are distinct from MOD updates. MODs use signed package artifacts and transactional rollback. Host updates use a signed release manifest and full signed IPA artifact, then hand off to SideStore or another supported install flow; iOS does not permit silently replacing the running app executable or embedded frameworks from Documents. Host upgrades must preserve installed MODs, settings, data, and activation preferences and run explicit migrations/recovery.

See [COMMUNITY_MOD_ECOSYSTEM.md](COMMUNITY_MOD_ECOSYSTEM.md) for the full API families, F3 requirements, adapter evidence gates, SDK workflow, performance rules, and release boundaries.

### Updated priority sequence
1. Cargo lock verification and real XCFramework generation/linking (still blocked by build freeze).
2. Target-build static evidence to identify safe reversible Tick and Render hook contracts.
3. Concrete Minecraft 1.26.71.01 adapter with copied player/world/entity snapshots and strict lifetime/thread handling.
4. Live telemetry pipeline and Java-like F3 Debug screen.
5. Wire verified Tick/Render events into MOD lifecycle and provide a functioning SDK sample.
6. Render-integrated Entity Culling, initially observation-only and then opt-in after correctness/performance evidence.
7. Community SDK/CLI/docs/examples/Mock Host and compatibility tooling.
8. Signed host IPA update feed/artifact handoff, migration and recovery.


## Community Store and host IPA updater implementation checkpoint (2026-12-30)

The source now includes a signed GitHub community catalogue client and a MOD Store UI in the BeMod left navigation, with an entry point inside Settings. Store artifacts are size/SHA-256 checked and their ID/version/Minecraft targets are matched against signed listing metadata before they are sent through the normal permission-review importer. GitHub Releases → Files → Mods/Import and the Store use the same installed package manager. The Store requires a real catalogue URL and host-pinned public key to be embedded by the packager; none is configured by default.

A separate signed host IPA coordinator now validates component ID, IPA format, version progression, host/API/Minecraft compatibility, artifact hash/size, and exports the IPA to Files/BedrockIOSMods/HostUpdates for explicit SideStore installation. It does not self-replace the app. The packager supports a separate host release feed and anti-replay trust state. IPA artifact size ceiling is 2 GiB; ordinary MOD artifacts remain capped at 512 MiB.

The desktop package CLI now has build/test/doctor commands, and the Settings screen has an expanded Java-style F3 Debug page. Both are source additions only; Mock Host remains a contract simulator, and F3 data remains unavailable until the live adapter exists.

Updated next steps: provision a dedicated MOD catalogue repository and Ed25519 key; package a host IPA with store URL/public key/version metadata; implement exact-build Tick/Render/Game Adapter; feed live data into F3; verify Cargo.lock and generate/link XCFramework only after the existing source-completion freeze gate is satisfied.


## WASM game event and HUD telemetry bridge (2026-12-30)

Added `bemod.game.events@1.0.0` as a distinct manifest capability and ABI-mask bit. It opts a MOD into host-invoked Tick and render-frame observer exports without granting game-data access. `bemod.game.snapshot@1.0.0` remains a separate permission-gated API. The existing host `BeModGameEventDispatcher` now routes opted-in events on a bounded/coalescing serial worker, refreshes copied snapshots only for authorized snapshot MODs, and publishes a bounded telemetry payload to the built-in HUD/F3 state through host runtime composition. The F3 screen can now receive verified game/build identity, player/world data, entity sample count, active MOD count, and render-derived FPS/frame time when the adapter supplies them. A sample MOD project demonstrates the two API declarations.

This is runtime/event plumbing, not proof of a Minecraft hook. The concrete 1.26.71.01 adapter is still absent; no live game values or callbacks are delivered. Render events are worker-side frame notifications and there is still no guest drawing API or renderer interception. The next actual integration gate remains evidence-backed, reversible Tick/Render hooks and a concrete adapter implementation.


## Adapter integration source audit checkpoint (2026-12-30)

A follow-up read-only review of the current feature branch rechecked `BeModGameAdapterRegistry`, `BeModGameEventDispatcher`, `BeModGameAdapterEvidence`, `BeModGameBuildFingerprint`, `BeModHostGameFingerprintProvider`, and `BeModHostRuntimeComposition`.

Confirmed source facts:
- The host fingerprint provider hashes the actual running executable and includes bundle/version/build metadata, architectures, and arm64 UUIDs. This is an identity gate, not hook evidence.
- The adapter evidence structure requires text-segment, symbol, and layout SHA-256 values plus thread/lifetime and positive/negative compatibility test IDs. Completeness checks validate format and presence only; the registry's injected evidence verifier must independently resolve and review the referenced artifacts. The composition root defaults that verifier to deny all adapters.
- The existing registry tests use synthetic fingerprints and fake adapters. Their permissive verifier accepts only structurally complete test evidence; this verifies registry behavior, not Minecraft compatibility or actual hook safety.
- The dispatcher coalesces Tick/Render notifications onto a serial worker queue and keeps event subscription separate from permissioned game-snapshot access. The Tick handler currently obtains copied player/world/entity snapshots synchronously through the adapter boundary; a concrete adapter must prove those reads are bounded and safe on the declared game thread.
- No concrete 1.26.71.01 adapter, verified evidence bundle, game-thread scheduler, Tick/Render callsite, or render interception is present. No live gameplay data reaches the F3/HUD.

Required next source work:
1. Complete semantic classification of the target IPA's lifecycle/helper windows and indirect-call provenance; the current partial direct-BL scan with zero matches is not evidence that no callers exist.
2. Resolve the Minecraft queue producer/consumer and establish whether a safe bounded game-thread dispatch mechanism exists. Do not substitute the host's GCD main queue.
3. Establish a reversible hook transaction and callback teardown/lifetime contract before implementing an adapter.
4. Add evidence-backed positive and negative compatibility fixtures, then implement only the capabilities those fixtures prove.
5. Review dispatcher registration rollback so a partially successful adapter callback registration is always unregistered when a later registration step fails.

No source build, compilation, test, CI, Cargo, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. The user's build/test freeze remains active.


## Dispatcher partial-registration rollback hardening (2026-12-30)

- Updated `BeModGameEventDispatcher.activate()` to mark each callback slot as requiring cleanup before invoking adapter-owned `setTickHandler` / `setRenderFrameHandler` code through the registry.
- This covers the failure mode where an adapter setter installs a callback and then throws: the activation catch path calls `deactivate()`, which now attempts to set the affected callback to nil even though the setter did not return successfully.
- The existing later-step failure path (Tick registration succeeds, Render registration fails) also continues to remove Tick and now attempts Render cleanup as well.
- This is a source-level rollback hardening only. Adapter setters must still implement idempotent nil-handler removal and prove their callback-drain/lifetime behavior. No build or tests were run because the source-completion freeze remains active.


## Parallel completion audit — queues, hooks, lifecycle, API, tooling, and performance (2026-12-30)

This checkpoint consolidates the six requested workstreams. It records verified source facts and keeps unresolved binary/runtime questions explicit. It does not authorize a build or claim a working Minecraft hook.

### 1. Minecraft queue and thread execution path

- The host Bootstrap's dispatch_async_f(dispatch_get_main_queue(), ...) path is the Apple process main queue. It is not evidence that Minecraft's internal mMainQueue is the same queue.
- IPA analysis currently identifies mMainQueue offset-global references at 0x10001bca4, 0x10001d0d8, 0x10001e638, 0x10001e668, 0x10001e7d8, and 0x10001e900. These are reference candidates, not a resolved producer/consumer graph.
- The mMainQueue constructor/destructor windows, enqueue consumer, enqueueForMainThread: and getMainThreadQueue still need full semantic disassembly and ownership/thread-affinity classification.
- Prior source validation explicitly records that the Bootstrap registry is process-main-thread-only, while whether Minecraft's game thread is the process main thread is unverified. Do not call the main-thread gate a game-thread scheduler.
- The mCreateGame and _platform / _minecraftGame references also require data-flow and object-lifetime analysis before being used as adapter anchors.

### 2. Tick/Render caller and indirect-call analysis

- The exact IPA's current direct BL scan returned zero matches for the selected stub target. This only excludes those direct immediate-call patterns in the scanned range; it does not exclude BLR/BR, vtable dispatch, GOT indirection, tail branches, or runtime-installed callbacks.
- One identified blr x11 at 0x10001e468 is in a separate helper function [0x10001e410, 0x10001e628), not inside startApp. The target is loaded from the erased-callable target slot associated with the mCreateGame global; the concrete target, hidden-result ABI, and factory semantics remain unresolved.
- startApp separately dispatches a game-object vtable entry at byte offset +0xf8 (0x10001e3fc). The semantic meaning and safe hookability of that virtual call are not established.
- Required continuation: complete helper-window disassembly, trace register/data flow from GOT/global loads through BLR/BR, classify vtable and erased-callable target candidates, and establish callers/return paths plus ABI before selecting Tick or Render hook sites.

### 3. Hook teardown, re-registration, and object lifetime

- The registry correctly avoids holding its state condition lock while invoking adapter-owned methods and waits for registry operations already in flight before adapter transitions.
- The adapter contract requires nonblocking/nonreentrant callbacks, bounded snapshot reads, callback-draining teardown, and generation-checked opaque handles. These are declarations; a concrete adapter must prove them with evidence and tests.
- Dispatcher registration rollback was hardened: callback slots are marked for cleanup before adapter setter calls, so a setter that partially installs and then throws is still followed by a nil-handler rollback attempt.
- WASM session stop was hardened to serialize snapshot clearing, bemod_on_stop, and handle destruction under a recursive session lifecycle lock. This closes the gap where a concurrent guest invocation could enter after snapshot clearing but before destruction.
- Added a source regression test for concurrent stop/invocation exclusion. It has not been run under the active build/test freeze.
- Remaining adapter requirements: idempotent handler removal, callback drain that cannot deadlock when deactivation originates from a callback, hook transaction rollback on every intermediate failure, stale object-handle rejection after world change, and no engine pointer escaping the adapter callback.

### 4. F3 HUD, Entity Culling, and MOD API

- bemod.game.events@1.0.0 is a lifecycle-event subscription only. Tick and render observer exports execute on the BeMod serial worker queue; bemod_on_render is not a render-thread drawing callback.
- bemod.game.snapshot@1.0.0 is a separate permission-gated copied-data API. It exposes no raw Minecraft pointers and is independently negotiated.
- F3 HUD source can render host-provided FPS/frame time, player/world information, entity sample count, process physical footprint, active MOD count, and adapter status. Without the exact-build adapter, gameplay fields remain unavailable.
- Entity Culling currently has only a fail-open distance policy over copied entity snapshots. It protects local/targeted/configured entities, but no camera/frustum/bounds feed or renderer draw-call suppression is connected. It must remain observation-only until render-thread interception and visual correctness are proven.
- Missing game APIs include a verified game-thread scheduler, renderer/draw API, camera/frustum/bounds data, entity visibility control, input integration, and any safe game-state mutation API. Do not expose these as implemented capabilities.

### 5. WASM, SDK/CLI, Store, and Mod Menu

- The Rust Wasmi runtime is an interpreter and enforces per-instance linear memory, aggregate reserved memory/module-byte limits, fuel, bounded host imports, bounded log queues, and instance/concurrency ceilings. Swift rejects nonzero wall-clock deadlines because the current backend cannot interrupt a running guest by deadline; this limitation must remain visible.
- Runtime host API negotiation is exact-version and fail-closed for unknown required APIs. Snapshot access requires persisted permission; event subscription does not grant game-data access.
- The package CLI source contains build/test/doctor paths and a WASM project template/mock host. The full requested author workflow (init, pack, inspect, validate, sign, publish, generated docs, compatibility fixtures, and end-to-end test tooling) must be audited command-by-command; do not infer completeness from the template or three existing commands.
- Community Store source has signed catalogue parsing, artifact hash/size validation, metadata matching, and routes installs through the normal permission-review importer. A real catalogue URL and host-pinned public key are not configured in the shipped host package, so the live Store feed is not production-ready.
- The built-in Mod Menu, Mods/Settings navigation, Store entry, and F3 page exist in source. Packaging and runtime behavior still require the blocked Apple SDK build and subsequent test-host/device validation.

### 6. Performance, memory, startup, and stability

- Event backlog is bounded by one pending snapshot per event type and a serial worker; entity samples are cached and refreshed at most once per ten ticks unless the world generation changes, with a maximum sample count of 32 in the dispatcher.
- Snapshot JSON is size-bounded to 64 KiB, and HUD telemetry publication is throttled to 10 Hz. These are source-level controls, not measured performance results.
- Tick snapshot reads still occur synchronously through the adapter boundary when snapshot consumers exist. The concrete adapter must demonstrate bounded game-thread cost; expensive enumeration or allocation must not be introduced into a hot game callback.
- Render events can be produced at frame frequency. Coalescing bounds pending work but does not by itself prove low CPU cost, low latency, or no starvation. The event worker must be benchmarked with realistic MOD counts and worst-case guest fuel.
- Memory reporting currently exposes process physical footprint, not per-MOD heap attribution. Aggregate Wasm reservations are accounting/guardrails, not a claim that the host process has committed all reserved bytes.
- Required measurements after the freeze lifts: startup stage timings, peak and steady-state physical footprint, guest memory reservations, event queue coalescing/drop rate, tick callback duration, render callback duration, p50/p95/p99 worker latency, FPS/frame-time impact, thermal behavior, and long-session leak/crash checks.

### Current source changes in this checkpoint

- BeModGameEventDispatcher.swift: partial callback-registration rollback hardening (previous checkpoint).
- BeModWasmRuntimeBridge.swift: atomic stop lifecycle against concurrent guest invocations.
- BeModWasmRuntimeBridgeTests.swift: regression test added for the stop/invocation race; test execution remains prohibited by the current freeze.
- No concrete Minecraft Tick/Render adapter, game-thread scheduler, verified hook evidence bundle, or renderer interception was added because the available IPA evidence does not yet prove safe callsites or ABI.

### Next work gates

1. Finish the target IPA indirect-call and queue producer/consumer analysis from the exact supplied evidence; produce an address-to-function/call-chain map with confidence and unresolved items.
2. Define the adapter's game-thread scheduling and callback-drain state machine from proven Minecraft queue behavior, not the process main queue.
3. Add fake-adapter tests for partial Tick/Render registration failure, callback-in-progress teardown, stale world-generation handles, and rollback idempotence.
4. Audit each CLI subcommand and each Store/Mod Menu activation path against the documented acceptance criteria; close source gaps without weakening signatures, permission gates, or unsupported-build fail-closed behavior.
5. Keep F3 live data and Entity Culling disabled/observation-only until exact-build adapter evidence and render integration are complete.
6. After all source blockers are resolved, perform the previously frozen build/test/CI/Cargo/XCFramework and host integration validation as a distinct milestone.

No build, compile, test, CI, Cargo, XCFramework generation, IPA packaging/signing, installation, or device validation was performed for this checkpoint.


## Follow-up source changes and command-level audit (2026-12-30)

- Dispatcher performance: event-only MODs no longer trigger game-snapshot JSON encoding, entity-array trimming, or process-memory sampling. Snapshot serialization now runs only when the built-in HUD callback or at least one permissioned snapshot MOD is present.
- Regression coverage added for (a) a Tick setter that installs a handler and then throws, (b) a Render setter that installs a handler and then throws after Tick registration, and (c) event-only MOD delivery without snapshot serialization/memory sampling. These tests are source-only and remain unexecuted under the build/test freeze.
- CLI command audit: the current BeModPackageCLI implements init, build, test, doctor, pack, inspect, and validate. The project test command invokes the template's Python Mock Host self-test; it is not an integration test against Minecraft. doctor currently checks for clang and python3 and prints a reminder to confirm wasm32 target support. No sign, publish, or docs subcommand is implemented in this CLI source; signing/publishing support exists in separate catalogue tooling and must not be described as CLI-complete.
- Store/Mod Menu audit: the signed catalogue client pins trust roots supplied by the host, checks Ed25519 signatures, catalogue sequence/schema, artifact size/hash, and same-origin/allowlisted redirect behavior. The UI explicitly explains that the Store is unavailable until the host IPA supplies its catalogue URL and pinned key. GitHub/Files manual .bemod import remains the available route. Settings reports gameplay APIs/runtime availability honestly rather than implying native gameplay access.
- Performance claims remain limited to static controls: one pending snapshot per event type, coalescing worker, 32-entity dispatcher sample cap, 64 KiB snapshot ceiling, and 10 Hz HUD telemetry publication. No measured FPS, startup, thermal, memory-growth, or latency result exists yet.


## Exact-IPA indirect branch tooling added (2026-12-30)

- Added Tools/trace_minecraft_indirect_branches.py. It inventories BLR/BR sites across the exact executable's __TEXT,__text section, associates each site with its LC_FUNCTION_STARTS function window, and emits raw words plus a bounded instruction context.
- The dependency-free provenance pass traces common ADRP → ADD / MOV → LDR register setup and reports candidate pointer-slot VAs when the recognized dataflow is sufficient. It intentionally does not claim full ARM64 symbolic execution or prove indirect target semantics.
- Added Tools/test_trace_minecraft_indirect_branches.py with focused decoder fixtures. It was not executed under the current test freeze.
- Integrated the scanner into Tools/run_ipa_one_shot_report.py. The one-shot runner refreshes the analyzer dependencies from immutable commit d381bb1d463ba74cde3491704279bbdb028bf4f4 before running, so the a-Shell copy does not rely on stale local scripts.
- This enables a fresh all-BLR/BR inventory from the user's original IPA without installing Capstone. The actual report still requires running the updated read-only one-shot command against that IPA; no local iPhone file was accessed or modified by this session.


To refresh the exact-IPA evidence on the user's a-Shell Documents directory (where the original IPA and Tools folder are kept), run from Documents:

    python3 Tools/run_ipa_one_shot_report.py "Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa"

The updated one-shot report now includes the full BLR/BR inventory and candidate target-register provenance. Share the generated BeMod_IPA_OneShot_Report/report.json and the new indirect_branches result for semantic review. This is static read-only analysis only; it does not build, patch, sign, install, or launch Minecraft.


## Queue evidence refinement from the Deep Analysis 10 report (2026-12-30)

The supplied IPA analysis report records the following additional metadata and instruction-window findings:

- The Minecraft member mMainQueue is identified as MPMCQueue<std::function<void()>>, at object offset 184 with reported size 616 bytes.
- Its constructor path calls 0x10002082c from .cxx_construct. The constructor window is 0x10002082c–0x100020a2c and includes queue-state initialization, allocator/helper call 0x107c117c0, and node/segment-like state setup. Some instructions remain raw words and the exact internal layout is not yet fully decoded.
- Its destructor path calls 0x100020754 from .cxx_destruct. The destructor window is 0x100020754–0x10002082c and traverses linked/chunked structures, invokes an indirect vtable-derived operation, and calls deallocator/helper 0x107c117c4. Exact node and callable destruction semantics remain unresolved.
- The queue operation candidate at 0x100022418 spans 0x100022418–0x1000227e4. It contains exclusive atomic load/store sequences, retries, dynamic allocation via 0x107c117c0, and a call to 0x100022be4; it operates on state at offsets including +48, +56, and +600.
- This is strong evidence of a concurrent multi-producer/multi-consumer queue implementation, but the 0x100022418 entry point must not yet be labeled enqueue or dequeue and no lock-free progress guarantee should be claimed.
- Next queue-specific work: decode remaining raw words, inspect 0x100022be4 and allocator/deallocator helpers 0x107c117c0 / 0x107c117c4, classify producer and consumer callsites, and identify the actual thread(s) that drain queued std::function objects. This must be tied to full caller dataflow and lifecycle paths.
- The new all-BLR/BR scanner is intended to provide additional callsite/candidate-target inventory for these functions; it still requires a fresh run against the user's exact IPA.



## Indirect-branch scanner decoder correction (2026-12-30)

- The first exact-IPA one-shot run reached the new indirect-branch stage but exited because the shared partial ARM64 decoder indexed an unsigned-immediate load/store opcode table that omitted opc=3. The triggering instruction was a valid encoding in the scanned context; this was an analyzer decoder coverage bug, not an IPA parse failure.
- Fixed Tools/disassemble_minecraft_lifecycle.py: opc=3 is now rendered as PRFM, opc=2 sign-extending loads are rendered as LDRSB/LDRSH/LDRSW with a 64-bit destination, and the previous invalid opcode dictionary lookup is removed. Unknown/reserved encodings remain safely represented as .word.
- Updated Tools/run_ipa_one_shot_report.py to refresh analyzer dependencies from immutable decoder-fix commit fc7f9919ce7d57253c90a907326a730e99bbfacc. This ensures the user's a-Shell rerun receives the corrected shared decoder rather than the older pinned version.
- Source correction only. No analyzer rerun, unit test, build, CI, Cargo, XCFramework, IPA packaging/signing, installation, or device validation was performed. Build/test freeze remains active.
- Next step: rerun the same one-shot command from Documents and inspect the new runs.indirect_branches status and results. If it fails again, use the exact stderr to fix the next decoder coverage gap; do not infer any game-thread or hook semantics from a successful inventory alone.


## Follow-up: a-Shell still executed the pre-fix decoder (2026-12-30)

- After the decoder fix was committed and the runner dependency pin was updated, the user's next one-shot execution still failed with the identical KeyError at the old line 174 expression `{0:"str",1:"ldr",2:"ldrs"}[opc]`.
- Re-fetched the decoder from both immutable commit fc7f9919ce7d57253c90a907326a730e99bbfacc and the active development branch; both contain the corrected opc handling. This confirms the repository source is fixed, while the user's local run did not load that corrected dependency.
- Most likely explanation: the user's root-level `run_ipa_one_shot_report.py` is still an older copy whose pinned raw_base points to d381bb1d463ba74cde3491704279bbdb028bf4f4. The previous branch update of the runner does not automatically update the already downloaded root-level a-Shell copy.
- Recovery: download the current branch's `Tools/run_ipa_one_shot_report.py` into the same Documents root path as the user's command, then rerun it. That runner pins the analyzer dependency refresh to the decoder-fix commit. Do not change or re-extract the IPA.
- The next run must inspect `analyzer_dependencies["disassemble_minecraft_lifecycle.py"].sha256` and the refreshed file's decoder body if the error persists. No test/build/CI/device validation was performed; freeze remains active.


## Exact-IPA targeted indirect-call windows (2026-12-30)

- User refreshed the local dependency `Tools/disassemble_minecraft_lifecycle.py` from the active feature branch (15,263 bytes), replacing the stale decoder that caused `KeyError: 3`. The targeted disassembler then completed successfully against the original IPA and emitted seven function windows to `BeMod_IPA_OneShot_Report/targeted_indirect_windows.json`.
- Confirmed `startApp` window `0x10001e374–0x10001e410`: at `0x10001e3fc`, the code loads the game object's vtable and calls byte offset `+0xf8` via `blr x8`. The target's semantic identity, ABI, thread affinity and lifecycle contract remain unknown.
- Confirmed the separate function `0x10001e410–0x10001e628`: `0x10001e468` calls `blr x11` after loading a callable target from a runtime slot associated with the `mCreateGame` global candidate. This remains a runtime-erased callable target, not a fixed address; concrete target and hidden-result ABI remain unresolved.
- The same function contains additional indirect calls at `0x10001e48c`, `0x10001e4a4`, `0x10001e4e8`, `0x10001e548`, `0x10001e598`, and `0x10001e5d4`. Several follow atomic reference-count decrement loops and dispatch through vtable offset `+0x10` when the count reaches zero, consistent with release/destruction paths. The `0x10001e548` call loads vtable byte offset `+0x100`; its semantic role is unknown.
- The cleanup window `0x10001e780–0x10001e8b4` contains a similar refcount-triggered virtual release at `0x10001e7cc`, an indirect call at `0x10001e854` through an object vtable offset `+8`, and a tail branch at `0x10001e8a0` to a loaded vtable entry. These are lifetime/cleanup clues, not proof of a safe hook point.
- Queue candidate `0x100022418–0x1000227e4` directly calls `0x100022be4` at `0x100022678`, plus allocator/helper `0x107c117c0`; the neighboring function `0x1000227e4–0x100022b4c` also calls `0x100022be4` at `0x100022888`. This shared helper is now a high-priority target for queue semantic analysis. Do not yet label either caller enqueue/dequeue or infer which thread drains the queue.
- `0x1000228fc` is an indirect call through a pointer chain and vtable offset `+24`; its relationship to queue consumption is plausible but unproven. `0x100022dc0` calls a vtable entry at byte offset `+32` in a cleanup-like loop with deallocator helper calls. `0x100022ff4` follows a refcount-zero path through vtable offset `+16` and then calls a release helper.
- Next static-analysis targets: disassemble `0x100022be4`, `0x107c117c0`, `0x107c117c4`, `0x107c21ed0`, and relevant direct callers; recover the queue operation's arguments/state transitions and classify producer/consumer callsites. Then trace the actual drain call chain to a thread/lifecycle boundary. Keep all interpretations provisional until cross-referenced.
- This is read-only static analysis only. No tests, builds, CI, Cargo, XCFramework, IPA packaging/signing, installation, or device validation were performed. The existing build/test freeze remains active.


## 2026-12-30 — Queue helper and lifecycle windows expanded

- User ran the targeted disassembler against the exact Minecraft 1.26.71 IPA for queue helper `0x100022be4`, allocator/deallocator stubs `0x107c117c0`/`0x107c117c4`, release helper `0x107c21ed0`, and queue constructor/destructor `0x10002082c`/`0x100020754`. All six requested targets reported status `ok`; allocator/deallocator/release targets each resolve only to a 4-byte function window, so their implementation bodies are not available from this function-boundary output.
- Full destructor window `0x100020754–0x10002082c`: walks a linked structure via fields around offsets +0/+8/+24, dispatches an indirect vtable slot +0 on each node, then calls the deallocator. It also traverses additional structures rooted at object offsets +48, +40, and +24, with repeated deallocator calls. This is consistent with teardown of owned queue/storage structures; exact element semantics and ownership contract remain unproven.
- Constructor `0x10002082c–0x100020a2c`: initializes multiple object fields and many inline slots; establishes a pointer to an inline region at +24; initializes repeated slots from a global pointer; and allocates a region using a size calculation involving 1096 bytes and a loop that initializes per-entry fields. The function contains several undecoded raw ARM64 words, so exact layout/capacity semantics must remain provisional.
- Shared helper `0x100022be4–0x100022d14`: reads the existing storage pointer from object +96 and capacity/size-like state from +88; calculates a larger allocation size and calls allocator `0x107c117c0`; copies/moves existing slot contents in a loop; initializes additional slots; writes replacement storage/metadata back to the object; and updates the +88 state. This strongly resembles backing-storage growth/reallocation, not by itself enqueue or dequeue.
- The new helper evidence links both previously observed queue-operation candidates to a common capacity-management routine. It strengthens the MPMC queue interpretation but does not identify producer vs consumer, exact node/callable layout, or the thread that drains the queue.
- Next static-only step: inspect the full caller windows around `0x100022418–0x1000227e4` and `0x1000227e4–0x100022b4c` with argument/state tracking, and resolve the undecoded words in constructor/helper paths before assigning queue operation roles. Then trace the consumer/drain call chain to its thread/lifecycle boundary.
- No builds, tests, CI, Cargo, XCFramework generation, IPA packaging/signing, installation, or device validation were performed. The user's build/test freeze remains active.


### Exact IPA queue caller comparison (2026-12-30)

Analyzed full function windows for 0x100022418 and 0x1000227e4 from the user's exact Minecraft 1.26.71 IPA. 0x100022418 uses repeated atomic load/store-exclusive/CAS-style retry loops around object offsets +48, +56 and +600; it allocates a 104-byte object at 0x100022638, initializes fields, and calls 0x100022be4 at 0x100022678. This is consistent with a concurrent queue/node-management path, but enqueue/dequeue semantics are not yet proven. 0x1000227e4 operates on distinct fields including +32, +40, +64, +80 and +96; it calls 0x100022be4 at 0x100022888 and invokes an indirect vtable slot +24 at 0x1000228fc. The shared helper 0x100022be4 performs allocation and appears to resize/migrate an internal slot array. These functions should not yet be asserted to be a simple producer/consumer pair. Atomic operations do not establish thread identity or game-thread affinity. Next: resolve remaining .word instructions, map callers/xrefs and object layouts, identify callable invocation path and establish thread/lifetime contracts. Build/test/CI/Cargo/XCFramework/IPA operations remain frozen.


## 2026-12-30 — Exact-IPA follow-up function 0x100023a7c

- User supplied the remaining disassembly for function 0x100023a7c (function range 0x100023a7c–0x100023e4c). The pasted tail ends mid-instruction at 0x100023e40, so the final few bytes are not independently visible; the main control-flow and data-structure paths through 0x100023e3c are available.
- The function receives a manager/context in x0 and a second object in x1 (the known caller at 0x10001e644 passes the non-null result of 0x100022418 as x0 and its original x2 as x1). It updates a counter/slot structure rooted at manager offsets +32 and +64, and accesses a secondary backing array rooted at +96. It can invoke indirect methods from the object supplied through x1 (+16 and +24 vtable byte offsets are observed).
- The +96 structure is indexed and updated; the function calls 0x100022be4 to grow its backing storage, then stores x20 into a slot. This connects the function to the already identified storage-growth helper, but does not by itself establish whether this is a queue, free-list, registry, or task pool.
- The function also accesses manager +80 and performs multiple exclusive-load/store retry loops against fields around +16/+32 of that object. It tests and changes state around offsets +1072, +1080 and +1088 of a 1096-byte allocation. The allocation and atomic transitions are consistent with concurrent node/control-block management. A 1096-byte object is initialized on a slow path, then linked/recorded through the surrounding manager state.
- Combined with the direct caller at 0x10001e644, this is stronger evidence for a concurrent work-item/node management subsystem than the earlier isolated helper windows. However, producer vs consumer role, callback invocation meaning, queue-drain site, game-thread identity, and lifetime/teardown guarantees remain unproven. Do not label this as the Tick or Render queue and do not hook it yet.
- Next static-only step: enumerate direct BL xrefs to 0x100023a7c and 0x100022b4c; inspect any additional callers and the function tail; then trace the atomic +80 structure's readers/writers and indirect calls to identify the actual drain/invocation path and its thread boundary. Decode remaining raw words before assigning exact field semantics.
- No source builds, tests, CI, Cargo, XCFramework, IPA packaging/signing, installation, or device validation were performed. Build/test freeze remains active.


## 2026-12-30 — Xrefs for 0x100023a7c / 0x100022b4c

- User ran the direct-BL xref scanner on the exact Minecraft 1.26.71.01 executable.
- Target 0x100023a7c has 85 direct BL immediate callsites, all reported in __TEXT,__text. This broad fan-in makes it more likely to be a shared generic manager/registration primitive than a function dedicated to one Tick or Render event. It does not prove that interpretation; caller contexts are needed.
- Target 0x100022b4c has exactly one direct BL xref, at 0x100023e2c, inside 0x100023a7c. This supports treating it as a cleanup/release helper used by the 0x23a7c slow/teardown path, not as a separate event-dispatch entry point.
- Next: disassemble a representative spread of 0x23a7c callsites (sampled across the 0x1052b...–0x10530... address range, plus known caller 0x10001e644), resolve their containing function boundaries, and compare argument setup and post-call use. Only then classify the manager's role.
- Direct-BL xref scan remains incomplete for indirect calls, tail branches, data pointers, and runtime thread identity. No safe Tick/Render hook is established.
- Static analysis only; build/test freeze remains active.


## 2026-12-30 — Adapter decision after Manus exact-IPA report

The new user-supplied static report corrects a critical prior misclassification and narrows the next work:

- `0x10001e3fc` is `_platform` vtable byte offset `+0xf8`, because the ivar offset cell resolves to `self+0x18`. It is not an `IMinecraftGame` call. This is a hard exclusion from Tick/Render hook candidates.
- `getMinecraftGame` at `0x10001d5dc` is a borrowed read of `self+0x10`; `shutdownApp` clears that field before object destruction. No pointer may survive the callback/lifecycle scope or be exposed to WASM.
- `drawFrame` at `0x10001d05c` drains `mMainQueue` via `0x100023524` and invokes queued callbacks at `0x10001d104`. This is useful frame-side call-chain evidence, but neither main-thread identity nor game-thread/Tick/Render safety is proven. Do not install a hook or run MOD code there yet.
- `enqueueForMainThread:` / MPMC queue is not a verified game-thread scheduler. The strings for `MinecraftGame::onTick/update/startFrame/updateGraphics/endFrame` are not implementation VAs.

**Implementation status remains blocked:** no concrete 1.26.71.01 adapter, Tick callback, Render callback, game-data snapshot source, or verified scheduler is registered. Existing generic dispatcher contracts must remain fail-closed; do not add a fake adapter or advertise capabilities. A diagnostic borrowed-pointer observation is also deferred until its owning thread and lifecycle interception point are proven.

**Next investigation is deliberately narrow:** identify actual `pthread_create` callsites and start routine; trace that routine to `MinecraftGame::update/onTick`; resolve C++ frame-function callers for `startFrame/updateGraphics/endFrame`; and trace publication of `self+0x10` plus shutdown invalidation. Do not resume broad BLR counting or unrelated queue analysis. Use Manus for full IPA cross-reference/disassembly work and apply only the specific missing evidence to the adapter contract.

No build/test/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation was performed. The user's build/test freeze remains active.
