# BeMod noon release audit — 2026-12-31

Target: Minecraft Bedrock iOS 1.26.71.01 / arm64  
Branch: `feature/bemod-foundation-integration-20261230`  
Deadline requested: 2026-12-31 12:00 JST  
Audit mode: source-only; the user's Phase 4 / Phase 5 freeze remains in force.

## Executive decision

The source work has advanced, but **Phase 4 is not ready to exit** and no final IPA can honestly be promised by noon. The remaining hard blockers are (1) a verified post-SideStore-signing executable identity scheme, (2) XAL callback and post-SideStore Keychain/entitlement behavior, and (3) unexecuted concurrency/recovery regression coverage. The user has confirmed that the BeMod IPA will replace the official Minecraft app and does not need to coexist with it. Do not weaken the fingerprint gate, change the XAL scheme speculatively, or run builds/tests/CI/packaging/signing/install/device validation before the documented Phase 4 exit.

## Work completed in this pass (source edits only)

### Runtime stop / in-flight export

- Added `testStopWaitsForInFlightGuestCallBeforeDestroyingSession` to `BeModWasmModRuntimeManagerTests`.
- The fake bridge blocks inside an export; the test starts a concurrent stop and asserts the stop cannot complete before the export is released, then verifies the session is removed and the native handle is destroyed.
- Commit: `d86fd47ebd9a83aa9a181a0fbd0f5b75e6b410db`.
- This is a manager-level stop/invoke regression test. It is **not** yet the full dispatcher-event-to-permission-revocation integration test requested; that remains required.
- The test has not been run.

### Mod Menu main-thread I/O

- Native MOD enable/disable selection persistence now executes in a detached user-initiated task. The callback is `@Sendable`; `ModMenuActivationController` serializes selection and recovery-selection writes with a lock.
- Startup recovery resolution (clear native selection + remove recovery marker) now runs off the main actor.
- UI state is updated only after the worker operation succeeds; errors remain visible and selection state is not optimistically committed.
- Commits: `1ad5ddb698017fe6e3505cd291f255943cfc7463`, `c52c5e7092802f2b46eb8ed91cf3013d1bcc317f`, `ad793e9299581b378c751adb87ef97381c05eedd`, `2db77e0cbdf70c25dbb51493759807de74a596f7`, `80539b574f08923c5aa5c5fd884d0f603c063a16`, `1dd039cf9a61cfbbde44e84cf97e9dbae9a8567f`.
- No build/test validation has occurred. The Sendable and actor-isolation changes still require compiler validation after Phase 4 exit.

## Post-signing fingerprint: design decision and blocker

### Current defect

`BeModHostGameFingerprintProvider` currently hashes the entire running Mach-O. The packager injects an `LC_LOAD_DYLIB` command into the executable, and SideStore re-signing changes the embedded code-signature data. A pristine input-IPA SHA-256 therefore cannot equal the final installed executable SHA-256. Do not fall back to version-only, UUID-only, or an allow-list that ignores the BeMod patch.

The repository already has `MachOCodeSignatureBlobLocator`, which locates the signature blob and explicitly states that location is not cryptographic trust. It does not yet provide a canonical executable digest or validate an authorized BeMod patch manifest.

### Required canonical identity

The proposed v1 identity is a strict, signature-independent digest of the **expected patched arm64 executable**, not a digest of the pristine file:

1. Parse the thin/fat Mach-O container with strict bounds checks; identify the exact arm64 slice, CPU subtype, file type, `LC_UUID`, and complete load-command table.
2. Require exactly the expected BeMod `LC_LOAD_DYLIB` install name and expected Frameworks RPATH; reject any unexpected or duplicate load command, segment, architecture, or executable metadata.
3. Locate exactly one valid `LC_CODE_SIGNATURE`; validate its data offset/size and that it is contained in the expected `__LINKEDIT` region. Reject malformed or ambiguous signature layouts.
4. Hash the complete executable bytes except the code-signature payload. Normalize only the signature command's offset/size and the specific `__LINKEDIT` size fields that are proven to change during authorized signing. Preserve every other byte. Do not decide the normalization set from assumptions: compare a known pre-sign binary with an actual SideStore-signed copy first.
5. Bind the canonical digest to the original input SHA-256, UUID, bundle ID, short/build versions, expected BeMod patch description, tool/schema version, and the exact expected load-command/RPATH set.
6. Treat the canonical digest in Info.plist as an integrity pin protected by the iOS code signature after SideStore signs the app. This detects post-sign changes and binary/metadata mismatch, but is not independent publisher provenance. If BeMod is distributed to other users and publisher authenticity is required, add a dedicated offline Ed25519 signature and pinned public key; do not reuse a MOD feed key or embed a private key.
7. Add vectors for pristine input, correctly patched unsigned image, correctly re-signed image, changed executable byte, changed load command, changed UUID, malformed signature range, duplicate signature command, and manifest tampering.

### Release gate

The repo has no proven pre-sign/post-SideStore-signed binary pair or dedicated host-fingerprint signing-key provisioning path in the current release tooling. Therefore the exact normalization rules and signature trust path cannot yet be proven. Keep the game-adapter evidence verifier deny-all and all Tick/Render/player/world/entity APIs unavailable. WASM-only package execution remains independent of game adapter admission.

## XAL authentication for single-install replacement

The supplied Minecraft IPA reports:
- Bundle ID: `com.mojang.minecraftpe`
- URL schemes include `minecraft` and `ms-xal-000000004c17c01a`
- XAL client ID suffix: `000000004c17c01a`

Microsoft's Xbox Live XAL sign-in documentation constructs the redirect URI as `ms-xal-` + client ID + `://auth`. Apple's current custom URL scheme documentation explicitly warns that when multiple apps register the same scheme, the app targeted by iOS is undefined. Therefore:

- A distinct BeMod Bundle ID alone does **not** remove the XAL collision if both apps register the same `ms-xal-000000004c17c01a` scheme.
- Replacing the XAL scheme with a BeMod-specific scheme is not a valid fix unless the Xbox/XAL client registration and redirect contract authorize that exact redirect URI. No such registration or 1.26.71 callback evidence is currently available.
- A WebView/internal callback path could avoid OS scheme routing, but it is only a hypothesis until the exact Minecraft 1.26.71 sign-in flow is traced or observed.
- The user has confirmed that simultaneous installation is not a requirement: the BeMod IPA is intended to replace the official Minecraft app. Therefore, same-Bundle-ID coexistence and duplicate URL-scheme routing between two installed Minecraft apps are not release requirements. Preserve the original `com.mojang.minecraftpe` Bundle ID and the exact `ms-xal-000000004c17c01a` scheme; do not invent a new XAL client ID or redirect.

**Decision:** single-install replacement is the intended deployment model. The remaining XAL gate is narrower and independent of coexistence: establish that XAL sign-in and Keychain access continue to work after SideStore re-signing, then verify sign-in on the replacement app. Do not claim auth success from static strings or framework dependencies alone.

References:
- Apple: https://developer.apple.com/documentation/xcode/defining-a-custom-url-scheme-for-your-app
- Microsoft Xbox XAL sign-in example: https://github.com/MicrosoftDocs/xbox-live-docs/blob/docs/xbox-live-docs-pr/get-started/add-signin-code/live-getting-xsapi-to-sign-in.md

## UI / package / recovery audit status

### Source-reviewed safe paths

- Package enable/disable persists desired next-launch state under the shared activation transaction lock; disabling a live package then stops its current session.
- Package removal serializes with activation, stops an active session, deactivates desired state, removes the exact package version, and clears grants when appropriate.
- Permission revocation now persists the deny and next-launch deactivation, stops the matching live WASM session, clears the session snapshot through teardown, and removes the session before returning.
- File-picker package imports run inspection/import on a worker and use security-scoped resource access.
- Incoming folder imports refuse permission-bearing new packages without an explicit picker consent flow.
- Install/update journal records recovery intent before filesystem mutation; failed activation restores prior selection where possible and leaves the journal when cleanup cannot be completed.
- Package scanning validates canonical paths/manifests and ignores invalid extracted directories rather than executing them.

### Still to audit / prove

- Full dispatcher event delivery racing with permission revocation: assert no guest event/snapshot delivery after revoke returns, even when a callback was already queued or executing.
- Concurrent stop/start and stopAll/start behavior under blocked exports; the new test covers only one stop/invoke interleaving.
- Adapter handler-setter partial failure and rollback, repeated foreground/background/termination, and registry transition contention.
- Startup-recovery marker deletion failure and activation-order rollback failure.
- UI callback Sendable/actor correctness and visible state after concurrent app lifecycle changes.
- End-to-end remove/update/revoke crash windows and permission-grant rollback.
- The host-suspension path retries adapter deactivation every 10 ms while another transition is active; review whether this can be replaced with completion-based coordination or at least bounded/backoff retry with observable failure. Do not stop WASM before callback quiescence is guaranteed.

## Noon execution plan

| JST | Work | Exit evidence |
|---|---|---|
| 08:00–08:45 | Stop/invoke/revoke and dispatcher queue ordering | Deterministic tests added for queued and in-flight event delivery; not run under freeze |
| 08:45–09:45 | Canonical fingerprint and tamper model | Canonicalization spec, signed-manifest trust root, exact test vectors, explicit sample requirement |
| 09:45–10:30 | XAL / Bundle ID | Callback route classified from exact-build evidence; otherwise hard blocker documented, no identity change |
| 10:30–11:30 | UI, package store, crash recovery | Remaining synchronous I/O and transaction/rollback paths reviewed; safe source fixes committed |
| 11:30–12:00 | Phase 4 gate | Checklist updated; Phase 4 only exits if no known source blocker remains |

