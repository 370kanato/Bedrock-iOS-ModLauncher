

## Refreshed IPA report: lifecycle boundaries and ivar mapping (2026-12-30)

The user supplied a refreshed `BeMod_IPA_OneShot_Report(2).zip`. All four bounded analyzers completed with status `ok`. The IPA and executable hashes match the previously inspected target (IPA SHA-256 `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`; executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`; Mach-O UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73`).

Confirmed new evidence:
- `minecraftpeViewControllerBase` has 19 decoded ivars; ivar list status is `decoded`.
- `_minecraftGame` is declared as `unique_ptr<IMinecraftGame, std::default_delete<IMinecraftGame>>`, ivar offset 16, size 8. Its compiler-emitted offset storage address is `0x11212daec`, i.e. relative offset-global location 0xAEC from the `0x11212d000` page.
- `_platform` is declared as `unique_ptr<AppPlatform_apple, std::default_delete<AppPlatform_apple>>`, ivar offset 24, size 8. Its offset storage address is `0x11212dadc` (relative 0xADC).
- This maps the lifecycle code's global offset loads: `LDRSW [page + 2780]` resolves to `_platform` (object offset 24), and `LDRSW [page + 2796]` resolves to `_minecraftGame` (object offset 16). This mapping is supported by the decoded ivar records, not guessed from code.
- `getMinecraftGame` at `0x10001d5dc` is an exact `LC_FUNCTION_STARTS` entry, bounded by `0x10001d5ec`. Its four-instruction body loads the pointer stored in the `_minecraftGame` unique_ptr and returns it. The Objective-C encoding remains `^v16@0:8`; this is a raw pointer return, not evidence of ownership transfer or a stable lifetime.
- `startApp` at `0x10001e374` is an exact function start, bounded by `0x10001e410`. It reads `_platform` and makes an indirect call through a vtable-like field at byte offset 248 of the loaded object (`BLR x8` at `0x10001e3fc`). The exact C++ virtual method and its safety/semantics remain unresolved.
- `shutdownApp` at `0x10001e2c8` is an exact function start, bounded by `0x10001e374`. It clears the `_platform` and `_minecraftGame` unique_ptr storage fields, then performs indirect cleanup calls. This is strong static evidence that the game pointer is lifecycle-owned and can be invalidated during shutdown; it is not a runtime/thread-safety proof.
- `.cxx_destruct` and `.cxx_construct` also exactly match function-start entries. Their full C++ cleanup/initialization semantics are not fully decoded; several instructions remain `.word`.

Remaining constraints:
- `getMinecraftGame` is a borrowed-looking raw pointer accessor into a `unique_ptr`; do not expose it to WASM or retain it across lifecycle transitions. Any future internal use needs a verified lifetime/thread model and invalidation on shutdown.
- Do not hook the indirect vtable call at `0x10001e3fc` based only on this evidence. Resolve the exact target and call contract first.
- The report is static and bounded, not a complete disassembler, CFG, symbolic executor, or runtime proof. Indirect dispatch, ownership, thread affinity, and safe hook semantics remain unresolved.
- No build, compile, tests, CI, Cargo, XCFramework, IPA packaging/signing, install, or device validation was performed. Build/test freeze remains active.


## Full lifecycle ivar-offset cross-reference (2026-12-30)

A second pass over the refreshed report cross-referenced every compiler-emitted ivar-offset global touched by the selected lifecycle methods against the decoded `minecraftpeViewControllerBase` ivar table. All matches below are exact offset-storage-address matches (page base `0x11212d000`), not inferred by proximity:

| Global displacement | Ivar | Object offset | Size |
|---:|---|---:|---:|
| 2720 | `suspended` | 820 | 1 |
| 2760 | `mPickingCallback` | 800 | 16 |
| 2764 | `mMainQueue` | 184 | 616 |
| 2780 | `_platform` | 24 | 8 |
| 2792 | `_touchMap` | 96 | 8 |
| 2796 | `_minecraftGame` | 16 | 8 |
| 2804 | `_pointerView` | 176 | 8 |
| 2808 | `_keyboardView` | 168 | 8 |
| 2812 | `viewScale` | 816 | 4 |
| 2816 | `_dialogResultStatus` | 128 | 4 |
| 2820 | `_dialogResultStrings` | 136 | 24 |
| 2824 | `mCreateGame` | 32 | 64 |
| 2828 | `context` | 8 | 8 |
| 2832 | `displayLink` | 120 | 8 |
| 2836 | `_gameControllerHandler` | 824 | 8 |
| 2840 | `_keyboardAndMouseHandler` | 832 | 8 |

Lifecycle implications from the actual instruction windows:
- `startApp` writes `viewScale` (a 32-bit value formed by `MOVZ w9, #16256, LSL #16`) and sets `suspended` to 1 before it reads `_platform` and dispatches an indirect call. Do not assume the meaning of the viewScale constant or suspended transition beyond these writes.
- `shutdownApp` loads and zeroes `_platform` and `_minecraftGame`, then passes the two extracted pointers through a helper at `0x103465c28` and invokes indirect cleanup entries. This is consistent with moving the two unique_ptr-owned values out before destruction, but exact helper semantics remain to be resolved.
- `.cxx_construct` zero-initializes `_minecraftGame`, `_platform`, `mCreateGame`, and several other fields; calls `0x10002082c` with a size argument of 1024 for the `mMainQueue` subobject; and initializes additional fields. The exact helper contract is not yet named.
- `.cxx_destruct` includes atomic reference-count operations for `mPickingCallback`, calls cleanup helpers for `mMainQueue` and `_dialogResultStrings`, then clears/destroys `_platform` and `_minecraftGame`. Some ARM64 instructions in the vector cleanup path remain undecoded, so do not overstate exact destructor semantics.
- This identifies useful candidate subsystems—game factory, main-thread queue, picking callback, input handlers, display link—but does not yet establish a safe callable interface or thread contract. Treat these as static-analysis leads, not exposed MOD APIs.

## Next static-analysis pass: factory, queue, and lifecycle call contracts (2026-12-30)

The current evidence identifies candidate state but does not yet identify a callable factory or a safe dispatch point. The next pass is intentionally narrowed to three questions, in this order:

1. **Factory (`mCreateGame`, object offset 32, size 64):** recover its exact ivar type encoding and all references to its offset-global; identify the initialization/capture/call/destruction sites; trace indirect calls with register-liveness and object provenance. A stored callable must not be invoked or hooked until its concrete C++ type, target, arguments, return value, and ownership are established.
2. **Main queue (`mMainQueue`, object offset 184, size 616):** inspect the complete constructor/destructor call windows around `0x10002082c`, lifecycle references, and all references to its ivar-offset global. Resolve queue implementation/type from RTTI, vtables, symbols, and callsites where available. The constructor's size argument 1024 is not a type or thread-contract proof.
3. **Lifecycle dispatch (`startApp`, `shutdownApp`):** trace `BLR` targets using backward register dataflow and vtable provenance; map the `+248` slot to a concrete vtable entry and identify its implementation. Do not select it as a hook until ABI, receiver type, lifecycle phase, and thread are independently supported.

Required report additions: raw instruction words and VA for every relevant callsite; per-register reaching definitions; resolved ivar type/offset; vtable address and slot calculation; candidate target with confidence and unresolved assumptions. Reject any candidate if a register is overwritten between address formation and load, if a pointer chain crosses an unvalidated fixup, or if the target is outside a verified executable mapping.

Current hard blocker: the latest supplied report contains bounded lifecycle windows and ivar mappings, but does not include the IPA binary or full cross-reference/call-graph output needed to resolve all references. A refreshed one-shot report can extend the evidence, but the IPA remains local to the user's device. Until a report containing those callsite windows is available, do not claim factory/queue resolution.

Safety gate remains unchanged: no raw C++ pointer, STL object, vtable, or unowned callback crosses the WASM boundary; no pointer survives shutdown/restart; game-dependent APIs fail closed unless the exact IPA fingerprint and runtime lifecycle state match. Build/test/sign/package/install/device-validation freeze remains active.


