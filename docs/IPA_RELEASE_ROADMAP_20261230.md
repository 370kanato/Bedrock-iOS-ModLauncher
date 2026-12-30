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
| 2 Host/runtime | In progress | Registry lock/teardown and dispatcher ordering reviewed; failed native enable now invokes disable-before-unload. Native callback failure-path coverage and final quiescence review remain; WASM build not run. |
| 3 Product/package | In progress | Built-in menu and package/runtime wiring exist in source; Mods/Settings action audit and release identity/auth gate remain open. |
| 4 Static audit | In progress / OPEN | Packager loop and registry lock defects fixed; framework/workflow link checks reviewed; native enable rollback hardened. Final cross-file audit, callback failure coverage definition, identity/auth decision, and signed-output identity binding remain unresolved. |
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

### Reference target and verified constraints

- User supplied Modrinth artifact: Simple Voice Chat Fabric `2.6.28+26.4.1`, project `9eGKb6K1`, version `yAnufIxa`, targeting Java Edition 26.4.1 / Fabric. Modrinth marks this artifact Beta and All Rights Reserved. Do not copy, decompile, repackage, or port its implementation.
- Official Simple Voice Chat FAQ says the product itself does not support Bedrock Edition and is not supported on custom clients. It also says the server is not a standalone voice relay: it relies on Minecraft server/player context. Do not claim that an ordinary BeMod client can connect directly to the stock Simple Voice Chat UDP protocol or that stock SVC officially supports Bedrock.
- A promising public-API route was found in the official SVC API docs:
  - `VoicechatServerApi.createAudioSender(VoicechatConnection)` creates an `AudioSender` that simulates a player's microphone packets without the client mod. `registerAudioSender` is explicitly for connected players without the SVC client mod; `AudioSender.send(byte[])` accepts Opus-encoded frames.
  - `PlayerAudioListener.Builder` can target a player UUID and receive `SoundPacket` callbacks. `SoundPacket` exposes sender, sequence number, category/channel, and Opus-encoded audio bytes.
  - `VoicechatConnection` exposes `setConnected`, `setDisabled`, and `setGroup` for clients without the SVC mod.
  - Official references: https://voicechat.modrepo.de/de/maxhenkel/voicechat/api/VoicechatServerApi.html ; https://voicechat.modrepo.de/de/maxhenkel/voicechat/api/audiosender/AudioSender.html ; https://voicechat.modrepo.de/de/maxhenkel/voicechat/api/audiolistener/PlayerAudioListener.Builder.html ; https://voicechat.modrepo.de/de/maxhenkel/voicechat/api/packets/SoundPacket.html
- Geyser/Floodgate expose supported server APIs to identify online Bedrock players by UUID (Floodgate `isFloodgatePlayer(UUID)`, Geyser `isBedrockPlayer(UUID)`). Official references: https://geysermc.org/wiki/floodgate/api/ ; https://geysermc.org/wiki/geyser/api/
- Proposed architecture (feasibility candidate, not yet validated): a BeMod companion plugin/mod on the Java server identifies the Geyser/Floodgate Bedrock player, obtains the corresponding SVC `VoicechatConnection`, registers an `AudioSender`, and registers a `PlayerAudioListener`. The BeMod iOS native voice client communicates with this companion through a separate authenticated BeMod transport; the server bridge uses only the documented SVC public API to relay Opus frames. This avoids implementing SVC's private/internal UDP protocol and avoids copying its ARR implementation.
- This is an additional server-side BeMod bridge component, not stock-SVC compatibility. The server operator must install/configure it and expose a separate configurable transport endpoint. SVC's default UDP 24454 is its own configurable port and must not be assumed to be the BeMod bridge port.

### Intended product target

A Bedrock player running BeMod on iPhone joins a Java server through Geyser/Floodgate and can speak with Java players using the server's Simple Voice Chat service, with a BeMod server-side bridge plugin. Java players continue using their ordinary SVC client. This is the confirmed target; Bedrock-to-Bedrock-only voice chat is not a substitute.

### Work breakdown

1. Verify exact SVC API version exposed by the supplied server artifact and pin the companion plugin against a compatible public API version. Review API and dependency licenses; do not depend on internal SVC implementation classes.
2. Build a server-side feasibility spike on Paper/Spigot first: identify a Floodgate/Geyser player, retrieve the SVC connection, set its non-mod client connection state, create/register AudioSender, and send one valid Opus frame. Confirm SVC accepts a player without the SVC client mod.
3. Register PlayerAudioListener for that same Bedrock player's UUID and confirm it receives Java players' packets, including Opus payload and sender/sequence metadata. Confirm SVC applies normal proximity, mute, group, and server-side routing semantics to the Bedrock player.
4. Define the BeMod bridge transport independently of SVC's internal UDP protocol. Prefer authenticated TLS/WebSocket or another auditable transport; include short-lived pairing tokens, replay protection, per-player authorization, bounded frame size/rate/queue, and connection expiry. The transport port is configurable and separate from SVC's default UDP port.
5. Define the pairing flow: Bedrock player joins via Geyser/Floodgate, requests a one-time pairing code through the server plugin, and enters/scans it in BeMod. Bind the authenticated bridge session to the live server player UUID; revoke on disconnect, relogin, or token expiry.
6. Implement the BeMod native iOS subsystem: AVAudioSession/mic permission, Opus encode/decode, jitter buffer, audio output/mixing, push-to-talk, mute/deafen, visible capture/transmit indicator, and stop/resume lifecycle.
7. Add proximity first; then whisper/shout, groups, per-player volume, and overlay/settings. Use SVC's public API for group/mute state where available; do not invent behavior unsupported by API.
8. Test Geyser/Floodgate variants and SVC supported server implementations. Paper is the first target; Fabric/NeoForge server support requires corresponding companion mod builds.
9. Keep this workstream separate from the first BeMod IPA and obey the global build/test freeze. No server plugin build, native audio build, or device test until Phase 4 static-audit exit and a separately planned voice validation window.