## Freeze and release status

- No build, compile, Swift test, Cargo, CI, XCFramework generation, IPA packaging/signing, install, or device validation was run in this pass.
- The newly added regression test is unexecuted.
- Phase 4 remains OPEN until the canonical fingerprint trust path, XAL coexistence decision, and remaining lifecycle/recovery audit are resolved or explicitly accepted as release-blocking scope exclusions.
- Phase 5 remains frozen until Phase 4 exit is documented.
- Original Minecraft app, its worlds, and existing test IPAs remain protected.
- No final usable BeMod IPA exists yet.


## 2026-12-31 08:00 JST — canonical fingerprint implementation update

A first candidate implementation is now in source; this supersedes the earlier statement that the canonicalizer had not yet been implemented, but **does not close the release gate**.

- The IPA packager now computes `BeModCanonicalExecutableSHA256` from the patched thin arm64 executable, stores it in the app Info.plist, and re-reads/verifies the value against the output executable before publishing the IPA.
- The runtime provider now requires that Info.plist key, recomputes the canonical digest, and fails closed if the key is absent/malformed or the digest differs.
- Python and Swift implement the same v1 profile: require MH_EXECUTE arm64, exactly one LC_CODE_SIGNATURE at EOF, exactly one __LINKEDIT ending at EOF; exclude the signature payload; normalize LC_CODE_SIGNATURE dataoff/datasize and __LINKEDIT filesize; keep every other byte (including __LINKEDIT vmsize, UUID, load commands, code, and dyld metadata) in the digest.
- Added Python and Swift synthetic vectors for signature-size changes, code-byte tampering, and malformed signature ranges.
- Commits: packager `577c8286111b031f39d0da5e8d1b117a37f84da3`, `3e2e182af0c6126551d074b68d6aca32f02506cd`, `521ade98a28888f75429b087d3709db16d663a14`, `d12c9e4f7807646535fa319d43b052bcbe308589`; runtime `8285fa8293007c4665f41098f45fb6176561d2d2`, `f5defe2fc75d0a8fb80d1384c7c04d8f8dde1d37`, `52621d6fb9b4ae1f90f411af7a3b43cd64528c9f`, `fc398853a4ef1be195cd68bd9da5c58a6a1820c9`; tests `14ff14068e61c616c0623966c9e404abbbebe745`, `5489908c91296b32eaeec4c0ec78f971140097f0`, `deac1b736c16e1045cd914590570ced406599713`, `e29ad3eb5c052301993a2279282b9512a6625f13`.
- This is an identity consistency layer, not publisher authenticity. After SideStore signs the app, iOS code signing protects the executable and Info.plist against post-sign modification. A separate Ed25519 provenance signature would be required if BeMod binaries are distributed and must be authenticated independently of the user's SideStore signing identity.
- Critical remaining proof: run the algorithm against a real pre-sign patched executable and its actual SideStore-signed installed counterpart after the freeze is lifted. Confirm whether SideStore changes any additional bytes/fields (especially __LINKEDIT vmsize, signature placement, or trailing alignment). Until that comparison passes and the tests compile/run, the runtime must remain fail-closed for game adapters.

### Additional event-revocation regression coverage

- Added `testPermissionRevocationStopsInFlightEventDeliveryBeforeReturning` to `BeModGameEventDispatcherTests`. It blocks a guest tick export, persists a permission deny, asserts the stop barrier waits for the in-flight callback, then emits another tick and verifies no second guest tick is delivered after session removal.
- Commits: `e436ec77119b1cabeb1a5090ebc56f69cc782bbd`, `8de3ab68e32e47860f0efc1bbf9577aaaac2cb98`.
- The test now invokes the actual `BeModInstallableWasmRuntimeCoordinator.revokePermission` path, then checks permission denial, activation removal, isolation desired-state clearing, and no later tick delivery. It remains unexecuted.

### UI Sendable follow-up

- The retained native selection callback in `ModMenuOverlay` now keeps its `@Sendable` function type end-to-end.
- Commit: `4902b7974d22a4f69264e68ad7604dffc4d8eb18`.
- Still requires compiler validation after Phase 4 exit.

### XAL evidence refinement

- The original IPA's observed iOS scheme is `ms-xal-000000004c17c01a`.
- Microsoft's XAL sample forms redirect URIs as `ms-xal-` + client ID + `://auth`; a public Bedrock authentication implementation independently records the same client ID and redirect URI for Minecraft's iOS configuration. This corroborates the fixed client-specific scheme, but does not prove whether this exact Minecraft build receives the callback through an OS URL launch or an internal WebView path.
- Apple documents duplicate custom-scheme routing as undefined. Therefore separate Bundle ID + same XAL scheme is still not safe to claim as coexistence.
- No identity/plist change or install attempt was made.


The 08:00 implementation update supersedes the earlier Ed25519-as-mandatory recommendation for this personal SideStore workflow: iOS code signing protects the packaged Info.plist and executable after signing. Ed25519 remains an optional independent publisher-provenance layer for third-party distribution, not a prerequisite for this user's own sideloaded build.


## 2026-12-31 package recovery / lifecycle audit follow-up

- Startup package-journal recovery now runs on a utility worker rather than the main actor. WASM startup is gated until recovery succeeds and the app is foregrounded.
- While recovery is pending or failed, the Mod Menu does not expose package scanning/import, activation, or removal callbacks. Permission revocation remains available as a safety operation. Opening the menu retries recovery; after a successful recovery the menu should be reopened to refresh the gated controls.
- Recovery now optionally reconciles persisted grants against the permissions requested by installed package manifests. This closes the crash window where explicit consent could be persisted immediately before a package transaction journal was created: stale grants not requested by any installed version are pruned before package startup.
- Added `testStartupRecoveryPrunesStalePermissionGrantsNotRequestedByInstalledPackages`; unexecuted.
- Repeated `UIApplication.willResignActive` notifications are coalesced while runtime suspension is in progress, and stale completion callbacks are ignored by a generation token. This prevents overlapping suspension completions from reopening startup while another stop is still pending.
- Commits: `e0eed2cb23838ede5bbf57414e2eeaa745deaeb7`, `7f77515e57ce8f658f464ce55eb080919eac66c5`, `b90c9e5e1c44cc9c3dcb224b83f7d9057424846c`, `ba743755bb56ac912459b13cfaa197dc63d14a30`, `c72adb65f2eed02f4ee82ea9baaf3791cae9ec5a`, `590cab6b1de8c0af6ba51dadffda71741ea3260e`, `44976a86d3ffa6b840f92c1da8b74e6631ca9791`, `b477926dc507ec4a18122a15f56be6648ab1a3d7`, `a8112cafaefbae95368a72c02d5231a96df2234a`, `73b6d05ef472c2132c1ca1293b095bc56a65c574`, `c72adb65f2eed02f4ee82ea9baaf3791cae9ec5a`, `c3cceb01138b2c6263dc57e5425564ef7ca19cb6`, `52712d5c698f90088865fb7090a0b5f436b845c8`, `80d0172c694bd21a54ece50bb441e50665447cfe`, `81451181a78613b18021a1512ed8ae1bfb6b1cd4`.
- Remaining proof: compiler validation of the new Sendable/Task code, the complete package-coordinator revoke integration test, failure injection for journal rollback and permission-store write errors, and foreground/background race execution. No tests run under the freeze.


## 2026-12-31 08:15 JST — race, package-update, and UI audit additions

- Expanded the event/revocation regression test to call the actual installable WASM coordinator, not only the lower-level manager. It now checks durable permission denial, activation removal, isolation desired-state clearing, in-flight event completion, and no subsequent tick delivery. Commit: `98fee9a4b2bf667b089a7ed3db149fe56c89863`.
- Added a stop/start race test: a replacement session must wait until the old native handle is destroyed. Commit: `fbc30e3c2b275fddb89432114e41ac4468daca23`.
- Coordinator stop is idempotent. Stop/revoke now always attempt live-handle teardown even if package/activation/isolation persistence fails; revoke has a direct activation-store + permission-store fallback if package-store access fails. Added a regression test for the package-store-unavailable fallback. Commits: `88891549ab9b2c0ea7264277d82b2c8c016e20ed`, `a1030c409348138a4346b4d28f5f2b8cde2854ba`, `cc655ab02f1a05705ee0fcf869fcb34eb459bcfa`, `b04f4776bce4142759d272f49dabf88d6092ec7c`, `484b5f7b882867f4ef1cf49d23882b08060d345b`.
- Host suspension now drains queued events and calls the coordinated runtime stop under the same activation transaction lock as package startup/update. Adapter deactivation retries use exponential backoff capped at 250 ms while still waiting for callback quiescence. Commits: `f76c86b6dcb3ee12d8a7a656f1b741ae0695817d`, `a53502f2ba887d3a82f3df605f776608df18c965`, `f7f4a058c606c1f66d210ef0de6d76b4f84b90e4`, `e71d2c3fb4b142f1e5421935158e88559156d783`.
- A successful package update now stops the previous live session but preserves the new version's next-launch activation selection. Added a regression test for that behavior. Commits: `2db800da108653556ef890413d9e781a04f87b94`, `337d7e1747cd65c8224c352225b0488c60fbba31`, `24b8efc2604f08a604bf2eebcb9717e63eb62bfc`, `c7b2a4dcc9e87edebd1f1b77fbb49791e0be18a8`.
- Mod Menu activation controller now serializes all selection reads/writes. Downloaded archive deletion is off-main-thread. Commits: `538e09ddc2c426fa5da8c6532b3e6b70541fed20`, `233230f1dee68bcb44ba45ed4eb9560f88c106b4`, `e9a662548f40f6524f3c14248d093a780b11670d`.
- Fingerprint runtime now additionally requires exactly one expected Bootstrap dylib dependency and an accepted Frameworks RPATH. Canonical hashing is streamed in bounded 64 KiB chunks in Swift and via Python memoryview, avoiding a second full-size copy of the Minecraft executable. `__LINKEDIT vmsize` remains covered by the digest. Commits: `686fffa2a87174c3dac3cc90b034d4d90956cbba`, `5f2d40be93afecfe0ca7e3f6a43f33c12bbfa5a8`, `08d491371befcc4f9eb3b896c8a8ae0277f113ef`, `4a0859441a67d9ee767b94802c61b1f813cfb9ee`, `887c1a3dbc423257818521d2c0e93eeff03a3657`, `eb8d1719c43a81a5d96a077288b369aeccea0807`, `818ca137f5e60c1b3d0b7d6360c6e7d149cf2e7c`, `8af2c632fb1b55694bce09be4dfafe2277c13ce3`.
- These are source/test additions only. None of the new tests have been executed. The canonicalizer still requires a real pre-sign / SideStore-signed executable pair to prove the v1 normalization profile. XAL callback delivery/coexistence remains externally unproven.