## Analyzer source audit and reproducible dependency pin (2026-12-30)

Reviewed the current branch copies of the lifecycle disassembler, IPA metadata inspector, chained-fixup resolver, direct-BL scanner, and one-shot report orchestrator. The lifecycle disassembler is intact (15,000 characters; full source retrieved), not the truncated module-docstring state that was briefly suspected. The inspector's ivar decoder uses the standard 32-byte minimum `ivar_t` record layout and resolves offset-storage pointers through the file-backed Mach-O segment map; this supports the reported ivar mappings, while remaining subject to the parser's bounded pointer-format assumptions.

A reproducibility/security issue was found in the one-shot orchestrator: it downloaded analyzer dependencies from a mutable branch URL and then executed them as subprocesses. SHA-256 values were recorded after download, but not checked against an expected value. Updated `Tools/run_ipa_one_shot_report.py` to download all four analyzer dependencies from immutable reviewed commit `145e0a7b47a96a853c49bc8416989b6bd11fcafe` instead. Update commit: `e7674a9cf86ac8e3b261b152991dbc4deefcb731`; new file blob: `041cdeb9b0a85fac2ea116424cde8486489ef0ae`.

This pins the dependency source revision; it does not replace independent hash verification or prove analyzer correctness. The report still needs a fresh run on the user's iPhone to produce additional IPA-specific evidence. No analyzer was executed, no IPA was processed, and no build/test/CI/compile/sign/package/install/device validation was performed in this pass. Build/test freeze remains active.

Static-analysis boundary remains explicit: the current scripts can establish bounded metadata, raw words, and selected direct references, but do not yet provide full register reaching-definitions, complete indirect-call provenance, CFG recovery, C++ ABI proof, or thread/lifetime contracts. Do not use their output alone to authorize a hook or expose native objects to WASM.


## Fresh iPhone one-shot report review (2026-12-30)

Reviewed the newly supplied `BeMod_IPA_OneShot_Report(3).zip` from the user's a-Shell run. The archive contains `README_REPORT.md`, `report.json`, and `ipa_inspection.json`. All four bounded runs report `ok`: IPA inspection, chained-slot resolution, direct-BL xrefs, and lifecycle disassembly. The target IPA/executable SHA-256 values match the previously inspected 1.26.71.01 binary:
- IPA: `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`
- executable: `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`

The report again decodes 19 ivars on `minecraftpeViewControllerBase`. Relevant exact encodings/offsets: `_minecraftGame` unique_ptr at +16 (8 bytes), `_platform` unique_ptr at +24 (8 bytes), `mCreateGame` move_only_function returning `unique_ptr<IMinecraftGame>` at +32 (64 bytes), and `mMainQueue` as `MPMCQueue<std::function<void ()>>` at +184 (616 bytes). This confirms the declared type encodings and offsets, not a callable ABI or safe use contract.

Lifecycle windows reproduce the key boundaries: `getMinecraftGame` at `0x10001d5dc` returns the pointer stored in `_minecraftGame`; `shutdownApp` spans `0x10001e2c8–0x10001e344` and clears the `_platform` and `_minecraftGame` storage before cleanup; `startApp` spans `0x10001e374–0x10001e40c` and contains the unresolved indirect call at `0x10001e3fc`, loading a function pointer through receiver offset +248. The separate function begins at `0x10001e410`; its call at `0x10001e468` must not be attributed to `startApp`.

The chained slot at `0x111996960` binds `_dispatch_async` from `/usr/lib/libSystem.B.dylib`; this is an import binding only, not a proven callsite. Direct BL xrefs to `0x10fbc1418` remain zero. The known candidate at `0x105bb78b0` remains explicitly rejected because x8 is overwritten at `0x105bb78b4` before the later load.

Two analyzer dependency digests differ from the prior report for lifecycle disassembly and IPA inspection, while chained-slot and direct-BL scanner digests are unchanged. This is a changed analyzer artifact, not evidence of changed IPA content; outputs remain bounded and do not resolve full register dataflow, indirect-call provenance, complete CFG, C++ ABI, or thread/lifetime contracts.

