# BeMod IPA release roadmap

Date: 2026-12-30 (JST)
Implementation branch: `feature/bemod-foundation-integration-20261230`
Target: Minecraft Bedrock iOS 1.26.71.01, arm64
Target executable UUID: `2420A368-8C38-342D-BB29-73DDDF3B0D73`
Target executable SHA-256: `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`

## Release objective

Produce one reproducible, separately output IPA containing the Bootstrap, built-in Mod Menu (Mods + Settings), BedrockModCore, and linked Wasmi runtime. Preserve the original Minecraft IPA and existing test IPAs. The release must fail closed on unknown Minecraft builds and must not advertise game capabilities that have no verified implementation.

This is a dependency-ordered plan, not a promise that every desired gameplay feature will exist in the first IPA. The first release target is a stable loader/runtime and truthful capability reporting. Tick/render/player/world/entity features are included only if their evidence and implementation gates pass.

## Hard stop rule

The user has explicitly frozen all builds and validation until every identified source-side blocker is resolved and source review is complete. Until the **Phase 4 static-audit exit criteria** are met and documented, do not run:
- Swift/C/C++/Rust compilation, `swift test`, `cargo build/test`, Xcode builds, or local build scripts;
- GitHub Actions/CI;
- XCFramework generation;
- IPA assembly, patching, signing, installation, or on-device validation.

Static source inspection, documentation, repository edits, and read-only analysis are allowed. Once Phase 4 is demonstrably complete, Phase 5 validation/build is authorized without another approval request. Phase 6 device release follows Phase 5. This authorization does not permit deleting/overwriting the App Store Minecraft app or its data.

## Phase 0 — Freeze scope and inventory

**Goal:** one authoritative checklist, no duplicate investigations.

Tasks:
1. Inventory current branch, build scripts/workflows, framework link graph, packaging scripts, existing tests, and device-verified milestones.
2. Mark every item as `implemented-source-only`, `static-evidence-confirmed`, `test-defined-not-run`, `device-confirmed`, or `blocked`.
3. Freeze first-IPA scope: Bootstrap + built-in Mods/Settings + package/runtime management + linked WASM runtime + exact-build fail-closed adapter boundary.
4. Keep F3, entity culling, FPS hooks, gameplay/write APIs, and schematic features as capability-gated follow-on work unless safely proven and implemented before release.

**Exit:** no unknown build/package path or duplicated source investigation; all release blockers have owners and evidence requirements.

## Phase 1 — Close Minecraft binary evidence

**Goal:** establish safe integration points for this exact executable without guessing.

Tasks in priority order:
1. Locate actual `pthread_create` callsites and trace the third argument to the platform-thread start routine.
2. Trace the start routine into `MinecraftGame::update`, `_update`, and `onTick`; record exact function ranges, callers, register/data flow, and thread identity evidence.
3. Locate implementations and callers of `startFrame`, `updateGraphics`, and `endFrame`; prove render-thread identity and callback ordering.
4. Find the store/publication of `self+0x10` (`_minecraftGame`) and the exact lifecycle boundary where the owned game pointer becomes valid.
5. Trace shutdown invalidation and prove callback quiescence/lifetime. Define a reversible install/uninstall strategy and reentrancy rules.
6. Produce a machine-readable evidence manifest tied to UUID + executable hash, with confirmed facts separated from hypotheses.

Already established and must not be re-investigated without contradictory evidence:
- `startApp` call at `0x10001e3fc` is an `AppPlatform_apple` vtable dispatch at byte offset `+0xf8`, not a MinecraftGame Tick/Render call.
- `getMinecraftGame` reads a borrowed pointer at `self+0x10`; it does not transfer ownership.
- `shutdownApp` clears owner fields; raw game pointers must not outlive the lifecycle lease.
- `drawFrame` drains `mMainQueue`, but this alone does not prove game-thread identity or render-context safety.
- Strings naming Tick/Render methods are not implementation addresses.
- No real Tick/Render/player/world/entity hook is currently established.

**Exit:** exact thread, lifecycle, callback, object lifetime, and rollback contracts are proven for each capability to be enabled. If a capability cannot be proven, leave it disabled and continue with non-game-specific release work.

## Phase 2 — Finish host/runtime integration

**Goal:** make the app-side foundation complete without inventing engine access.

Tasks:
1. Audit the host composition root and idempotent bootstrap/foreground/background/shutdown/recovery paths.
2. Close adapter registry lifecycle and callback-drain contracts, including lock ordering, transition serialization, partial registration rollback, and teardown races.
3. Audit dispatcher generation invalidation, event coalescing, worker queue ordering, guest cancellation, and stop-all behavior.
4. Complete Wasmi 2.0.6 iOS arm64 + simulator XCFramework reproducibility and link it into the actual embedded ModMenu framework.
5. Ensure runtime unavailable/failed states are visible and never appear as running.
6. Verify package enable/disable, permission revoke, update, uninstall, crash recovery, and quarantine all stop guest execution safely.
7. Ensure no raw Minecraft pointers cross into Swift/WASM; expose only bounded copied snapshots through explicitly authorized capabilities.

**Exit:** complete source-level ownership, error, resource, and shutdown paths; no unresolved lifecycle blocker.

## Phase 3 — Finish product surface and package flow