## 2026-12-31 08:20 JST — coordinator-level verification and update lifecycle

- The permission/event race test now uses the real `BeModInstallableWasmRuntimeCoordinator.revokePermission` entry point rather than manually calling the permission store and manager. It asserts the revoke call blocks behind an in-flight guest tick, then checks permission denial, activation removal, isolation desired-state clearing, and no subsequent tick. The package store is present but empty; the coordinator's real revoke transaction is exercised.
- Added a manager regression test proving a replacement start waits until the old native handle has been destroyed.
- Stop/revoke paths now attempt live teardown even if package/activation/isolation persistence fails. The static revoke coordinator retries activation disable and permission denial directly through their stores when package-store access fails. The UI still surfaces the original storage error even if fallback persistence succeeds, so users know the package store needs attention.
- Successful package installation/update now stops any old live session for that MOD ID while preserving the new version's next-launch activation selection. A test verifies the session is gone and the selection remains enabled.
- `stopAll` is serialized under the activation transaction lock; host suspension drains queued events before invoking that coordinated stop. Adapter deactivation retry backs off exponentially to 250 ms while preserving the safety requirement to wait for callback quiescence.
- Mod Menu selection reads and writes are serialized by the activation controller lock. Downloaded archive cleanup is moved off the UI thread.
- All of these tests are still unexecuted. Remaining package/lifecycle proof includes permission-store write failure injection, update-journal crash-window injection at each journal phase, actual foreground/background test, and compiler validation.



## 2026-12-31 08:22 JST — fail-safe revocation and crash-phase coverage

- Permission revocation now tears down the session without invoking the guest `bemod_on_stop` export. The stop export is guest code; it must not execute after a revoke request, particularly if permission-store persistence itself failed. The handle is still snapshot-cleared where possible and destroyed. Tests assert no guest stop export after revoke.
- Added a permission-store write-failure regression: coordinator revoke must still destroy the live handle, clear next-launch activation, and clear isolation desired state even when the permission file becomes unreadable.
- Callback unregistration failures now trigger forced adapter deactivation on a utility queue. Reactivation is blocked while that teardown is pending; the forced teardown retries with backoff. Added a regression test where the adapter refuses to clear a previously installed tick callback.
- Startup recovery now requires a permission store (not optional), so stale grant reconciliation cannot be accidentally skipped by a production caller.
- Added journal crash-phase tests for: owned newly installed package rollback/removal; committed package retention; and conservative preservation when ownership has not yet been established. The pre-install journal intentionally starts with `packageExistedBeforeTransaction=true`; only the post-install ownership record may change it to false.
- A package disable request now attempts live stop even when the package/activation persistence call fails, with a best-effort direct activation-store fallback.
- Commits: `2722b04d9b7a89e54c66fd01796722e84945d1f0`, `a3f682d1a73d74640296833a860b771422cbd0c9`, `aa5c8957f86183b0bed713ec1be902a21101d0c6`, `aff64e567a970c9dbf668ddf69f5510ba94ba3a4`, `b5b580a1add1da7fb9e2e84725f2c3933bc80777`, `da0f8bf173931a8665b43ddefdcd4798b65f9df3`, `d330e0ec214c792104f4fa8761d400e7adccccfd`, `8e88738344df9657caae87587889596baec6b461`, `d3ce1ebef4ee22f3a557bdf79d5c7d6dae5bfe30`.
- All tests remain unexecuted. The static audit is materially closer to completion, but compile/test validation is still prohibited until Phase 4 exits. XAL callback delivery/coexistence and the real SideStore-signed fingerprint comparison remain external integration blockers.



## XAL callback / app coexistence — evidence and decision (08:25 JST)