Conclusion: this refresh strengthens the exact type/offset and lifecycle-boundary evidence but does not resolve the factory invocation, queue semantics, or +248 dispatch target. No safe Minecraft gameplay API or hook is established. Continue static-only work; build/test/CI/compile/sign/package/install/device-validation freeze remains active.


## Parallel static-analysis expansion (2026-12-30)

Re-reviewed the latest attached one-shot report's raw lifecycle instruction windows. New bounded observations:
- In `startApp`, `0x10001e3ec` loads the `_platform` ivar offset, `0x10001e3f0` loads the stored platform pointer from `self + offset`, `0x10001e3f4` loads the object's first pointer, `0x10001e3f8` loads the entry at byte offset +248, and `0x10001e3fc` executes `blr x8`. The ivar metadata types `_platform` as `unique_ptr<AppPlatform_apple>`. This supports a virtual-dispatch-shaped call on the platform object; it does not identify the vtable, method, implementation, or safe hook contract.
- In `.cxx_destruct`, `mMainQueue`'s ivar offset is loaded at `0x10001e7d8–0x10001e7e0`, then its address is passed to helper `0x100020754` at `0x10001e7e4`. In `.cxx_construct`, its address is formed at `0x10001e900–0x10001e908` and passed to `0x10002082c` at `0x10001e910` with 1024 in x1. These are constructor/destructor helper callsites, not yet proof of queue enqueue/dequeue behavior or thread affinity.
- In `.cxx_destruct`, `mCreateGame`'s ivar offset is loaded at `0x10001e83c–0x10001e844`; its field address is formed in x0 at `0x10001e850`; an indirect call through x9 occurs at `0x10001e854` after loading x9 from the field at +8. This is consistent with type-erased callable management, but does not prove that the stored factory target is invoked here. Constructor/destructor role and call semantics remain unresolved.

Added `Tools/find_macho_arm64_ivar_offset_refs.py`, a bounded scanner for ADRP + LDRSW references to exact Objective-C ivar offset-storage globals. Updated `Tools/run_ipa_one_shot_report.py` to derive the four relevant globals from the current IPA metadata and run the scan for `_minecraftGame`, `_platform`, `mCreateGame`, and `mMainQueue`. The scanner explicitly reports raw instruction windows and limitations; it is not symbolic execution. Scanner commit: `b0216e2af16ffbbabbd59c55041937a0dc28461f`. Orchestrator commit: `b22cc3d54bee803b76262d0f3738c4d2beeee19b`; its analyzer downloads are pinned to the immutable scanner commit.

This new pass has not yet been run against the IPA. No claims are made about the number or locations of additional references until the user runs the updated one-shot script and supplies the refreshed archive. No build/test/CI/compile/sign/package/install/device validation was performed; the freeze remains active.


## Updated one-shot report review: ivar-offset references (2026-12-30)

Reviewed the user's newly supplied `BeMod_IPA_OneShot_Report(4).zip`. The archive contains `README_REPORT.md`, `report.json`, and `ipa_inspection.json`. All five bounded analyzer runs report `ok`: IPA inspection, chained-slot resolution, direct-BL xrefs, lifecycle disassembly, and the newly added ivar-offset reference scan.