**Goal:** first IPA is usable and honest even with no game hooks.

Tasks:
1. Confirm built-in Mod Menu is always embedded and provides Mods and Settings navigation.
2. Ensure Settings shows Minecraft fingerprint, adapter status, runtime availability, permissions, resource limits, logs, and recovery state.
3. Complete safe package import/update/rollback/uninstall and clear compatibility/error messages.
4. Confirm package validation rejects path traversal, malformed manifests, digest mismatch, unsupported ABI, and resource-limit violations.
5. Finalize SDK/ABI documentation and a minimal logging-only WASM sample. Do not expose unimplemented game imports.
6. Confirm first-run, empty state, disabled runtime, unsupported build, and failed MOD UI paths.

**Exit:** the first IPA can be used to manage the built-in host and supported MOD packages without falsely claiming gameplay integration.

## Phase 4 — Static release audit

**Goal:** close all known source and packaging blockers before any executable validation.

Checklist:
- Every workflow input/path/module source exists and matches the intended framework composition.
- Pinned Rust toolchain, Wasmi version, Cargo.lock, C ABI header, target triples, and link flags agree.
- Framework identifiers, executable names, install names, dependencies, rpaths, minimum OS, arm64 slices, and load order agree.
- IPA packager preserves source IPA, uses a separate output, and has path traversal / duplicate / symlink / archive-size defenses.
- Mach-O encryption, load commands, bundle metadata, framework placement, signature order, and entitlement assumptions are documented.
- The exact Minecraft fingerprint gate rejects any non-matching executable.
- All source files are reviewed for lifecycle races, unbounded work, accidental network/filesystem access, and unsafe raw pointer exposure.
- Tests are reviewed for meaningful coverage and known gaps; do not claim tests passed because they merely exist.
- Build/sign/install strategy and rollback/data-preservation risks are documented.

**Exit:** written audit says no known source-side blocker remains. Only then is Phase 5 authorized.

## Phase 5 — One deliberate validation/build pass

**Goal:** minimize expensive CI and avoid repeated diagnostic IPAs.

Run in dependency order, preferably one consolidated CI batch:
1. Swift source tests and static tooling checks.
2. Pinned Rust locked build and runtime ABI checks.
3. iOS arm64 and simulator XCFramework generation and slice inspection.
4. Build Bootstrap and IPA-embeddable ModMenu/Core with WASM linked.
5. Build a separate unsigned output IPA from a preserved copy of the original Minecraft IPA.
6. Run read-only IPA inspection: archive integrity, framework placement, Mach-O slices, load commands, rpaths, UUID/hash gate, bundle metadata, signatures/entitlements, and load order.
7. If a source/build defect appears, return to source phase, record it, fix it, and repeat only the affected validation before the final consolidated pass.

Do not sign or install automatically as part of CI. Signing identity is user-controlled and should be handled as a separate, explicit stage.

## Phase 6 — Device release gate

**Goal:** install safely and verify the actual product.

Before removing/replacing any installed Minecraft app:
1. Preserve the original IPA and all existing test IPAs.
2. Export/backup important Minecraft worlds and prove they can be restored. If backup cannot be confirmed, do not delete the original app.
3. Confirm bundle ID, application identifier, Team ID, entitlements, Keychain behavior, and SideStore signing compatibility.
4. Produce a signed copy as a separate artifact; never overwrite the source IPA.
5. Install and verify in stages: app launch; Bootstrap load; built-in Mod Menu; Mods/Settings; runtime availability; logging-only WASM sample; package import/enable/disable/recovery.
6. Verify Xbox/Microsoft sign-in separately; do not promise it from structural IPA validation.
7. Record crashes, logs, performance, memory, and battery behavior. Only mark capabilities device-confirmed after observing their actual behavior.

**Exit:** one reproducible IPA artifact, verified launch and supported features, documented limitations, and preserved recovery path.

## Phase 7 — Post-release capabilities

After the first stable IPA:
1. Add Tick callback only after Phase 1 proves its exact contract.
2. Add read-only player/world/entity snapshots individually, each with permissions, generation checks, bounds, and tests.
3. Build F3 overlay on verified telemetry.
4. Add entity culling only after safe render-thread integration and reversible draw suppression are proven.
5. Add FPS optimizations only with measurement and rollback.
6. Consider gameplay/write APIs and schematic placement only after read/write safety, multiplayer implications, and compatibility are established.

## Current next action

Continue source-only release-blocker removal in this order: (a) C — verify the integrated WASM XCFramework workflow, framework dependency/load graph, packager output checks, and signing assumptions; (b) B — close registry, dispatcher, Bootstrap, foreground/background, and callback-quiescence contracts; (c) D — trace every Mods/Settings action through package storage and runtime lifecycle; (d) A — continue the exact-build pthread/start-routine, Tick/Render, and game-pointer publication evidence using bounded analysis. Reconcile all workstreams into Phase 4. Keep outputs narrow (function ranges, 20–40 instruction windows, caller/callee, register dataflow, confidence labels); avoid broad disassembly dumps. Do not execute validation/build work until Phase 4 exits.

## Progress ledger

