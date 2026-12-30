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


## 6. Host/WASM ABI and packaging-path static cross-check

- \`Runtime/BeModWasmRuntime/include/bemod_wasm_runtime.h\`, Rust \`#[no_mangle] extern "C"\` exports, and \`BeModWasmRuntimeNativeBridge\` agree on ABI version 3, status values 0–11/255, host API bits 1/2/4, and the create/call/snapshot/log/cancel/destroy entry points.
- Swift's \`Data.withUnsafeBytes\` / \`withUnsafeMutableBufferPointer\` scopes keep FFI byte pointers within the call; Rust copies the incoming module and snapshot bytes before retaining them. The C \`size_t\` parameters are represented as pointer-width Swift \`Int\` on the supported arm64 iOS targets.
- \`bemod.game.events@1.0.0\` is a negotiated host capability bit. Tick/Render are host-invoked no-argument WASM exports (\`bemod_on_tick\` and \`bemod_on_render\`) through the ordinary \`bemod_instance_call\` path; the runtime does not expose a guest-import callback that can call into Minecraft.
- \`.github/workflows/build-hello-mod.yml\` statically links the Rust archive into \`BedrockModMenu\` after compiling \`BedrockModCore\` with the native bridge enabled. \`tools/prepare_minecraft_ipa_dual.py\` packages that ModMenu framework and Bootstrap. This closes the earlier uncertainty about the intended static packaging route, but not the actual linker verification.
- \`.github/workflows/build-wasm-runtime.yml\` is a separate manual workflow that installs Rust 1.86.0 and runs \`build-xcframework.sh\`. It has not been run under the user's freeze. The IPA packaging workflow expects the resulting XCFramework to exist; it does not generate it itself.

## 7. Callback-thread and source-safety findings

- The current dispatcher does the correct high-level separation: Tick callback copies bounded game snapshots on the adapter callback path; Render callback computes frame interval and queues work; JSON encoding, HUD publication, snapshot transfer, and WASM exports execute on the serial \`org.bedrockios.bemod.game-events\` worker queue. Guest code is not intended to run inside Minecraft's game or render callback.
- The adapter registry verifies exact fingerprint, evidence completeness, callback thread declarations, bounded reads, non-blocking/non-reentrant callback claims, teardown waiting, and generation-checked handles before accepting an adapter.
- A remaining source-level review item is that \`BeModGameAdapterRegistry\` currently holds its recursive registry lock while calling adapter methods (\`activate\`, \`deactivate\`, handler registration, and snapshot reads). This is safe only if the adapter contract forbids synchronous cross-thread callback/wait cycles during those operations. The contract currently does not state that restriction explicitly. Before a real adapter is admitted, either make that restriction explicit and independently evidence it, or refactor the registry to pin an in-flight adapter lease and call adapter code without holding the registry state lock.
- The dispatcher deactivation path clears its generation and unregisters handlers before scheduling \`stopAll\` on the same serial worker queue. This preserves ordering for already-queued guest calls, but final safety still depends on the adapter's \`deactivate\` honoring the teardown-waits-for-callbacks contract.
- Apple's Dispatch documentation states that non-main dispatch queues are serviced by a system-managed thread pool and, except for the main queue, do not guarantee which thread executes a task. Therefore \`_dispatch_async\` and \`enqueueForMainThread:\` cannot be promoted to a game-thread contract without tracing the queue object, its consumer, and the call path. <https://developer.apple.com/documentation/dispatch/dispatch-queue>

## 8. New exact-build direct-caller evidence tool

Added \`Tools/trace_minecraft_direct_callers.py\` (commits \`2c9009bce92846b85f670015d4860b4c312a459c\` and \`58d3236565df26afe3ef271aa602f491bf18b8af\`). It uses Capstone plus \`LC_FUNCTION_STARTS\` to enumerate direct ARM64 \`BL\` callers of selected VAs and emit their full bounded caller-function instruction windows, including register read/write annotations.

From the repository root on the user's a-Shell environment, the next read-only pass is:

\`\`\`sh
python3 Tools/trace_minecraft_direct_callers.py \\
  "$IPA" \\
  --target-va 0x10fbc1418 \\
  --target-va 0x10001e628 \\
  --target-va 0x10001e668 \\
  --target-va 0x10001e374 \\
  --target-va 0x10001e2c8 \\
  --target-va 0x10001d5dc \\
  --max-instructions 2048 \\
  > BeMod_Deep_Analysis_11_direct_callers.json
\`\`\`

The first target is the already-resolved \`_dispatch_async\` stub. The others are the reported main-thread enqueue, queue accessor, \`startApp\`, \`shutdownApp\`, and borrowed game getter. This tool intentionally finds only direct \`BL\` references; it will not find \`objc_msgSend\`, \`BLR\`, vtable dispatch, or indirect queue consumers. A zero result is not proof of no caller. The output is intended to identify exact caller functions for the next disassembly pass, not to authorize hooks.

## 9. Remaining gates before adapter implementation

1. Resolve all direct \`_dispatch_async\` callsites and trace the queue argument and block/context capture; identify the actual consumer and callback execution thread.
2. Resolve the Objective-C/virtual dispatch paths that reach the enqueue helper and the \`drawFrame\` implementation; recover the exact per-entity draw call and its inputs/outputs.
3. Prove game/world/entity object lifetime and teardown synchronization across \`shutdownApp\`, \`.cxx_destruct\`, and world replacement.
4. Resolve the registry lock/adapter callback reentrancy contract described above.
5. Only then write a concrete 1.26.71.01 adapter with the exact fingerprint and reviewed evidence bundle. Do not fill evidence IDs with placeholders or enable guessed offsets.
6. Add a per-entity pre-draw capability distinct from frame-level Render notification before connecting Entity Culling. The existing distance policy is not a renderer integration.
7. Complete all source-side integration checks before any Cargo verification or XCFramework generation is allowed.

The new Python analysis helper was committed but not executed here. No tests, syntax checks, builds, Cargo commands, CI, XCFramework generation, IPA packaging/signing, installation, or device validation were performed.


## 10. Adapter registry callback-lock hardening

The registry's former external-call-under-lock pattern was replaced with:
- A short-held `NSCondition` state lock and a separate lifecycle transition lock.
- In-flight adapter-operation leases for handler registration and player/world/entity snapshot reads.
- Lifecycle transitions that mark the adapter unavailable, wait for already-started leases to finish, then invoke adapter-owned `activate`/`deactivate` outside the state lock.
- Capability reads also use an in-flight lease, so adapter-provided properties are not evaluated while holding the state lock.
- A new regression test simulates handler registration waiting for a callback on another thread, where that callback re-enters the registry for a player snapshot. This previously could deadlock; the test asserts that registration completes without the wait timing out.

Engineering commits:
- `ccebad38084d49f8c23af85e0f9d471349ea2bcb`: release adapter state lock around adapter-owned calls and add in-flight operation leases.
- `9047e41499b12b31a10bd6c6317081666a70cd63`: protect capability reads with a lease.
- `c8ba229b0920c825ea950e2bb558dc5351fb25c2`: add the cross-thread callback lock-inversion regression test.

This removes the registry's state-lock inversion risk; it does not prove the Minecraft adapter's callback ordering or teardown behavior. A concrete adapter must still implement `deactivate` so no callback can use destroyed game state after it returns, and its evidence bundle must establish that behavior.


## 9. Source follow-up: registry lock audit correction (2026-12-30)

A direct read of the current `BeModGameAdapterRegistry.swift` supersedes the concern in section 7 that adapter methods are called while holding the registry state lock:

- `condition` protects registry state and in-flight lease accounting. It is released before `adapter.activate()`, `adapter.deactivate()`, `adapter.setTickHandler`, `adapter.setRenderFrameHandler`, snapshot reads, and `adapter.capabilities` access.
- `withActiveAdapter` increments `inFlightAdapterOperations`, releases `condition`, calls the adapter, then decrements and broadcasts in a defer. Lifecycle transitions set `isTransitioning`, stop admitting new leases, and wait for existing leases to drain before adapter teardown.
- `transitionLock` is held across lifecycle transitions and the adapter's `activate/deactivate` calls. This is distinct from holding the state lock; it serializes lifecycle changes. Do not describe this as the prior state-lock defect.
- `BeModGameAdapterRegistryTests.testHandlerRegistrationDoesNotHoldRegistryLockAcrossAdapterCallbackWait` specifically exercises a cross-queue registry read while a handler setter is active. The test exists but remains unexecuted under the build/test freeze.

The remaining review item is narrower: the adapter contract explicitly forbids blocking/reentrant game callbacks and requires teardown to wait for callbacks, but it does not separately document whether adapter lifecycle methods (`activate/deactivate`) may synchronously wait for callbacks that attempt registry lifecycle transitions. Before admitting a real adapter, document and verify that lifecycle-method rule, or redesign lifecycle transitions around a nonblocking state machine. No concrete adapter is currently admitted, and the exact-build Tick/Render/thread/lifetime evidence remains unresolved.

Dispatcher source review also confirms: callbacks copy bounded snapshots; guest WASM calls are serialized on the dedicated worker queue; deactivation invalidates the generation, clears pending snapshots, and unregisters handlers; `stopAllAfterPendingEvents` queues runtime teardown behind prior worker work. This is source-level ordering only, not proof of the future native adapter's callback-drain implementation.

No source code, tests, build scripts, or workflows were changed in this follow-up. No tests/build/CI/Cargo/XCFramework/IPA/device validation was run.


## 10. Release engineering and version-identity hardening (2026-12-30)

### Confirmed pipeline shape
- `tools/prepare_minecraft_ipa_dual.py` is the actual separate-output Minecraft IPA packager. It preserves the input IPA, embeds Bootstrap + ModMenu + optional native MOD frameworks, patches the main executable load command, writes the dependency-first load-order resource, reopens the output, and performs structural checks. It does not sign or install.
- `.github/workflows/build-hello-mod.yml` builds framework ZIPs and a packaging-input bundle; it does not itself create the Minecraft IPA. `.github/workflows/one-shot-ipa-validation.yml` creates a Bootstrap diagnostic app/IPA, not the user's Minecraft IPA. Keep these artifacts and purposes distinct in release planning.
- Runtime fingerprinting hashes the actual running executable and records Mach-O UUID/architecture metadata. However, prior to this change, the separately supplied `BeModMinecraftVersion` could disagree with the source IPA's actual version metadata; `BeModHostRuntimeComposition` accepted it and passed it into package compatibility checks.

### Fix applied
- `tools/prepare_minecraft_ipa_dual.py`: added `validate_minecraft_version_metadata`; when `--minecraft-version` is supplied, it must exactly match source `CFBundleShortVersionString` or `CFBundleVersion`. Omission remains allowed and intentionally leaves game version metadata unset.
- `Sources/BedrockModCore/BeModHostRuntimeComposition.swift`: added `minecraftVersionFingerprintMismatch`; composition now requires its compatibility version to equal the computed fingerprint's short or build version.
- Added `tools/tests/test_prepare_minecraft_ipa_dual.py` for short/build-version acceptance, mismatch rejection, and omitted version; added `Tests/BedrockModCoreTests/BeModHostRuntimeCompositionTests.swift` for mismatch rejection; added Python unittest discovery to `build-hello-mod.yml`.
- Source commits on `feature/bemod-foundation-integration-20261230`: composition `f1d1023`, packager `4a0ac56`, workflow `2fcbcf0`, Python tests `3bd3dd7`, Swift test `2e90210`.

### Remaining release blockers
- The version check above is a source hardening fix, not validation of the actual IPA. Python and Swift tests remain unexecuted under the user's freeze.
- The packager's structural output check does not prove dyld load success, valid final signing, app identity upgrade compatibility, Keychain/Xbox behavior, or runtime callback execution.
- Need static review of packager edge cases (Mach-O header slack/signature handling, framework platform/dependency metadata, archive metadata preservation), plus complete build-workflow input graph.
- Need the IPA-side pthread/start routine -> update/onTick trace, frame method implementations, and game pointer publication/lifetime proof before implementing a game adapter.

No tests/build/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation was run.


## 11. Focused pthread_create analysis path (2026-12-30)

To avoid repeating a full IPA report and sending huge instruction dumps, added a dependency-free analyzer and a focused runner mode:
- `Tools/find_macho_import_callers.py` resolves a named import through `LC_SYMTAB`, `LC_DYSYMTAB`, `S_SYMBOL_STUBS`, and the indirect-symbol table; scans direct `BL` callers; resolves the containing function using `LC_FUNCTION_STARTS`; emits bounded caller windows; and conservatively traces the AArch64 x2 third-argument setup.
- `Tools/run_ipa_one_shot_report.py --only-pthread-create` refreshes only the two required analyzer dependencies, runs only the targeted import/caller scan, and writes a short README plus JSON windows/ZIP. The full inventory mode remains available.
- Added usage instructions in `docs/ONE_SHOT_IPA_ANALYSIS.md`; pinned runner download commit: `4c2ef569b7259c745384bf1e82fd609662628b31`. The runner refreshes its helper dependencies from immutable commit `0e42f66ce1df53f9b58560e2f282cfcf61a4cc2b`.
- Tool source commits: `56cea10` (initial), `af253c3` (section offsets), `53dd121` (literal loads), `4082d7a` (register-write tracking), `0e42f66` (NUL string parsing). Runner commits: `8812840`, `d8fee55`, `e4669e6`, `972ceed`, `4c2ef56`; usage docs `476e058`, `f682262`.
- Output intentionally labels x2 provenance as a candidate and states limitations: direct BL only, no wrappers/tail branches, no proof of runtime thread or hook safety.

This replaces a large manual search loop with one targeted command. The analyzer was reviewed statically only; no script, test, build, CI, Cargo, XCFramework, IPA, signing, install, or device validation was executed.


## 12. Continued source-only audit — lifecycle and release hardening (2026-12-31)

### Lifecycle changes

- The ModMenu now begins WASM suspension on `UIApplication.willResignActiveNotification`, rather than waiting until `didEnterBackgroundNotification`. This starts guest teardown earlier in the app transition. This remains a source-only change; iOS scheduling and completion behavior are not device-verified.
- The adapter registry's transition gate now uses nonblocking `NSRecursiveLock.try()` acquisition. Cross-thread lifecycle reentry during adapter-owned `activate/deactivate` can no longer wait indefinitely on a transition lock held by the adapter call it is waiting for.
- `deactivate()` now reports whether it completed. Host suspension retries adapter teardown asynchronously when another transition is in progress, and only queues WASM stop after adapter teardown succeeds. The dispatcher invalidates its event generation immediately before this retry path, so late callback deliveries are rejected.
- Added a cross-thread activation-reentry regression test. Tests are authored only; none were executed.

### Packager archive and Mach-O hardening

- Added a 50,000-entry limit for each source IPA/framework ZIP.
- Source IPA, Bootstrap/ModMenu framework ZIPs, and native MOD framework ZIPs now reject exact duplicates, case-insensitive path collisions, special file types, and file/directory prefix conflicts. Framework destination checks also reject case-folded collisions and parent-file blockers.
- The packager now parses `LC_ID_DYLIB` and requires the expected `@rpath/<Framework>/<Executable>` install name for Bootstrap, ModMenu, and each native MOD framework. ModMenu still must link to the exact Bootstrap install name and include `@loader_path/..`.
- Native MOD framework validation now uses the same archive path checks and rejects encrypted Mach-O images before embedding.
- Added Python regression cases for ZIP entry limits, path collisions, special file types, file-as-parent paths, and Mach-O install-name parsing. These tests have not been run.

### Static cross-checks completed

- The Bootstrap Xcode target statically declares `LD_DYLIB_INSTALL_NAME = @rpath/$(PRODUCT_NAME).framework/$(EXECUTABLE_NAME)`, arm64-capable iOS framework output, and iOS 15 minimum deployment target.
- The framework workflow statically sets the ModMenu install name, `@loader_path/..` run path, and links the device-arm64 WASM static library into the IPA-embeddable ModMenu binary. The workflow builds the Rust XCFramework before the Swift package/manual framework composition.
- Mods/Settings source paths were traced: package import previews permissions and requires explicit consent; package enablement is persisted for next launch; disabling an active package stops it; permission revocation persists the revoked grant and disablement before guest teardown; package removal/update use the shared transaction coordinator; data packages are stored but explicitly not applied to Minecraft. Settings reports runtime status and keeps Minecraft Game API unavailable without a verified adapter.
- The source packager preserves the source IPA, writes to a same-filesystem temporary archive, verifies the output ZIP and embedded framework presence/linkage, then publishes with a no-overwrite hard link. It prints that signing is required; it does not sign or install.

### Remaining blockers and validation state

- The exact-build pthread start routine, Tick/Render implementation/callers, game-pointer publication, and engine callback thread/lifetime are still unproven. No adapter is registered; game APIs remain fail-closed.
- The new cross-thread registry behavior and asynchronous host-suspension retry have not been executed. The app lifecycle and real adapter callback-drain behavior still require later runtime/device validation.
- Framework load-command and packaging checks are stronger, but the actual XCFramework, final dynamic loader behavior, code signatures, Team ID, SideStore install, and world-preservation workflow remain unverified.
- No tests, syntax checks, build, CI, Cargo, XCFramework generation, IPA packaging/signing, install, or device validation were run. Phase 4 remains open; no final Minecraft IPA exists.

Engineering commits on `feature/bemod-foundation-integration-20261230`:
- Early app-suspension notification: `714bb97b89446f17284e4194a8830fce49a1b3a4`
- Nonblocking adapter transition gate: `05261ee9be8f4f26ba780278e4c22f78c6154afe`
- Cross-thread lifecycle regression test: `1ae9aef74125cee4f8aad3420fb4064dda0d5f7f`
- Test error-capture correction: `6e6ad92c33d6c34a4825b2992592ff88d1d0eb01`
- Explicit deactivation completion result: `f8cb64925b30abe1bd21e19b33e3964957dc6979`
- Retry host teardown after concurrent transitions: `dba966d081fdad6cd42fa15955f74f0a6553ec5e`
- ZIP path/entry hardening: `1d69b2703dbeb5aeb1c365ae99f587f47d1fb962`
- ZIP regression tests: `94bdc5ede75a7a27ff008c40296dfd7d2bfc99b7`
- unittest.mock import: `2f1a8511ba4b1db313a69033ce0ed6c3a0f40d96`
- Framework Mach-O install-name validation: `4c78efc55db1055eac6436e9a1c995f538cb94ed`
- Mach-O NUL-terminator correction: `429c01e17f781c43e080e4479cb625be222f6d9d`
- Mach-O parser tests: `cd0a63718355b2b9c956c87fa8c2f9529e82d167`
- Test fixture correction: `fb9cdd39aafcd75bd9b5382ad307a026fc69c9d3`


### Follow-up: deactivation retry contract

- Added a second regression case proving a cross-thread `deactivate()` attempted during adapter activation returns `false` promptly instead of blocking the activation callback; the host can then retry after the transition releases.
- Updated the public adapter contract: lifecycle methods must not synchronously wait for work that reenters registry lifecycle APIs. Concurrent transitions are rejected rather than blocking on adapter-owned code.
- These are source/test changes only; neither test has been run.
- Commits: test `673af07e66d3add396325a1d566661ee5a578695`; contract clarification `acda1db36a111925f531cf6ac4d0957e3c678900`.


### Follow-up: device-platform and deployment-target validation

- Framework Mach-O inspection now reads `LC_BUILD_VERSION`, legacy `LC_VERSION_MIN_IPHONEOS`, and legacy iOS Simulator metadata. Bootstrap, ModMenu, and native MOD framework binaries must explicitly identify the iOS device platform (platform 2); arm64 simulator-only binaries are rejected.
- Native MOD framework `MinimumOSVersion` is now mandatory, syntax-bounded, limited to three numeric components, and checked against the target iOS 27.2.1 ceiling, matching Bootstrap/ModMenu validation.
- Added Python test cases for iOS device versus simulator platform, missing platform metadata, valid/missing/malformed/newer minimum OS values. Tests are not run.
- Commits: platform parser/guard `bbd12ab7c4599e36704431de5aa952c07754e1e3`; platform tests `36889bb076f3664db9dc725e80816b5bd9cd0c37`; native MOD minimum OS `7dff62ad3638e2e294cac8666847a61c3affdab5`; tests `073bd8ed5aa9e0550cafb50bc9cb4041d50d1828`; bounded version parsing `7985001633f56e34cc796ff4aa6a37baf7a2fdcc`; malformed component test `692209f5be7f0c88358dff5e5529c8ddbea29a43`.


## 13. Critical release blocker — original Minecraft app identity and side-by-side install

### Finding

- The current IPA packager requires the source app's `CFBundleIdentifier` to equal `com.mojang.minecraftpe` and leaves that identifier unchanged in the output Info.plist.
- `BeModHostGameFingerprintProvider` also rejects any main bundle identifier other than `com.mojang.minecraftpe`; `BeModHostRuntimeComposition` independently requires the same value in the exact-build fingerprint.
- Apple documents that a bundle ID uniquely identifies a single app throughout the system. Therefore, an output IPA retaining `com.mojang.minecraftpe` cannot be installed alongside the original Minecraft app as a second independently identified app. It will be treated as the same app identity; do not install it over the user's original app under the current release plan.
- This conflicts with the P0 requirement to preserve the original Minecraft installation and worlds. The fact that the IPA is a separate file or has a different filename does not make it a separate installed app.

### Decision — release remains blocked

Do not sign/install the current same-bundle-ID output on the user's device. Before any device release, choose and prove one of these paths:
1. A separate BeMod bundle identifier, with the host fingerprint model separating the original Minecraft executable identity from the BeMod app container identity; verify provisioning, application-identifier, keychain groups, App Groups, URL schemes/deep links, Microsoft/Xbox login, app data paths, and world import/export/restore.
2. An explicitly approved replacement workflow only if the user changes the P0 requirement and a complete world/app backup and restore path is demonstrated first. This is not currently authorized.

Changing only `CFBundleIdentifier` in Info.plist is not accepted as a solution. It may affect entitlements, signing/provisioning, keychain access, URL callbacks, and Minecraft authentication. The original IPA's actual entitlement and URL-scheme metadata must be inspected before selecting the separate-ID route.

### Read-only inspection helper added

- Added `Tools/summarize_ipa_identity.py`, which streams the IPA's main executable from ZIP, reads its Mach-O code-signature range without extracting the 312 MB executable, and prints one compact JSON line.
- The report includes original bundle ID/version, URL schemes, queried schemes, provisioning-profile presence, CodeDirectory identifier/Team ID, and selected entitlements including application identifier, keychain groups, App Groups, and Game Center.
- Added `Tools/tests/test_summarize_ipa_identity.py` for synthetic IPA and signature metadata. Both script and tests are source-only and have not been run.
- Once needed, the user can run this single compact command in a-Shell after downloading the helper:
  `python3 summarize_ipa_identity.py "Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa"`
  It does not emit the full executable, binary, or large JSON report.
- Commits: helper `d456324a5e3f4a5990da881c6b38371421296468`; bounded output `0609261d22eaeb3aeee545a54a9e9e26cb7ee3b2`; synthetic tests `f930952aaaf198d9c23e3a27626c79d33d8a5d2c`; executable-path guard `b172e55bfdc19e5b23a32772167ebe73cf34509d`.

Apple reference: https://developer.apple.com/help/glossary/bundle-id/ — a bundle ID uniquely identifies one app throughout the system.

### Updated phase disposition

Phase 4 cannot exit while this P0 identity conflict is unresolved. No signing, install, or device validation is authorized. Preserve the original Minecraft app and IPA.


### Test-discovery path correction

- Moved the new identity-summary tests from `Tools/tests` into the repository's existing `tools/tests` directory so the existing Python unittest discovery command will include them. The test imports the helper from the case-sensitive `Tools/` directory.
- No test or syntax check was run.
- Commits: remove misplaced test `0da9a56d1c0e05461b88b83957f0444e399a7c6f`; add test at discovered path `7c5b51a083334c7f9930503fd158e1d99ca12ec7`.


## 14. Exact-build fingerprint caveat after packaging and signing

- The packager may insert `LC_LOAD_DYLIB` for Bootstrap into the Minecraft main executable. That changes the executable bytes and its full-file SHA-256 relative to the pristine source IPA.
- The later authorized signing step rewrites the Mach-O embedded code-signature blob, changing the executable's full-file SHA-256 again. Therefore the pristine source SHA-256 cannot be compared directly with the running signed executable's full-file SHA-256 as though they were identical.
- `BeModHostGameFingerprintProvider` currently hashes the complete running executable. `BeModHostRuntimeComposition` records that runtime fingerprint; it does not currently prove equivalence to the pristine source binary. The adapter registry's default evidence verifier remains deny-all and no game adapter is registered, so Tick/Render/game APIs remain unavailable.
- Before enabling any game adapter, define and test a signature-independent identity that binds the original Minecraft build to the exact BeMod patch transformation (e.g. original source hash + UUID/version + normalized executable/load-command identity). Do not weaken the exact-build gate or accept version-only matching.
- This does not block WASM-only package execution, but it is a Phase 1/2 blocker for game APIs and must be included in final release documentation.


### Install-risk warning added to packaging surfaces

- The generated packaging-input README now warns that the current output retains `com.mojang.minecraftpe`, must not be signed/installed while original-app preservation is required, and lacks a verified separate-ID/authentication/data-migration path.
- The packager's final output now prints `SOURCE_IPA=UNCHANGED`, the preserved bundle ID, and an explicit `INSTALL_WARNING` that the output cannot coexist with the original and may replace/update it.
- Commits: workflow README `280b5a5bc2fc22c6839693600c9bbe3fb676caed`; packager warning `9e5691b7d458da9ce1a3223dc70c1971dc700a82`.