### Safety and acceptance requirements

- No microphone capture before explicit iOS permission and visible user activation; provide a persistent capture/transmit indicator, mute/deafen, and immediate stop on background, disconnect, permission revoke, or shutdown.
- Pairing codes must be one-time, short-lived, rate-limited, and bound to the live player UUID. Never trust a client-supplied player UUID without server-side pairing.
- Never log or persist raw voice packets, audio samples, encryption keys, or private group credentials.
- Bound packet sizes, frame rates, queues, jitter buffers, decode work, and network retries; reject malformed frames and rate-limit peers.
- No raw Minecraft pointers cross into the audio/network subsystem; use copied, generation-checked player identity/position snapshots.
- First milestone is server API feasibility (AudioSender and PlayerAudioListener) plus a local native audio loopback design. Do not block the first stable BeMod IPA on voice chat.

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


## Parallel source-only work session — 2026-12-31 (continued)

Latest source branch tip at close: `12d3c484cefcb80f5e9a4d62bc9e086fc4b353ef`.

### Workstream B/D — activation and runtime lifecycle race

- Found that startup reconciled package enablement under the package transaction lock but released it before creating sessions. A concurrent disable/revoke/remove could race a stale activation snapshot.
- Added `InstallableModPackageUpdateCoordinator.withActivationTransaction`. WASM startup now holds the same transaction lock from reconciliation through session creation; direct start/stop and menu revoke/remove actions use the same lock. Incoming archive import remains outside the transaction to preserve the documented lock order.
- Added a test that blocks startup's activation transaction and asserts a concurrent disable cannot complete until the transaction releases. Test authored, not run.
- Found menu callbacks captured `runtimeComposition` when the menu opened. If it was nil while fingerprinting was still running, later callbacks could retain nil and fail to stop a subsequently started MOD. Added a lock-protected composition reference, published before session startup; delayed actions now resolve the current composition when executed.
- Revoke and removal serialize runtime stop with durable package state changes. Permission revocation now persists the grant removal and next-launch disablement before guest teardown, so a failing stop hook cannot leave the permission grant active.
- Relevant commits: `3a1c42dbb9c43aeb6feeccb477b45b7dea5b4ac8`, `4c1250746bde4453b786d0676272f1bf4b817ad7`, `ae9c8fe48fb1746b339ef0f62ddcd2608686b759`, `5f6b3c563bbd355b149d547264789fc68b9cc571`, `bd93aaa18e123ffcecf2c014ddd0fbc569d3de9f`, `9f7c56e2f57f3766833efd2d5605e672f5b2441a`, `1ccfd503e8a40631f10a982ab859000302a9c14d`, `12d3c484cefcb80f5e9a4d62bc9e086fc4b353ef`.
- Remaining lifecycle caveat: thread-local reentrancy detection does not prove cross-thread synchronous reentry is impossible. Adapter contracts, dispatcher callback drain, and shutdown quiescence still require review.

### Workstream C/D — canonical Minecraft package compatibility version

- The packaging-input example previously passed `1.26.71.01` into MOD compatibility matching, while SDK templates and package target conventions use `1.26.71`.
- Host composition now validates caller metadata against the exact executable fingerprint, then canonicalizes package compatibility to `CFBundleShortVersionString`. Exact binary identity still includes `CFBundleVersion`, arm64 UUID, and executable SHA-256.
- Updated packaging example, CLI help, package architecture docs, SDK templates, and F3 sample docs. Added a Swift test for build-version input normalization. Not run.
- Commits: `1ab36c6e17d9bc87783d0c8fa26ede452dd49345`, `ce53532c2311cfbecf7a1bfd908710122b3b2c09`, `553b7a3d22725fd5a12370c4e610ab47ee37462e`, `9bd3e7f7324d2d661fdd41199a39c35b771a2161`, `3f5d811e7882321aded64467d234bbe08248e7d8`, `f760cc6abc88b9c2056337d4d244c38aecffb53a`, `7fd116630ab5237de55e50d917494d11e6151266`, `88c42fef9840a6a571c072ca2136a988310945dd`, `f53d5270feaf47979fe50ff9a87b3a4867bc9382`, `2e3caa391cda53fc18750dbe749e0c3024963402`.

### Workstream C — safe IPA output and provenance

- Packager now builds and validates the output in a temporary directory on the destination filesystem, then publishes the verified IPA using an atomic no-overwrite hard link. A validation failure no longer leaves a partial file under the final IPA name; an existing destination is never replaced.
- Added tests for successful publication and refusal to overwrite. Not run.
- Packaging-input provenance now includes the exact `prepare_minecraft_ipa_dual.py` script hash in `SHA256SUMS.txt` and `BUILD-PROVENANCE.json`; the bundle copies that exact hashed script.
- Commits: packager `fa9c43e1611b69da1abe4339d754c23c3e668690`, hard-link publication `0c46a2a2a573cb3dd5576f6936129b5d1e4f1064`, tests `5d83ce6dc266c5be1f902809d29de42f696fc61a`, provenance workflow `1d3c1088dcb04ee0dd56f26b45381be8975a5894`.