- The supplied Minecraft IPA report identifies bundle ID `com.mojang.minecraftpe` and URL scheme `ms-xal-000000004c17c01a`.
- Public Minecraft Bedrock iOS XAL configuration independently maps client ID `000000004c17c01a` to redirect URI `ms-xal-000000004c17c01a://auth` (community-maintained gophertunnel implementation; use as corroborating evidence, not as Microsoft's authoritative implementation): https://github.com/Sandertv/gophertunnel/blob/master/minecraft/auth/xbox.go#L1135-L1162
- Apple's current custom URL scheme documentation explicitly warns that if multiple apps register the same scheme, the app targeted by the system is undefined: https://developer.apple.com/documentation/xcode/defining-a-custom-url-scheme-for-your-app
- Therefore a separate BeMod Bundle ID does not by itself solve XAL routing: the XAL client ID/redirect scheme is independent of the Bundle ID and duplicates the scheme used by the original Minecraft app. Conversely, keeping `com.mojang.minecraftpe` prevents side-by-side installation and risks replacing the original app.
- What remains unknown is whether Minecraft 1.26.71's XAL flow captures the redirect internally through its authentication web session or asks iOS to deliver the custom scheme through UIApplication/UIScene URL handling. The static IPA metadata alone cannot prove that.
- Decision: do not change the scheme or Bundle ID and do not install/overwrite the original app. A safe coexistence claim requires either (a) a trace of the actual XAL callback path on the target iOS build, or (b) an authorized distinct Microsoft/XAL client registration with its own redirect URI. This is an external integration blocker, not something that can be safely guessed in source.


## 2026-12-31 08:31 JST — latest execution plan and additional regression hardening

### New source commits

- Added manager-level stop/in-flight-export regression testStopWaitsForInFlightGuestCallBeforeDestroyingSession. It verifies stop waits until the blocked guest call exits and then destroys/removes the session. The test gate is armed only after session startup so an optional on_start export cannot consume the blocked call. Commits: d86fd47ebd9a83aa9a181a0fbd0f5b75e6b410db, b708a23b94efa04e1986cb691eca8738b6211084.
- Strengthened the existing coordinator-level permission/event race test to assert a revoked MOD is removed from both future game-event and game-snapshot routing sets. Commit: 1d33df82dc667846a40852a7dfc2c41d7cbc7fd1.
- Moved native MOD selection persistence off the SwiftUI callback thread. The handler is Sendable, controller selection writes are serialized, UI state changes only after successful persistence, and controls are disabled during the operation. Commits: 1ad5ddb698017fe6e3505cd291f255943cfc7463, c52c5e7092802f2b46eb8ed91cf3013d1bcc317f.
- No tests or builds have been run; these changes remain source-only.

### Reconciled status of the four requested workstreams

1. Permission revocation / event delivery / stop races: the repository already contains a coordinator-level test that blocks an in-flight guest tick, invokes the production revoke coordinator, verifies durable deny/deactivation, and confirms a later tick is not delivered. The new assertions additionally verify the revoked MOD is no longer in event/snapshot routing. A separate manager test covers stop waiting for an in-flight export. Remaining: run these tests after the freeze, add/execute broader stopAll/start and queued-event permutations, and compiler-check the test concurrency code.
2. Post-signing fingerprint / tamper detection: source implementation already exists in both Python packager and Swift runtime. It hashes the patched arm64 MH_EXECUTE image, excludes the code-signature payload, normalizes only LC_CODE_SIGNATURE dataoff/datasize and __LINKEDIT filesize, and leaves UUID, load commands, code, __LINKEDIT vmsize, and other bytes covered. Runtime checks the signed Info.plist digest and the exact Bootstrap dependency plus Frameworks RPATH. For this personal SideStore workflow, the iOS code signature protects the executable and Info.plist after signing; this is an integrity pin, not independent publisher provenance. A dedicated Ed25519 signature is optional for third-party publisher authenticity, not a substitute for iOS code signing. Remaining blocker: a real patched pre-sign executable and its SideStore-signed counterpart are needed to prove that SideStore changes no additional bytes/fields. Do not widen normalization based on guesses.
3. XAL / app coexistence: still externally blocked. Microsoft's XAL published sign-in example uses ms-xal-<clientId>://auth; the supplied IPA has ms-xal-000000004c17c01a. Apple says duplicate custom schemes can route to an undefined app. A distinct Bundle ID does not resolve the shared XAL scheme; the same Bundle ID cannot coexist. No safe source-only fix can be claimed without an exact-build callback trace or an authorized alternate XAL client/redirect. Preserve the original app and worlds.
4. UI / package / crash recovery: source audit covers background package scan/import/enable/disable/remove/revoke/recovery operations, scoped file access, transaction serialization, install/update journaling, startup recovery gating, stale-grant reconciliation, and safe-mode recovery after interrupted native-MOD startup. Native selection persistence is now also off-main-thread. Remaining: inspect all failure paths once more, compiler-check actor/Sendable boundaries, and execute failure-injection/relaunch tests after Phase 4 exit.

### Remaining schedule to 12:00 JST (as of 08:31; 3 h 29 min available)

| JST | Focus | Deliverable / exit criterion |
|---|---|---|
| 08:31–09:15 | Revoke/event/stop ordering | Review queued-vs-running callback behavior, stop/start and stopAll/start lock order; complete test source and record exact unexecuted cases |
| 09:15–10:00 | Fingerprint/tamper contract | Finish static review of Python/Swift parity, load-command validation, signature-range rejection, trust boundary, and synthetic vectors; keep real SideStore pair as an explicit external gate |
| 10:00–10:40 | XAL/app identity | Finalize only evidence-supported decision; search repository and public docs for a supported alternate callback; if no authorized redirect or exact-build trace exists, record as a hard release blocker and do not change app identity |
| 10:40–11:30 | UI/package/crash recovery | Audit every menu file operation and journal phase; add source fixes/tests only where a concrete gap is found |
| 11:30–12:00 | Phase 4 closeout | Update roadmap/memo, enumerate unresolved blockers, and decide whether Phase 4 exit criteria are genuinely met |

### Noon forecast

A source-audit and documentation closeout by noon is achievable if the remaining static reviews find no new critical source defects. A validated, installable IPA by noon is not currently a responsible forecast: the actual SideStore-signed fingerprint comparison is unavailable, the exact Minecraft 1.26.71 XAL callback path is unproven, and the user's freeze still prohibits running the tests/builds that would validate the new code. Phase 4 must remain OPEN if either external evidence gate or a known source-side blocker remains. Phase 5 remains frozen until Phase 4 exit is explicitly documented. Original Minecraft and worlds remain untouched.


## 2026-12-31 08:34 JST — stopAll ordering coverage

- Added testStopAllSerializesNewStartsUntilInFlightExportAndTeardownFinish. It blocks a guest export, starts stopAll, then attempts to start a different MOD and asserts the new session is not admitted until the in-flight call exits and the old handle is destroyed. Commit: 0b8f5288c7138e2d3f2a4f86e1f55e2e010281e3. The test is source-only and unexecuted.
- Static review of the existing replacement-start regression found its fake bridge gate was armed before initial session startup, so an optional on_start export could consume the gate. Moved gate arming after manager.start to make the intended invoke/stop race deterministic. Commit: f14b6fc576469a59efe878711ed226b2556f4029.
- The stopAll/start test uses the same semaphore-based scheduling approach as the existing stop/start regression; its concurrency behavior still requires execution after Phase 4 exit. Do not treat test source as proof of runtime behavior.


## 2026-12-31 08:35 JST — stopAll race test follow-up

- Added a separate stopAll/in-flight-export/new-start regression. Commit: 0b8f5288c7138e2d3f2a4f86e1f55e2e010281e3.
- Corrected the existing per-MOD replacement-start test's fake bridge gate to arm after the initial start, so it blocks the intended on_tick invoke rather than a possible startup export. Commit: f14b6fc576469a59efe878711ed226b2556f4029.
- The stopAll test is an additional scheduling regression and remains unexecuted; the short semaphore windows still need actual test-run validation. No source-level proof is claimed from an unrun test.


## 2026-12-31 08:37 JST — recovery API contract correction

- Static review found the package recovery API still declared its permission store optional even though grant reconciliation dereferenced it unconditionally. This contradicted the intended invariant that recovery must always reconcile stale grants and could fail Swift compilation. Changed the API to require a non-optional ModPermissionStore; the inspected production caller and recovery tests already pass one. Commit: 9762290170c51b5e4ce3149c5d8e71682234bf1d.
- This is a source-level correctness fix only. The full call-site search and compiler validation remain part of the post-freeze verification; no build/test was run.


## 2026-12-31 08:38 JST — fingerprint tamper vectors and recovery API

- Added matching Python and Swift synthetic tests proving a changed LC_SEGMENT_64 field changes the canonical digest and a duplicate LC_CODE_SIGNATURE is rejected. Commits: 1934ee3ee90023df35521a6651f659116233b82d, a583383a197c75429169f94cf8d9edfb3aa376f0.
- Corrected recoverIfNeeded so permissionStore is required, matching the unconditional stale-grant reconciliation performed inside the function. Commit: 9762290170c51b5e4ce3149c5d8e71682234bf1d.
- These are static source/test changes only. Python tests and Swift tests remain unexecuted under the user's freeze. Real pre-sign / SideStore-signed binary comparison remains the fingerprint release gate.


## 2026-12-31 08:38 JST — deterministic stopAll lock probe

- Tightened the stopAll/start regression by probing manager.activeMODIDs while stopAll is blocked on the in-flight export. Because that read also needs the manager lifecycle lock, the test now asserts the lock is held by stopAll before it launches the competing start. Commit: 69d8d9779b25a1a165a2f6dfe34ec6f1811a64d1.
- Still unexecuted; timing assertions require actual XCTest execution after the freeze is lifted.


## 2026-12-31 08:39 JST — signed-update UI responsiveness

- Static UI audit found signed-release update checks synchronously scanned installed packages after the feed request, and the MOD update action synchronously scanned packages and stopped the live WASM session from the menu actor before entering the async updater.
- Moved those installed-package scans to utility detached tasks and moved live-session stop/guest teardown to a user-initiated detached task before the update transaction. The async health-check/update coordinator remains responsible for journaled install, runtime health proof, and rollback. Commits: 44e0201472a8f6cd04c3e7355f3cd81918f9b6a7, ffcd5adbd4cec2563b3ba0eae211716a3eeec227.
- Source-only; actor/Sendable compiler validation and update failure-injection tests remain unrun.


## 2026-12-31 08:39 JST — Mod Menu operation overlap guards

- Added defensive isWorking guards to file import, data-package import, executable-package import, permission approval/revocation, package removal, and community MOD download entry points. UI disabled states were already present on the corresponding controls; the guards now also reject stale/re-entrant callbacks instead of allowing overlapping tasks to race the shared progress state. Commit: ad19754b5e43fd9cc4c56df50605c8d61a30491c.
- Source-only. UI interaction and state-refresh behavior still need simulator/device validation after Phase 4 exit.


## 2026-12-31 08:39 JST — updated remaining-time forecast

- Current time checked: 08:39 JST; 3 h 21 min remain to the requested noon cutoff.
- 08:39–09:15: complete static review of revoke/event/stop ordering and inspect the new stopAll regression source.
- 09:15–10:00: finish Python/Swift fingerprint parity and tamper-contract review; document exact real SideStore-pair requirements.
- 10:00–10:40: final XAL redirect/coexistence evidence review; if no authorized alternate redirect or exact-build callback trace is found, keep the blocker explicit and preserve original app identity.
- 10:40–11:30: finish remaining Mod Menu, package transaction, startup recovery and lifecycle source review; record any remaining source-side blockers.
- 11:30–12:00: reconcile branch, roadmap and memo; Phase 4 exit only if all source-side blockers are closed. The external SideStore-pair and XAL callback gates remain release blockers unless new evidence arrives.


## XAL primary-source confirmation — 2026-12-31

- Microsoft's official Xbox Live mobile sign-in example explicitly builds redirectUri as "ms-xal-" + clientId + "://auth" and requires a game Client ID/Title ID/Sandbox configured in Partner Center. The article identifies its audience as Managed Partners. This confirms the redirect is coupled to the authorized XAL client identity; inventing a new scheme without a registered/authorized client is not a valid fix. Source: https://github.com/MicrosoftDocs/xbox-live-docs/blob/docs/xbox-live-docs-pr/get-started/add-signin-code/live-getting-xsapi-to-sign-in.md (lines 616–676).
- Apple's custom URL scheme guidance says ordinary app-level routing is undefined when multiple apps register the same scheme. However, ASWebAuthenticationSession is an important exception: Apple explicitly guarantees that only the calling app's session receives its callback even when multiple apps register the same callback scheme. Sources: https://developer.apple.com/documentation/xcode/defining-a-custom-url-scheme-for-your-app and https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession.
- Therefore the duplicate-scheme risk depends on the exact XAL iOS callback implementation. If Xal.framework uses ASWebAuthenticationSession, the duplicate scheme may be safe; if it hands the redirect to UIApplication/scene URL handlers, it is ambiguous. Current IPA static report does not establish which path Minecraft 1.26.71 uses. Do not decide app identity until this is evidenced.


## 2026-12-31 08:42 JST — native activation-order crash-consistency fix

- Found a concrete crash window in ModMenuActivationController: it writes activation-order.txt before activation.json, while native Bootstrap consumes activation-order.txt directly. A process crash between the two atomic writes could leave the next launch executing a selection that the UI's durable root-selection JSON did not contain.
- Added a transaction marker at Documents/BedrockIOSMods/bootstrap-selection-pending.txt. It is written before either file changes and removed only after both writes commit. Bootstrap checks the marker before loading native MODs and skips native MODs while it exists. When ModMenu next loads the controller, it rebuilds activation-order.txt from the durable activation.json roots and removes the marker. If any transaction rollback fails, the marker is retained so Bootstrap stays fail-closed.
- Bootstrap processes an existing native-startup pending marker before the selection marker, preserving both recovery states when they overlap.
- Added controller regression tests for both crash windows (order updated / JSON old; JSON updated / marker still present) and a symlinked-marker fail-closed case. Commits: 70c77c64606bb3cf73bb911843696b37f4b4cbae, 433ec1faf924ea544d8e8be8a61f3f47e9f5b58a, 6e402e00f50635f0e4bf83ff9f0031fbe566ad8a, 8a1eb34d17596cf4e78b10b4ee45f061d5dd6eaa, 2540a463cc3ddc1d0eefbe977815db5c59cbeae3, 121e93a31646e5619cb04931b6e270c1559d89ff, 5f426b893cd8088cb083e9eb196ac00452098979, 8ca9c7909e6f3a223926d712b7b63a76e7b2e30a, f1d7f0f13c7e110f92d7a2fa57266d996121a393.
- All regression tests and C/Swift compiler validation remain unexecuted under the user's freeze. The fail-closed marker is a source-level mitigation, not yet device-validated.


## 2026-12-31 08:45 JST — selection recovery hardening follow-up

- Direct setEnabled/replaceSelection calls now recover a pre-existing marker before making a new edit, not only loadSelection callers.
- Marker parent validation now enforces private directory permissions (no group/other bits), matching Bootstrap's C-side check; test fixtures create 0700 directories. The marker is retained after any failed two-file transaction because the JSON store may itself have failed during rollback; next launch remains fail-closed and repairs from the JSON state that actually survived.
- Added assertions that successful selection commits clear the marker. Commits: 5f426b893cd8088cb083e9eb196ac00452098979, 8ca9c7909e6f3a223926d712b7b63a76e7b2e30a, f1d7f0f13c7e110f92d7a2fa57266d996121a393, 26949744459947c1d294f2955d3223bb63df70e4, 0a742554967c1ec2c49457ed9cec766077d03bfa, aae68f3cbcd7628cddef21af036b6866cbf746b0.
- All tests and C/Swift builds remain unexecuted. The marker-based crash recovery requires real iOS lifecycle validation after the freeze is lifted.


## 2026-12-31 08:47 JST — menu-open I/O moved off main thread

- BootstrapSnapshotBridge.readSnapshot remains on the main thread because it copies borrowed C strings under an explicit main-thread precondition. Embedded framework discovery, manifest parsing, activation JSON reads, dependency resolution, and selection-marker recovery now run on a utility detached task; the sheet is presented on the main actor after results return.
- Added an isPreparingMenu guard so repeated taps cannot launch overlapping catalog loads or present duplicate sheets. EmbeddedModCatalog.Result is Sendable for the worker-to-main handoff. Commits: cdaa0f0f8a3a8be01e713029cb24df80dd02c269, dfdde5f49d14ca1515f5b6cb61d61d3bd5906b6d, d33abfe5359474dc8de075654395888a958bf6ea.
- Source-only; actor/Sendable compiler validation and UI presentation tests remain unrun.


## 2026-12-31 08:49 JST — update rollback thread-affinity follow-up

- The signed MOD update failure path also stops a candidate WASM session and restarts the restored package. Moved both operations into a user-initiated detached task so guest lifecycle exports and native teardown cannot block the menu actor. The startup-recovery callback type is already Sendable end-to-end for its detached invocation. Commit: 0cc7db71c4cc95ee0195ac92c997d2ceda8f01dc.
- No compiler/test run; actor and lifecycle validation remain pending.


## 2026-12-31 08:50 JST — final Mod Menu source pass

- Async menu preparation now retains the Bootstrap snapshot's required main-thread copy, while all filesystem catalog/manifest/activation reads are off-main. Duplicate sheet preparation is gated. The signed-update rollback restart/stop is also off-main.
- Selection-marker tests now use the exact C Bootstrap filename bootstrap-selection-pending.txt. Commits: 0cc7db71c4cc95ee0195ac92c997d2ceda8f01dc, f0e3079f4466af01475d4da95174db4cec98aa50.
- Remaining UI work is compiler/actor validation and actual iOS interaction testing; no build/test has run.


## 2026-12-31 08:51 JST — queued permission-revocation event regression

- Strengthened testPermissionRevocationStopsInFlightEventDeliveryBeforeReturning by emitting a second tick while the first guest export is blocked. The dispatcher coalesces that event behind the in-flight export; after permission revoke tears down the session, the queued snapshot must drain without a second guest callback. Existing assertions still verify durable permission deny/deactivation and removal from future event/snapshot routing. Commit: 1d12f2bf843df60dfab6298d4662de5bc89765bf.
- Test remains unexecuted; no build/test run.


## 2026-12-31 08:52 JST — selection marker filesystem hardening

- Added a regression asserting that a shared/non-private marker directory is rejected, matching the Bootstrap C helper's private-directory requirement. Fixture mode is explicitly set to 0755 so the test does not depend on process umask. Commits: 87ebe6e7547a0f1acc9f12b969e05552c193c8fa, 1065b56f751dd042b862bc9d403b842576bd7062.
- This remains unexecuted; no Swift or C build has run.


## 2026-12-31 08:53 JST — XAL source identity guard

- The IPA packager now rejects a Minecraft source IPA that lacks the exact 1.26.71 XAL redirect scheme ms-xal-000000004c17c01a. This prevents accidental loss or substitution of the title's callback during repackaging; it does not solve the duplicate-scheme routing conflict when both apps are installed. Added Python tests for the correct scheme and wrong/missing client schemes. Commits: b11f53b0167779f6591387cf41cbdb9956a662b8, ea994d8c8cc19ed4d30789f4db242a20a0a37ad1.
- XAL coexistence remains a hard release gate until an authorized alternate client redirect or exact-build internal callback trace is available.


## 2026-12-31 08:54 JST — menu recovery status freshness

- Package-recovery readiness/message is now sampled after asynchronous catalog preparation completes, preventing a stale “recovery incomplete” warning if the recovery task finished while the menu was loading. Commit: 281870d9604088552b0f01b3af3a049050481e8b.
- Source-only; UI behavior remains untested.


## 2026-12-31 08:56 JST — XAL callback path investigation refined

- Corrected the coexistence analysis: Apple's ordinary custom-URL-scheme routing can be ambiguous, but ASWebAuthenticationSession explicitly isolates a callback to the initiating app's session even if other apps register the same scheme. Therefore the XAL collision is conditional, not proven. The exact Minecraft 1.26.71 Xal.framework path (ASWebAuthenticationSession callback vs app-level openURL dispatch) is the decisive missing fact.
- Added read-only Tools/ipa_xal_callback_report.py and tests. It scans the IPA's minecraftpe and Xal.framework binaries for AuthenticationServices/WebKit/XAL callback strings and lists linked frameworks. It is only a triage report; strings alone do not prove runtime control flow. Commits: 505fc80c8bf6e0580adda07b00842503c82d865a, 7719e86c1cb774df7d25d68e551f1b0047f39f64.
- User can run in a-Shell: python3 Tools/ipa_xal_callback_report.py "Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa". The output can guide the next static disassembly step; no IPA changes are made.


## 2026-12-31 08:58 JST — XAL report output bounded

- Limited printable-string evidence to 80 matches per binary while reporting total/truncated status, to keep the a-Shell JSON output manageable. Updated tests for the bounded result shape. Commits: b5d5f98d3f25c54cdf05e2f6dba5ab45938ef95c, 707a2c863ecb0255f1b077e8edacd759efd2594d.


## 2026-12-31 08:59 JST — XAL report prioritization

- The XAL report now prioritizes authentication-session and callback-specific strings ahead of generic openURL matches, while keeping an 80-entry cap and total/truncated metadata. Added a test that checks priority ordering. Commits: 3849f6f3ae666658123ae463e435f7e60c87b1d4, 39bea364fce2d6ff0429fbe15817fbc3355406ec, 72766c0c0cf5825e0e44de75ec4a0253cf2bf4cc.
- Report remains static triage only; exact callback control flow still requires cross-reference/disassembly or a controlled app test.


## 2026-12-31 09:00 JST — XAL report import path fix

- Corrected the report script to import the shared Mach-O parser from the repository's lowercase tools/ directory while the report itself lives in Tools/. The test module import exercises this path when run from the repository root. Commit: f3fbba4362721c673f80764f3ef61e92a8d5688c.
- Test remains unexecuted; no Python test was run.


## 2026-12-31 09:01 JST — XAL report test import path

- Corrected the test module to import the report from the repository's uppercase Tools/ directory, distinct from lowercase tools/. Commit: 9483776fa3e08634c5ae637e64c6428928fa5547. No tests run.


## 2026-12-31 09:02 JST — exact Swift/C marker path alignment

- Changed the Swift marker URL to derive from NSHomeDirectory()/Documents/BedrockIOSMods, matching Bootstrap.c's getenv("HOME") path construction exactly rather than relying on FileManager's document-directory alias. Commit: bd18a55e64e1ad2ce267441e81ba9b3846e5bd9d.
- Static path review only; iOS container path equivalence still needs runtime validation after the freeze is lifted.


## 2026-12-31 09:03 JST — large-binary SHA-256 performance fix

- Static performance review found the dependency-free SHA256Hasher processed every input byte with an individual Swift array append. The exact-build fingerprint hashes a Minecraft executable hundreds of MB in size, so this would impose unnecessary CPU and startup cost.
- Apple targets now use CryptoKit's optimized incremental SHA256 implementation; the dependency-free implementation remains as a conditional fallback for platforms without CryptoKit. Existing standard-vector, incremental, and file-hash tests cover the same public API but were not run. Commit: e8e8808917d2091f3c0b05dbbad0222148c68353.
- Expected performance improvement is substantial, but exact timing and memory behavior require post-freeze device profiling.


## 2026-12-31 09:05 JST — WASM interrupted-process recovery fix

- Found another crash-recovery blocker: BeModWasmRuntimeSession marks an identity `.running` before invoking `bemod_on_start`. If Minecraft is killed mid-start or while a session is live, the persisted isolation record remains `.running`; a fresh manager previously accepted only `.ready`/`.starting`, so the package could never restart.
- Added `BeModRuntimeIsolationStore.recoverInterruptedSessions()`, which on a fresh manager reconciles only process-local `.starting`/`.running`/`.stopping` records to `.ready` or `.discovered` according to durable desiredEnabled state, preserving quarantines. `BeModWasmModRuntimeManager` invokes it once under its lifecycle lock before admitting the first session. Repeated foreground starts do not reset live sessions.
- Added isolation-store tests for enabled, disabled/stopping and quarantined records, idempotence, plus a manager-level test proving a stale running record can start after process restart. Commits: c2a6ed49ffa22a35c2b7893c953f7e8ed9131a39, 966a851db4000d119c1e2462a4983574dcd8f3c8, 3cef6e326ff05294fed4e5be422aa98ab1c38937, 87421d928b4873eb030489051926c68eda005257.
- Tests remain unexecuted. Device kill/relaunch validation and quarantine-preservation verification remain post-freeze gates.


## 2026-12-31 09:08 JST — canonical fingerprint command strictness

- Tightened both Python packager and Swift runtime canonical hashers to require LC_CODE_SIGNATURE command size exactly 16 bytes (the defined linkedit_data_command layout), rather than accepting oversized command payloads. Added matching malformed-command rejection tests. Commits: c30da8f619ccaae350f5862b4fa0e01c4e840f62, 2c591684f94082e25f6649a2eb8f9c16145250dc, 2d0d925fff0c86163ef48cf8d9e6b633ab09964a, 8c26cdfdcaaacfd2f01a6128dfd58b83ae1714b3.
- Static-only; no Python/Swift tests run.


## 2026-12-31 09:09 JST — parallel integration and release gate reconciliation

This pass reviewed the current branch head and cross-checked the exact-build lifecycle report, adapter registry, event dispatcher, host composition, Bootstrap source, Swift package manifest, WASM lockfile, IPA packager, and the manually dispatched IPA workflow. It is a source/documentation audit only.

### User-approved install model update

- The user now explicitly permits replacing the official Minecraft app using the same Bundle ID, `com.mojang.minecraftpe`, and accepts that official app data/worlds may be lost.
- This removes the requirement for simultaneous coexistence and therefore removes the duplicate XAL URL-scheme registration between two installed apps from the intended install model. It does **not** prove the XAL callback path itself: the BeMod package must preserve the original `ms-xal-000000004c17c01a` scheme, and a launch/sign-in validation is still required after an authorized signed IPA exists.
- Do not uninstall or overwrite the current app before a complete output IPA is built, signed through the user's authorized SideStore path, structurally verified, and ready to install. This is a sequencing safeguard, not a requirement to preserve official app data.

### Parallel lane findings

1. **Minecraft connection (Tick/Render):** no evidence-backed 1.26.71.01 adapter is registered. `getMinecraftGame` is a borrowed pointer accessor; `shutdownApp` clears its owner field; the `startApp` +0xf8 virtual dispatch remains unidentified. The `mMainQueue` consumer/thread relationship and a reversible game-thread callback contract remain unproven. Do not add guessed hooks.
2. **MOD/WASM runtime:** source contains serial/coalesced event delivery, generation invalidation, permission revocation and stop barriers, and interrupted-process recovery. The related regression tests are present but unexecuted. Source presence is not runtime validation.
3. **IPA/framework integration:** `Package.swift` links the WASM XCFramework only when the artifact exists and can fail closed with `BEMOD_REQUIRE_WASM_RUNTIME=1`; the repository does not contain the generated XCFramework. The one-shot IPA workflow builds a diagnostic Bootstrap app with an ad-hoc signature; it is not a Minecraft release workflow. The dual-framework packager accepts Bootstrap and ModMenu framework archives, but a complete release still needs the real Rust XCFramework, correct linked framework products, post-sign checks, and authorized SideStore signing.
4. **Fingerprint/signing:** canonical executable fingerprinting is implemented in Python and Swift, including strict load-command validation and the exact Bootstrap dependency/RPATH check. The required real patched-pre-sign versus SideStore-signed executable pair has not been produced or compared. Keep game-adapter admission fail-closed until this comparison and the unexecuted synthetic tests pass.
5. **XAL:** the packager guards the original client-specific redirect scheme. The prior side-by-side collision concern no longer defines the user's chosen replacement workflow, but the actual callback behavior and successful Xbox sign-in remain unverified. Do not substitute a fabricated client ID or redirect URI.

### Phase 4 exit decision

**Phase 4 remains OPEN.** Exit is not permitted until all of the following are true:

- Exact-build Tick/Render integration is either implemented from verified call-path, ABI, thread, lifetime and reversible-unregistration evidence, or explicitly excluded from the initial release with all game-dependent MOD APIs visibly unavailable.
- The MOD runtime source audit has no known lifecycle, permission, crash-recovery or data-integrity blockers, and the queued-event/stop/revoke/start regression suite is compiler-checked and executed after the freeze is lifted.
- The final IPA path includes the actual WASM XCFramework and the required Bootstrap/ModMenu dependencies; a release workflow—not the diagnostic workflow—produces the complete Minecraft IPA.
- A real SideStore-signed executable pair validates the canonical fingerprint profile, and post-signature framework/load-command/fingerprint checks pass.
- The same-Bundle-ID replacement path preserves the original XAL scheme and passes launch plus Xbox sign-in validation on the target iPhone. The old official app is not removed before the replacement is ready.
- The full static source audit has no unresolved source-side blocker, and the Phase 4 exit decision is explicitly recorded before any build/test/CI/Cargo/XCFramework/package/sign/install/device-validation operation.

No build, compile, tests, CI, Cargo, XCFramework generation, IPA packaging/signing, installation, or device validation was performed in this pass. The user's freeze remains active. No final usable BeMod IPA exists yet.


## 2026-12-31 09:10 JST — package identity cleanup across disable/remove/update/import

- Found stale isolation records when a package was disabled or removed after background suspension had already stopped its live session: UI previously gated cleanup on `activeMODIDs`, so old exact identities could remain `desiredEnabled=true` and consume isolation-store slots. Disable/remove now clean records even without a live handle; fallback cleanup runs if no runtime composition exists.
- Import/update now stop the previous identity and clear its durable desired-enabled state before replacing package bytes, while preserving package activation. Failed import/update rollback restarts the previous selection through `BeModHostRuntimeComposition.startEnabledPackages()` so the startup recovery gate runs first. This avoids bypassing an incomplete package journal.
- Source commits: 5dd8512ee434fe843f2d2cb7e74071d730e2323b, 4fd45977b9dcc73a8b2dc634fb299ffe327a0658, 9f5462db8cd689bfcef9a0c4347211b4db3d8bd7, 5c3e44e2669f9bc09c091186d5d24b8146256b1e.
- No tests/build run. Package update/import failure injection and active/inactive removal tests remain to be executed after freeze.


## 2026-12-31 09:12 JST — inactive identity cleanup regression

- Added BeModInstallableWasmRuntimeCoordinatorTests coverage proving stopLiveSessionPreservingActivation clears an inactive/stale identity's desiredEnabled bit while preserving the user's package activation selection. Commits: b83d258d37bc8df3ff815c6291d51a0dbc278209, f22fafabc042538d64911f98141ad115c5d77ee2.
- Test remains unexecuted under the freeze.


## 2026-12-31 09:14 JST — identity cleanup failure visibility

- `stopLiveSessionPreservingActivation` now throws when isolation-store reconciliation fails instead of silently ignoring per-record errors. Import/update paths abort replacement when stale identity cleanup cannot be persisted; update rollback best-effort cleanup preserves the original update error. Coordinator regression test updated to use the throwing API. Commits: 403c0c9f0431fdf54ff58f78b97c2901d59b28b6, a6fc5a8488f5157037667c2ffbd0ba7d86ee8807, dd5eba5d1e70bb0fc8ddff25982619ff62158339.
- No compiler/test run.


## 2026-12-31 09:16 JST — package journal recovery before rollback restart

- Corrected the import/update failure path: `BeModHostRuntimeComposition.startEnabledPackages()` only gates host health recovery; it does not itself recover the installable-package transaction journal. Failure handlers now explicitly call `InstallableModPackageUpdateCoordinator.recoverIfNeeded(...)` with the permission store before restarting the restored package selection. Update recovery reconstructs file-backed stores on a detached worker; failed cleanup/recovery suppresses restart and surfaces a combined error. Commits: 4a00bd287a3b9abbf76f3b29a20e8ba92c9d6c81, a94e0c7a23edd71a868661311e9aa78c345a4093, 84fa8b82050900cf53db0328c5647a5a0b2e399b.
- No tests/build run; failure-injection verification remains post-freeze.


## 2026-12-31 09:18 JST — canonical fingerprint schema versioning

- Added explicit canonical fingerprint schema version 1. The packager writes `BeModCanonicalExecutableFingerprintVersion=1` alongside the canonical SHA-256; the runtime provider rejects missing/unknown versions before trusting the digest. The packager removes stale version metadata before regenerating it. Python and Swift tests assert the versioned metadata/constant. Commits: b748dd47b8d5afdd6f04dcbaad162fb5a7bed30f, da965471c4f50f8768b1922986587afe87b0b44a, a6bfeb2a727c7155884b4b7887eaecd11db3717e, 4d80dbbdd65f2c683e2410ae9759a841c343d485, 8ab143823595e2880b8d90ad5cf1eef2b64c1482.
- Tests not run; exact SideStore-signed pair still required to prove canonical stability after signing.


## 2026-12-31 noon closeout plan (JST, checkpoint 09:18)

| Window | Workstream | Noon exit evidence |
|---|---|---|
| 09:18–09:45 | Permission/event/stop races and lifecycle lock-order audit | Source-reviewed regression coverage for in-flight and queued events, stop/start, revoke, idempotent teardown; remaining tests listed explicitly |
| 09:45–10:25 | Signed fingerprint and tamper detection | Python/Swift canonicalization parity review, versioned metadata, malformed-command rejection and adversarial test vectors; exact SideStore pair status recorded |
| 10:25–10:55 | XAL and app coexistence | Analyze user-provided static report if available; distinguish ASWebAuthenticationSession session callback from app-level URL routing; no bundle-ID change without evidence |
| 10:55–11:35 | UI, package management, crash recovery | Final pass over all SwiftUI callbacks, package transaction journal, stale identity cleanup, native selection marker, WASM interrupted-session recovery |
| 11:35–12:00 | Phase 4 gate and handoff | Close or enumerate every source-side blocker, update roadmap/memo, define exactly what may enter Phase 5 |

**Forecast:** Source-side audit closure and a prepared regression suite are achievable by noon if no new source blocker appears. A verified, installable final IPA is not a responsible noon commitment: all tests/builds remain frozen until Phase 4 exits, and exact SideStore-signed fingerprint and XAL callback evidence are still external gates. No diagnostic or intermediate IPA will be presented as the final deliverable.


## 2026-12-31 09:20 JST — signed MOD update pipeline moved off UI actor

- Final UI audit found `BeModReleaseUpdateCoordinator.updateMOD` performed archive inspection, package transaction, synchronous health checks and rollback after async feed/download awaits, while the SwiftUI callback remained on the main actor. Moved feed verification, package scan, stop, download/install, health checks, journal recovery and rollback restart into one detached user-initiated task. UIKit lifecycle flags are sampled before handoff; the view actor remains free to update progress and errors.
- Commit: 20c4f2dc3f1e2a6cbf40eb86bf9975715466cfeb.
- No build/test run; verify Swift concurrency/sendability and UI responsiveness after freeze.


## 2026-12-31 09:21 JST — detached update capture hardening

- Froze the validated pinned-key dictionary into an immutable `let` before crossing into the detached update task, avoiding capture of a mutable local in a concurrently executing closure. Commit: d111a124dd457bea61b8acd9f463d01a5c1b1f36.
- Static concurrency review only; no compiler run.


## 2026-12-31 09:24 JST — remaining signed network workflows moved off UI actor

- Moved signed release-feed checks (including trust-store reads and package scans), community catalogue signature verification/sequence persistence, community artifact download, and host IPA download/verification into detached utility tasks. Pinned key dictionaries are frozen as immutable values before handoff; UIKit/Bundle metadata is sampled before background work.
- Commits: 05e479adf5e0c0e0ace20293efc1b49e7af43b9c, 17fe2ff7daf53360be3c45ba3500dd599d6c70ce, 65be10708470bc2363f72624c9047d6b8929238f, 607ffab37b075f7c9df494b90767752bcd06bda0.
- No tests/build run; Swift concurrency and main-thread responsiveness still require post-freeze validation.


## 2026-12-31 09:28 JST — atomic stopped-identity normalization

- Hardened the inactive/stale identity cleanup: after the manager synchronously confirms teardown, `BeModRuntimeIsolationStore.markAllStoppedAndDisabled(forMODID:)` atomically disables every exact identity for that MOD ID and normalizes non-quarantined stale `.running`/`.stopping`/`.ready` states to `.discovered`. `.failed` and `.quarantined` states remain preserved. This avoids leaving `.stopping` records that could block a same-process restart after a previous teardown write failure, and avoids partial per-record updates.
- Wired this into coordinator stop, permission revoke, update-preserving stop, and UI fallback paths when no composition exists. Added store and coordinator regression tests for idempotence, stale-state normalization, quarantine preservation and activation preservation.
- Commits: 1947283813b7d4f11a46ef1e2b53c9f13e112682, ce93fb3ada28efa80e1e306f46dac452324f091c, 11f15acbaaef86c46aa07c079ce13bc7c47584fe, baab64117eefc4b36b7d4beb44a54b399944262d, 5d8b1975a2b1c69e1b3a5bb61c50765b791c8e8a.
- No tests run.


## 2026-12-31 09:31 JST — XAL report extractor correction

- Static review caught an escaped-regex defect in `ipa_xal_callback_report.py`: the printable ASCII regex had double backslashes, truncating/omitting strings and invalidating the XAL evidence report. Corrected it to match complete printable runs and expanded probes for AuthenticationServices/Safari APIs, XAL web event hooks, URL dispatch selectors, and Microsoft XAL Keychain access-group/SecItem APIs. Added a regression test with binary NUL separators.
- Commits: e1d1c9af651d361c613aabd85a239f98b6e97bec, 27123ee929fdade5f1db64c91f799861286c3b17, 6f66f14f9547381d6ddb4113db30bd3872abccb2.
- No test run. This report is now a more useful static triage tool but still cannot prove the runtime callback path.


## 2026-12-31 09:33 JST — XAL coexistence evidence refined

- Apple’s official `ASWebAuthenticationSession` documentation explicitly guarantees that only the calling authentication session receives its callback, even when multiple apps register the same callback URL scheme: https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession. Therefore a duplicate `ms-xal-...` scheme is not inherently fatal if Minecraft’s XAL path uses this API.
- Microsoft’s older XAL iOS setup guide requires registering the `ms-xal-<clientId>` URL scheme and configuring Keychain Sharing group `com.microsoft.xal`: https://github.com/MicrosoftDocs/xbox-live-docs/blob/docs/xbox-live-docs-pr/get-started/setup-ide/managed-partners/xcode-ios/other/live-ios-get-started-xsapi.md. XAL sign-in docs also expose `XalPlatformWebSetEventHandler`: https://github.com/MicrosoftDocs/xbox-live-docs/blob/docs/xbox-live-docs-pr/features/identity/auth/auth-mobile-xal/live-xal-sign-in.md.
- Two independent questions remain: (1) does Minecraft 1.26.71's Xal.framework use ASWebAuthenticationSession or app-level URL dispatch/custom WebView; (2) does the SideStore-signed app have a usable XAL Keychain access group after re-signing? The supplied decrypted IPA has no embedded entitlements, so it cannot answer the second question. The expanded report now scans for both browser/callback and Keychain symbols/strings.
- Coexistence strategy remains non-destructive: keep the original app/worlds untouched and prefer a separate BeMod Bundle ID. Do not change the Bundle ID or claim XAL solved until the exact Xal.framework report and signed-entitlement evidence are reviewed.


## 2026-12-31 18:00 JST — user-supplied exact-build XAL static report

- User ran `Tools/ipa_xal_callback_report.py` against `Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa`. The report confirms bundle `com.mojang.minecraftpe`, version `1.26.71`, build `1.26.71.01`, and the exact registered scheme `ms-xal-000000004c17c01a` (alongside `minecraft` and Facebook's scheme).
- Both `minecraftpe` and `Xal.framework` are present. The main executable depends on `@rpath/Xal.framework/Xal`; Xal.framework links AuthenticationServices, SafariServices, WebKit, Security, and Foundation. The report finds SISU strings (6 in minecraftpe; 39 in Xal.framework) and WEBKIT strings in the main executable.
- Interpretation: this confirms the expected XAL/SISU framework and browser/authentication dependencies are packaged in the exact target build. It does **not** identify whether the callback is delivered through ASWebAuthenticationSession's session-scoped completion or app-level URL routing; no callback selector/handler or runtime trace is established by these string/dependency matches.
- User has explicitly authorized same-Bundle-ID replacement and accepts possible loss of official Minecraft app data. The release strategy is therefore a single installed app with `com.mojang.minecraftpe`, retaining the original XAL scheme verbatim. This avoids simultaneous duplicate scheme registrations by design, but does not itself prove sign-in works after SideStore re-signing.
- Existing packager `tools/prepare_minecraft_ipa_dual.py` already validates the exact XAL scheme and preserves the source URL types; no fabricated client ID, redirect scheme, or new XAL callback implementation should be added. Do not install or remove the current Minecraft app until a complete signed replacement IPA and its integrity/install checks are ready.
- Remaining XAL release evidence: inspect the actual Xal.framework callback implementation or obtain a controlled exact-build sign-in trace; inspect post-SideStore entitlements/Keychain access-group availability; verify Xbox sign-in after the replacement install. This remains an external validation gate and does not justify hooking/swizzling UIApplication URL delivery without evidence.
- No build, test, CI, packaging, signing, install, or device validation was performed.


## 2026-12-31 09:35 JST — Xal.framework version surfaced

- Extended the XAL report to include embedded `Xal.framework/Info.plist` identity/version fields when present, with malformed/missing metadata handled explicitly. Added a synthetic IPA regression test for framework version extraction. Commits: 3c8e337332fb847ba92501763388225c25b0e9c4, 31f28c2c00ae72f52d76e088b27fea49ae889160. Unexecuted.


## 2026-12-31 09:38 JST — XAL report now inspects signed app entitlements

- Integrated the existing read-only IPA identity parser into the XAL report. It now reports CodeDirectory Team ID, selected XML entitlements (including `keychain-access-groups`), DER-entitlement presence, and embedded provisioning-profile presence alongside Xal.framework browser/callback probes. Added a synthetic signed-Mach-O IPA regression test proving `com.microsoft.xal` keychain-group extraction.
- Commits: 74636b8ebea2a2f9fa833627184abd9fdd155433, 5375f294652efee30f4b760fbb5d4317b7d24727. Unexecuted. DER-only entitlements are flagged but not decoded by the current parser.


## 2026-12-31 — exact-build direct-caller report

The user's a-Shell report from the exact Minecraft 1.26.71.01 IPA found:
- Direct ARM64 BL-immediate callers to `0x10001d05c` (`drawFrame` entry): 0.
- Direct BL-immediate callers to `0x10001e628` (`enqueueForMainThread:` entry): 0.
- Direct BL-immediate calls to `0x100022418`: 109.
- Direct BL-immediate calls to `0x100023a7c`: 85.
- The call at `0x10001e644`, inside the function beginning at `0x10001e628`, targets `0x100022418`.

Interpretation is deliberately limited: the zero counts do not mean the methods are unused; virtual/indirect calls, Objective-C dispatch, and tail calls are outside this scanner. The `0x10001e644` edge confirms an internal call from the enqueue method to the `0x100022418` routine, but does not identify that routine's semantics. The large caller counts for the latter two addresses require caller-family clustering rather than dumping every callsite. A compact summary mode was added to show branch contexts inside the two relevant function bodies. No runtime/thread/lifetime or safe-hook claim follows from this static report.


## 2026-12-31 — direct-caller summary and function-boundary correction

The user's compact a-Shell run established that the address previously labelled as the `drawFrame` entry, `0x10001d05c`, is **not** an `LC_FUNCTION_STARTS` function boundary. It is an instruction inside the function beginning at `0x10001ce54`; at `0x10001d05c` the decoded instruction is `mov x0, x19`, followed by `bl 0x107c21ebc` at `0x10001d060`. The earlier label “drawFrame entry” is withdrawn. The containing function's identity still requires corroboration; do not assume the entire function is definitively drawFrame solely from this boundary report.

The compact report also confirms:
- The function beginning at `0x10001e628` is a function boundary and contains `bl 0x100022418` at `0x10001e644`.
- `0x100022418` has 109 direct BL callsites and `0x100023a7c` has 85 callsites; these should be clustered by caller-function family before selecting further inspection targets.
- The summary emitted 67 distinct caller functions across the requested targets. Decoder backend was `project_partial_decoder`; register dataflow was unavailable.

The scanner's default lifecycle target/context was corrected from the interior address `0x10001d05c` to the containing function start `0x10001ce54`. This is a source-analysis correction only. It does not establish runtime reachability, queue-consumer thread identity, Tick/Render semantics, object lifetime, or hook safety. No build, test, CI, packaging, signing, install, or device validation was run.


## 2026-12-31 — caller-family summary tooling

The direct-caller scanner's compact output now groups each requested target's direct BL callsites by LC_FUNCTION_STARTS caller function, reports the number of unique caller functions, and prints the 24 most frequent caller functions. This keeps the next exact-build inspection bounded and avoids dumping all 194 callsites. The change is analysis-only; it has not been run against the IPA yet. Commit: 306b4e0e3e5bc5bd99a9199b9ba62ee2f541b735. No build, test, CI, packaging, signing, install, or device validation was run.


## 2026-12-31 — shared producer-caller triage

The user's latest compact a-Shell output reports 109 direct BL callsites to `0x100022418` grouped into 67 caller functions, and 85 direct BL callsites to `0x100023a7c` grouped into 47 caller functions. The highest-frequency caller starts overlap across the two targets (including `0x1052b5974`, `0x1052defa4`, and `0x1052b43e0`), making shared caller functions the highest-value next inspection set. These counts are per-target and are not proof that the calls execute at runtime.

The compact scanner was extended to intersect the caller-function sets for the two producer targets and emit bounded instruction windows around their direct callsites, prioritizing the 12 most frequent shared functions. This avoids asking the user to inspect all 194 edges. The selection explicitly excludes the two lifecycle/context targets with zero direct matches. Source commits: `5711fb5fe02b4187b69dc68b4cd1b2115c7dd5b9` and correction `90cdcc9642b0a4a53f7afce5420c66b03c5d22d3`. The enhanced script has not yet been run against the IPA. No build, test, CI, packaging, signing, install, or device validation was run.


## 2026-12-31 — game-adapter integration source audit

A read-only review of `BeModGameAdapterEvidence`, `BeModGameAdapterRegistry`, `BeModGameEventDispatcher`, `BeModHostRuntimeComposition`, `BeModHostGameFingerprintProvider`, `BootstrapSnapshotBridge`, and `BIModAPI.h` confirms that the host-side adapter contract, evidence gate, copied-snapshot boundary, event coalescing, and WASM dispatch infrastructure are present in source.

The same review does **not** establish a concrete Minecraft 1.26.71.01 adapter. The composition root defaults its evidence verifier to deny all adapters, and `registerGameAdapter` requires a caller-supplied implementation. No reviewed evidence bundle currently proves Tick/Render callback addresses, game/render thread affinity, object layout, shutdown lifetime, or reversible installation for this exact executable. The native MOD ABI header itself explicitly states that it is a draft and that player/entity/world/render hooks are not established. Consequently, the adapter protocol and event dispatcher must not be described as a working in-game hook path, and no Tick/Render-dependent MOD (including F3 telemetry or entity culling) can be marked functional.

Release blocker: implement and wire an exact-build adapter only after the binary caller analysis and thread/lifetime evidence are complete; then supply a verifier that validates the referenced evidence artifacts rather than merely accepting syntactically complete IDs. Keep all game capabilities denied by default until that gate is satisfied. This is a static source-review finding; no build, test, CI, packaging, signing, install, or device validation was run.


## 2026-12-31 — shared producer callsite windows (user-verified a-Shell run)

The user ran the enhanced compact scanner from commit `90cdcc9642b0a4a53f7afce5420c66b03c5d22d3` against the exact Minecraft 1.26.71.01 IPA. It reports 47 caller functions shared by direct calls to both `0x100022418` and `0x100023a7c`. The highest-ranked shared functions include `0x1052b5974`, `0x1052defa4`, `0x1052b43e0`, and `0x1052e4eb4`.

The emitted windows show a highly repeated local pattern: a candidate object/pointer is checked for null, passed in `x0` to `0x100022418`; if the return is non-null, a stack-local output address is passed in `x1` to `0x100023a7c`; immediately afterward the caller updates a field at object offset `+8` using `ldaxr` / `stlxr` and a decrement/retry loop. This is consistent with a common reference-counted ownership/release or weak/strong-reference helper family. The exact semantics of the two callees are not yet proven, so the report does not label them as a particular C++ runtime primitive.

Triage decision: the 47 shared functions are now treated as a likely generic lifetime/ownership family, not as Tick/Render candidates. Do not hook either helper or any of these caller functions on the strength of this pattern. The next static-analysis step is to resolve the two helper bodies and trace their callers upward only if this distinguishes game lifecycle/update paths from generic ownership machinery. The partial decoder emitted some raw `.word` instructions and no register dataflow; therefore argument/object semantics remain provisional.

This is a user-run static analysis result, not runtime evidence. It does not establish Tick/Render addresses, thread identity, object layout, reachability, or hook safety. No build, test, CI, packaging, signing, installation, or device validation was performed.


## 2026-12-31 — user confirmation: single-install replacement

The user explicitly confirmed that the official Minecraft app and BeMod do not need to be installed simultaneously. The intended deployment is replacement of the official app, not side-by-side coexistence. This supersedes earlier audit language treating duplicate custom URL-scheme routing or Bundle ID coexistence as a release blocker. Keep the original Minecraft Bundle ID and XAL URL scheme unchanged. XAL post-SideStore authentication/Keychain validation remains separate and unresolved. This confirmation does not lift the previously established Phase 4 / Phase 5 build-and-packaging freeze.
