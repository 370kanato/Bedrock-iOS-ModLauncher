# BeMod noon release audit — 2026-12-31

Target: Minecraft Bedrock iOS 1.26.71.01 / arm64  
Branch: `feature/bemod-foundation-integration-20261230`  
Deadline requested: 2026-12-31 12:00 JST  
Audit mode: source-only; the user's Phase 4 / Phase 5 freeze remains in force.

## Executive decision

The source work has advanced, but **Phase 4 is not ready to exit** and no final IPA can honestly be promised by noon. The remaining hard blockers are (1) a verified post-SideStore-signing executable identity scheme, (2) an evidenced Xbox XAL callback route that permits coexistence, and (3) unexecuted concurrency/recovery regression coverage. Do not weaken the fingerprint gate, change the XAL scheme speculatively, replace the original app, or run builds/tests/CI/packaging/signing/install/device validation before the documented Phase 4 exit.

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
6. Authenticate that manifest with a dedicated offline Ed25519 release key and a pinned public key in the runtime. Do not reuse a MOD feed key for host-binary provenance, embed a private key, or treat an unsigned Info.plist hash as publisher authenticity.
7. Add vectors for pristine input, correctly patched unsigned image, correctly re-signed image, changed executable byte, changed load command, changed UUID, malformed signature range, duplicate signature command, and manifest tampering.

### Release gate

The repo has no proven pre-sign/post-SideStore-signed binary pair or dedicated host-fingerprint signing-key provisioning path in the current release tooling. Therefore the exact normalization rules and signature trust path cannot yet be proven. Keep the game-adapter evidence verifier deny-all and all Tick/Render/player/world/entity APIs unavailable. WASM-only package execution remains independent of game adapter admission.

## XAL authentication and app coexistence

The supplied Minecraft IPA reports:
- Bundle ID: `com.mojang.minecraftpe`
- URL schemes include `minecraft` and `ms-xal-000000004c17c01a`
- XAL client ID suffix: `000000004c17c01a`

Microsoft's Xbox Live XAL sign-in documentation constructs the redirect URI as `ms-xal-` + client ID + `://auth`. Apple's current custom URL scheme documentation explicitly warns that when multiple apps register the same scheme, the app targeted by iOS is undefined. Therefore:

- A distinct BeMod Bundle ID alone does **not** remove the XAL collision if both apps register the same `ms-xal-000000004c17c01a` scheme.
- Replacing the XAL scheme with a BeMod-specific scheme is not a valid fix unless the Xbox/XAL client registration and redirect contract authorize that exact redirect URI. No such registration or 1.26.71 callback evidence is currently available.
- A WebView/internal callback path could avoid OS scheme routing, but it is only a hypothesis until the exact Minecraft 1.26.71 sign-in flow is traced or observed.
- Same Bundle ID cannot coexist with the original installation. Do not replace it until a complete, proven backup/restore route for worlds and app data exists.

**Decision:** no Bundle ID or URL scheme change, no install over the original, and no auth-success claim. To close this blocker, obtain either (a) exact-build evidence that the callback is consumed internally, or (b) an authorized distinct XAL client/redirect registration, then validate both apps installed together without changing the original app or its worlds.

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