### Separate voice-chat feasibility research

- Replaced the earlier direct Simple Voice Chat UDP-client assumption. Official FAQ states stock Simple Voice Chat does not support Bedrock/custom clients and is not a standalone relay.
- Its public server API has an `AudioSender` for connected players without the SVC client mod (`createAudioSender`, `registerAudioSender`, `send(Opus bytes)`) and `PlayerAudioListener` for packets a player would receive. `SoundPacket` exposes Opus bytes and sender/sequence/channel/category. `VoicechatConnection` exposes connected/disabled/group state for clients without the mod.
- Geyser/Floodgate APIs identify online Bedrock players by UUID. Proposed feasibility path: companion BeMod Java-server plugin authenticates a Bedrock player's one-time pairing code, registers SVC AudioSender/PlayerAudioListener through the public API, and relays Opus frames to a native iOS client over a separate authenticated BeMod transport. This is a candidate architecture, not validated compatibility. The server must install/configure the bridge plugin; do not claim stock-SVC-only support.
- Voice remains separate from the first IPA and remains under the global build/test freeze. Research references and implementation stages are in the voice-chat section above.

### Validation state and next action

- No build, compile, test, CI, Cargo, XCFramework generation, IPA packaging/signing, installation, or device validation was run in this session. Added tests are source only. No final Minecraft IPA exists.
- Continue Phase 4 source audit: complete framework load/dependency graph and signing assumptions; review adapter cross-thread reentrancy, dispatcher callback drain, Bootstrap lifecycle and app suspension; trace all Mods/Settings actions; then continue bounded pthread/Tick/Render/game-pointer evidence. Do not start Phase 5 until all Phase 4 exit criteria are genuinely met.


## Parallel source-only continuation — 2026-12-31 (latest closeout)

Latest source commit before this roadmap update: `fb9cdd39aafcd75bd9b5382ad307a026fc69c9d3`.

### Workstream B — lifecycle hardening

- ModMenu starts WASM suspension on `UIApplication.willResignActiveNotification` rather than after the app has entered the background.
- Registry lifecycle transitions use nonblocking transition-lock acquisition. Cross-thread lifecycle reentry during adapter-owned transition methods is rejected rather than waiting on a lock held by the adapter call.
- Registry `deactivate()` reports completion; host suspension retries asynchronously while another lifecycle transition is active, and queues WASM teardown only after adapter deactivation completes. Event generation invalidation still occurs immediately.
- Added cross-thread activation reentry coverage. Tests authored, not run.

### Workstream C — release packaging hardening

- ZIP entry count capped at 50,000 per archive. Source IPA and all framework ZIPs reject duplicate/case-folded paths, special file types, and file/directory prefix conflicts.
- Framework placement rejects case-insensitive collisions and file blockers.
- Packager parses `LC_ID_DYLIB` and validates exact expected install names for Bootstrap, ModMenu, and each embedded native MOD framework. ModMenu's Bootstrap dependency and `@loader_path/..` run path remain mandatory.
- Added source-only tests for archive defenses and Mach-O install-name parsing.
- Static project/workflow review confirms Bootstrap's configured `@rpath` install name, ModMenu's configured install name/rpath, and the device-arm64 WASM static library link path. No workflow or build was executed.

### Workstream D — product action trace

- Import path: inspect manifest and requested permissions, then require explicit consent before install/enable.
- Package enable/disable is durable and documented as next-launch selection; disabling an active package stops the current session.
- Permission revoke persists grant removal and next-launch disablement before attempting guest stop.
- Removal/update/rollback are serialized through the package transaction coordinator.
- Data-only packages are stored/validated but not applied to Minecraft.
- Settings exposes actual runtime status and continues to report Minecraft Game API unavailable without a verified exact-build adapter.

### Phase status

- Phase 0 inventory: substantially consolidated; final dependency/artifact manifest still needs reconciliation.
- Phase 1 binary evidence: **blocked/in progress**. pthread start routine, Tick/Render implementation/callers, game-pointer publication, and engine thread/lifetime proof remain unresolved. No adapter may be enabled.
- Phase 2 host/runtime: source hardening advanced; cross-thread teardown retry and native callback drain remain unexecuted/unverified.
- Phase 3 product/package: source paths reviewed and packager hardened; runtime and device behavior not validated.
- Phase 4 static audit: **OPEN**. Remaining work includes complete final link/load graph reconciliation, lifecycle/callback-drain review, and exact-build evidence disposition. No Phase 5 authorization yet.
- Phase 5–6: not started. No tests/build/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation occurred. No final Minecraft IPA exists.

### Next actions

1. Finish static audit of registry deactivation retry, dispatcher drain, and app lifecycle ordering; ensure no path can leave guest calls running after suspension.
2. Finish complete framework load-command/rpath/dependency and signing/entitlement assumptions matrix.
3. Reconcile all Mods/Settings actions and package rollback/recovery against the actual coordinator.
4. Continue bounded pthread/Tick/Render/game-pointer evidence using existing results; do not request the user's large JSON dump again.
5. Only after all Phase 4 exit criteria are documented may the single consolidated Phase 5 validation/build pass begin.


### Lifecycle follow-up
- Added regression coverage for cross-thread `deactivate()` during adapter activation: the request returns `false` without blocking; host suspension retries after the active transition completes.
- Clarified the public adapter contract: lifecycle methods must not synchronously wait for work that reenters registry lifecycle APIs. Concurrent lifecycle transitions are rejected rather than blocking on adapter-owned code.
- Commits: test `673af07e66d3add396325a1d566661ee5a578695`; contract clarification `acda1db36a111925f531cf6ac4d0957e3c678900`. Not run.