| Phase | Status | Notes |
|---|---|---|
| 0 Inventory | In progress | Core foundation and workflow paths inspected; consolidated inventory still required. |
| 1 Binary evidence | Blocked / in progress | Platform vtable correction and lifecycle/queue facts recorded; game thread and Tick/Render remain unresolved. |
| 2 Host/runtime | In progress | Registry and dispatcher source reviewed; lifecycle-method contract and native callback drain remain to close; WASM build not run. |
| 3 Product/package | In progress | Built-in menu and package/runtime wiring exist in source; exact release readiness remains under review. |
| 4 Static audit | Not started | Depends on phases 0–3. |
| 5 Build/validation | Frozen | Explicitly prohibited until Phase 4 exit. |
| 6 Device release | Frozen | Requires Phase 5 and world-data/signing safety checks. |
| 7 Post-release APIs | Deferred | Feature gated on exact adapter evidence. |

## Related records
- `docs/BEMOD_FOUNDATION_COMPLETION_PLAN.md`
- `docs/MINECRAFT_1_26_71_BINARY_EVIDENCE.md`
- `Docs/analysis/2026-12-30-parallel-runtime-game-integration-audit.md`
- `docs/ON_DEVICE_IPA_PIPELINE.md`


## Parallel execution policy and first hardening fix (2026-12-30)

To reduce idle time, phases 0–4 are executed as independent source-only workstreams wherever dependencies permit:
- **A — Exact IPA evidence:** pthread/start routine, Tick/Render call graph, game pointer publication and shutdown lifetime.
- **B — Host lifecycle:** registry transition contract, dispatcher shutdown ordering, bootstrap/menu activation and foreground/background recovery.
- **C — Release engineering:** XCFramework inputs, framework composition, IPA packager invariants, signing/load-order assumptions.
- **D — Product surface:** Mods/Settings, package import/update/recovery, runtime availability and capability honesty.

Each workstream reports only concrete findings and blockers; fixes are made in the same workstream when their contract is sufficiently established. Cross-cutting changes are then reconciled before Phase 4. No workstream may trigger build/test/CI/Cargo/XCFramework/IPA/device validation while the freeze remains active.

### Version identity hardening completed in source
- The IPA packager now rejects an explicit `--minecraft-version` unless it exactly matches either `CFBundleShortVersionString` or `CFBundleVersion` in the source Minecraft IPA.
- `BeModHostRuntimeComposition` now rejects a game version that does not match either version field in the independently computed executable fingerprint. This prevents a caller-supplied version from labelling a different executable for MOD compatibility checks.
- Added Python unit coverage for accepted short/build versions, mismatched version rejection, and omitted version; added a Swift composition mismatch test; added the Python unit-test command to the existing source validation workflow.
- These tests are authored but intentionally not executed under the user's build/test freeze.

### Parallel-work status
- A: still blocked on IPA static evidence for pthread start routine and Tick/Render implementation.
- B: registry state lock is released around adapter calls; remaining contract review is lifecycle-method reentrancy and native callback quiescence.
- C: an actual separate-output IPA packager exists at `tools/prepare_minecraft_ipa_dual.py`; `one-shot-ipa-validation.yml` creates a diagnostic-only IPA, while `build-hello-mod.yml` produces framework ZIPs and packaging inputs. Do not confuse either workflow artifact with the final Minecraft IPA. The packager runs separately against the user's clean IPA and produces an unsigned IPA for authorized signing.
- D: the embedded menu is loaded by Bootstrap on the main queue; runtime startup is gated on linked WASM and explicit game version metadata; no exact-build game adapter is currently enabled.


### Phase 1 efficiency improvement — focused pthread trace
The first static-analysis pass no longer needs the full one-shot report. `Tools/run_ipa_one_shot_report.py --only-pthread-create` refreshes only the targeted helper dependencies and emits bounded `_pthread_create` caller windows plus x2 start-routine provenance candidates. Usage and the pinned a-Shell download command are in `docs/ONE_SHOT_IPA_ANALYSIS.md`. Next: use the short summary to select the exact start routine, then inspect only that function and its callers for update/onTick; parallel workstreams B/C/D continue independently.


### Low-memory analysis output (2026-12-30)
- The user's a-Shell process crashed after a one-line Python command loaded the full `callers_23a7c_deep.json` with `json.load`. The precise crash cause is unconfirmed; avoid repeating that full-file load or large JSON post-processing on-device.
- Added `--summary-only` to `Tools/find_macho_import_callers.py` (commit `71f0db2fe236cbae1572cf474b1980e1320979e4`). It emits only import stub metadata, callsite/caller ranges, and conservative x2 provenance; it omits instruction windows to reduce output volume.
- Next targeted pass should invoke this helper directly against the IPA, capped to 12 callsites and a small instruction context. Do not rerun the full one-shot report or rebuild the giant report JSON.
- This is a source/tooling change only; no tests, build, CI, Cargo, XCFramework, IPA packaging/signing, install, or device validation was run.


### Daily close — 2026-12-30
- User's a-Shell crashed again after the same large-JSON post-processing command was pasted/executed. Exact cause is unknown; full-file json.load and expanded output are plausible resource risks, not confirmed root cause.
- Nine reported BLR sites in three functions are retained in the project memo. They are indirect dispatch sites only and do not prove pthread start routine, Tick/Render, or safe hook points.
- The compact --summary-only helper was committed, but there is no evidence the user ran it. Do not mark the focused pthread pass complete.
- No IPA deliverable was produced today. No tests/build/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation was run.
- Next session: statically verify compact helper and dependency path; provide one clearly differentiated low-output command only if needed; continue independent source audits of lifecycle/reentrancy, packaging, and Mods/Settings. Maintain explicit no-build/no-test freeze until all known blockers and source audit exit criteria are resolved.