The target is unchanged: Minecraft Bedrock 1.26.71.01; IPA SHA-256 `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`; executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`. The report confirms all five passes ran against the same binary identity as earlier evidence.

New ivar-offset scan results (exact target-global matches; scanner uses bounded ADRP + LDRSW pattern recognition):
- `_minecraftGame`, offset-global VA `0x11212daec`: 9 candidate references at `0x10001c928`, `0x10001ce64`, `0x10001d134`, `0x10001d27c`, `0x10001d5dc`, `0x10001e2e8`, `0x10001e428`, `0x10001e878`, `0x10001e8c4`.
- `_platform`, offset-global VA `0x11212dadc`: 10 candidate references at `0x10001c784`, `0x10001c864`, `0x10001c948`, `0x10001c9bc`, `0x10001d150`, `0x10001d228`, `0x10001e2d8`, `0x10001e3e8`, `0x10001e858`, `0x10001e8d0`.
- `mCreateGame`, offset-global VA `0x11212db08`: 3 candidate references at `0x10001e450`, `0x10001e83c`, `0x10001e8dc`.
- `mMainQueue`, offset-global VA `0x11212dacc`: 6 candidate references at `0x10001bca4`, `0x10001d0d8`, `0x10001e638`, `0x10001e668`, `0x10001e7d8`, `0x10001e900`.

These counts are scanner matches, not fully classified semantic use sites. The new scanner explicitly does not follow register copies, ADD-based addressing, literal pools, other sections, or all pointer forms; it has limited recognition of intervening destination writes and does not establish function semantics, ownership, thread affinity, ABI, or a safe hook contract. The instruction windows are useful to prioritize follow-up:
- `mCreateGame` references align with the already identified factory-field access/destructor/constructor windows, but the `BLR` at `0x10001e854` remains unproven as factory invocation.
- `mMainQueue` references align with constructor/destructor helper calls at `0x10001e910` and `0x10001e7e4`; queue operations and thread contract remain unresolved.
- `_platform` references include `startApp` and `shutdownApp` windows already identified; the +248 indirect dispatch remains unresolved.
- `_minecraftGame` references include `getMinecraftGame` and shutdown-related windows; raw pointer lifetime remains lifecycle-bound and unproven for retention.

The direct-BL xref count remains 0 for target VA `0x10fbc1418`; this does not cover indirect calls or non-text references. The known overwritten-register GOT candidate remains rejected. No safe gameplay API or hook is established.

Scope remains static-only. No build, compile, tests, CI, Cargo, XCFramework, IPA packaging/signing, installation, or device validation was performed. Build/test freeze remains active.


## Parallel source audit and lifecycle attribution correction (2026-12-30)

The earlier static-analysis PDF describes the indirect call at `0x10001e468` as an invocation of `mCreateGame` inside `startApp`. This attribution is incorrect for the currently identified target executable: the refreshed IPA report and `LC_FUNCTION_STARTS` evidence place `startApp` at `0x10001e374`, bounded by `0x10001e410`; a separate function begins at `0x10001e410`. Therefore `0x10001e468` is outside `startApp` and must not be used as proof that `startApp` invokes the stored factory. The IPA and executable hashes in the refreshed report match the target hashes recorded above. The old PDF's function attribution is superseded; its ivar type/offset information remains consistent with the newer metadata.

A read-only source audit of the current feature branch found:
- Bootstrap defers its startup work from the image constructor using `dispatch_async_f(dispatch_get_main_queue(), ...)`. This is Apple's process main dispatch queue, not the Minecraft object's `mMainQueue` ivar. The current BeMod source does not establish or use the Minecraft `MPMCQueue<std::function<void()>>` contract.
- Public Bootstrap registry mutations reject non-main-thread calls and callback-driven reentrancy. MOD `load` / `enable` and reverse-order `disable` / `unload` callbacks are therefore currently invoked through the Bootstrap main-thread path. This is a host-side contract only; it does not prove that the Minecraft game object or any future game API is safe to access on that thread.
- The draft MOD ABI exposes logging, host bundle-version metadata, and per-MOD storage only. `get_game_version` is NULL. It exposes no Minecraft object, STL value, vtable, game event, render/input hook, or game-thread scheduler. No exact Minecraft fingerprint gate is currently wired into this ABI or Bootstrap activation path.
- The source confirms that the ModMenu is loaded as an embedded Framework and its UIKit overlay installation is requested on the main dispatch queue. The menu's existing UI/activation features are host-side functions; they do not establish a gameplay hook or game API.
- Bootstrap retains loaded CFBundle records and has explicit reverse-order callback cleanup and transactional rollback paths. These are source-level observations only; the current feature branch has not been compiled or exercised under the build freeze.

Updated conclusion:
- Factory invocation remains unresolved. The only safe conclusion from the current report is that the three `mCreateGame` offset-global candidates occur at `0x10001e450`, `0x10001e83c`, and `0x10001e8dc`; their containing functions and register provenance need to be re-established from the current report's complete function windows.
- Queue constructor/destructor helpers remain unresolved, and they are not interchangeable with the host's GCD main queue.
- The `startApp` +248 indirect dispatch remains unresolved.
- Before a gameplay-capable build can be authorized, the exact IPA fingerprint gate, lifecycle-safe adapter contract, and at least one justified reversible game integration point must be implemented or explicitly scoped out of the initial build. No raw game pointer or C++ object may cross the MOD/WASM boundary.

No build, compile, test, CI, Cargo, XCFramework, IPA packaging/signing, install, or device validation was performed during this source audit. The build/test freeze remains active.


## Factory-window evidence refinement and expanded helper pass (2026-12-30)

The Library copy of `minecraft-factory-window.json` and the follow-up binary analysis PDF provide a more complete window than the compact `report(4)` summary. The raw words and function-start metadata support these conclusions:
- `0x10001e410` is an independent function with range `[0x10001e410, 0x10001e628)`.
- `0x10001e468` is `blr x11`. Its target is loaded from the runtime `mCreateGame` erased-callable target's internal +0x10 slot; it is not a fixed VA, Objective-C method, or `IMinecraftGame` vtable slot.
- The logical callable type is `std::move_only_function<std::unique_ptr<IMinecraftGame> ()>`. The concrete erased target, hidden-result ABI details, and lambda/factory implementation are not resolved.
- The nearby exclusive atomic loops and cleanup calls indicate nontrivial callable/temporary ownership handling. They are not a safe hook point.
- This confirms the factory invocation inside the separate `0x10001e410` function, not inside `startApp`. The `startApp` function still ends at `0x10001e410` and separately dispatches the game object's vtable byte offset `+0xf8` at `0x10001e3fc`.

A new read-only analyzer, `Tools/disassemble_macho_functions.py`, was added to emit complete bounded `LC_FUNCTION_STARTS` windows for selected VAs, including raw instruction words and direct-BL targets. The one-shot report now invokes it for the previously observed factory/cleanup helpers, `mMainQueue` constructor/destructor helpers, `enqueueForMainThread:`, `getMainThreadQueue`, and the shutdown cleanup helper. Analyzer source commit: `fc048cde40228d24411307fe5e5146620ce10966`. One-shot orchestrator commit: `47141a4bc846818d219ab6bdbf8af0d6626352dc`.

This expanded pass has not yet been run against the IPA. Its output is needed to classify helper functions and their callsites. It still cannot by itself prove the exact hidden C++ ABI, callable target identity, queue consumer thread, or safe hook contract. The earlier source-audit paragraph saying the factory invocation was unresolved is superseded by this section; the invocation is confirmed, while its concrete target and ABI remain unresolved.

No build, compile, test, CI, Cargo, XCFramework, IPA packaging/signing, install, or device validation was performed. Build/test freeze remains active.


## Community Store, GitHub package import, F3 Debug shell, and host IPA update checkpoint (2026-12-30)

Latest branch checkpoint at the Store/host updater milestone: `8c0d24d8fc42ee6923b8ffa57f6b15e90622e44d`. Latest source head after event/F3 telemetry integration: `abdf770076819b4f46850dc9bf2abe106a2b3a0f`.

Source changes in this checkpoint:
- Added `BeModCommunityStoreClient`: signed Ed25519 catalogue envelope, host-pinned key ring, bounded catalogue size/entry count, monotonic catalogue sequence input, GitHub-only repository/artifact host allowlist, bounded artifact size, exact byte count and SHA-256 verification.
- Added a MOD Store section in the left BeMod navigation and an entry from Settings. It lists signed catalogue entries, repository GitHub links, Minecraft/API compatibility, and a Download & Review flow. The downloaded archive is checked against the signed catalogue ID/version/target, then goes through the existing manifest inspection and permission-consent importer. It shares the same installed package store as Files imports.
- Existing Files import is now explicitly documented as the alternate GitHub route: download a .bemod from GitHub Releases, then Mods → Import or Documents/BedrockIOSMods/Incoming. Both routes use the same package manager.
- Added catalogue schema, signing script, publishing guide, and packager flags `--community-store-catalog-url` plus host-pinned `--release-public-key`. A host IPA must be packaged with a real HTTPS catalogue URL, public key, BeMod version, and API version before the in-game Store can display listings. No private key or catalogue endpoint has been invented/configured in the current host.
- Added `BeModHostUpdateCoordinator`: verifies a signed `bemod.host` / `ipa` release, checks host/API/Minecraft compatibility and version progression, downloads and hashes the IPA, and exports it to Documents/BedrockIOSMods/HostUpdates. It does not replace the running app; user installs through SideStore/authorized installer. Packager accepts separate `--host-release-feed-url` and host key metadata with separate anti-replay state.
- Increased signed IPA artifact size ceiling to 2 GiB (MOD archives remain 512 MiB) to accommodate the full Minecraft host IPA. GitHub asset CDN redirects are opt-in and constrained to GitHub's known artifact hosts.
- Expanded desktop SDK CLI with `build`, `test`, and `doctor`, added SDK quick-start and F3 sample design notes.
- Added an expanded Java-style F3 Debug page reachable from Settings. It displays telemetry fields only when provided; missing world/player/performance data remains explicitly unavailable. Existing HUD presentation is still not connected to live Minecraft telemetry.

Important not-yet-complete items:
- The Store is source-integrated but not configured in the already-installed IPA; a catalogue repository/HTTPS URL and public key must be created and embedded by a future authorized host IPA package.
- The GitHub/Files manual import route uses the existing picker and Incoming folder. Store and Files imports both converge on the same package manager.
- The F3 page is a UI shell only. No exact-build Minecraft adapter feeds it.
- Tick/Render hooks, concrete 1.26.71.01 Game Adapter, live telemetry, actual renderer culling, and guest HUD/render APIs remain unimplemented pending safe static evidence.
- Cargo.lock still awaits Cargo --locked verification; XCFramework binary still not generated or linked.
- Host IPA download is implemented as verified artifact export, not silent self-install. SideStore installation is a separate user action.
- SDK CLI commands run desktop build/mock-host scripts; Mock Host is not a WASM executor and does not prove game API availability.

No Cargo command, compiler, build, tests, CI, XCFramework generation, IPA packaging/signing, installation, or device validation was run. The user's build/test/CI/sign/package/install/device-validation freeze remains active.


## WASM event capability and F3 telemetry pipeline checkpoint (2026-12-30)

- Added versioned `bemod.game.events@1.0.0` to Swift API negotiation and the Rust known-mask. This is an export-dispatch capability, not a new guest import. It requires explicit manifest opt-in.
- The existing `BeModGameEventDispatcher` now dispatches `bemod_on_tick` / `bemod_on_render` only to sessions that negotiated game events. It refreshes game snapshots only for sessions that separately negotiated `bemod.game.snapshot` and hold `permission.game.snapshot.read`.
- Event work is coalesced by event type on a serial worker queue; callbacks never execute synchronously on Minecraft's game/render thread. Render callback means frame observer notification, not renderer drawing. Deactivation invalidates queued work across adapter restarts.
- The dispatcher publishes a bounded `BeModGameSnapshotPayload` to a host telemetry sink. Runtime composition now forwards it to the HUD/F3 state. Render callback intervals supply measured frame time/FPS; player/world values and entity samples are copied only from the adapter.
- F3 page and HUD now have a source path for game version, executable fingerprint, player/world snapshots, active MOD count, entity sample count, and frame metrics. Missing values remain unavailable. No adapter is registered for Minecraft 1.26.71.01, so no live values or callbacks are currently delivered.
- Added `SDK/Samples/f3-debug` manifest/C source/build script demonstrating the event and snapshot APIs. It is a snapshot logger, not a drawing API.

This closes part of the host runtime/API wiring, not the actual Minecraft connection. Safe Tick/Render hook locations and the concrete adapter remain blocked on exact-build evidence. No Cargo/build/test/CI/XCFramework/IPA/device validation was run.