### Framework platform and deployment-target gate
- Packager now validates Mach-O platform metadata, not just arm64 architecture: Bootstrap, ModMenu, and native MOD frameworks must target iOS device platform 2; simulator-only platform 7 or missing platform metadata is rejected.
- Native MOD frameworks now require a valid bounded `MinimumOSVersion` with no more than three numeric components and no version above the target device iOS 27.2.1.
- Added source-only tests for platform parsing/rejection and deployment-target validation. Not run.
- Commits: `bbd12ab7c4599e36704431de5aa952c07754e1e3`, `36889bb076f3664db9dc725e80816b5bd9cd0c37`, `7dff62ad3638e2e294cac8666847a61c3affdab5`, `073bd8ed5aa9e0550cafb50bc9cb4041d50d1828`, `7985001633f56e34cc796ff4aa6a37baf7a2fdcc`, `692209f5be7f0c88358dff5e5529c8ddbea29a43`.


## P0 release blocker — BeMod and original Minecraft bundle identity

- Current packager requires `com.mojang.minecraftpe` and leaves that same `CFBundleIdentifier` in the output. The runtime fingerprint provider also hard-requires this bundle ID.
- Apple documents that a bundle ID uniquely identifies one app. A same-ID BeMod IPA cannot be installed side-by-side with the original Minecraft app. A separate IPA filename does not create a separate installed app.
- **Do not install the current output over the original Minecraft app.** This violates the P0 preserve-original requirement.
- Before Phase 4 exit, decide and statically audit a separate BeMod bundle ID path. It must distinguish the original Minecraft executable fingerprint from the BeMod host container ID and inspect signing/provisioning, application identifier, keychain groups, App Groups, URL schemes, Xbox/Microsoft authentication, data container, and world migration. Merely editing Info.plist is insufficient.
- Replacement is only an alternative if the user explicitly changes P0 and a complete world/app backup+restore is proven. That is not currently authorized.
- Added read-only `Tools/summarize_ipa_identity.py` and synthetic tests. It outputs a compact single-line report of bundle ID, versions, URL schemes, CodeDirectory identifier/Team ID, and selected entitlements without extracting the large executable. Not run.
- Apple reference: https://developer.apple.com/help/glossary/bundle-id/
- Commits: helper `d456324a5e3f4a5990da881c6b38371421296468`; output bound `0609261d22eaeb3aeee545a54a9e9e26cb7ee3b2`; tests `f930952aaaf198d9c23e3a27626c79d33d8a5d2c`; executable guard `b172e55bfdc19e5b23a32772167ebe73cf34509d`.
- Phase 4 remains OPEN; Phase 5/6 remain blocked. No signing/install/device validation is authorized; original IPA/app/worlds must remain untouched.


- Identity-summary tests are now under `tools/tests/test_summarize_ipa_identity.py`, matching the existing Python unittest discovery path; helper remains under `Tools/summarize_ipa_identity.py`. Source-only, not run. Commits: `0da9a56d1c0e05461b88b83957f0444e399a7c6f`, `7c5b51a083334c7f9930503fd158e1d99ca12ec7`.


### Exact-build fingerprint after injection/signing
- The packager can insert a Bootstrap `LC_LOAD_DYLIB` into the main Mach-O, changing the full executable SHA-256 from the pristine source IPA. The later SideStore signing operation rewrites the embedded signature blob and changes the full-file hash again.
- `BeModHostGameFingerprintProvider` currently hashes the entire running executable. The default evidence verifier remains deny-all and no adapter is registered, so no unsafe game API is enabled.
- Before enabling Tick/Render/game APIs, add a signature-independent identity that binds the pristine source hash and UUID/version to the exact BeMod patch transformation. Do not weaken exact-build verification or accept version-only matches.
- This is not a blocker for WASM-only package execution, but it remains a Phase 1/2 blocker for game API capabilities.


- Added explicit same-bundle-ID safety warnings to the generated packaging-input README and packager output. It now distinguishes `SOURCE_IPA=UNCHANGED` from install identity and warns not to install the output. Commits: `280b5a5bc2fc22c6839693600c9bbe3fb676caed`, `9e5691b7d458da9ce1a3223dc70c1971dc700a82`.


## Parallel static-audit continuation — 2026-12-31 (critical packaging and suspension fixes)

### Critical packager defect found and corrected
- Static inspection found that the source IPA entry loop appended each current entry back into the same `entries` array while iterating it. That makes the loop unbounded and prevents IPA assembly from reaching completion.
- Removed the self-append. The original list returned by `ZipFile.infolist()` is now treated as immutable input for the pass.
- Commit: `822c0c475b1dc903c1eb79b8340c3d52b8bdd8c8`.
- This fix is source-reviewed only; no Python test or packager execution was run under the freeze.

### Host suspension thread-safety improvement
- `BeModHostRuntimeComposition.stopForHostSuspension` previously called adapter registry deactivation inline. Registry deactivation may wait for in-flight adapter leases to drain, so doing this from `UIApplication.willResignActive` could block the main thread.
- Moved the adapter deactivation/retry chain to a utility queue after immediate dispatcher generation invalidation. Runtime stop remains queued after the adapter transition completes.
- Commit: `2a5fc4f327fc96be72aba7f57a6b86528a3a232f`.
- Source-only; no runtime test performed.