## Next-session execution plan — 2026-12-31 (source-only until release gate)

The next session prioritizes closing the path to a real Minecraft IPA, not generating another diagnostic artifact.

### Fresh static findings from 2026-12-30 repository review
- `.github/workflows/one-shot-ipa-validation.yml` creates a standalone Bootstrap diagnostic app/IPA. It is not a Minecraft IPA and must never be reported as the release artifact.
- `.github/workflows/build-hello-mod.yml` builds/uploads Bootstrap, ModMenu, and HelloMod framework ZIPs plus a packaging-input bundle. Its README instructs a separate packaging step using the user's clean Minecraft IPA; the workflow output itself is not the final Minecraft IPA.
- `tools/prepare_minecraft_ipa_dual.py` is the separate-output unsigned Minecraft IPA packager. It requires both Bootstrap and ModMenu framework ZIPs, validates the ModMenu->Bootstrap dependency, checks the source IPA version metadata, and writes a new output path. Signing and SideStore/device verification remain separate gates.
- `BedrockBootstrap.xcodeproj/project.pbxproj` defines only the Bootstrap C framework target. ModMenu/Core/WASM are composed by the separate workflow script, so the final link/load graph must be audited across both paths, not inferred from the Xcode project alone.
- `ModMenuView.swift` contains Mods and Settings sections and package-management UI. Its Settings source explicitly reports WASM runtime, Minecraft Game API, and external package execution as unavailable in the relevant status path. The release must not imply those capabilities are active until composition and runtime wiring prove otherwise.
- Current branch tip at review: `6a4699aa450fb49552e86bf6b64558127a1638c3`. This was a read-only source review; no workflow was run.

### Work order
1. **C — Release pipeline:** statically trace the framework ZIP production, artifact contents/provenance, packaging-input bundle, packager CLI arguments, framework load commands/rpaths, and exact output checks. Resolve any mismatch in source before validation.
2. **B — Runtime lifecycle:** complete the registry lifecycle-method reentrancy contract, dispatcher callback drain, Bootstrap/menu idempotence, and foreground/background/shutdown ordering. Keep game adapter disabled without exact binary evidence.
3. **D — Product surface:** map every Mods/Settings action to its real host callback. Mark unavailable features explicitly; verify import, enable-next-launch, permission revoke, update/rollback, uninstall, and recovery paths from source.
4. **A — Binary evidence:** statically verify the compact pthread helper and dependency versions; if device analysis is still required, use one bounded output file and a tiny summary command, never full-JSON post-processing. Then trace only the candidate start routine and its callers.
5. Reconcile A–D into a Phase 4 static audit. Do not authorize Phase 5 until all source-side blockers are closed and the user freeze exit criteria are met.

### IPA deliverable definition
A deliverable means a newly assembled Minecraft IPA based on the preserved clean source IPA, containing the verified Bootstrap + built-in ModMenu/Core + linked WASM runtime composition, with exact-build fail-closed behavior. A framework ZIP, packaging-input ZIP, diagnostic IPA, unsigned intermediate, or source commit alone is not the final signed/device-verified deliverable. Report each stage truthfully.

### No-build rule unchanged
No compile/test/CI/Cargo/XCFramework/IPA assembly/sign/install/device validation during this source-only phase. After Phase 4 exit, perform one consolidated validation/build pass, create a separate unsigned IPA, then proceed to authorized signing and staged device release checks. Preserve original IPA and world data throughout.


## Additional product workstream — Bedrock voice chat interoperability (requested 2026-12-30)

### Reference target
- User supplied Modrinth artifact: Simple Voice Chat Fabric `2.6.28+26.4.1`, project `9eGKb6K1`, version `yAnufIxa`, targeting Java Edition 26.4.1 / Fabric. Modrinth marks this artifact Beta and All Rights Reserved. Reference: https://modrinth.com/project/9eGKb6K1/version/yAnufIxa
- The project's documented feature set includes push-to-talk, voice activation, proximity audio, groups, Opus, RNNoise, 3D audio, individual volume, and AES encryption. Its normal server transport uses UDP port 24454 by default. Reference: https://github.com/MINEZ/SimpleVoiceChat and https://dev.modrepo.de/minecraft/voicechat/faq
- Official FAQ says the existing mod does not support Bedrock Edition. Therefore this is a new Bedrock/iOS client implementation, not a Fabric JAR conversion. The supplied version is ARR; do not copy/decompile/repackage its implementation. Investigate documented interoperability/protocol surface and licensing boundaries; if protocol details are not publicly sufficient or permission is needed, use a separately designed BeMod voice service rather than claiming wire compatibility.

### Intended product target (confirm with user)
Default working assumption: a Bedrock player running BeMod on iPhone can join a Java server running Simple Voice Chat and speak with Java players using that server's voice-chat service. If the user instead wants only Bedrock-to-Bedrock voice chat, that is a different and simpler server-integration target.

### Work breakdown
1. Inspect the exact supplied artifact metadata and public docs; establish license/protocol constraints before implementation.
2. Define a BeMod native voice subsystem boundary. Microphone capture, audio session, UDP networking, codec, encryption, and output mixing must be native host services with explicit iOS permissions/lifecycle; do not expose unrestricted audio/network primitives to arbitrary WASM packages.
3. Design capability-gated MOD API: mic permission, push-to-talk/voice activation, mute/deafen, input/output device controls, player identity mapping, positional snapshots, proximity attenuation, groups, and per-player volume. Do not promise features before server protocol and engine identity data are proven.
4. Investigate interoperability handshake, authentication, encryption/key exchange, packet framing, Opus settings, keepalive, player/session mapping, and server-side requirements. Default Simple Voice Chat UDP port is 24454 but server configuration can change it.
5. Implement a minimal vertical slice first: permission + mic loopback test + bounded native audio pipeline; then server handshake and one-to-one voice; then proximity; then groups and UI.
6. Add Settings UI for mic/network status and a dedicated voice overlay/menu integrated into built-in Mod Menu; include privacy indicators and immediate mute/stop on background, disconnect, permission revoke, or shutdown.
7. Test cross-client compatibility only after the current BeMod release build freeze is legitimately lifted. Voice-chat development must not bypass the existing no-build/no-test rule.

### Safety and acceptance requirements
- No microphone capture before explicit OS permission and visible user activation; clear recording/transmission indicator, mute/deafen, and stop on app background or permission revocation.
- Never log or persist raw voice packets, audio samples, encryption keys, or private group credentials.
- Bound packet sizes, queues, jitter buffers, decode work, and network retries; reject malformed packets and rate-limit peers.
- No raw Minecraft pointers cross into the audio/network subsystem; use copied, generation-checked player position/identity snapshots only.
- First milestone is architecture/protocol feasibility and a native local loopback proof design; do not block the first stable BeMod IPA on an unverified Java interoperability claim. Track as a separate feature milestone unless user explicitly reprioritizes.


# BeMod master product roadmap — user-confirmed north star (2026-12-30)

This section is the controlling product-level direction for all subsequent work. It resolves prioritization and prevents analysis from becoming an end in itself.

## 1. Unchanging end goal

Deliver a real, independently installable BeMod IPA for Minecraft Bedrock on the user's iPhone 16e / iOS 27, based on the exact supported Minecraft build, that launches the game safely and provides a usable MOD platform. The deliverable is not a report, source commit, diagnostic app, framework archive, sample-only proof, or an unsigned packaging input.

The product is intended to grow beyond the user's personal setup: other players should eventually be able to install BeMod, discover/import/manage compatible MODs, and creators should be able to build and distribute MODs through a documented SDK/API. Beginner-friendly setup and honest compatibility information are product requirements.

## 2. Product priorities (strict order)

**P0 — Protect the user's game and data**
- Keep the original Minecraft IPA and app/data intact.
- Never overwrite the original IPA or silently replace the App Store Minecraft installation.
- Before any potentially destructive app replacement, export important worlds and prove a restore path. If this cannot be demonstrated, stop before destructive steps.
- Keep a separate BeMod IPA and separate diagnostic/test artifacts.

**P1 — Ship the first real BeMod IPA**
- Bootstrap loads reliably into the target Minecraft build.
- Built-in Mod Menu is always included; it is not an optional download.
- The menu has left navigation for Mods and Settings.
- The actual embedded composition includes the intended BedrockModCore and Wasmi runtime, not merely framework ZIPs that happen to exist.
- The exact executable fingerprint is checked and unknown/mismatched builds fail closed.
- The app reports truthful capability/runtime status; no feature is advertised as active unless the implementation is actually connected.
- A supported minimal MOD can be imported, inspected, enabled/disabled, and safely recovered/uninstalled. If execution is not yet enabled, UI must state this plainly rather than simulate success.

**P2 — Make the MOD platform genuinely useful**
- Complete secure package lifecycle: import, manifest/schema validation, digest/integrity checks, compatibility checks, enable/disable, next-launch activation where appropriate, update, rollback, uninstall, quarantine, and crash recovery.
- Provide a stable, versioned MOD SDK/API and a minimal working sample.
- Use capability grants and bounded resources. No arbitrary raw process memory, unrestricted filesystem/network, or unbounded guest execution.
- Settings should expose build fingerprint, loader/adapter/runtime status, permissions, resource budgets, logs/diagnostics, and recovery controls.

**P3 — Enable verified in-game capabilities**
- Add game APIs only after the exact binary evidence and lifecycle/thread safety contracts are proven.
- Prioritize read-only telemetry and safe callbacks before mutation APIs.
- Desired features include a Java Edition-style F3/debug overlay, entity culling, FPS/performance improvements, and broader MOD functionality.
- Each feature is independently gated, measured, reversible, and documented. No guessed Tick/Render hooks or unsupported claims.

**P4 — Add Java Simple Voice Chat interoperability**
- Confirmed user target: an iPhone Bedrock player using BeMod joins a Java server running Simple Voice Chat and speaks directly with Java Edition players.
- This is a separate Bedrock/iOS implementation. Do not run, convert, copy, decompile, or repackage the Fabric JAR.
- First establish whether the public protocol and licensing permit genuine wire interoperability. If not, clearly offer a separate BeMod voice service rather than falsely claiming Simple Voice Chat compatibility.
- Voice is a separate workstream and must not delay P1 first-IPA delivery unless the user explicitly changes priorities.