### Static release-engineering checks
- Reviewed the integrated workflow: it installs pinned Rust 1.86.0 and both iOS device/simulator targets, generates the XCFramework before Swift package resolution, checks both slices and public headers, links the runtime into the ModMenu build, and produces Bootstrap/ModMenu framework archives plus provenance and a separate packaging-input bundle.
- Confirmed the runtime include directory contains both `bemod_wasm_runtime.h` and `module.modulemap`; the generated XCFramework receives that header directory for both slices.
- The Bootstrap Xcode project builds a dynamic framework with install name `@rpath/BedrockBootstrap.framework/BedrockBootstrap`; the ModMenu workflow links it and sets `@loader_path/..`. Packager checks exact framework identifiers, executable names, install names, iOS device platform metadata, minimum OS metadata, and ModMenu's Bootstrap dependency/RPATH.
- Independent pin-format review found all direct action references pinned to full commit SHAs: build-hello-mod 6/6, build-wasm-runtime 2/2, one-shot-ipa-validation 3/3. This check does not attest the referenced commits or transitive dependencies.

### Lifecycle and product paths reviewed
- Bootstrap framework discovery uses the app's concrete `Frameworks` directory; it defers framework loading until the main queue, rejects reentrant registry mutation, uses bounded load-order input, and writes a pending-startup marker so an interrupted native-MOD startup enters safe mode on the next launch.
- Dispatcher invalidates generations, coalesces pending events per export, uses a serial worker queue, and queues `stopAll` behind previously accepted guest work. The host retries registry deactivation if a transition is temporarily unavailable.
- Mods actions persist next-launch activation, serialize package mutation/revoke/remove transactions, and stop active sessions where required. Settings continues to report Minecraft Game API unavailable without a verified exact-build adapter.
- The default game-adapter evidence verifier remains deny-all and no adapter is registered. Tick/Render/player/world/entity APIs remain disabled because the target binary's thread and pointer-publication evidence is incomplete. This is an intentional fail-closed limitation, not a first-IPA blocker for WASM-only packages.

### Phase decision
- Phase 4 remains OPEN. The ZIP iteration defect is fixed in source, and workflow pin format/load graph and several lifecycle/product paths have been reviewed, but the final cross-file static audit and a consolidated written exit decision are not complete.
- Phase 5 remains frozen. Do not run tests, builds, CI, Cargo, XCFramework generation, IPA assembly/signing, install, or device validation until Phase 4 exit criteria are fully met and documented.
- No final Minecraft IPA exists. The packaging-input ZIP and framework ZIPs remain intermediate artifacts, not the deliverable.


## Static-audit continuation — adapter lock correction and app identity gate (2026-12-31)

### Adapter registry lock defect found and corrected
- Further source review found `withActiveAdapter` reading the adapter-owned `capabilities` property while holding the registry's `NSCondition` state lock. This contradicted the registry's own lock contract and could deadlock if a computed capability getter reentered or waited for another registry operation.
- Moved the capability read inside the already-acquired in-flight lease and `withAdapterOperationContext`, after releasing the state lock. Lifecycle teardown still waits for that lease.
- Added a regression test where the capability getter waits for another thread to read active capabilities; the test is source-only and not run.
- Commits: implementation `b6c7a76a1ef29752eb80dd9c2a62fd69bedfc135`; test `6d4da4c16510fce49587561197474ba16cc6d812`.

### Bundle identity / Microsoft sign-in feasibility gate
- Apple defines a bundle ID as the unique identifier for one app; the current output keeps `com.mojang.minecraftpe`, so it cannot coexist as a second installed app under that same identifier.
- Microsoft documents the default MSAL iOS redirect URI as `msauth.<Bundle_ID>://auth`, with the corresponding scheme registered in `CFBundleURLSchemes`. HyniSign's Minecraft sideloading instructions explicitly warn that changing Minecraft's bundle ID breaks Microsoft's OAuth redirect scheme.
- Therefore, changing only `CFBundleIdentifier` to make a clone is not a safe fix. No alternate bundle ID has been implemented. Need the original IPA's actual URL-scheme and signing-entitlement summary, plus a verified auth callback compatibility path, before deciding whether a distinct app identity is viable.
- The read-only helper `Tools/summarize_ipa_identity.py` already emits a compact single-line report with URL schemes, CodeDirectory ID/Team ID, selected entitlements, and profile presence. Existing device-side reports were not shown to contain these exact values.
- P0 remains OPEN: do not install the current same-ID output over the original Minecraft app, and do not remove the original or touch its worlds. Replacement remains unauthorized unless the user explicitly changes that requirement and world backup/restore is proven.

### Current phase decision
- Phase 4 remains OPEN. The packager iteration bug and registry lock violation are corrected in source; tests have been added but not run. Workflow pins and the framework link/RPATH/device-platform checks were reviewed.
- Remaining blockers are the app-identity/authentication decision, final end-to-end callback/lifecycle contract review, and final reconciliation of the release/entitlement matrix. Tick/Render/game APIs remain fail-closed and are not a first-IPA feature.
- Phase 5 remains frozen. No tests/build/CI/Cargo/XCFramework/IPA/sign/install/device validation has run. No final Minecraft IPA exists.