## 3. First-IPA scope and explicit non-goals

First IPA includes: safe bootstrap, built-in Mods/Settings UI, accurate runtime and compatibility status, package-management foundation, exact-build fail-closed behavior, and only those MOD execution capabilities that have been source-audited and then validated.

First IPA does not automatically promise: live Tick/Render callbacks, player/world/entity APIs, F3 telemetry, entity draw suppression, FPS hooks, gameplay writes, Java MOD binary compatibility, or Simple Voice Chat interoperability. These are follow-on deliverables with their own evidence and acceptance gates.

## 4. Execution phases and exit gates

### Phase A — Establish one source of truth
- Keep the active implementation branch and this roadmap aligned with the project memo.
- Inventory source, workflows, scripts, framework products, dependencies, tests, and device-confirmed results.
- Label every claim: source-present, static-evidence-confirmed, test-authored-not-run, test-passed, device-confirmed, or blocked.
- Eliminate duplicate investigations and retain exact evidence references.

Exit: every first-IPA component has an owner, source path, dependency path, acceptance criterion, and status.

### Phase B — Prove exact-build integration evidence
- Work only against the recorded Minecraft 1.26.71.01 arm64 executable fingerprint.
- Trace pthread_create callsites and the actual start-routine argument to its function body and callers.
- Prove update/onTick and frame function implementations/callers, thread identity, ordering, and safe callback boundaries.
- Trace game-object publication, ownership, shutdown invalidation, callback quiescence, and rollback.
- Maintain a machine-readable evidence ledger distinguishing facts from hypotheses.
- Use bounded analysis output; do not repeat the full-JSON a-Shell workflow that previously crashed.

Exit: each enabled game capability has exact function evidence, thread/lifetime contract, and rollback strategy. Otherwise leave that capability disabled; do not hold the loader-only IPA hostage to speculative hooks.

### Phase C — Close native host/runtime safety
- Audit bootstrap idempotence across launch, foreground/background, disconnect, failure, and shutdown.
- Specify adapter registry transition/reentrancy rules, lock ordering, in-flight leases, callback drain, and partial registration rollback.
- Verify dispatcher generation invalidation, queue bounds/order, cancellation, and guest stop semantics.
- Confirm WASM target/dependency/link configuration and native ABI contract from source.
- Keep raw engine pointers inside the native adapter; expose only copied, bounded, generation-checked snapshots to guest code.
- Ensure all failure paths release resources and cannot leave a MOD running after disable, revoke, crash, or shutdown.

Exit: no unresolved source-level ownership, reentrancy, teardown, or resource-lifetime blocker.

### Phase D — Complete product and package flows
- Trace every Mods/Settings control to a real host action and persistent state transition.
- Validate manifest schema, package identity/version, digest, supported ABI/build, path traversal, symlinks, archive expansion limits, duplicate entries, and malformed input handling.
- Define import preview, permission prompts, enable/disable semantics, update/rollback, uninstall, quarantine, and recovery behavior.
- Ensure UI communicates unsupported build, missing runtime, denied permission, invalid package, and execution failure honestly.
- Document SDK/API, compatibility policy, permissions, limits, and sample MOD.

Exit: every visible action is implemented or explicitly disabled; no decorative/nonfunctional controls are presented as working.

### Phase E — Release engineering and static audit (the build freeze gate)
- Audit every workflow artifact and provenance chain; distinguish diagnostic IPA, framework ZIPs, packaging-input bundle, unsigned Minecraft IPA, and final signed/device-verified IPA.
- Audit all framework identifiers, install names, load commands, rpaths, architecture slices, minimum OS, dependency order, and actual embedded link graph.
- Audit packager input/output separation, archive safety, metadata/fingerprint checks, signature assumptions, and output verification.
- Review source for races, unsafe pointers, unbounded work, hidden network/filesystem access, privacy leaks, and missing rollback.
- Review tests for meaningful coverage and list gaps without executing them during the freeze.
- Reconcile A–D findings into a signed-off static audit report.

**Hard freeze:** Until Phase E exit criteria are genuinely met, do not compile, run tests, run CI/GitHub Actions, run Cargo, generate XCFrameworks, assemble/patch/sign an IPA, install it, or validate on device. Source inspection, source edits, documentation, and read-only analysis are allowed. The user's previous authorization is conditional on the audit exit, not a general permission to build early.

Exit: a written audit identifies no known source-side blocker. Only then proceed automatically to Phase F; do not ask for redundant permission.

### Phase F — One consolidated validation and build pass
- Run the relevant source tests and static checks in a deliberate dependency order.
- Build the pinned Rust/WASM runtime for required iOS device and simulator targets; inspect slices and ABI.
- Build the Bootstrap and actual IPA-embeddable ModMenu/Core composition.
- Assemble a separate unsigned Minecraft IPA from a preserved clean source IPA.
- Inspect archive integrity, executable/framework placement, architecture, load commands/rpaths, exact fingerprint, metadata, signing/entitlements assumptions, and load order.
- If a defect appears, return to source work, document and fix it, then rerun only affected checks before a final consolidated pass.
- Do not confuse a successful diagnostic build with a Minecraft IPA.

Exit: a structurally verified separate Minecraft IPA exists and its exact contents and limitations are recorded.

### Phase G — Signing, installation, and real device acceptance
- Preserve original IPA, original app data, and all existing test artifacts.
- Prove world backup and restore before any destructive action.
- Verify bundle/application identifiers, Team ID, entitlements, signing, SideStore compatibility, and data-container behavior.
- Sign a separate artifact; never replace the source IPA.
- Stage verification: launch; bootstrap; built-in menu; Mods/Settings; runtime; minimal supported MOD; import/disable/recovery; stability and resource use.
- Confirm account sign-in separately; do not infer it from IPA structure.
- Mark a feature device-confirmed only after observing it on the actual device.

Exit: the user has a working, installable BeMod IPA, a documented recovery path, and an honest feature matrix.

### Phase H — Grow the MOD ecosystem
- Add verified Tick and read-only player/world/entity APIs one at a time.
- Implement F3-like diagnostics using proven telemetry.
- Implement entity culling only with safe render-thread integration and reversible draw suppression.
- Measure FPS, memory, startup, battery, and I/O before/after each optimization.
- Expand SDK, examples, package distribution, compatibility metadata, and beginner-friendly onboarding.
- Add write/gameplay APIs only after permission, multiplayer, and safety implications are understood.

Exit: third-party creators can build and distribute supported MODs against a stable documented API.

### Separate voice-chat track (runs as architecture/source research only until build freeze lifts)
1. Confirm Java-server cross-play target and inspect public protocol documentation, server requirements, and licensing boundaries.
2. Specify native iOS audio session, microphone permission, UDP transport, codec, encryption, jitter buffer, mixing, and lifecycle.
3. Expose narrowly scoped capability-gated voice APIs; never give arbitrary WASM MODs unrestricted microphone or network access.
4. Implement permission + local loopback design first, then protocol handshake and one-to-one audio, then proximity, groups, per-player volume, push-to-talk/voice activation, and UI.
5. Require clear recording/transmission indicators, mute/deafen, stop on background/disconnect/permission revoke/shutdown, bounded packet/queue/CPU budgets, and no audio/key logging.
6. Run cross-client interoperability tests only after the global build freeze is lifted and protocol feasibility/licensing is resolved.

## 5. Work-management rules that prevent drift
- Every work session starts by reading this roadmap and the latest memo, checking the current branch tip, and selecting the next task that removes a release blocker.
- Work in parallel only where tasks are genuinely independent (binary evidence, lifecycle, release engineering, product surface); reconcile dependencies before Phase E.
- Prefer one narrow question and one bounded analysis output over broad disassembly or repeated commands.
- Never ask the user to repeat evidence already present in the project record. Do not ask them to run commands that have already failed; simplify and verify the alternative first.
- Keep a durable record of what changed, what was only inspected, what was not run, what remains blocked, and the exact next action.
- Do not claim a feature, test, build, IPA, or device result that has not actually been demonstrated.
- At every decision point ask: “Does this move us closer to a safe, usable, separately installable BeMod IPA?” If not, defer it.

## 6. Current baseline and next concrete actions (2026-12-30 close)
- Confirmed Minecraft target: Bedrock iOS 1.26.71.01, arm64; UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73`; SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`.
- Confirmed: shutdown clears game owner fields; drawFrame drains the main queue; neither proves Tick/Render thread safety.
- Confirmed: diagnostic workflow IPA is not the final Minecraft IPA; framework ZIPs and packaging inputs are not the final IPA; a separate packager exists.
- Confirmed: Mods/Settings UI exists in source, but relevant runtime/game API/package execution status is explicitly unavailable in current source paths.
- Not confirmed: pthread start routine, Tick/Render implementation/callers, game pointer publication, final link/load graph, complete package execution path.
- No final Minecraft IPA has been produced. No tests/build/CI/Cargo/XCFramework/package/sign/install/device validation has been run in the current frozen source-only phase.
- Next session: begin with release-engineering dependency/artifact trace, then lifecycle contracts and product-action wiring; verify compact pthread helper statically and use only a bounded summary if user-side analysis is essential. Continue to reconcile all workstreams toward Phase E, not broad exploratory analysis.

## 7. User-confirmed Simple Voice Chat target
The user explicitly confirmed: “Java版のSimple Voice Chatを導入しているJavaサーバーに、BeModを導入したiPhoneのBedrock版Minecraftから参加して、Java版プレイヤーと直接ボイスチャットできるようにする.” Treat this as confirmed scope, not an open assumption. Keep protocol/licensing feasibility as a technical gate, and keep this feature behind first-IPA delivery in priority.


## Source-only audit session — 2026-12-31

Session baseline:
- Branch: `feature/bemod-foundation-integration-20261230`
- Latest source commit at session close: `d2545a69d7a599758497460e93c96135eb2d3ea5`
- Work performed was repository inspection and source/document edits only. No build, compile, tests, CI, Cargo, XCFramework generation, IPA packaging/signing, install, or device validation was run.

### Release pipeline blocker found and corrected in source