### Original IPA identity report — 2026-12-31 (read-only, user device)
- The user ran `Tools/ipa_identity_report.py` against the original Minecraft 1.26.71.01 IPA. Report: bundle ID `com.mojang.minecraftpe`; executable `minecraftpe`; URL schemes `minecraft`, `ms-xal-000000004c17c01a`, and `fb221094574568058`; minimum OS 14.0; file sharing/document access enabled.
- The executable's embedded signature report contains CodeDirectory identifier `minecraftpe`, but no Team ID, XML entitlement blob, DER entitlement blob, or embedded provisioning profile. This is an observation about this supplied IPA, not proof that the installed App Store app has no platform-managed entitlements or that a re-signed build can retain them.
- The XAL redirect scheme is tied to Minecraft's XAL client ID, not visibly to the bundle ID: public Bedrock auth configuration identifies client ID `000000004c17c01a` and redirect `ms-xal-000000004c17c01a://auth`. Microsoft XAL documentation shows the general `ms-xal-<clientId>://auth` pattern. Therefore the earlier MSAL-only explanation is incomplete for Minecraft's observed scheme.
- Apple documents that when multiple apps register the same custom URL scheme, delivery target is undefined. If original Minecraft and BeMod both register this same `ms-xal` scheme, external callback routing may collide. Public SISU/XAL references describe handling the redirect in the sign-in WebView, but the exact Minecraft 1.26.71 callback path has not been proven from this IPA. Keep auth compatibility unresolved; do not assume either that changing Bundle ID breaks XAL or that sharing the XAL scheme is safe.
- Current identity gate remains OPEN. No Bundle ID or URL scheme was changed; no signing/install/device auth test was run. Do not install the same-ID IPA over original Minecraft or remove the original.
- References: Apple custom URL schemes https://developer.apple.com/documentation/xcode/defining-a-custom-url-scheme-for-your-app ; Microsoft XAL redirect pattern https://github.com/MicrosoftDocs/xbox-live-docs/blob/docs/xbox-live-docs-pr/get-started/add-signin-code/live-getting-xsapi-to-sign-in.md ; Bedrock iOS XAL client/redirect configuration https://github.com/Sandertv/gophertunnel/blob/master/minecraft/auth/xbox.go .


## 2026-12-31 native callback rollback audit
- Static review found that Bootstrap called `unload()` directly when `enable()` returned an error. That could leave partially installed resources behind if an MOD failed midway through activation.
- Updated `bi_activate_record()` to invoke `disable()` before `unload()` after any failed enable attempt. Updated the draft ABI contract to require `disable()` to be safe/idempotent after partial or failed enable.
- Source commits: Bootstrap rollback `df997bf1b9b1519197ba81452adaa060789d142a`; ABI contract `75e67181194555c906d5e0fba6170186f7aae7d9`.
- This is source-only; no test/build/CI/device execution was performed. Existing HelloMod enable path returns success and does not exercise the failure branch, so dedicated failure-path coverage remains required during the authorized Phase 5 validation.
- Exact-build post-injection/signing fingerprint mismatch remains a known open design item. The full running executable hash cannot be compared directly with the pristine IPA hash after Mach-O load-command injection and re-signing. Keep all game APIs fail-closed; do not weaken identity to version-only.
- Bundle identity decision remains unresolved. User has authorized choosing either viable installation strategy, but preservation of the original Minecraft app/worlds remains mandatory; same-ID replacement is not authorized absent a demonstrated backup/restore route.


## 2026-12-31 file-import security-scope audit
- Static UI audit found that Files document-picker URLs were passed to package inspection/import closures without explicitly acquiring their security-scoped access. On iOS this can make a valid user-selected archive unreadable once work is moved to a detached task.
- Added a scoped-access wrapper around community-store archive inspection, Files-picker MOD inspection, data-package import, and permission-approved MOD import. Each worker acquires access before touching the URL and releases it with defer; app-owned downloaded URLs continue to work when no scope is required.
- Source commit: `3f0d4e339ec718483a832fea586d336f5cb8b519`. This is a source-only correction; no test/build/CI or device validation was run. A dedicated regression test or manual iOS picker validation remains pending Phase 5/6.
- Phase 3/4 remain OPEN. Phase 5 build/test freeze is unchanged; no final IPA exists.


## 2026-12-31 consolidated lifecycle, permission, auth, and fingerprint audit (source-only)

### MOD enable / disable / remove / permission revocation
- UI enable/disable routes through an injected handler and updates the next-launch selection only after the handler succeeds. The package coordinator serializes this with startup reconciliation, update, install, and removal. Removal clears desired activation before filesystem deletion; if deletion fails, the package remains safely disabled and can be retried. When the last package for a MOD ID is removed, its stored permission grants are cleared.
- Consent import previews manifest permissions, rejects unrequested grants, stores the explicit consent set, and restores the previous grant set if installation/activation fails. The permission store is deny-by-default, validates every permission ID and MOD ID, writes atomically, and rejects symlinked store paths/corrupt data.
- **Open P1 lifecycle gap:** `revokePermissionAndDeactivate` removes the MOD from persisted next-launch activation and then revokes the grant, but its API does not receive/stop the live WASM runtime session. A currently running session may therefore remain alive until another lifecycle path stops it. For `gameSnapshotRead`, the session rechecks permission on the next snapshot update and clears the old snapshot then; this is not an immediate revocation barrier. The host integration must stop the live session and clear its snapshot before reporting revocation complete. The UI callback is injected and optional, so its concrete host wiring must also be verified. Do not mark permission revocation fully closed until this is fixed and covered.
- The UI currently performs package enable synchronously on its caller, while removal and permission revoke use detached tasks. Confirm the injected handler's I/O cost and UI-thread behavior in the final integration audit; keep blocking filesystem work off the main thread.

### Bootstrap / WASM lifecycle and recovery
- Bootstrap failed-enable rollback now calls `disable()` then `unload()`; the ABI requires disable to tolerate partial enable. Normal active teardown calls disable then unload. Dedicated tests for partial-enable failure and callback ordering are still missing/unrun.
- WASM session stop clears the game snapshot, invokes `bemod_on_stop` when safe, cancels and destroys the opaque runtime handle, then marks the isolation record stopped. The manager removes sessions from its map before stopping them. Dispatcher teardown invalidates generations, unregisters callbacks, and queues runtime stop behind already-accepted guest work. Host suspension performs potentially waiting adapter deactivation on a utility queue, not the main thread.
- **Open validation items:** prove concurrent stop/invoke and callback-setter partial-failure behavior; prove adapter deactivation retry cannot spin forever or lose completion; verify repeated foreground/background and termination sequences; add explicit MOD enable/disable/remove/revoke race and recovery tests. No tests have been run under the freeze.

### Minecraft identity and authentication
- Supplied original IPA facts: bundle ID `com.mojang.minecraftpe`, executable `minecraftpe`, short version `1.26.71`, build `1.26.71.01`, URL schemes `minecraft`, `ms-xal-000000004c17c01a`, and `fb221094574568058`. The observed Xbox callback is XAL-style, not the generic MSAL `msauth.<Bundle_ID>` pattern. Public XAL config maps client ID `000000004c17c01a` to `ms-xal-000000004c17c01a://auth`.
- The packager currently preserves `com.mojang.minecraftpe`. Same bundle ID cannot coexist as a separate installed app, so installing that IPA would replace/update the original. A different bundle ID may allow side-by-side installation but XAL URL-scheme routing can collide if both apps register the same custom scheme; exact 1.26.71 callback path is unproven. The original input IPA lacks an embedded provisioning profile/Team ID/entitlements blob; this is not proof about the installed App Store app's platform-managed entitlements. No safe identity strategy is proven yet.
- Keep original app/worlds untouched. No plist identity, XAL scheme, or entitlement changes are authorized by the user's general permission to choose a viable approach. Require a proven backup/restore path and a verified auth callback design before any same-ID replacement or distinct-ID signing/install test.

### Post-signing exact-build fingerprint
- Current host fingerprint provider hashes the complete running Mach-O executable and records UUID/version/architecture. This cannot equal the pristine source IPA hash after BeMod inserts `LC_LOAD_DYLIB` and SideStore regenerates the code signature. Direct equality would fail closed even for the intended BeMod build.
- Do not weaken the gate to version-only or UUID-only. Proposed design to validate before implementation: packaging emits a canonical patched-Mach-O identity manifest containing the pristine input SHA-256, original arm64 UUID/version tuple, expected BeMod load-command/install-name/RPATH patch description, and a signature-independent canonical digest. Runtime recomputes a canonical digest after strict Mach-O parsing, excluding only the code-signature payload and normalizing only signature-offset/size fields that are legitimately rewritten by signing; it must still validate the exact injected load command and reject all unexpected command/segment changes. Bind the manifest to the built BeMod payload and verify it through an integrity mechanism that survives authorized SideStore signing. This design needs a threat review and test vectors for pristine, expected patched, re-signed, and tampered binaries before enabling any game API.
- Until implemented and proven, the adapter evidence verifier remains deny-all and no game adapter is registered. Tick/Render/player/world/entity APIs remain unavailable; WASM-only package functionality may proceed without weakening identity.

### Phase decision
- This audit closes several source-understanding questions but discovers the live permission-revocation gap and confirms the post-sign fingerprint/auth identity designs remain unresolved. Phase 4 is still OPEN; Phase 5 build/test freeze remains unchanged. No test/build/CI/Cargo/XCFramework/IPA/sign/install/device validation has been run; no final IPA exists.


## 2026-12-31 noon release gate update

- See `Docs/analysis/2026-12-31-noon-release-audit.md` for the current source-only audit, XAL evidence, canonical fingerprint design, UI changes, and noon execution schedule.
- A deterministic manager stop/in-flight-export regression test was added but remains unexecuted. Native MOD selection and startup recovery file writes were moved off the UI thread; compiler validation remains pending.
- XAL coexistence is still a hard blocker: the existing `ms-xal-000000004c17c01a` callback scheme is tied to the observed XAL client ID, and Apple documents duplicate custom-scheme routing as undefined. Do not change identity or install over the original without a verified callback and backup/restore path.
- Post-signing identity requires a canonical patched-Mach-O digest plus an authenticated provenance manifest. Exact signature normalization must be confirmed against a real pre-sign / SideStore-signed pair; no such pair is available under the current build/sign freeze.
- Phase 4 remains OPEN. Phase 5 remains frozen. No final IPA exists; preserve the original Minecraft app and worlds.


## Fingerprint implementation follow-up — 2026-12-31
- Added v1 canonical patched-Mach-O digest generation in the IPA packager and runtime verification through the Info.plist value `BeModCanonicalExecutableSHA256`.
- Added Python and Swift synthetic tests for signing-size normalization and executable-byte tampering. Tests remain unexecuted under the freeze.
- The v1 profile excludes the signature blob, normalizes LC_CODE_SIGNATURE dataoff/datasize and __LINKEDIT filesize, and preserves __LINKEDIT vmsize and all other bytes. It requires exactly one signature blob at EOF and one __LINKEDIT segment ending at EOF.
- **Not release-proven:** an actual SideStore-signed BeMod executable must be compared with the pre-sign patched executable to verify that no additional fields/bytes change. Keep the adapter evidence verifier deny-all until this comparison and tests pass.
- Added event-dispatcher regression coverage for permission deny + in-flight guest tick + stop barrier + no later tick delivery. It mirrors the production ordering but does not yet cover the complete package coordinator; test remains unexecuted.
- Mod Menu native selection and startup-recovery callbacks are now backgrounded and Sendable through the view/controller boundary.
- XAL still blocks safe coexistence: the observed client-specific callback scheme is shared by original Minecraft and would be shared by a distinct-ID BeMod unless a different authorized XAL client/redirect route or internal callback path is proven.