Finding:
- The repository tree contains no committed `Runtime/BeModWasmRuntime/dist/BeModWasmRuntime.xcframework`.
- `build-hello-mod.yml` required that XCFramework at `Runtime/BeModWasmRuntime/dist` before it could compile BedrockModCore/ModMenu with `BEMOD_WASM_RUNTIME_LINKED`.
- The separate `build-wasm-runtime.yml` workflow generated and uploaded the XCFramework as an Actions artifact, but `build-hello-mod.yml` neither downloaded that artifact nor generated the XCFramework itself. Therefore a clean checkout could not satisfy the ModMenu build step from the documented pipeline.

Source correction:
- Added a pinned Rust 1.86.0 toolchain installation and iOS arm64 + simulator target installation to `build-hello-mod.yml`.
- The workflow now runs the repository's `build-xcframework.sh` before `swift package resolve`, then checks the XCFramework plist, both static-library slices, and both public headers.
- This is a workflow source correction only. It has not been executed; Cargo lock reproducibility and actual link compatibility remain unverified until the freeze is lifted.
- Increased the combined build job timeout from 30 to 45 minutes to accommodate the additional two-target Rust build and framework steps. Commit: `b3cb7c3eaa9aedacf905962a3ae3cadeff32b713`.
- Workflow integration commit: `2edbf29bc2eab1746d91d5dc23612bff0e9a7944`.

### IPA packager dependency-resolution hardening

Finding:
- The ModMenu framework links `@rpath/BedrockBootstrap.framework/BedrockBootstrap`.
- The framework build command sets `@loader_path/..` so dyld can resolve the Bootstrap framework from the app's `Frameworks` directory.
- The packager previously checked the Bootstrap install name but did not reject a ModMenu binary missing the matching run path. Such a malformed framework could pass packaging preflight and fail at load time.

Source correction:
- Added `validate_modmenu_linkage` to require both the Bootstrap install name and `@loader_path/..`.
- The same validation runs against the extracted framework before assembly and against the embedded ModMenu executable in the completed output.
- Added unit cases for valid linkage, missing Bootstrap dependency, and missing run path.
- Commits: packager `73b1436e52e7136d798768eb2e8efb8d25fb5646`; tests `ba40207ce802cc3265e1a6e4adb38c4dcb596b88`.
- Tests were authored but not run.

### Adapter registry lifecycle reentrancy hardening

Finding:
- The registry uses a recursive transition lock to serialize adapter lifecycle changes. Without an explicit guard, an adapter's `activate`/ `deactivate` implementation could recursively request another transition while the outer transition was in progress.
- An adapter method invoked under an in-flight lease could also synchronously call registry deactivation; the registry would wait for the lease that the current thread itself was holding.

Source correction:
- Added an explicit `transitionInProgress` rejection for nested register/activate operations and a safe no-op for nested deactivation. Documented the adapter-side no-reentry contract in the public protocol comment.
- Added a thread-local adapter-operation marker around adapter capability and leased adapter method calls. Registry lifecycle entry points reject same-thread lifecycle reentry from those adapter operations rather than self-waiting.
- Added tests for nested activation/deactivation during adapter activation and for a lifecycle request from within a leased adapter method.
- Commits: registry `7c0493a6d4904ff1da3faf0a2813f2379fa5d9b8`, follow-up lease guard `c6a849fff9b07987935943f9b6980d60d78cc65e`, protocol contract comment `d2545a69d7a599758497460e93c96135eb2d3ea5`; tests `a7954671387261e2f7a6b8a884137f6eefe7a48b` and `19c2b875eecebe620c3c1936127cc6fec4e02d76`.
- Tests were authored but not run. Cross-thread callback quiescence and adapter teardown behavior still require further source review and later runtime validation.

### Settings capability-reporting correction

Finding:
- Settings hardcoded WASM runtime and external package execution as unavailable, despite the host already passing a runtime status message from the startup path and source-level WASM package coordinator integration.
- That could show stale/incorrect capability status once a linked runtime is included.

Source correction:
- Settings now displays the current runtime status message, states that Minecraft Game API remains unavailable until an exact-build adapter is verified, and explains that WASM packages require the linked runtime while native MODs must be embedded in the IPA.
- Commit: `4cf3d69ac458d9353a96c81d3cc44c02cf64e4c3`.
- UI behavior remains source-only and unverified on device.

### Remaining release blockers and next order

1. Continue release engineering: inspect full framework dependency/load graph, IPA output validation, code-signing assumptions, and clean-input preservation. Confirm all framework and workflow paths agree after the new XCFramework step.
2. Continue lifecycle review: verify registry transition/lease behavior, dispatcher queue drain, Bootstrap idempotence, foreground/background, startup recovery, and callback quiescence as one end-to-end contract.
3. Continue product-surface review: trace every Mods/Settings action to package store/runtime callbacks, verify import/enable-next-launch/update/rollback/revoke/uninstall/recovery, and keep unsupported game APIs disabled.
4. Continue exact-build static analysis for pthread start routine, Tick/Render implementation/callers, and game-pointer publication. Reuse the nine existing BLR observations; do not ask the user to repeat the large JSON extraction. If device-side evidence is still necessary, use the compact helper and a bounded output only.
5. Reconcile workstreams and complete Phase 4 static audit. Only then may Phase 5 validation/build begin.

The hard freeze is unchanged. No tests, build, CI, Cargo, XCFramework, IPA assembly/signing/install, or device validation has been performed in this session. No final Minecraft IPA exists yet.