## Package recovery and lifecycle follow-up — 2026-12-31
- Package update journal recovery moved to a utility task; runtime startup waits for successful recovery and foreground state.
- Package mutation callbacks are withheld until recovery succeeds. Permission revocation remains available.
- Startup recovery prunes permission grants not requested by any installed package version, covering the crash window between consent persistence and journal creation. Regression test added but unexecuted.
- Repeated app-suspension notifications are coalesced and stale completions ignored.
- The remaining Phase 4 blockers are still the actual SideStore signed-binary fingerprint comparison, XAL callback/coexistence proof, compiler/test execution after freeze exit, and full package coordinator integration coverage.


## 08:15 JST execution update
- Permission-revocation event test now covers the real coordinator path; stop/start race regression test added.
- Stop/revoke tears down live sessions even when persistence paths fail, with direct permission/activation fallback. Host suspension drains event queue and stops under the activation transaction lock; retry uses exponential backoff.
- Successful package update stops the previous live session while preserving the new next-launch selection.
- Activation controller store access is serialized; archive cleanup moved off main thread.
- Canonical fingerprint hashing is now streaming/bounded-memory and runtime requires exact Bootstrap dependency + Frameworks RPATH. Synthetic tests cover signature changes, code tampering, and linkedit vmsize integrity.
- Still blocked from release sign-off by the real SideStore signed-binary comparison and XAL callback/coexistence proof. All tests remain unexecuted under the freeze.


## 08:20 JST update
- Coordinator-level permission revoke/event race test, manager stop/start race test, revoke fallback test, and package-update live-session teardown test added. All remain unexecuted.
- Stop/revoke always attempt live teardown despite persistence errors; package-store failure triggers direct activation/permission-store fallback.
- Successful update stops the previous live MOD session while preserving next-launch selection.
- Host suspension now drains events and uses coordinated stop under activation transaction lock; adapter deactivation retries back off.
- Remaining proof: real SideStore-signed fingerprint pair, XAL callback route, compiler/test execution after freeze exit, update-journal phase failure injection, and device lifecycle validation.


## 08:22 JST update
- Revoke destroys the live WASM handle without calling guest stop export; persistence failure cannot leave guest code running. Added permission-store write-failure coverage.
- Callback unregistration failure forces adapter teardown off-main-thread and blocks reactivation until teardown completes.
- Startup recovery requires permission-store reconciliation; journal tests now cover owned rollback, committed retention, and conservative pre-ownership recovery.
- Disable now attempts live stop even if package-state persistence fails.
- All tests unexecuted. Remaining release blockers: XAL callback/coexistence proof, real SideStore-signed fingerprint pair, then compiler/test/device validation after Phase 4 exit.


## XAL coexistence gate — 08:25 JST
- Minecraft IPA uses `ms-xal-000000004c17c01a`; public Minecraft iOS XAL configuration maps client ID `000000004c17c01a` to that redirect URI. Apple warns duplicate custom schemes have undefined target selection.
- Separate Bundle ID alone does not eliminate scheme collision; same Bundle ID cannot coexist with the original.
- Do not change identity or install over original until callback delivery is proven or an authorized distinct XAL client/redirect is available. This is currently an external blocker to a safe coexistence claim.


## Updated execution schedule to noon — 08:25 JST

| JST window | Work | Exit condition |
|---|---|---|
| 08:25–09:15 | Finish static audit of revoke/stop/start, callback setter failure, package update, and journal recovery changes | No unreviewed source path; tests documented but not run |
| 09:15–10:00 | Fingerprint/tamper review: packager/runtime parity, load-command checks, metadata integrity, threat model | Canonical v1 source design reviewed; signed-sample dependency explicitly recorded |
| 10:00–10:45 | XAL callback/coexistence decision gate | Actual callback path proven, or explicitly marked external blocker; no speculative identity change |
| 10:45–11:25 | Final Mod Menu/package/recovery audit and roadmap/memo reconciliation | No remaining known source-side UI/package blocker |
| 11:25–11:45 | Phase 4 static-audit exit review | Exit only if all source-side blockers are closed and audit is documented |
| 11:45–12:00 | Release gate and post-freeze execution order | If Phase 4 exits, build/test authorization begins; otherwise freeze remains |

### Noon forecast (realistic)
- **Likely by noon:** source-level concurrency/revocation hardening, package-update/recovery hardening, bounded-memory canonical fingerprint implementation, regression-test definitions, audit and roadmap documentation.
- **Not honestly promiseable by noon under the current freeze:** a tested, SideStore-signed final IPA. No build/test/sign/install/device validation is permitted until Phase 4 exits, and the actual post-SideStore fingerprint pair is not yet available.
- **External release blocker:** XAL's exact iOS callback delivery route is not proven. The observed ms-xal-000000004c17c01a scheme is shared with original Minecraft; Apple documents duplicate custom-scheme routing as undefined. A safe coexistence claim needs a real callback trace or an authorized distinct XAL client/redirect. Do not replace the original app or alter its identity/scheme on assumption.
- If XAL remains unproven at 10:45, finish the source audit and document the release blocker rather than ship an IPA that may break Xbox sign-in or conflict with the original app.
