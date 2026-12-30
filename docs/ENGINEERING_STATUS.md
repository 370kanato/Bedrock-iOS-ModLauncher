# BeMod engineering status — 2026-12-29

This is an evidence-based snapshot of the feature branch. It is not a release-readiness declaration. The user's explicit conditional authorization is: **builds/tests/CI/IPA work may begin only after all identified source and architecture blockers have been resolved.** This condition is not yet met; do not trigger validation workflows or build artifacts prematurely.

## Current working branch

- Branch: 'feature/bemod-settings-files-optimization-20261229'
- Base: '07191a51d2990f1bf4d2bced51b66f6fa4cf61bc'
- The branch is isolated from PR #9. Do not merge or open a PR into a build-triggering base without explicit permission.

## 1. Foundation and native loader

**Source implemented; not revalidated on this branch.** The project contains a C Bootstrap loader, native Framework registration/lifecycle ABI draft, activation-order persistence, dependency-first load plan, and failure snapshot model. The current public ABI remains draft 1.1. The game-version callback is reserved/unavailable. Do not call the ABI frozen or claim a complete lifecycle contract until the remaining failure, threading, and device gates pass.

## 2. Package format and management

**Source implemented; current branch changes not test-passed.** .bemod v2 static inspection, ZIP preflight, safe staging/extraction, package storage, listing, duplicate rejection, import, and removal source paths exist. Incoming folder archives are inspected and installed during package discovery. Package selection is desired next-launch state only. A stored package is not a running MOD.

The update coordinator now serializes install/activate, remove/deactivate, activation reconciliation, startup journal recovery, and activation rollback under a shared transaction lock. Regression test source covers remove/deactivate and exercises the coordinator recovery entry point; tests have not been run.

## 3. Files app workflow

**Source implemented at packager/store level; device behavior unverified.** The IPA packager sets and validates UIFileSharingEnabled=true and LSSupportsOpeningDocumentsInPlace=true on the main Minecraft app Info.plist. Canonical paths are:

- Documents/BedrockIOSMods/Packages — validated installed packages, arranged as <id>/<version>.
- Documents/BedrockIOSMods/Incoming — place .bemod or supported .zip archives here.
- Documents/BedrockIOSMods/Imported — successfully imported or duplicate archives moved here.

The app rescans on initial menu load, manual refresh, and app activation. It is not a continuous filesystem watcher. Direct add/move/delete/replace behavior in Files on the installed iPhone remains unverified.

## 4. External runtime and sandbox

**Wasmi source runtime exists; native integration is incomplete and unvalidated.** The branch now contains a Wasmi 2.0.6 interpreter crate, ABI v2 C boundary, bounded module/memory/fuel/stack/instance/call policies, no-WASI configuration, and a negotiated `bemod.log` import. A source audit found and corrected an unreachable logging-import admission guard in commit `d9ee284b526e57d3aeb1857f7341e682f6242268`. This correction is source-only and has not been compiled or tested.

The current Rust dispatcher still implements **logging only**. Permission-bearing Host API dispatch, guest buffer read/write protocol, game-state/render/input APIs, and actual Game Adapter calls are not implemented. The Swift bridge and manager are source seams; the XCFramework has not been generated, linked, or called by the app. No downloaded MOD execution is enabled.

## 4a. Runtime build and license gates

- `Cargo.lock` is not present yet. The exact Wasmi crate version is pinned in Cargo.toml, but this is not a complete transitive dependency lock.
- The full transitive license inventory has not been generated or reviewed. Do not infer it from Wasmi's dual MIT/Apache-2.0 license alone.
- Rust iOS device/simulator targets, XCFramework generation, Swift C-module linking, and ABI smoke tests remain unperformed.
- The build script deliberately refuses to package without Cargo.lock.

## 5. Minecraft API and SDK

**Draft only.** The current native host ABI exposes lifecycle registration, logging, a MOD data directory, and host version metadata. get_game_version is unavailable. No stable player/world/entity/block/inventory/render/HUD/input/game-thread API has been established. Capability registry entries are design candidates, not working APIs. SDK templates, compatibility negotiation, permission enforcement, mock-host tests, and a complete CLI remain open.

## 6. Data packs

**Partially source-implemented; not active in Minecraft.** `.bedatapack` is a separate BeMod-defined data-only format and must not be conflated with `.bemod`, Java datapacks, or native `.mcpack`/`.mcaddon`. Schema v1, strict manifest/file-set/hash validation, ZIP preflight/extraction, managed install/list/remove, Files picker import, Incoming auto-import, Mod Menu data-only listing, and a content-kind path/extension allowlist exist in source. Tests remain unexecuted. There is no verified Bedrock resource adapter, activation/deactivation path, or in-game application.

## 7. Updates and compatibility

**Partial source implementation.** The repository contains signed release-manifest verification, bounded HTTPS artifact download with SHA-256 verification, compatibility models, package update journaling, install/activate coordination, and recovery/rollback components. The complete trusted feed client, trusted-key lifecycle provisioning/rotation, update UI, startup health checks, Minecraft build fingerprint adapter, and end-to-end update/device validation are not complete. Host IPA/native Framework updates still require a newly signed IPA.

## 7a. Target IPA evidence workflow

A read-only Python inspector was added at `Tools/inspect_minecraft_ipa.py`, with a-Shell instructions in `docs/A_SHELL_IPA_INSPECTION.md`. It streams the IPA archive hash and reports the executable/arm64 hashes, Mach-O UUID, __TEXT hash, load commands, and exported names without requiring the IPA upload. The user ran the inspector on the exact target IPA in a-Shell and supplied validated JSON. The report now includes executable/arm64 hashes, Mach-O UUID, __TEXT hash, dylib dependencies, RPATH, build-version metadata, segment/section inventory, and exported names. Static metadata and exports do not establish safe hook contracts.

## 8. Developer experience, distribution, and optimization

**Partial source/docs; not release-ready.** Developer documentation and sample HelloMod exist, but the stable ABI/SDK and complete beginner-facing package toolchain are not finished. This branch adds a left Mods/Settings navigation, richer native/package cards, persisted System/Light/Dark appearance and density preferences, identifier visibility, diagnostics visibility, removal confirmation, manual package rescan, reset-to-default display preferences, and app version/build information. Package import/removal now disables conflicting UI actions and reloads package state after completion. It also keeps package scanning and archive operations off the SwiftUI UI task and reconciles stale package activation after discovery.

No profiling, compiler validation, tests, IPA packaging, signing, install, or device verification has been performed for this branch. Do not claim performance gains or UI correctness on device without evidence.

## Settings currently implemented in source

- Appearance: System / Light / Dark.
- Compact MOD cards.
- Show/hide MOD identifiers.
- Show/hide advanced diagnostics.
- Confirm before package removal.
- Manual package-folder rescan.
- Read-only storage paths (Packages, Incoming, Imported, State) and explicit runtime/update/API availability states.
- Reset display preferences to defaults, plus app version/build metadata.

Each implemented preference is persisted with @AppStorage and is connected to the corresponding UI behavior. Update channel, automatic checks, runtime permissions, and gameplay compatibility controls are intentionally not exposed as fake switches while their subsystems are absent.

## Next engineering gates

1. Re-review the full UI source for iOS 15 API compatibility, layout/accessibility, and state races.
2. Audit package import/remove/recovery locking, file replacement and corruption behavior; add focused test sources where needed.
3. Reconcile all architecture docs with the actual Documents/Incoming/Imported storage model and current implementation.
4. Inspect the actual generated app Info.plist configuration and then verify Files operations on device when the user permits an IPA build/install.
5. Select and integrate a supported WASM runtime only after its sandbox/host API contract is defined.
6. Keep game API, data packs, updater, SDK and distribution work evidence-tracked; do not mark any subsystem complete from documentation alone.
7. Run tests/build/CI and device gates only after explicit user authorization.


## Continued source audit: package path safety and scan diagnostics (2026-12-29)

- Package-store root preparation now validates the shared parent directory and each managed child directory one level at a time. This avoids using recursive directory creation through a pre-existing symlink at the managed BedrockIOSMods root.
- Direct InstallableModPackageStore.install(archiveAt:) now uses the same validated root preparation as package discovery/removal; it no longer has a separate recursive-root-creation path.
- The generic archive installer rejects a symlinked extraction destination parent.
- Added an unexecuted regression test source for direct installation through a symlinked shared root. It expects rejection before archive access or external writes.
- ModMenu now shows package scan failures directly in the Mods screen with the error detail and a retry action. Scan errors are kept separate from import/remove operation errors instead of being copied into the generic action-error field.
- These changes are source-only. No compiler check, test, build, CI, IPA, signing, installation, or device validation was run. The new regression test is not passed evidence.


## Continued source audit: state-path and Unicode archive hardening (2026-12-29)

- Activation-state writes no longer recursively create the State directory before checking its existing ancestor. The existing ancestor and State directory are checked for directory type and symbolic-link status; State is created one level at a time.
- Update-journal writes now apply the same parent-by-parent checks, preventing a pre-existing symlink at the State directory from redirecting journal writes.
- Added unexecuted regression test sources for symlinked activation-state and journal parents.
- Archive path collision keys now apply canonical Unicode normalization followed by locale-stable case folding. This closes the NFC/NFD equivalent-name gap left by plain lowercasing.
- Added an unexecuted regression test for canonically equivalent Unicode archive paths.
- Source review also reconfirmed that invalid or unsupported archives are intentionally left in Incoming, while successful and duplicate archives move to Imported. However, the current best-effort import path does not surface per-file failure reasons in the UI; this remains a usability/diagnostics gap for a later change.
- Validation boundary: these changes were committed to the feature branch only. Tests remain unexecuted; no compiler, build, CI, IPA, signing, install, or device validation was run.


## Continued read-path audit: state and journal ancestor validation (2026-12-29)

- Activation configuration reads now validate the State directory and its immediate ancestor when present, before checking or reading the configuration file. This rejects a configuration reached through a symlinked State or BedrockIOSMods directory.
- Update-journal reads now perform the same ancestor validation. Existing write-side checks remain in place.
- Added unexecuted regression tests that place valid JSON outside the managed root and attempt to read it through a symlinked State directory; both activation and journal paths must reject the read.
- These checks complement the previous symlink-parent write tests. They are source-level changes only; no tests or compiler validation were run.


## Continued journal cleanup audit (2026-12-29)

- A follow-up review found that journal `clear()` validated the journal file itself but did not independently validate its parent chain. A journal located through a symlinked State directory could therefore have been deleted outside the managed root.
- `validateExistingFile()` now validates the State directory and its immediate ancestor before file metadata checks or deletion.
- Added an unexecuted regression test asserting that cleanup through a symlinked State directory is rejected and the external journal remains present.
- No test/compiler/build/CI or device validation was run.


## Continued Incoming archive diagnostics (2026-12-29)

- Added a structured package scan result that carries installed packages plus per-file Incoming import issues, while preserving the existing `installedPackages()` convenience API.
- Incoming .bemod/.zip failures now report the filename and localized reason to the Mods screen. Invalid files remain in Incoming; the UI directs users to fix/remove them in Files and rescan.
- Also report failures when the Imported directory cannot be prepared, when an Incoming entry is not a regular non-symlink file, and when moving successful/duplicate archives into Imported fails. Previously swallowed duplicate-move errors are no longer silent.
- Added regression assertions that an invalid Incoming archive is reported with a non-empty reason and remains available in Incoming. Test source is not executed.
- Source-only change. No compile, test, build, CI, IPA packaging/signing, install, or device validation was performed.


## Continued package scan request sequencing review (2026-12-29)

- Static review found that a Files/app-foreground rescan request could be dropped if another package scan was already in flight: the second call returned at the in-flight guard after resetting the cached-load flag.
- Added a deferred rescan-request flag. A rescan requested during an active scan is now queued and starts after the current scan completes, provided no package operation is still working.
- This is a source-level sequencing fix only. No concurrency test, compiler validation, build, CI, IPA, signing, install, or device check was run.


## Pre-build source audit continuation (2026-12-29)

- Incoming import diagnostics now use structured per-file issues and display the first 20 entries to avoid an unbounded SwiftUI list. The UI states when more than 20 issues exist.
- Package/archive validation errors now conform to `LocalizedError` and expose their existing human-readable descriptions through `localizedDescription`, so the Incoming diagnostics can show meaningful reasons instead of generic NSError text.
- Fixed a source-generation formatting defect found during static re-fetch: a literal escaped newline had entered the ModMenu state declaration. It was replaced with a real source newline and all reviewed touched files were re-fetched; no literal backslash-n sequences remain in those files.
- Coalesced a queued foreground rescan with the post-import/post-removal scan so the same requested refresh does not trigger a redundant second scan.
- Crash-interruption review: the package store's install path uses private `.incoming-UUID` and `.bemod-staging-UUID` directories. A process termination bypasses `defer` cleanup, so discovery now removes only direct-child directories with those reserved prefixes while holding the package filesystem lock. Unrelated hidden directories and symlink/non-directory entries are not removed.
- Added a regression test source for abandoned private staging-directory cleanup, alongside the Incoming invalid-archive report/preservation assertion. These tests remain unexecuted.
- Static source review confirmed the workflow's manual iOS ModMenu compile list includes the package archive preflight, ZIP central-directory preflight, installer, and store archive extension source files. This is a source-list inspection only, not a build result.
- Current implementation branch head at this documentation update: `bd6b97ba6fbde7cbaa0645943252102ac161511e` (75 commits ahead, 0 behind the recorded base `07191a51d2990f1bf4d2bced51b66f6fa4cf61bc`).
- No compiler, tests, workflow, CI, framework build, IPA packaging/signing, installation, or device validation was performed. Build/test authorization remains withheld; this branch is still pre-build.


## Recovery-path audit and diagnostic error contract (2026-12-29)

- Reviewed activation persistence, journal recovery, install/remove transaction serialization, and the ModMenu startup recovery call path. Pending journal recovery restores the previous activation set and only removes a newly installed package when ownership was explicitly recorded; committed transactions with missing packages restore the previous activation state.
- Confirmed source-level lock ordering remains transaction lock → package filesystem lock → activation/journal store locks for coordinated operations. Incoming import uses a separate serialization lock before entering the coordinator; the inspected paths do not introduce a reverse acquisition of the incoming lock.
- Custom package validation/store errors now expose their existing descriptions via `LocalizedError.errorDescription`. The localized witness declarations were re-fetched and corrected to sit on the intended error enums (not nested runtime/entry-kind enums).
- Reviewed Settings controls: appearance, compact cards, identifier visibility, advanced diagnostics, removal confirmation, storage paths, manual rescan, reset, app/build metadata, and explicit unavailable runtime/update status. No fake update or WASM control was found in the reviewed section.
- No runtime concurrency test, test suite, compiler check, build, CI, IPA, signing, installation, or device validation was performed.


## Transaction-locked activation reconciliation (2026-12-29)

- Found a race in the previous discovery flow: activation reconciliation consumed the package list captured before acquiring the coordinator transaction lock. A concurrent install between discovery and reconciliation could therefore be omitted from the stale snapshot and have its newly enabled reference removed.
- Added a package-store identity scan that does not import Incoming files, and added a coordinator overload that re-reads installed package references while holding the transaction lock and package filesystem lock before reconciling activation.
- Updated ModMenu discovery to use the transaction-locked fresh-store reconciliation path. This preserves the existing Incoming import ordering while preventing a stale scan snapshot from deactivating a concurrently installed package.
- Added regression test source simulating Files-app package removal with stale activation and confirming reconciliation uses current store state without importing a pending Incoming archive. Test is unexecuted.
- Stale staging cleanup is age-gated to directories whose modification time is older than 24 hours; fresh reserved staging directories are preserved to avoid deleting an active direct installer operation. Test source covers stale cleanup, unrelated hidden-directory preservation, and fresh staging preservation.
- Source-only. No tests, compiler, build, CI, IPA, signing, install, or device validation.
- Implementation head at this source review point: `c50d6d617012d56ce5cf2e45d7b7a109847ce2e1` (87 commits ahead, 0 behind base).


## Final source-only pre-build pass (2026-12-29)

- Re-fetched the latest package store, installer, preflight, inspector, coordinator, ModMenu view/overlay, and regression test files from the working branch.
- Static consistency checks on the fetched files found balanced raw brace counts and no literal escaped-newline sequences. LocalizedError witnesses were checked to be placed after the intended error descriptions. These are text-level checks, not Swift parsing or compilation.
- Added a stronger coordinator regression test that checks activation is retained for a package present in the canonical store, then removed when that package is externally removed, while a pending Incoming archive remains untouched.
- Latest implementation source head: `6545c550a073ab8a95665cae8a918d9244a7c629` (90 commits ahead, 0 behind base `07191a51d2990f1bf4d2bced51b66f6fa4cf61bc`).
- Pre-build blockers remain explicit: current branch has not been compiled or tested; actual iPhone Files folder visibility and import/remove flows are not device-verified; WASM execution, stable Minecraft game APIs, trusted update-feed client, startup health checks, and full SDK/CLI contract remain incomplete. Foundation freeze gates 0–7 are not complete.
- No compiler, tests, CI, build, framework archive, IPA packaging/signing, install, or device validation was performed. Stop here before build as requested.


## Continued pre-build handoff audit (2026-12-29, 20:02 JST)

- Re-read the project memory before continuing and compared the implementation branch with its recorded base. The branch is still 92 commits ahead and 0 behind base `07191a51d2990f1bf4d2bced51b66f6fa4cf61bc`.
- Re-fetched and reviewed the current ModMenu async load/import/remove sequencing, overlay startup recovery call path, package transaction coordinator, update journal persistence/recovery, and the update/API/foundation design documents.
- Source-level review confirms that package install/activation, removal/deactivation, activation reconciliation, and journal recovery are routed through the shared transaction coordinator in the inspected host integration. The package store uses a recursive process-wide filesystem lock because coordinator operations call store methods while holding the transaction lock. Incoming import serialization remains separate and is acquired before coordinator entry; the reviewed call paths preserve the documented lock order.
- The ModMenu foreground path explicitly resets its one-shot load guard before requesting a rescan. Requests arriving during an active scan are queued; import/remove completion clears the queued request and performs a fresh scan. This is a static control-flow review, not a concurrency proof.
- Update architecture documentation correctly distinguishes source-integrated package journaling from unimplemented feed/runtime/health-check functionality. Capability registry and platform foundation remain design candidates, not implemented game APIs.
- No new source defect was confirmed in this pass. Do not treat this as a clean compile or runtime result: Swift actor isolation, SDK availability, framework linkage, filesystem race behavior, and UI lifecycle behavior still require compiler/tests/device evidence.
- The branch is not ready to be called a frozen, complete MOD platform. Blocking gaps remain: no current-branch compile/test evidence; Files app behavior not checked on the target iPhone; WASM runtime and enforced capability/permission API absent; stable Minecraft Game Adapter APIs absent; trusted update-feed integration and startup health checks absent; SDK/CLI and full compatibility contract incomplete.
- No compiler, tests, CI/workflow, framework build, IPA packaging/signing, install, or device validation was started. The user’s instruction to stop immediately before build/test remains in force.


## 2026-12-29, continued source-only security pass

- Hardened artifact staging-directory setup: the downloader no longer recursively creates a caller-provided staging path. It requires an existing non-symlink directory parent, creates only the final staging directory level, and validates the resulting directory. This reduces the risk of recursive creation traversing a pre-existing symlink. The caller must supply an app-owned parent; broader path-chain guarantees and runtime race behavior still need platform testing.
- Bounded signed release-manifest envelope input before Base64 decoding and after decoding (1 MiB payload cap), and required the Ed25519 signature to have its exact 64-byte length. Added source-level regression tests for oversized payload rejection and malformed signature length/diagnostic.
- These are source and test-source changes only. The new and existing tests were not executed; no Swift parser/compiler, CI, build, IPA, signing, install, or device validation was run.
- No trusted release key ring, release-feed client, downloader-to-package-store transaction, runtime activation, or startup health-check flow was added. Those remain implementation gates rather than implied capabilities.


## Additional staging-path regression coverage (2026-12-29)

- Added `BeModArtifactDownloaderTests.swift` with source-level cases for a symlinked immediate parent and a symlinked staging directory. Both assert rejection before any network transfer is attempted.
- Swift Package Manager declares the test target over `Tests/BedrockModCoreTests`, so the new test source is within the target's conventional source directory. This was checked from `Package.swift`; no package resolution, build, or test discovery was executed.
- Tests remain unexecuted. The source change does not close filesystem race or real-device validation gates.


## Framework source-list consistency correction (2026-12-29)

- The manual iOS Framework workflow's explicit BedrockModCore `swiftc` source list omitted `BeModReleaseManifestVerifier.swift` and `BeModArtifactDownloader.swift`, even though these files are part of the Swift Package target. Added both files to the explicit framework source list so the packaged BedrockModCore module can expose the existing release-security primitives.
- Inspected workflow triggers: this workflow runs on push/PR only for `audit/**` branches and on explicit manual dispatch. The current feature branch is not an `audit/**` branch; no workflow was dispatched or executed.
- This is a source-list/documentation correction only. No compiler, test, CI, build, framework archive, IPA, signing, install, or device validation was performed.


## Additional pre-build reliability and workflow audit (2026-12-29)

- Artifact downloader now preserves cooperative task cancellation (including `URLError.cancelled`) as `CancellationError` instead of collapsing it into a generic transport failure. Its existing deferred cleanup still removes the incomplete staging file. This source change has not been compiled or exercised.
- Pinned the direct GitHub Actions dependencies in `.github/workflows/one-shot-ipa-validation.yml` to the same full commit SHAs used by the regular workflow: checkout and upload-artifact.
- Ran the independent direct-reference format check against both workflows. It classified all 6 references in `build-hello-mod.yml` and all 3 references in `one-shot-ipa-validation.yml` as full commit SHAs, with no unresolved direct references. This check does not verify that the referenced commits are authentic/upstream-correct and does not inspect transitive dependencies.
- No tests, compiler, workflow, CI, framework build, IPA packaging/signing, install, or device validation was run. Foundation freeze gates remain open.


## Signed-envelope allocation bound (2026-12-29)

- Extended the pre-decode input bounds to the Ed25519 signature field: Base64 input is capped at the maximum encoding length for a 64-byte signature before allocating decoded Data.
- Added regression test source for oversized signature input rejection. Test is not executed.
- This closes the unbounded signature-field allocation path in the verifier; manifest payload and signature length checks remain source-only pending compiler/test validation.


## Release verifier negative-test precision (2026-12-29)

- Tightened the malformed Ed25519 signature test to assert the exact `invalidSignature` diagnostic.
- Updated the unknown-key test to use a correctly sized 64-byte signature so it reaches and actually covers the unknown-key validation branch rather than failing earlier on signature length.
- Test source only; no test or compiler execution. Foundation freeze gates remain open.


## Feed transport and permission foundation (2026-12-29)

- Added bounded HTTPS signed-feed retrieval in `BeModReleaseFeedClient`: same-origin final response, response byte cap, signed-envelope verification, cancellation propagation. Added endpoint policy tests and included the source in the manual Framework source list.
- Added native manifest permission declarations with allowlist/duplicate validation, a deny-by-default persistent `ModPermissionStore`, and activation/load-plan checks that reject missing grants. Added source-level regression tests for permission persistence, revocation, symlink rejection, manifest validation, and runtime load-plan denial.
- Updated Settings copy to distinguish implemented feed transport from the still-unconfigured updater, and to describe the current permission foundation accurately.
- All added tests are source only and unexecuted. No compiler, tests, CI, build, IPA, signing, installation, or device validation was run.
- Remaining: no WASM execution engine; no verified Minecraft Game Adapter/API; no per-call permission sandbox or user consent UI; no installable-package permission consent integration; no trusted release keys/endpoint or update UI/transaction wiring; no startup runtime health monitor/automatic crash rollback; no SDK/CLI; Files app real-device behavior still unverified.


## Runtime foundations, permission gate, feed transport, and package CLI (2026-12-29)

- Added `BeModReleaseFeedClient` with HTTPS-only endpoint checks, same-origin final response enforcement, 2 MiB streaming cap, cancellation propagation, and signed-envelope verifier integration. Added endpoint/redirect policy test source.
- Added known permission IDs, native manifest `requestedPermissions`, installable v2 permission allowlist validation, persistent deny-by-default `ModPermissionStore`, and missing-grant gates in native activation/load-plan generation and installable package install/activation. The Incoming-folder and file-picker import paths now pass the persistent permission store.
- Added regression test source for permission persistence/revocation, symlink rejection, manifest validation, load-plan denial, and installable package denial before writing package files. Tests are unexecuted.
- Added `bemod-package inspect|validate <archive>` executable target. It validates through the same package-store pipeline in a private temporary directory and prints a JSON report; it does not execute or activate a package. CLI has not been built or run.
- Added `docs/WASM_RUNTIME_DECISION.md` documenting the engine selection gate. No engine was added: Wasm3 has entered minimal-maintenance mode; current WAMR platform documentation does not list iOS; WasmKit requires Swift tools 6.3 and iOS 18, while this project currently targets Swift tools 5.9/iOS 15.
- Permission status is still partial: no user-facing consent/revocation screen, no per-host-import authorization path, and native in-process Framework code is not sandboxed by these checks. Installable WASM remains non-executable.
- No Minecraft Game Adapter/API was fabricated: exact executable UUID/symbol/thread evidence and a reversible adapter test are still required. No persistent runtime crash health monitor or automatic post-crash quarantine is implemented; the existing journal only recovers interrupted package transactions and Bootstrap rolls back synchronous startup load failures.
- Files sharing flags and folder import code remain present, but actual Files app visibility and external add/move/delete behavior on the installed iPhone are not verified.
- No SDK is frozen. The CLI is an initial package validation utility only; templates, ABI/API docs, builder/packager, and release workflow remain incomplete.
- All added tests are source only. No compiler, tests, CI/workflow, build, IPA, signing, install, or device validation was run.


## Atomic permission grant-set primitive (2026-12-29)

- Added `ModPermissionStore.setGrantedPermissions(_:for:)` to replace a MOD's complete permission grant set in one validated, atomic persistence operation. This is safer for future consent/revocation UI than a sequence of independent grant/revoke writes, which could leave a partially changed set after an I/O failure.
- Added regression test source for replacement, clearing, persistence, and ensuring an unknown permission leaves the previous grant set unchanged.
- This is a core primitive only. No consent/revocation UI has been connected, and it does not create per-host-call enforcement or sandbox native in-process MOD code.
- Test source has not been executed. No compiler, test, CI, build, IPA, signing, installation, or device validation was performed.

## Package permission consent and revocation UI (2026-12-29)

- Connected the file-picker package import path to a validated archive preview. Before installation, the UI displays each requested permission ID and the manifest-provided reason; the user must explicitly choose “Allow and import” or cancel.
- Consent is persisted with one atomic setGrantedPermissions replacement before the existing package coordinator checks the grant set. If installation fails, the previous grant set is restored; if restoration itself fails, the UI receives an explicit rollback-failure diagnostic.
- Added a Settings list of stored grants and a revoke action. Revocation first removes every enabled package selection for that MOD ID, then removes the selected grant, so the next-launch selection is disabled before access is withdrawn.
- Added allGrantedPermissions and source test coverage for reading the validated complete grant snapshot. Corrected ModMenuPresentation's package-load callback signature to match the tuple consumed by ModMenuView.
- Incoming-folder automatic import still cannot display interactive consent: archives lacking grants remain in Incoming with an issue. The UI now directs users to choose the archive through Import to review permissions. A dedicated Incoming-item consent queue remains future work.
- This is consent bookkeeping and coarse activation gating only. There is still no WASM runtime, per-host-call permission enforcement, or sandbox for embedded native in-process MODs. Revocation cannot interrupt already-running code; the package runtime is not available yet.
- Static re-fetch inspection only: touched Swift files have balanced raw brace counts and the callback wiring was re-read. This is not Swift parsing, compilation, or test execution. No compiler, tests, CI/workflow, build, IPA, signing, installation, or device validation was performed. The pre-build/pre-test restriction remains active.

## Permission workflow transaction hardening (2026-12-29)

- Replaced the short permission confirmation dialog with a scrollable review sheet showing the MOD ID/version, every requested permission ID, and the manifest-provided reason. The sheet explicitly warns that the reason is unverified and asks the user to approve only trusted MODs.
- Added ModPermissionStore.grantConsentedPermissions so validation, consent application, and retrieval of the prior grant set happen under one store lock. Added a process-wide lock shared by store instances to avoid concurrent instances overwriting each other's permission file updates.
- Added InstallableModPackageUpdateCoordinator.installAndActivateWithConsent. It serializes consent, package installation, activation, and grant rollback under the same package transaction lock; if installation fails, the previous grant set is restored. It also rejects a package identity/version change between preview and installation and attempts to restore activation/remove the unexpected package.
- Added revokePermissionAndDeactivate to serialize disabling the selected package and removing the permission grant against install/update transactions. Settings now invokes this single transaction instead of independently changing activation and grant files.
- Added source tests for atomic consent validation, preserving prior grants on missing/unrequested permissions, consent-based installation, revocation deactivation, and restoration of the previous grant set after a duplicate-install failure. Tests remain unexecuted.
- The earlier standalone deactivate helper remains for targeted transaction testing. Incoming-folder auto-import still does not offer a consent sheet; those files must be selected with Import. No runtime host-call sandbox or native in-process isolation exists.
- Re-fetched the touched Swift sources/tests; raw brace counts are balanced and the visible callback wiring was checked. This is text inspection only, not Swift parsing, compilation, or test execution. No compiler, tests, CI/workflow, build, IPA, signing, installation, or device validation was performed.

## Native MOD startup interruption recovery guard (2026-12-29)

- Added a bounded, atomically replaced startup-pending marker in Bootstrap before the synchronous native MOD batch load. The marker records the dependency-first MOD IDs and uses the private Documents/BedrockIOSMods directory, symlink/type checks, a size cap, and a temporary-file rename.
- If a later process launch finds a pending marker, Bootstrap creates a persistent recovery marker and skips all native MODs in safe mode. The marker remains until the user resolves recovery; normal completion of the startup batch removes the pending marker.
- Connected the recovery marker to ModMenu. The Mods screen explains that the previous native MOD startup did not finish and offers an explicit action to clear all selected native MODs and remove the recovery marker. The user can then re-enable MODs individually on subsequent launches.
- This is deliberately a startup-load crash-loop guard, not a general runtime crash monitor. It cannot identify the exact failing MOD, so it skips all native MODs. It only covers process interruption during the synchronous startup batch; crashes after that batch returns, runtime callbacks, and crashes in other app components are not detected. A normal force-quit during the marked startup window can also be treated as an incomplete startup.
- No C compiler, Swift compiler, tests, CI/workflow, Framework build, IPA, signing, installation, or device validation was run. Raw source brace checks are not compilation. The recovery behavior still needs explicit device validation after the user authorizes it.

## Permission persistence rollback and recovery-selection regression coverage (2026-12-29)

- Hardened ModPermissionStore.saveUnlocked so a failed atomic data write or subsequent permission-metadata update attempts to restore the previous file contents (or remove a newly created file). If that restoration also fails, the store reports an unsafe-store error instead of hiding the partial state.
- Added source test coverage for ModMenuActivationController.replaceSelection([]), proving that the recovery action can clear all selected native MOD roots and persist an empty activation-order file.
- Tightened the C startup marker size comparison with an explicit unsigned cast and aligned its MOD ID array parameter with the caller's actual array type.
- Re-fetched the updated permission store, coordinator, Bootstrap C source, ModMenu view/overlay/presentation, and relevant tests. Raw brace counts remain balanced. No C/Swift compilation or test execution was performed; startup recovery durability and UI behavior still require device validation.


## Comprehensive unfinished-work audit (2026-12-29, 21:13 JST)

- Reconciled this status against the current branch head and the latest foundation checklist. Current branch comparison: 204 commits ahead, 0 behind base 07191a51d2990f1bf4d2bced51b66f6fa4cf61bc. This is a source-history count, not a readiness score.
- Permission consent/revocation is now source-integrated: review sheet, explicit consent, atomic grant set, serialized install/activate and revoke/deactivate, rollback on failed install, Settings inventory/revoke. Incoming auto-import still cannot show an interactive consent sheet; missing-grant archives remain pending until selected via Import.
- Native startup interruption recovery guard is source-integrated for the synchronous startup MOD batch only. It cannot identify the crashing MOD, skips all native MODs on next launch, and does not catch later runtime callback crashes or unrelated host crashes.
- The current WASM package inspector is static-only. There is no selected or vendored engine, module parser/instantiator, execution budget, WASI denial layer, host-import registry, or per-call permission enforcement. No WASM package can currently execute.
- Native ABI 1.1 remains a draft. The game-version callback is NULL; no Minecraft executable fingerprint, verified symbols, adapter compatibility manifest, game-thread scheduler, or player/world/entity/render API is present. Do not fabricate offsets or expose capability IDs as working APIs.
- Update support is partial: signed-manifest verification, bounded HTTPS envelope transport, artifact downloader/hash verification, and transaction journal sources exist. Still absent: production trust-root provisioning/rotation/revocation, configured release endpoint/channel, update UI/check schedule, complete feed-to-download-to-install flow, and post-update health verification.
- SDK/CLI is partial: bemod-package inspect|validate source exists only. Missing template/init, deterministic package builder, complete schema/API version negotiation, mock host, contract tests, migration tooling, and release documentation.
- .bedatapack remains unimplemented as a separate data-only format. No implementation should be implied by the .bemod resource payload path.
- Files app import/move/delete behavior, latest native lifecycle, safe-mode recovery, package transactions, and any Minecraft integration remain unverified on the user's iPhone. The earlier successful HelloMod test applies only to the earlier diagnostic IPA and does not validate this branch head.
- This audit deliberately does not mark any foundation gate complete. No compiler, tests, CI/workflow, Framework build, IPA, signing, installation, or device validation was run. The user's explicit no-build/no-test boundary remains active.


## WASM host-policy authorization audit fix (2026-12-29, continued)

- Re-reviewed the new per-call host import authorization path and found that imports without a required permission returned early. That skipped MOD-ID validation and bypassed the common permission-store read/error path.
- Fixed `BeModWasmHostImportPolicy.authorizeCall` so every registered import, including permission-free logging-style imports, passes through `ModPermissionStore.authorize` with an empty permission list when appropriate. Invalid MOD identities and unavailable/corrupt permission stores now fail closed; missing required grants remain explicit permission denials.
- Added a source regression test for invalid MOD identity on a permission-free import.
- Commits: `206755ba1232aa6a3ad00ee9a3fbac88a5fbfb0c` (policy) and `2f88752973d05f82aabcf70527d1ae0eaefb0bc1` (test).
- Re-fetched and inspected the edited source/test after writing. Test is NOT executed; no compiler, CI, build, IPA, signing, install, or device validation was performed. This remains authorization scaffolding only; no WASM engine or runtime enforcement is integrated.

 
## Wasmi candidate and .bedatapack inspector source checkpoint (2026-12-29)

- Added `Sources/BedrockModCore/BeModDataPackageInspector.swift` and `Tests/BedrockModCoreTests/BeModDataPackageInspectorTests.swift`. The extracted-directory inspector validates strict manifest shape, schema v1 identity/target/content, path traversal/duplicates/case collisions/file-directory collisions, exact payload file-set equality, 16 MiB per-file and 256 MiB total limits, SHA-256, symlinks/non-regular entries, and common native/script/WASM executable signatures/extensions. Tests cover valid package, checksum mismatch, unlisted file, and traversal. Source-only; tests not run.
- This does NOT implement ZIP archive extraction/preflight for .bedatapack, managed store/install/remove/rollback, resource-type validation, activation, or Minecraft asset application. No game resource adapter exists.
- Researched Wasmi 2.0.6. It documents interpreter execution, fuel metering, max stack height/recursion, Store memory/resource limits, and a Rust C API. Rust lists aarch64-apple-ios as Tier 2 with std. Wasmi 2.0.6 is the preferred integration-spike candidate, not a production-approved or integrated engine. Current upstream audit entries apply to earlier 0.31/0.36–0.38 releases, not 2.0.6.
- Updated `docs/WASM_RUNTIME_DECISION.md` with evidence, limits, iOS build integration requirements, and fail-closed boundary; updated `docs/BEDATAPACK_FORMAT.md` with actual source status.
- No Cargo dependency, Cargo.lock, Rust bridge, Package.swift linkage, C/Swift compile, test execution, CI, IPA, signing, install, or device validation was performed.

 
## .bedatapack ZIP inspection and CLI source checkpoint (2026-12-29)

- Added `Sources/BedrockModCore/BeModDataPackageArchiveInspector.swift`: validates source archive type/size, snapshots it, checks raw ZIP central directory (including entry-count cap), maps ZIP entries through configurable path/collision/symlink/compression/size preflight, extracts to a private staging directory, runs the strict manifest/file-set/SHA-256/executable checks, and only then moves the extracted package to the caller's destination. This is inspection/extraction, not package-store install or activation.
- Parameterized `ModArchivePreflight.validate` limits while preserving existing defaults, allowing .bedatapack's 16 MiB per-file / 256 MiB total / 8,192 archive-entry limits without weakening .bemod defaults.
- Updated `bemod-package inspect` to recognize `.bedatapack` and emit a JSON report with identity, content kind, file count, checksum-validation status, and explicit `appliedToMinecraft=false`.
- Added ZIP extraction regression source and file/directory path-collision test source. No tests or compiler were run.
- Remaining .bedatapack work: managed store layout, install/remove/rollback transactions, activation/deactivation UI, incoming Files flow, asset-type schema validation, verified Minecraft resource adapter, and device validation.
- Static re-fetch inspection was performed on the new inspector, CLI, tests, and parameterized archive preflight. This is source inspection only, not a Swift parser/compiler result.

 
## .bedatapack managed store source checkpoint (2026-12-29)

- Added `Sources/BedrockModCore/BeModDataPackageStore.swift` with app-owned default path `Documents/BedrockIOSMods/DataPackages/<id>/<version>`, validated archive install, list/discovery with revalidation, exact-version remove, duplicate-version rejection without replacing prior data, process-wide filesystem serialization, one-level safe directory creation, and stale private staging cleanup.
- Added source tests for install/list/remove and duplicate install preservation. Not executed.
- Staging is created on the same managed filesystem as the final store to avoid cross-volume move assumptions. Package store remains a storage layer only: no activation, rollback UI, Files Incoming importer, Mod Menu integration, asset adapter, or Minecraft application.
- Updated `docs/BEDATAPACK_FORMAT.md` and `docs/MOD_PACKAGE_AND_RUNTIME_ARCHITECTURE.md`.
- No compiler, test, CI, IPA, signing, install, or device validation was performed.

 
## Embedded framework source-list reconciliation (2026-12-29)

- Static review of `.github/workflows/build-hello-mod.yml` found that the manually enumerated BedrockModCore source list did not include the newly added WASM host policy or .bedatapack inspector/archive inspector/store files. Package.swift auto-discovers target sources, but this IPA-embeddable framework workflow does not.
- Added `BeModWasmHostImportPolicy.swift`, `BeModDataPackageInspector.swift`, `BeModDataPackageArchiveInspector.swift`, and `BeModDataPackageStore.swift` to the manual Core compilation source list.
- This is workflow-source editing only. The workflow was NOT triggered and no compiler, test, CI, framework, IPA, signing, install, or device validation was performed.


## .bedatapack Mod Menu integration checkpoint (2026-12-29)

- Extended InstallableModMenuEntry with a distinct data-package identity/type so a data package and executable MOD can share the same ID/version without SwiftUI row identity collisions.
- Wired BeModDataPackageStore through ModMenuOverlay and ModMenuPresentation: package discovery merges data-only entries with .bemod entries; .bedatapack import uses the Files document picker and directly validates/stores without executable permission grants; removal routes to the data store.
- Updated the Mods list to show a separate DATA ONLY state, no next-launch enablement, and an explicit not-applied-to-Minecraft notice. Settings now shows the DataPackages directory.
- Added Tests/BedrockModMenuTests/InstallableModMenuEntryTests.swift for data-package identity separation. Source-only; not run.
- Incoming-folder auto-import for .bedatapack is still absent. The user must select the archive through Import. There is no resource-type adapter or in-game activation.
- Updated developer and architecture documentation. No build, test, CI, IPA, signing, install, or device validation occurred.


## Pre-build source reconciliation after data package UI wiring (2026-12-29)

- Re-fetched and checked the new .bedatapack inspector/archive inspector/store, data package tests, ModMenuView/Presentation/Overlay, menu identity test, build workflow source list, WASM decision, data package format, and engineering status from the implementation branch.
- GitHub compare against base 07191a51d2990f1bf4d2bced51b66f6fa4cf61bc reports 266 commits ahead, 0 behind, 55 changed files. This is a history/diff metric, not a buildability or completion measure.
- Verified by source inspection that the manual IPA-embeddable ModMenu swiftc source list now includes the new WASM policy and all three .bedatapack core sources; the ModMenu source list includes the updated UI files. This is not compiler evidence.
- Remaining major blockers before any production-ready build: no WASM engine/runtime integration (Wasmi only preferred candidate); no Minecraft executable fingerprint or verified Game Adapter/API; updater trust-root provisioning and complete update UI/install health loop; SDK init/package builder/mock host/contract tests; .bedatapack Incoming auto-import, asset type allowlist, activation/Bedrock adapter/device proof; runtime callback crash quarantine; all source-only tests still unexecuted.
- User's explicit boundary remains: do not run Swift/Rust compiler, tests, CI/Actions, framework/IPA build, signing, install, or device validation until explicitly authorized.


## Archive preflight parameter regression coverage (2026-12-29)

- Added source tests for the new configurable ModArchivePreflight limits: entry count, per-file uncompressed bytes, total uncompressed bytes, and a valid explicitly bounded archive. Existing .bemod defaults remain unchanged by default arguments.
- Tests not executed. Updated FOUNDATION_FREEZE_CHECKLIST.md to record the Wasmi 2.0.6 preferred-candidate status and .bedatapack source/UI implementation without marking any freeze gate complete.


## Latest source-only branch compare (2026-12-29)

- Branch compare against 07191a51d2990f1bf4d2bced51b66f6fa4cf61bc: 271 commits ahead, 0 behind, 54 changed files. The count is historical delta only and does not indicate readiness.
- Latest .bedatapack docs now include the Mod Menu Files-picker workflow, validated local store, and current test-source coverage. Freeze checklist explicitly leaves all build/test/device gates open.
- No build, compiler, tests, CI/Actions, IPA, signing, install, or device validation has been run. This remains the required pre-build state.

## Wasmi 2.0.6 tagged-source audit (2026-12-29)

- Audited the upstream `v2.0.6` Cargo manifest and engine/module source without compiling it.
- Newly confirmed integration constraints: Rust 1.86 / Edition 2024; broad default Wasm feature set; default `memory64` and `auto-dispatch`; synchronous guest calls; separate value-stack and recursion limits; per-linear-memory rather than aggregate process memory limits; pre-instantiation typed import enumeration; and the strict parser/translation limit preset.
- Updated `docs/WASM_RUNTIME_DECISION.md` with exact source-level constraints and a stricter integration gate. Recommended build configuration is an isolated Rust staticlib with exact dependency pin, lockfile and toolchain pin; default features disabled; explicit minimal features and portable dispatch; no WASI; strict parser limits; fuel, stack, recursion, per-instance and host aggregate budgets; typed import allowlist; opaque C ABI.
- Important safety clarification: Wasmi fuel can deterministically stop guest instruction execution, but cannot preempt an indefinitely blocked or unbounded host callback. The current 1-second wall-clock field is diagnostic/soft only. Host callbacks must be bounded and cancellation must occur between calls; never block the game/UI thread.
- No Rust dependency, Cargo project, bridge, Package.swift linkage, compiler, tests, CI/Actions, Framework/IPA build, signing, installation, or device validation was performed. The existing host-policy file remains authorization scaffolding only; .bemod WASM remains non-executable.

## .bedatapack Incoming folder integration (2026-12-29)

- Added source-level automatic discovery/import of `.bedatapack` files from the shared Files-visible `Documents/BedrockIOSMods/Incoming` folder. Successful and duplicate packages move to `Imported`; invalid archives remain in `Incoming` and their issue is included in the existing Mod Menu incoming-issue presentation.
- The scanner uses the MOD package store's shared Incoming lock. Lock ordering was reviewed and corrected so it does not wait for the Incoming lock while holding the data package filesystem lock; each install acquires the filesystem lock only after the shared scan lock is held, matching the MOD scanner's ordering.
- Added source test cases for successful import/archive move, invalid archive retention/reporting, and duplicate package preservation/archive move. Tests remain unexecuted.
- The workflow's manual Swift source list needs no new entry because the implementation extends the already-listed `BeModDataPackageStore.swift`; no new source file was added.
- Data package activation/resource allowlist/Bedrock adapter remain missing. This change does not apply data assets in Minecraft.
- No compiler, tests, CI/Actions, Framework/IPA build, signing, installation, or device validation was performed.

## Latest source-only branch state after Incoming integration (2026-12-29)

- Branch comparison against base `07191a51d2990f1bf4d2bced51b66f6fa4cf61bc`: 283 commits ahead, 0 behind, 54 changed files. This remains a commit-history metric only.
- Added .bedatapack Incoming-folder import in `BeModDataPackageStore.swift`, shared scan-lock ordering with the .bemod scanner, Mod Menu issue aggregation, and three source regression cases. Checklist marks source implementation only.
- The tests remain unexecuted. No compiler, tests, CI/Actions, Framework/IPA build, signing, installation, or device validation was performed.


## Conditional build authorization and current source audit (2026-12-29)

- The user has now explicitly authorized build/test/CI use **only after all identified problems have been resolved**. This supersedes the earlier requirement for a separate blanket authorization, but it does not authorize premature validation while known source/architecture blockers remain.
- Reconciled `.bedatapack` documentation with the implementation: Incoming auto-import is present in `BeModDataPackageStore.swift`; valid/duplicate archives move to Imported and invalid archives remain available in Incoming with an issue surfaced by the Mod Menu.
- Added a content-kind-specific path/extension allowlist in `BeModDataPackageInspector`: localization is limited to `Resources/texts/*.lang`; configuration to `Resources/config/*.json`; resource/mixed packages to a fixed list of data asset directories/extensions. Added bounded structural checks for JSON object syntax, UTF-8 localization key/value lines, PNG/TGA headers, and Ogg page signatures. These are basic format checks, not full media decoding or verified Minecraft compatibility.
- Added source regression cases for rejecting non-localization files, unknown resource directories, malformed localization lines, malformed configuration JSON, and credential-bearing artifact URLs. Neither test has been executed.
- Updated `docs/BEDATAPACK_FORMAT.md` to accurately distinguish source implementation from semantic validation, adapter, activation, and device evidence.
- Still unresolved: WASM engine and actual sandbox/dispatch; Minecraft binary fingerprint and game adapter/APIs; complete updater trust-root/update-health integration; SDK/package-builder/mock-host/contract-test gaps; native runtime crash quarantine; full semantic validation of structured resource files and complete media decoding; all compiler/test/CI and device validation.
- No compiler, test runner, Cargo build, GitHub Actions workflow, framework build, IPA packaging/signing, installation, or device validation has been run. The conditional authorization is not yet activated because the blockers above remain.


## Release transport redirect audit (2026-12-29)

- Static review found that checking `response.url` after `URLSession` completed was too late to prevent a cross-origin redirect request from already being sent.
- Default release-feed and artifact downloaders now use an ephemeral URLSession with a redirect delegate that rejects cross-origin, port-changing, and HTTPS-downgrade redirects before following them. Existing post-response same-origin checks remain in place.
- Caller-injected URLSession instances are explicitly documented as custom transports that must provide equivalent redirect enforcement. Default production construction is protected.
- Artifact URLs containing user credentials or fragments are rejected before network access. A source regression case was added for credential-bearing URLs.
- Source changes: release feed client `f24a9b8c03a95d454ac532dbede6a6bd5cb7f939`; downloader `958ada7b96eec759dae6dd19563d23e911a61b26`; regression source `df54771ccc0e2a495ce2dd04e9e008d0cc38a096` and CryptoKit guard `45ce155263512621abc0cf670924c0daa222de19`; update architecture documentation `fb268ad603fb78b010ec737c433f251bb8f135fd`.
- No network integration test, compiler, unit test, CI, build, IPA, signing, installation, or device validation has been performed. Redirect enforcement still needs a dedicated transport integration test in the authorized validation phase.


## Installable .bemod exact-tree audit (2026-12-29)

- Static review found that v2 package inspection checked the declared runtime payload and rejected native Mach-O/Frameworks, but did not constrain the complete extracted package tree. Unlisted root files and additional sidecar files could remain in a stored package; common script extensions and ELF/PE/shebang signatures were not rejected.
- `InstallableModPackageInspector` now enforces exact roots and package file sets: WASM packages may contain only `mod.json` and the single manifest-declared module under `Modules/`; resource packages may contain only `mod.json` and files/directories under `Resources/`. It rejects undeclared WASM modules, unexpected root entries, symlinks, common script extensions, and Mach-O/ELF/PE/shebang/WASM sidecars. Arbitrary inert data files under Resources (including the existing `.bin` test fixture) remain supported.
- Added source regression tests for unexpected root files, script sidecars, and unlisted WASM modules. Tests remain unexecuted.
- While adding the new error case, source inspection found the `InstallableModPackageError.description` switch was already missing `.unknownPermission`; the new `.unexpectedPackageEntry` case was also added. Both are now handled, eliminating a known non-exhaustive switch compile blocker by source review only.
- Commits: inspector exact-tree hardening `707c5341b5b7cba13f5f29f82dcde7818911a7ec`; test cases `20119b4592694aef2586dba9873816fefd3ae818`; exhaustive error descriptions `ee1d5eb7584e344d81f508c4ea1ac81397987a03`; architecture docs `3a7d69a540753c45504c318193979a4dca05d5f3`; developer guide `9027ce6427542cff126378eea18cc2df1c2bc048`; freeze checklist `8bebc370011e9ff4172483a24c1e8992b0c47695`.
- No compiler, Swift tests, CI/Actions, Rust/Cargo build, Framework/IPA, signing, installation, or device validation was performed.


## Activation-order path hardening (2026-12-29)

- Static audit found `ModMenuActivationController.writeActivationOrder` used recursive directory creation and checked the final directory only after creation. A pre-existing symlink could therefore redirect the write before the check.
- Replaced recursive creation with parent-by-parent validation: the existing ancestor must be a real directory, an existing activation-order parent must not be a symlink, and a missing parent is created one level at a time then revalidated. Reads also validate an existing parent before accessing the file.
- Added a source regression test that supplies a symlinked activation-order parent and asserts the write is rejected and no file appears at the symlink target. Test not executed.
- Source commits: `d1de85e1a31142aa281324216e6ab83d10f94484`, cleanup `3af0be02ea68b4c6cd697df0064734a87aaceda2`, regression test `37fbaec8298b25a80d5f023613a366bba7e1be09`.
- No compiler, test, CI, build, IPA, signing, installation, or device validation was performed.


## Permission-consent and uninstall lifecycle audit (2026-12-29)

- Static review found that the non-interactive Incoming scanner could auto-install/activate a package with declared permissions whenever a previous grant for the same MOD ID existed. Because Incoming has no consent UI and package signatures/publisher identity are not yet implemented, this could silently reuse an old grant for a new archive.
- Incoming `.bemod` scanning now performs a preview and leaves every permission-bearing archive in Incoming with an explicit message to import it through the Mod Menu picker for review. Permission-free packages retain the existing auto-import path. Added a source regression test for the pending/review-required behavior.
- Package removal now optionally clears persisted grants after the final installed version of that MOD ID is removed; grants remain while another version of the same MOD ID is still installed. The Mod Menu passes its permission store into the removal coordinator. Updated the removal regression test to verify grant cleanup.
- Source commits: Incoming consent gate `ef4602392eab34dd766f1cce8120d30b640d6b26`; test `7342684e80528419aefe16c3c50c41c4f7bc8222`; removal grant cleanup `0de1721d7fb55bf52f03eccb73f0867d6161b14e`; Mod Menu wiring `f79c8693033dc604a131a9c45ca4592e5aad5b7f`; removal test `c5f062dfecf9137d047ef27caf6c7276ca8be606`.
- Tests not run. No compiler, CI, build, IPA, signing, install, or device validation was performed.


## Package authoring SDK progress (2026-12-29)

- Added `BeModPackageBuilder` in BedrockModCore. It validates the extracted source package, refuses output inside the source tree or overwriting an existing output, creates a ZIP in the destination parent, reopens it through `InstallableModArchiveInstaller` (ZIP central-directory preflight + strict package inspector), sets restrictive file permissions on staging, then moves to the final output.
- Added `bemod-package pack <package-directory> <output.bemod>` to the CLI while retaining inspect/validate. Added source regression tests for valid pack/inspect roundtrip, output-inside-source rejection, and preservation of existing output.
- Added the new Core source file to the manually enumerated iOS Framework build workflow. Workflow was not triggered.
- Commits: builder `378d44221df9d8faba9413350ec6d621dd51ee16`; safe final move `1e2a7005f4d7bc396e17fbaedc2f8254b98d0a57`; builder tests `a4491579094bbd2640f4f628b1a734821390572c`; CLI `01f2842661305a21a8b220c7c97b72dce863f7cb`; manual build source list `3a3caa6a6fe320e6d5bb9ed071dd5e56ddb03ffa`; staging permission before final move `6d5583b1f0f059fdb29350a1ec1d9d7436514cad`; developer guide `9adc9311fe86de8da9d55864051a84ea52e1e588`; architecture docs `3a7d69a540753c45504c318193979a4dca05d5f3`.
- No compiler, Swift test, CLI execution, workflow, build, IPA, signing, install, or device validation has been performed.


## Extracted package reinspection resource bounds (2026-12-29)

- Static audit found that ZIP installation had entry-count/per-file/total-uncompressed limits, but later reinspection of an installed directory did not independently bound filesystem entry count or resource payload size. A package modified through Files could therefore cause unbounded directory traversal and resource enumeration.
- `InstallableModPackageInspector` now reapplies 2,048 filesystem-entry, 256 MiB per-file, and 512 MiB total payload limits while enumerating the extracted package tree. Added a source regression case with an over-limit number of empty files.
- Commit: inspector bounds `a1fac60ea677996992ae5406c219a375bb5350ca`; test source `815ef70fc1f82b6d5e4f340c3449551fb9b42da9`; architecture doc `212e0d209ceb024c79c3e75af7670f27c609e569` (CLI documentation commit; bounds detail appended separately).
- Tests remain unexecuted. No compiler/build/CI/IPA/device validation.


## Final source-only audit pass for this work block (2026-12-29)

- Reworked installable package tree inspection to use a streaming `FileManager` enumerator with an error handler rather than materializing full directory listings recursively. This keeps the 2,048-entry bound effective against oversized single directories and propagates enumeration errors.
- The `.bemod` package inspector reapplies 2,048-entry, 256 MiB per-file, and 512 MiB total payload bounds during installed-directory reinspection, not only during initial ZIP preflight. Regression source for over-limit entry count is present.
- `BeModPackageBuilder` now distinguishes a missing output parent from a symlinked output parent and rejects the latter. A source regression case verifies no file is written through a symlink.
- Rechecked `.github/workflows/build-hello-mod.yml` direct action references: all six explicit `uses:` dependencies are full commit SHA pins. This classification does not verify the referenced commits or transitive dependencies and is not a build/test result.
- Latest implementation branch head for this pass: `29404e771060729ca0cf29a315c995383fea319f`; compare against base `07191a51d2990f1bf4d2bced51b66f6fa4cf61bc`: 341 commits ahead, 0 behind, 56 changed paths. These are Git history metrics only.
- No compiler, Swift tests, Cargo build, CLI run, GitHub Actions workflow, Framework/IPA build, signing, installation, or device validation has been run.

- 追加監査でactivation-orderファイル自体のdangling symlinkも発見。`fileExists`はリンク先が無い場合falseとなるため、通常の存在確認より前に`destinationOfSymbolicLink`でsymlink自体を検出して拒否するよう修正。dangling linkの回帰テストソースを追加。関連commit: `5a6311a58497593dae2ca14c6c742188b7a904cd`, test `690bbd431efd9aa534ac71a6d59801f65d1468c9`, robust detection `de17bbee74b8f77cfac5b8f477d5d14864e6bcd2`, test assertion `dca14f98293ab80b40a324876ee00e4475931056`。未実行。


## Persisted state symlink audit (2026-12-29)

- Static review found several persisted state stores used `fileExists` before checking symlink status. A dangling symlink reports as missing and could bypass the regular-file checks. The older embedded `ModActivationStore` also used recursive directory creation before checking the resulting directory, which could traverse a pre-existing symlink.
- `ModActivationStore` now validates its ancestor and state directory before one-level creation, and checks file/parent symlinks using `destinationOfSymbolicLink` before `fileExists`.
- `InstallableModPackageActivationStore` and `InstallableModPackageUpdateJournalStore` now reject dangling symlinks at state file, parent, and ancestor paths; journal clear also rejects a dangling symlink instead of silently treating it as absent.
- `ModPermissionStore` now rejects dangling symlinks at the store file and parent on load, and at the file/parent/ancestor before save.
- Added source regression cases for symlinked activation parent, dangling activation file, dangling package activation file, dangling journal on load/clear, and dangling permission file/parent. Tests remain unexecuted.
- Commits: ModActivationStore `30d85e411e6ff932671c22155d0465550130c95b`; activation tests `e050257a75273a4e00831b69ee20dcdee0a3345c`; package activation store `f4609ffd81a9d74cab9f124a1d2639e98cb4f97b`; package activation tests `1389538f81af9d326429e4fad44b8201402b6844`; journal store `6dda68a64e880be5cf7492bed398787a2a022e23`; journal tests `552ef59c98a7527563fec1ca1011860137a50b00`; permission store `3da6549524b3bf0da251696daa99107720816f95`; permission tests `9794999dbff0052f59d7cd5f68fe41303eb6b786`.
- No compiler, tests, CI, build, IPA, signing, installation, or device validation was performed.

- Permission-bearing Incoming archiveのPicker import後に同じファイルがIncomingへ残り続ける重複issueも修正。次回scanで同一MOD ID/versionが既にstoreに存在する場合は重複としてImportedへ移動し、review-required issueを再表示しない。回帰テストは初回保留→手動install→次回scanでImported移動まで確認するsourceを追加。commits `9fb34d6e874ee99ff38b5bc7db5943ae9324cba6`, test `f8f900f33240bbd17cf2fff3fece7e9ac70e1187`。未実行。

- Permission storeの追加レビューで、親ディレクトリのさらに上位ancestorがsymlinkの場合に`loadUnlocked`が外部パスを読める可能性を確認。load時にもancestorを検証するよう修正し、既存データを持つancestor symlinkの回帰テストを追加。commits `0258b92c4f2e034bb46008d3d0b73cd6ed615e52`, test `c9572589783dd5a7e10deb8a0b848bfadb56e5bd`。
- `.bedatapack` localization/configurationのパスallowlistがネスト階層を許していたため、仕様どおり直下ファイルに限定。nested localization pathの拒否テスト追加。commits `2b002807a7d908f6005fa3525d14b24f6d6f1895`, test `bb4447437be77e435269cb0a17d043faf4576d06`。


## .bedatapack directory-validation correction (2026-12-30)

- Static source review found an off-by-one/range error in the required-directory calculation. The validator omitted the deepest parent directory of declared assets, which meant valid data packages with direct-child localization/configuration assets and nested resource assets were rejected as containing unexpected directories.
- Fixed the required-directory calculation to include all directory prefixes below the package root. Added a regression source case for `Resources/models/entity.json`; the existing valid localization test covers `Resources/texts/en_US.lang`.
- Source commits: `57a02ca3058305dc74a1b21ff0a06bb534419631` (validator), `1d45d63519c8aab82d04de52409949bd81f13ffa` (test), `9e1554304b222ac5ddf81b5b649590726ea25f15` (checklist).
- Tests remain unexecuted. No compiler, CLI, CI, Cargo build, IPA, signing, installation, or device validation was run. The fix is source-only and does not close the data-package activation or Minecraft adapter gates.

## Parallel workstream pass (2026-12-30)

The six workstreams are being advanced independently where source evidence permits. This is not a completion claim; build/test/CI/device validation remains gated until all identified blockers are resolved.

### 1. WASM execution engine and host bridge
- Added BeModWasmHostCallBudget, a thread-safe per-invocation primitive that bounds aggregate callback count, payload bytes, and charged host work units. Charges are overflow-checked and rejected charges do not mutate counters.
- Added source regression cases for aggregate exhaustion, invalid limits, and overflow. Not executed.
- Still blocked: pinned Wasmi staticlib/C ABI, Cargo.lock/toolchain and license provenance, typed import validation before instantiation, memory pointer/range validation, real host dispatcher wiring, fuel/stack/recursion/memory enforcement, and iOS linkage evidence. The budget primitive is inert until every dispatcher callback charges it before copying memory or doing host work.

### 2. Minecraft build identity and Game Adapter
- Exact Minecraft 1.26.71 executable identity is now independently measured from the user's local IPA (see the 2026-12-30 evidence checkpoint below). A verified symbol/API map and game-thread hook evidence are still unavailable.
- Do not add guessed offsets, symbols, or fake adapter callbacks. Adapter implementation remains blocked on a real target build identity and reversible API evidence. The required outcome remains fail-closed compatibility gating.

### 3. Data package activation and resource adapter
- .bedatapack remains validated and stored as data-only. The path/type allowlist and basic payload checks are not proof of Minecraft resource-pack semantics.
- Activation remains intentionally unavailable until a verified adapter can prove the target game's supported resource registration/override mechanism and safe rollback. No fake enable toggle was added.

### 4. Updater trust and recovery
- Removed arbitrary URLSession injection from BeModReleaseFeedClient's public initializer. Every production client now constructs its own ephemeral session with the same-origin HTTPS redirect delegate, preventing a caller-supplied session from silently bypassing the pre-request redirect guard.
- Still missing: host-owned production key provisioning/rotation/revocation, durable monotonic sequence storage, configured endpoint/channel, end-to-end download/install/activate UI, artifact redirect policy and post-update health validation. Existing signature verification is not a complete updater lifecycle.

### 5. SDK / package authoring
- Hardened bemod-package inspect|validate input handling: symbolic-link archive inputs (including dangling links) and non-regular inputs are rejected before inspection.
- Existing pack command remains source-only and uses the validated builder round trip. Still missing: init project templates, sample modules that are actually executable under the eventual ABI, API version negotiation, mock host, contract tests, migration and release tooling.
- No CLI command was built or run.

### 6. Runtime crash quarantine and recovery
- Existing startup-pending recovery remains limited to synchronous native MOD startup; it does not identify an individual offender and does not cover later callbacks.
- No unsafe claim of catching process-fatal native crashes was added. A reliable solution requires a callback boundary with attributable MOD identity, bounded execution/return status, persistent quarantine state, and a policy for crashes outside recoverable host-controlled boundaries. Native in-process code cannot be sandboxed by the current permission store.
- Source implementation of per-MOD callback quarantine remains open.

### Cross-cutting source hardening in this pass
- bemod-package now rejects symlink and non-regular archive input paths before reading.
- Release-feed transport no longer accepts a caller-provided URLSession that could bypass redirect validation.
- The new host-call budget and tests are source-only.
- No Swift compiler, tests, Rust build, CLI run, GitHub Actions, Framework/IPA build, signing, installation, or device validation was run.


### Follow-up verification note (2026-12-30)
- Tightened the CLI symlink check to use `FileManager.destinationOfSymbolicLink(atPath:)` directly, so dangling symlinks are detected from the directory entry rather than relying on URL resource-value lookup. The subsequent regular-file check still rejects directories and other non-regular inputs.
- Commit: `7fde09c74bd327e537da460f0b604b184d6f9d52`. Re-fetched the changed CLI file and confirmed both guards are present. No CLI execution or tests were run.


## Six-workstream implementation contract (2026-12-30)

- Added docs/FOUNDATION_IMPLEMENTATION_CONTRACT.md as a concrete normative design for all six requested tracks: WASM staticlib/C ABI and host dispatch, per-MOD lifecycle/failure/quarantine, SDK/CLI authoring contract, updater trust and transactional recovery, .bedatapack validation/application separation, and evidence requirements for a Minecraft Game Adapter.
- The contract specifies fail-closed behavior, exact stage boundaries, state/failure classes, test matrices, and cross-workstream release gates. It deliberately does not invent game offsets or imply that Wasmi, the resource adapter, update lifecycle, or runtime quarantine has been implemented.
- Linked the contract from the architecture document and freeze checklist. Checklist marks only the design-contract work complete; implementation and validation items remain unchecked.
- This is a design/source-document checkpoint. No Rust/Swift compilation, tests, CLI execution, Cargo build, CI, Framework/IPA build, signing, installation, or device validation was run. The conditional build authorization remains inactive because the actual implementation blockers remain open.


## Parallel implementation checkpoint (2026-12-30)

The six requested tracks have moved beyond the contract-only checkpoint, but the branch is **not build-ready**:

### WASM / Rust runtime
- Added `Runtime/BeModWasmRuntime`: Wasmi 2.0.6 exact dependency pin, Rust 1.86.0 toolchain pin, staticlib/rlib crate, C header, and opaque-handle C ABI source.
- ABI v1 currently admits only no-import modules, rejects WASI and all imports, disables start functions, copies bounded module bytes, enables Wasmi strict parser/compiler limits and eager deterministic translation, enforces per-instance fuel/stack/recursion/memory/table/instance limits, caps each module at 16 MiB, reserves up to 512 MiB aggregate requested memory and 64 MiB aggregate module bytes, and caps process-wide concurrency at 2 module compilations / 4 guest calls. Cancellation is only between calls.
- Added Rust source tests and an XCFramework packaging script. **Not compiled or tested**. Cargo.lock is not generated; no transitive lock/license inventory; no XCFramework produced; Package.swift/Xcode target does not link the Rust library; no Swift bridge/dispatcher exists. This is a constrained interpreter prototype, not an executable MOD runtime in the app.

### Per-MOD isolation
- Added durable per-MOD state keyed by ID, package version, SHA-256 and runtime ABI, with desired/observed state, rolling attributable failure window, immediate resource/integrity quarantine, explicit user recovery, atomic persistence and restrictive file permissions.
- Added source regression tests. It is **not connected** to the Rust/Swift runtime callback boundary; therefore it cannot yet isolate a running MOD in production. Native process-fatal crash attribution remains impossible in-process.

### SDK / CLI / Mock Host
- Added `bemod-package init <project-directory>`, bundled WASM v1 source template, v2 `mod.json`, C lifecycle starter, build script, Mock Host simulator, and documented `pack` / `inspect` flow.
- The starter deliberately has no imports and matches the restricted Rust ABI v1. Mock Host is simulation-only; it does not execute Wasm or Minecraft APIs. CLI init/pack/inspect and Mock Host have **not been run**.

### Updater trust / health
- Added persistent Ed25519 key rotation requiring old-key authorization and new-key proof-of-possession, key revocation by another active key, and per-channel monotonic release sequence checks. Added a feed-client overload using this store.
- Closed the artifact downloader's public URLSession injection bypass so both feed and artifact sessions enforce same-origin HTTPS redirects.
- Added a durable post-update health gate store with required host checks (host launch, settings/package stores, Mod Menu, runtime bridge, release trust), relaunch detection, and rollback-required state; added source tests. Still open: wire it into the update journal/installer/startup and actually restore the previous package on failure. Production roots, tamper/rollback-resistant Keychain-backed trust state, and configured endpoint/channel are also open.

### .bedatapack
- Strengthened portable JSON validation: Bedrock resource families now require expected top-level document envelopes and a format_version where applicable; added negative fixture sources.
- This is still not a complete Bedrock schema validator or image/audio decoder. Packages remain data-only. No Minecraft resource application adapter or applied receipt exists.

### Game Adapter evidence
- IPA inspection now exposes the exact main-executable SHA-256 alongside existing Mach-O arm64 UUID/version data, and a fail-closed fingerprint equality gate requires complete identity.
- No target Minecraft IPA/binary has been supplied or fingerprinted in this pass. No symbol/layout/thread/lifetime evidence or adapter implementation exists; all game-dependent APIs remain unavailable.

### Validation boundary
- No Swift build, Rust/Cargo command, tests, CLI, Mock Host, CI, IPA packaging, signing, install, or device validation was run. All new tests are source-only. The conditional build authorization remains inactive because the implementation and integration blockers above are still open.


## Parallel integration pass (2026-12-30, latest)

The source has advanced beyond the previous checkpoint. This is still **not build-ready** and no runtime behavior is claimed as validated.

### Rust ↔ Swift WASM boundary
- Rust ABI v1 now admits exactly one bounded, permission-free diagnostic import: `bemod.log(ptr, len) -> i32`. It reads guest memory only after checking non-negative ranges and a 4 KiB per-message bound; per-instance host calls and bytes are capped, and the retained log queue is bounded. Unknown imports remain rejected.
- Added log polling to the C ABI, distinct missing-export status, and Rust source regression fixtures for normal logging and out-of-bounds guest memory.
- Added Swift `BeModWasmRuntimeBridge` protocol, conditional native C ABI adapter (`BEMOD_WASM_RUNTIME_LINKED`), runtime session, explicit start/stop, log draining, and serialization against destroy. The session routes every callback through `BeModRuntimeIsolationStore.invoke`.
- **Still open:** the XCFramework is not built or linked; the compile condition is not enabled in the host app; Cargo.lock and transitive licenses are absent; no typed permission-bearing/game host imports, general guest buffers, Swift host callback dispatcher, or ABI integration test against the actual Rust binary exists. This diagnostic import is not the full Host API.

### Per-MOD isolation
- Added `invoke(identity:callback:operation:)` to the persistent isolation store. It checks the exact package identity is enabled/running and not quarantined before every callback; records attributable WASM traps/timeouts and transient host errors separately.
- Swift runtime session uses that boundary. Added source tests for repeated callback traps, exact-identity gating, and quarantine preventing later callbacks.
- **Still open:** no app-linked Rust runtime exists yet, so this path is not executing in Minecraft; add UI recovery and validate persistence after real app relaunch. Native process-fatal crash attribution remains impossible in-process.

### Update health / rollback
- Added `BeModUpdateHealthCoordinator`: activate candidate, run all required health checks, restore previous version on any failure, and perform pre-startup restoration after an interrupted pending update.
- Connected the health coordinator to `InstallableModPackageUpdateCoordinator.installAndActivateWithHealth`, which restores the previous MOD activation set and removes only a candidate package created by that transaction. Added regression-test source for failed health check rollback.
- **Still open:** the app's real host-update installer/startup entry point does not yet call the coordinator; restore closure must be wired to the concrete app/component installer; production trust roots and anti-rollback state remain file-backed rather than Keychain-anchored; configured production feed/channel and UI remain open.

### .bedatapack application boundary
- Added a trusted host-only `BeModDataPackageResourceAdapter` contract, exact-fingerprint gate, persisted phase receipts (`validated -> compatible -> staged -> applied -> active`), and rollback on failed application. Added fake-adapter source tests.
- **Still open:** there is no concrete Minecraft resource adapter. The coordinator intentionally refuses an incomplete/unknown fingerprint; the UI must continue to report DATA ONLY until a real adapter is implemented and proven.

### Minecraft binary evidence
- The Library already contains the prior feasibility report for IPA `Minecraft_PlaywithFriends!_1.26.71_14.0_ipalibrary.me.ipa`: archive SHA-256 `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`, bundle ID `com.mojang.minecraftpe`, version `1.26.71`, arm64, and main executable UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73`. The report is static-analysis evidence only; it does not include the original IPA bytes or the extracted executable SHA-256.
- Added `docs/MINECRAFT_1_26_71_BINARY_EVIDENCE.md` to preserve provenance and distinguish IPA hash from executable hash. No hook offsets, symbols, layouts, or thread contracts were invented.
- **Still open:** obtain the exact IPA bytes (or a freshly supplied target build), extract and hash the executable and __TEXT segment, inspect symbol/section/instruction evidence, and prove object lifetime/thread/reversibility before enabling a Game Adapter.

### Validation boundary
- No Swift/Rust compiler, Cargo, tests, CLI, Mock Host, CI, XCFramework, IPA packaging, signing, install, or device validation was run. All new tests are source-only. Conditional build authorization remains inactive.


## ABI v2, signed update path, and evidence-gated package application (2026-12-30)

- Runtime ABI advanced to v2. Instance creation now receives an explicit host API mask; Rust rejects unknown mask bits and rejects `bemod.log` unless the mask includes the logging capability. Swift validates exact `bemod.logging@1.0.0` requirements and maps the accepted API to that mask before calling Rust. The SDK template now declares the requirement.
- `Package.swift` now conditionally includes and links `Runtime/BeModWasmRuntime/dist/BeModWasmRuntime.xcframework` when that generated artifact exists, and defines `BEMOD_WASM_RUNTIME_LINKED` for iOS. The native Swift bridge therefore becomes link-active after the XCFramework is generated. This is source configuration only; no XCFramework exists yet.
- Added `BeModReleaseUpdateCoordinator.updateMOD`: signed feed verification, bounded artifact download, host/Minecraft/API compatibility checks, package manifest identity/version validation, duplicate and permission preflight, deferred sequence commit after artifact validation, and health-gated package install/activation with rollback. Host IPA/framework replacement still has no signing/install backend.
- Added `BeModGameAdapterEvidence` metadata gate requiring an exact complete executable fingerprint plus text-segment, symbol, layout, thread, lifetime, positive/negative compatibility and reversible-transaction evidence identifiers. It checks evidence completeness and exact identity; release review must still verify the referenced artifacts.
- .bedatapack application receipts now retain adapter evidence and enforce state/token/failure invariants. The coordinator also checks the package's declared Minecraft version against the exact candidate fingerprint.
- The original IPA remains on the user's device rather than in the repository/Library. Its archive SHA-256 is distinct from the extracted executable SHA-256. No Game Adapter or concrete .bedatapack resource adapter is enabled.
- All added Rust/Swift tests remain unexecuted. No Cargo, compiler, CLI, Mock Host, CI, XCFramework, IPA, signing, installation or device validation was run. Cargo.lock, transitive license inventory, real app startup recovery callsite, secure trust-state anchoring, permission-bearing Host APIs, concrete resource adapter and original target IPA remain open.


## Runtime ownership, mandatory recovery gate and executable export evidence (2026-12-30)

- Added `BeModWasmModRuntimeManager`: one active WASM session per MOD ID, explicit start/stop, bounded log access, destroyed-session pruning, and shutdown state persistence. The manager now requires `BeModHostStartupRecoveryGate`; no MOD instance is created until pending update recovery completes.
- Added `BeModHostStartupRecoveryGate` with a full update-record restore callback. Failed restoration keeps the gate closed and can be retried. Added source tests proving restore happens before the runtime bridge creates an instance.
- Ordinary runtime shutdown now transitions running → ready (if still desired) or stopping → discovered (if disabled). Quarantined/failed records are never reset by teardown. Package rejection disables the exact MOD identity; repeated traps/resource limits tear down the session.
- Extended read-only Mach-O inspection to enumerate the common exported-symbol set from all arm64 main-executable slices, from both LC_SYMTAB and the dyld export trie. IPA inspection JSON now includes symbol count and names, alongside exact executable SHA-256 and UUIDs. The parser is bounded and remains evidence collection only; exported symbols do not prove safe hooks, layouts or thread contracts.
- Still open: the app's actual startup path must instantiate the manager with a concrete restore callback; the generated Rust XCFramework and Swift native link are not present; permission-bearing Host APIs and live game adapter remain unavailable.
- The original 1.26.71 IPA is still not in Library. The static report supplies only archive identity and UUID, not executable bytes or executable SHA-256. No binary-derived adapter offsets/layout/thread evidence can be completed until the exact IPA is provided.
- No compiler, Cargo, tests, CLI, Mock Host, CI, XCFramework, IPA, signing, install or device validation was run. Added tests are source-only.


## 2026-12-30 target IPA evidence update (a-Shell, read-only)

- User supplied successful, JSON-parseable reports from the exact local `Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa`.
- Verified bundle `com.mojang.minecraftpe`, version/build `1.26.71` / `1.26.71.01`, arm64 executable size 312,005,344 bytes, executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`, UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73`, and __TEXT SHA-256 `6e39ea75cd706de32b6ef0975a4303e7c989db4238ad16885e7fa0c2ab081e33`. IPA archive SHA-256 is `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`.
- Expanded metadata: `@executable_path/Frameworks` RPATH; bundled dependencies include PlayFabMultiplayerFramework_iOS, HttpClient, xsapi-c, Xal, and MinecraftSwift; system frameworks include Metal, MetalKit, UIKit, Foundation, GameController and other platform frameworks. The main `__TEXT,__text` section is 263,917,648 bytes; Objective-C metadata sections are present.
- Export-name keyword review did not reveal clear gameplay APIs: Player matches are PlayerMessaging; Actor/Block/Item/Render matches are predominantly V8, WebM, FMOD, WebRTC, Renoir/Cohtml symbols; LocalPlayer, World, Dimension, GameMode, ClientInstance, Camera, Mob and Inventory had no matches in the inspected export set.
- This is exact-binary identity/structure evidence, not a Game Adapter. It does not establish private symbols, function semantics/signatures, object layouts, thread affinity, object lifetime, or reversible hooks. Keep game hooks and resource activation fail-closed.
- Next read-only evidence work: bounded Objective-C class/protocol/selector metadata and string/reference analysis, while separating Minecraft-owned surfaces from UIKit/SDK/UI framework surfaces. No BeMod build/test/CI, Cargo, XCFramework, packaging/signing/install, or device validation was performed.


### Objective-C metadata extraction tool (source-only)

- `Tools/inspect_minecraft_ipa.py` now extracts bounded NUL-terminated strings from `__objc_classname`, `__objc_methname`, and `__objc_methtype` into `mach_o.objc_metadata`.
- Section bounds are checked; extraction is capped at 20,000 strings per section and 512 bytes per string. The arm64 slice is a memoryview, so the section is copied to bytes before NUL searching.
- Commits: `ddd04a4a46d65fe863a6b6c95e6d094ef747f946`, followed by memoryview compatibility correction `fbb93764e47497afad30f86198474750eac32eba`.
- This parser change has not yet been executed against the target IPA. It extracts names/types only and does not resolve Objective-C pointer metadata or prove a game API contract. User-side report generation and classification remain pending.


### Objective-C metadata findings from exact IPA (2026-12-30)

- User ran the updated inspector and validated `minecraft-evidence-objc.json` (`JSON OK`; bundle `com.mojang.minecraftpe`, version `1.26.71`). It extracted 3,922 `__objc_methname` strings and 246 `__objc_classname` strings.
- App/Bedrock-looking class names include `minecraftpeViewControllerImpl`, `minecraftpeAppDelegate`, `minecraftpeAppDelegateBase`, `minecraftpeViewController`, `minecraftpeViewControllerBase`, `ApplicationInit_Apple`, `BedrockExtensions`, `DocumentManager_iOS`, `GameControllerHandler_apple`, and `KeyboardAndMouseHandler_apple`. The list also contains UIKit delegate/protocol names and third-party SDK classes such as `ABK*`; class ownership is not yet resolved.
- Candidate selector/ivar strings include `getMinecraftGame`, `_minecraftGame`, `mCreateGame`, `queueToGameThread:`, `setLevel:`, and `resourcePath`. These are global metadata strings only. No declaring-class association, complete method signature, access guarantee, ABI contract, thread behavior, lifetime, or rollback safety has been proven.
- Next evidence step: inspect complete `__objc_methtype` inventory and parse Objective-C class/ro/protocol/method-list references to associate candidate selectors with concrete declaring classes and ivar types. Prioritize whether `getMinecraftGame` and `queueToGameThread:` are owned by app/Bedrock classes, but do not call them or enable hooks from names alone.
- This is read-only IPA evidence. No BeMod build/test/CI, Cargo/XCFramework, IPA packaging/signing/install, or device validation was performed.


## Objective-C method-type output review (2026-12-30)

- User supplied all 246 extracted `__objc_classname` strings and 15 extracted `__objc_methtype` strings from the exact target IPA. App/Bedrock-looking names include `minecraftpeViewControllerImpl`, `minecraftpeAppDelegate`, `minecraftpeViewController`, `BedrockExtensions`, `ApplicationInit_Apple`, `DocumentManager_iOS`, and Apple game-controller/keyboard handler classes. The list also contains UIKit protocols and third-party Braze/ABK SDK classes; ownership must be resolved, not guessed.
- Method-type strings include generic encodings such as `v16@0:8`, `v24@0:8@16`, `v32@0:8@16@24`, `B16@0:8`, and block/pointer variants. These are global type strings and currently have no proven association with a declaring class or selector.
- Prior candidate names `getMinecraftGame`, `_minecraftGame`, `mCreateGame`, `queueToGameThread:`, and `setLevel:` remain leads only. No method signature, class ownership, visibility, object lifetime, thread contract, or rollback-safe call point is established.
- Next static-only work: extend the inspector to parse Objective-C class/protocol/method/ivar metadata and associate selectors/types with owning classes, while handling arm64 pointer fixups/relative method-list encodings safely. Do not infer raw pointers as file offsets or invoke candidates. Keep game-dependent capabilities fail-closed.
- This output is a read-only IPA inspection result, not BeMod runtime validation. No build, tests, CI, Cargo compile, XCFramework, IPA packaging/signing, install, or device validation was run.


## Objective-C section-map tooling update (2026-12-30)

- Inspector source commit: `2062f39fa92fa738ca8fc05a75224ed772af51d6` (blob `8af6a149dbe840dba123d4a543ddfbfd7d6a5d1c`).
- Added a bounded inventory of all Objective-C-related section descriptors (name, VM address, size, file offset, alignment, relocation count, flags) and detection/reporting of the `LC_DYLD_CHAINED_FIXUPS` payload range with a slice-bounds check.
- This is metadata inventory only. It does not decode chained pointers, class records, method lists, or selector-to-class associations. It intentionally does not treat pointer values as file offsets. User must rerun the read-only inspector to produce the new fields before deciding the next parser step.
- No tests/build/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation was run. Freeze gates remain open.


## Chained-fixups header/segment metadata parser added (2026-12-30)

- User reran the section-map inspector against the exact target IPA. The report confirms Objective-C sections including `__objc_classlist` (1,392 bytes), `__objc_const` (61,680), `__objc_methlist` (40,380), `__objc_selrefs` (23,568), `__objc_ivar` (2,460), and a chained-fixups payload at file offset 304,889,856 with size 699,328 bytes.
- Added bounded parsing of the chained-fixups header and starts-in-image / starts-in-segment metadata: version, import/symbol offsets and formats, segment records, page size, pointer format, segment offset, max-valid-pointer, page count, and page-start entries. Bounds and record-size checks are enforced.
- Parser explicitly stops before decoding individual pointer chains; it does not resolve class/method pointers or treat encoded values as raw addresses. Source commit: `6272908bc11001169c96d4c310a52362f5d5fb5a` (blob `e9fe32c9e423b8b1449eec751742c0ac25fe24d7`). User must rerun the read-only inspector to provide the pointer-format/page metadata.
- No BeMod build, test, CI, Cargo compile, XCFramework, IPA packaging/signing, install, or device validation was run. All freeze gates remain open.

## Raw chained-pointer decoding added (2026-12-30)

- User supplied the target IPA fixups metadata: version 0; imports_count 5,484; segment records 2 and 3 present; both use pointer format 2 with 16 KiB pages (481 and 107 pages respectively). This identifies `DYLD_CHAINED_PTR_64` as the first format to support; it does not by itself identify Objective-C object pointers or callable game APIs.
- Updated `Tools/inspect_minecraft_ipa.py` to walk format-2 pointer chains using the `next` field (4-byte stride), handle page multi-start overflow entries, distinguish bind/rebase raw fields, cap traversal and samples, and report unsupported formats or bounds/cycle errors. It deliberately does not resolve runtime addresses or infer callable APIs.
- Source commit: `0a2df1f6481ab6ec03426281950643abf02e7595`. This is a source-only change; it has not yet been run against the IPA. User should fetch this exact commit and share compact decode counts/status/errors and a few samples.
- No BeMod build, tests, CI, Cargo compile, XCFramework, IPA packaging/signing, installation, or device validation was performed. All freeze gates remain open.

## Objective-C pointer-slot evidence extraction added (2026-12-30)

- User ran the format-2 decoder on the exact IPA. Result: `raw_pointer_words_decoded`; 779,585 total pointers (43,014 bind; 736,571 rebase); zero unsupported segments and zero errors. This validates the bounded raw-word traversal against this file, not semantic pointer resolution or API safety.
- Extended the inspector to record raw chained-pointer words that land on aligned pointer slots inside Objective-C sections, with per-section counts and bounded samples (up to 512 per section). This is an evidence-collection step for classlist/const/data/selector/ivar/protocol metadata; values remain raw and are not treated as runtime addresses.
- Source commit: `20a7ed08df7579f8fe0c878d777558d21f71f167` (blob `e873179d89bd64a763aa16ce492d44f6c62c652d`). This new extraction has not yet been run against the IPA.
- No BeMod build, tests, CI, Cargo compile, XCFramework generation, IPA packaging/signing, install, or device validation was run. All freeze gates remain open.

## Objective-C class metadata extraction stage (2026-12-30)

- User ran the chained-pointer/Objective-C slot collector on the exact IPA: 779,585 decoded words, 43,014 binds, 736,571 rebases, zero errors. Slot counts include 174 classlist, 10 category-list, 24 protocol-list, 4,546 objc_const, 2,946 selector-reference, 279 class-reference, 143 super-reference, and 1,392 objc_data pointer slots.
- Added a bounded static classlist-to-class_t/class_ro_t name extractor. It maps rebase targets as absolute VM addresses (consistent with observed classlist targets matching the `__DATA,__objc_data` VM range), then maps VM addresses through file-backed segment ranges.
- Corrected the initial draft's target-address calculation before asking the user to run it. Source commit: `5343451e8abe19867f257d728c09a32874e46916` (blob `1d76d2a95b32fc6d8fd284607b7333e2b110111c`). This code has not been run against the IPA; its output must be reviewed before relying on it.
- Static class names and metadata pointers do not establish method implementation semantics, ABI, ownership, thread/lifetime safety, or reversible hooks. No builds/tests/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation were performed.


### Objective-C method-list extraction (source added; user validation pending)
- Added bounded parsing for small relative and large pointer-form Objective-C method lists, including selector/type-encoding strings and implementation-address metadata.
- Handles indirectable selector relative pointers and validates entry sizes/counts/file bounds before reading.
- Latest parser commits: `ba0678667f46c198e0a982ae17fe9b2c844b66f1` and correction `b96376619892384a6fd030c4c7feff8a92c6b1f4`.
- Not yet executed against the target IPA. No method ownership, ABI correctness, callable API, runtime safety, or hook safety is established until the output is reviewed and cross-checked.


## Objective-C selector diagnostic checkpoint (2026-12-30)

- User ran the method-list parser at commit `b96376619892384a6fd030c4c7feff8a92c6b1f4`. Class names remained 174/174 with no class metadata errors, and method-list entries were enumerated for multiple classes.
- The emitted selector strings were visibly corrupted, so those selector values are invalid evidence and must not be used to infer method names or game APIs.
- Added diagnostic fields for small-relative method entries: signed relative offset, field VA, computed target, indirect flag, indirect slot file offset/raw word, decoded slot pointer, and resolved address. Source-only commit: `dcf83503bfa76d2bd36e4bd138ea6720f91446bb`.
- Next validation must run this exact commit against the same IPA and inspect the diagnostics before changing pointer interpretation. No builds, tests, CI, Cargo compile, XCFramework generation, IPA packaging/signing, install, or device validation were performed; freeze remains active.


## Objective-C selector indirection correction (2026-12-30)

- User ran diagnostic inspector commit `dcf83503bfa76d2bd36e4bd138ea6720f91446bb` against the exact Minecraft 1.26.71 IPA. For sampled methods in `DocumentManager_iOS`, `GameControllerHandler_apple`, and `minecraftpeViewController`, selector relative targets resolved into the VM range of `__DATA,__objc_selrefs`, but the parser treated those targets as direct C strings. The resulting selector text was garbled. Type encodings and implementation addresses appeared structurally plausible, but are not independently verified API contracts.
- Updated selector resolution to detect targets inside `__objc_selrefs` and dereference the chained pointer slot before reading the selector string. This is a source-level correction based on the observed section mapping; it remains unvalidated until the user reruns it.
- Source commit: `28676a419731ebd09aa8440e560fb5a491568b6f`.
- Next: rerun this exact commit on the same IPA and review readable selector strings, pointer-resolution diagnostics, and errors. Static metadata still does not establish callable API semantics, ABI, ownership, thread/lifetime safety, or reversible hooks.
- Build/test/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation freeze remains active.


## 2026-12-30 — Objective-C selector-indirection fix validated by user

- User ran the read-only inspector at commit `28676a419731ebd09aa8440e560fb5a491568b6f` against the exact Minecraft 1.26.71 IPA; output file: `minecraft-evidence-objc-fixed.json`.
- `DocumentManager_iOS`, `GameControllerHandler_apple`, and `minecraftpeViewController` all report `method_list_status=decoded`; the supplied error list is empty.
- Readable selectors include `loadFromContents:ofType:error:`, `data`, `setData:`; controller input methods `onConnectController:`, `onDisconnectController:`, `setupController:`, `processButton:withState:`, `processStick:x:y:`; and view-controller methods `viewDidLoad`, `pickSkinImage:`, and image-picker delegate selectors.
- The evidence supports the section-aware `__objc_selrefs` indirection correction: selector-relative targets in the selrefs section are dereferenced through the chained-pointer reader before reading the selector C string.
- Sample type encodings are plausible, but this does not prove implementation semantics, complete ABI correctness, ownership/lifetime, thread affinity, or safe invocation. The sampled classes are app/controller/document/input-facing, not proof of player/world/gameplay APIs. Keep game-hook activation fail-closed.
- Next evidence request: produce a compact all-class summary from the generated JSON (class name, method-list status/count, selector/type-encoding pairs for app/Bedrock-looking classes) so remaining candidates can be classified. Then extend bounded protocol/ivar cross-reference inspection where justified.
- No BeMod build, compiler, tests, CI, Cargo, XCFramework, IPA packaging/signing, install, or device validation was run. Conditional build freeze remains active.


## Objective-C ivar/protocol metadata parser extension (2026-12-30)

- Extended `Tools/inspect_minecraft_ipa.py` to decode bounded Objective-C ivar-list entries (name, type encoding, offset, alignment, size) and protocol-list names from validated chained-pointer mappings.
- Added strict count, entry-size, and file-bound checks; unresolved or malformed lists are reported with explicit per-class status rather than guessed.
- Source commit: `542806aab7f7929dbe2cf951b67dd2598b6c2347`.
- **User-side IPA rerun is pending.** The new fields are not yet validated against the target binary. The parser is static metadata extraction only; ivar offsets do not prove object layout completeness or safe access, and protocol names do not prove callable game APIs.
- Next: user reruns this exact source against the same IPA, then inspect ivars/protocols for `minecraftpeViewControllerBase`, `ApplicationInit_Apple`, and `minecraftpeAppDelegateBase`. Continue with read-only implementation/caller analysis only.
- No build, tests, CI, Cargo compile, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Conditional build authorization remains inactive.


## Objective-C ivar/protocol metadata validated on target IPA (2026-12-30)

- User ran inspector commit `542806aab7f7929dbe2cf951b67dd2598b6c2347` against the same Minecraft 1.26.71 IPA; JSON generation and targeted extraction completed without reported errors.
- `minecraftpeViewControllerBase` ivars decoded include `_minecraftGame` with type encoding `unique_ptr<IMinecraftGame, std::default_delete<IMinecraftGame>>` at instance offset 16, `_platform` as `unique_ptr<AppPlatform_apple>` at offset 24, and `mCreateGame` as a `move_only_function<std::unique_ptr<IMinecraftGame> ()>` at offset 32 (reported size 64). It also contains `mMainQueue`, display-link, input, and controller fields.
- `minecraftpeAppDelegateBase` contains a typed `_viewController` reference at offset 104 and input-handler references; its decoded protocol list includes `UIApplicationDelegate`. `minecraftpeViewControllerBase` protocol names are UIKit navigation/popover/pointer delegates. `ApplicationInit_Apple` owns a `unique_ptr<Bedrock::ApplicationInit>` field.
- This strongly identifies the app-side ownership/factory relationship around the opaque `IMinecraftGame` interface and makes it the primary Game Adapter research lead. It does **not** prove that direct ivar access is ABI-safe, that the object is initialized at a particular callback, that it can be retained across lifecycle transitions, or that any IMinecraftGame method is safe/callable. The reported offsets are Objective-C runtime ivar offsets for this exact binary, not a stable cross-version ABI.
- Next read-only work: inspect the exact implementation of `getMinecraftGame` at the already decoded implementation VA and enumerate code references/callers to that implementation and the selector. Resolve VA-to-file mapping from Mach-O segment metadata; do not guess offsets. Determine nullability/lifecycle/thread behavior from surrounding call paths before designing any adapter.
- No build, tests, CI, Cargo compile, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Conditional build authorization remains inactive.


## Bounded ARM64 implementation-window extraction (2026-12-30)

- Extended the read-only IPA inspector to locate the Objective-C implementation address for `minecraftpeViewControllerBase.getMinecraftGame` and emit a bounded instruction window (32 bytes before, up to 128 bytes from the implementation), with raw ARM64 words and decoded direct B/BL destinations.
- VM-to-file mapping is derived from parsed file-backed Mach-O segment ranges. If the implementation cannot be mapped, the report records an explicit unresolved status.
- Source commits: `7ed34a37032463ba0a2aa05bcb052a8d03c343c2`, completed JSON output wiring `8a1af304ec2907bc42eb9372956de5ae07aacb69`.
- This is not a full disassembler: it does not decode register dataflow, indirect branches, Objective-C dispatch, function boundaries, or callers. The new report has not yet been run against the target IPA.
- Next: user reruns the inspector and shares the compact `code_windows` output. Use it to determine whether `getMinecraftGame` is a simple ownership-pointer accessor or contains additional lifecycle logic, then inspect relevant callers before defining a Game Adapter contract.
- No build, tests, CI, Cargo compile, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Conditional build authorization remains inactive.


## getMinecraftGame accessor: first-pass ARM64 interpretation (2026-12-30)

- User ran inspector commit `8a1af304ec2907bc42eb9372956de5ae07aacb69` against the exact Minecraft 1.26.71 IPA and supplied `mach_o.code_windows` for `minecraftpeViewControllerBase.getMinecraftGame`. The implementation VA `0x10001d5dc` maps to file offset `120284`; the window covers `0x10001d5bc..0x10001d65c`.
- The four words beginning exactly at the implementation address decode as:
  - `0x10001d5dc: 0x90090888` — `ADRP X8, #0x11212d000`
  - `0x10001d5e0: 0xb98aed08` — `LDRSW X8, [X8, #0xAEC]`
  - `0x10001d5e4: 0xf8686800` — `LDR X0, [X0, X8]`
  - `0x10001d5e8: 0xd65f03c0` — `RET`
- This is consistent with a minimal Objective-C ivar getter: load a signed runtime ivar offset from the data location at VA `0x11212daec`, load the 64-bit field at `self + offset`, and return it. Combined with the independently decoded `_minecraftGame` ivar (declared as `unique_ptr<IMinecraftGame>`, offset 16 in this exact binary), the strongest current interpretation is that `getMinecraftGame` returns the stored raw `IMinecraftGame*` held by that unique_ptr. The two preceding BLs in the emitted window are before the implementation address and therefore belong to preceding code, not this four-instruction getter.
- This is a first-pass decoding of a small instruction subset, not a complete disassembly or proof of the target global's symbol identity. The data location has not yet been mapped to a named symbol or independently read from the target file. It does not establish nullability, initialization timing, thread affinity, lifetime, or safe use of any IMinecraftGame virtual method. Do not directly access the ivar or invoke game methods from a MOD.
- Next read-only work: resolve the data target through the Mach-O segment/section map and symbol/bind metadata where possible; then find selector-reference use sites and inspect callers/lifecycle around the getter. Prefer the Objective-C selector dispatch path over assuming direct BL callers.
- User-side extraction succeeded without reported errors. No build, tests, CI, Cargo compile, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Conditional build authorization remains inactive.


## Bounded getMinecraftGame accessor decoder added (2026-12-30)

- Updated `Tools/inspect_minecraft_ipa.py` in commit `6ab29ec400e1d21839961acab2805056ddd1b3f8`.
- The inspector recognizes one narrowly scoped ARM64 pattern: ADRP, LDRSW unsigned-immediate, indexed 64-bit LDR, RET.
- It computes the referenced data VA, maps it to a file-backed Mach-O section where possible, and reports the signed on-disk 32-bit value plus the field-load registers.
- Static arithmetic against the user-supplied instruction words yields data VA `0x11212daec` (ADRP page `0x11212d000` plus `0xaec`). The actual section and stored value remain unverified until the user runs the updated inspector against the target IPA.
- The recognizer is not a general disassembler and does not establish runtime slide/relocation behavior, symbol identity, object lifetime, thread safety, or safe game API use.
- No build, tests, CI, Cargo compile, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Conditional build authorization remains inactive.


## getMinecraftGame accessor storage mapping validated on target IPA (2026-12-30)

- User ran the bounded accessor decoder from commit `6ab29ec400e1d21839961acab2805056ddd1b3f8` against the exact Minecraft 1.26.71 IPA and supplied the complete `mach_o.code_windows` output from `minecraft-evidence-accessor.json`.
- The decoder maps the accessor's data reference VA `0x11212daec` to `__DATA,__objc_ivar`, section offset 172, file offset 303,225,580. The signed on-disk 32-bit value at that location is `16`.
- The implementation sequence at `0x10001d5dc` is consistent with loading that runtime ivar-offset value and then loading a 64-bit field from `self + 16`, returning it. This matches the separately decoded `_minecraftGame` ivar at instance offset 16, declared as `unique_ptr<IMinecraftGame, std::default_delete<IMinecraftGame>>`.
- This materially strengthens the interpretation that `getMinecraftGame` returns the raw pointer held by the `_minecraftGame` unique_ptr. It remains a static, target-build-specific conclusion. It does not prove runtime relocation behavior, nullability, initialization or teardown timing, thread affinity, pointer lifetime, or safe invocation of any `IMinecraftGame` method. Do not expose this pointer to MODs or call game methods yet.
- Next read-only analysis: map selector references and enumerate code paths that invoke `getMinecraftGame` (including Objective-C message-send call sites), then trace lifecycle ordering around game creation, start, suspension, and shutdown. The current bounded window is not a caller analysis and its preceding BL instructions are outside the getter implementation.
- No builds, tests, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation were performed. Conditional build authorization remains inactive.


## Candidate getMinecraftGame selector-load cross-reference tooling added (2026-12-30)

- Extended `Tools/inspect_minecraft_ipa.py` to retain the selector string address and, for small-relative Objective-C method entries whose selector target lands in `__objc_selrefs`, the exact selector-reference slot VA.
- Added a bounded scan of `__TEXT,__text` for ARM64 `ADRP + LDR X` pairs whose computed load address equals the `getMinecraftGame` selector-reference slot. For each candidate, the report includes the instruction addresses/register and up to eight following instruction words, annotating direct `BL` destinations where present.
- The scan reports candidate slot loads only. It does not establish that a nearby `BL` is `objc_msgSend`, that the loaded selector reaches the receiver, or that the method is invoked on a particular object. Register dataflow, indirect branches, full disassembly, and control-flow/lifecycle analysis remain unimplemented.
- Source commits: `305396538fb57d1e2a0c478caa770775c5866764` and output-field wiring `ccbf2a22a2b793f53e92983985797780b4054a3b`.
- User must run this read-only inspector update against the same IPA and share `mach_o.selector_reference_candidates` plus any errors. Do not use the candidates to install hooks or call game APIs.
- No builds, tests, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation were performed. Conditional build authorization remains inactive.


### 2026-12-30 — Broader selector-reference page scan (static tooling only)

- The exact adjacent `ADRP + LDR X` selector-slot scan returned zero candidates on the user's Minecraft 1.26.71 IPA; the Objective-C metadata parser reported zero errors.
- Extended `Tools/inspect_minecraft_ipa.py` with a second, deliberately broader scan: find `ADRP` instructions targeting the 4 KiB page containing the `getMinecraftGame` selector-reference slot, then report a bounded following instruction window and heuristic `ADD` / `LDR` address calculations.
- The new `mach_o.selector_reference_page_candidates` output is page-level evidence only. An `ADRP` targeting the same page does not prove it references the selector slot; nearby register use, control flow, selector dispatch, receiver identity, and lifecycle remain unproven.
- Source change committed as `1013d92c68a864d25ce05f87a9ebbee42cadcb91`. It has not been run by the user or validated on the target IPA yet.
- This is read-only inspection work. No build, test, CI, compilation, packaging, signing, installation, or device validation was performed. The conditional build freeze remains active.


## Lifecycle method disassembly helper added (2026-12-30)

- Added `Tools/disassemble_minecraft_lifecycle.py` in commit `42f9b0083e3229d93fa059b6a2c8adf9abbb0cbe`; corrected decoder ordering so LDRSW is recognized before the generic unsigned-immediate load/store class in commit `992ec26052fc786cda044ec1bd166fe6f15cf289`.
- The helper reads the exact IPA plus the user's existing `minecraft-evidence-objc-fixed.json`, selects `minecraftpeViewControllerBase` implementations for `startApp`, `shutdownApp`, `.cxx_construct`, and `.cxx_destruct`, and emits bounded ARM64 instruction listings with partial decoding for direct branches, ADR/ADRP, ADD/SUB immediate, common loads/stores, MOV, conditional branches, and register branches.
- Method end is estimated using the next higher Objective-C implementation address, capped by a configurable instruction limit. This is explicitly heuristic: it may include padding/thunks or truncate/split compiler-generated code. Unknown opcodes remain raw words. No CFG recovery, indirect-call resolution, or C++ ABI interpretation is claimed.
- This is source-only tooling. It has not been run or validated against the target IPA by the user. It is not a build/test and does not change the conditional build freeze.
- Suggested user command:
  `python3 disassemble_minecraft_lifecycle.py './Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa' minecraft-evidence-objc-fixed.json > minecraft-lifecycle-disasm.json`
- Next analysis target: inspect the decoded `startApp` body for the call path that invokes the stored `mCreateGame` factory, then determine how the returned `unique_ptr<IMinecraftGame>` is moved into `_minecraftGame`; inspect `shutdownApp` and `.cxx_destruct` for destruction ordering. Do not infer a safe hook, pointer exposure, or game API until the indirect calls, object lifetime, and thread requirements are independently resolved.
- No build, test, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Conditional build authorization remains inactive.


## User-provided lifecycle disassembly findings (2026-12-30)

- The user's run confirms `startApp` implementation at `0x10001e374` is a short wrapper ending at `0x10001e40c`; the next code region begins at `0x10001e410` and contains a separate, longer routine through at least `0x10001e610`. The Objective-C method-address heuristic therefore over-extends the startApp window and must not label the whole range as one method.
- In the `0x10001e410` routine, `0x10001e424` loads a field at object-relative offset 32 (consistent with the known `mCreateGame` member offset); `0x10001e428-0x10001e430` loads an Objective-C ivar offset and performs a register-offset load; `0x10001e45c-0x10001e468` loads an indirect-call target and executes `blr x11`. This is a strong candidate for the `mCreateGame` callable path, but not yet proven: receiver/argument setup, register-offset semantics, and the routine's symbol/selector identity still need verification.
- The same routine subsequently performs multiple indirect calls and moves/clears pointer-sized fields. It also contains atomic exclusive load/store instructions (`0xc85ffd09`, `0xc80bfd0a`), consistent with a reference-count/ownership operation pattern but not enough to identify the exact C++ type or lifecycle semantics.
- The `shutdownApp` sequence includes null-checked indirect calls after clearing pointer fields. `.cxx_construct` writes zero to fields using runtime ivar offsets. `.cxx_destruct` contains cleanup paths and indirect calls. These are consistent with C++ ownership cleanup, but destructor identities and exact destruction order remain unresolved.
- Important correction: the initial disassembler rendered register 31 as `xzr` even when used as the stack pointer, and did not decode register-offset LDR/STR or shifted-register ADD. This made stack prologues and several memory operations misleading. Decoder improvements were committed in `3e64f25e0ea3bf3b5deae680a1357e026533abce`; use that version for the next dump.
- Next step: re-run the bounded disassembly with the corrected script, then list all Objective-C method metadata entries around `0x10001e300-0x10001e650` to identify the routine at `0x10001e410`. Resolve the indirect call at `0x10001e468` and the factory object's layout before treating it as the game factory.
- No build, test, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Build freeze remains active.


### 2026-12-30 — Follow-up: internal routine identity check

- User re-ran `Tools/disassemble_minecraft_lifecycle.py` at commit `3e64f25e0ea3bf3b5deae680a1357e026533abce` against the same Minecraft 1.26.71 IPA; the command completed and wrote `minecraft-lifecycle-disasm-fixed.json`.
- User queried Objective-C method metadata for `minecraftpeViewControllerBase` implementations in `0x10001e300..0x10001e650`. Only `startApp` at `0x10001e374` and `enqueueForMainThread:` at `0x10001e628` were reported.
- Therefore `0x10001e410` is not a separately registered Objective-C method in the parsed metadata. It remains an internal/outlined C++ routine or other non-ObjC code region; its exact function identity and boundaries are unresolved. Do not assign the whole region to `startApp`.
- The candidate indirect call at `0x10001e468` and the `mCreateGame` field relation still require corrected-instruction interpretation, register/dataflow analysis, and a defensible call-boundary/ABI model. No safe hook or game API can be selected from this evidence alone.
- User asked when IPA production can begin. Current answer: no defensible calendar date; the project is still pre-build because independent release blockers remain beyond this binary analysis: WASM host API/game adapter are incomplete, transitive dependency lock and license inventory are missing, stable threading/lifecycle contracts are unproven, SDK/CLI and update/data-pack integration remain incomplete, and the source branch has not been compiler- or test-validated. The user's build freeze remains binding until all identified blockers are resolved.
- Next source-only action: decode the corrected bounded instruction window around `0x10001e410..0x10001e610` and map all referenced ivar-offset cells against the Objective-C ivar metadata; then trace the caller/callee and object layout around the candidate factory invocation. Avoid another full executable scan.
- No build, test, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation was performed.

## Manus independent static-analysis review and IPA v7 critical path (2026-12-30)

- The user supplied a Manus-generated static-analysis report for the exact Minecraft Bedrock iOS 1.26.71 IPA. Its conclusions were compared at a high level with the existing user-verified ARM64/Objective-C evidence; this entry records leads, not newly independently verified binary facts.
- The report reinforces the factory/lifecycle lead: `minecraftpeViewControllerBase` owns `mCreateGame` at ivar offset 32 and `_minecraftGame` at offset 16; the internal routine around `0x10001e410` contains the candidate indirect factory call at `0x10001e468`. The callable's exact ABI, concrete returned class, and post-call ownership transfer still require instruction-level proof.
- The report identifies a post-start virtual call at vtable offset `+0xf8` as unresolved. Do not assign it a semantic name or invoke it until the vtable source/object identity and call contract are established.
- `drawFrame` is not approved as a first hook point. A frame callback is not automatically a game-tick callback, and neither its thread nor reentrancy/ordering contract is established.
- `enqueueForMainThread:` / `getMainThreadQueue` remain candidates for scheduling investigation only. Their names do not prove queue ownership, execution thread, ordering, or safe callback semantics.
- The report's recommended architecture direction is retained as a design candidate: keep Minecraft C++ objects and vtables private to a native Game Adapter; expose bounded, copied snapshots and queued commands through a versioned C ABI to WASM. Do not expose raw `IMinecraftGame*` or C++ object pointers to guest modules.
- The exact target fingerprint remains the previously recorded Minecraft 1.26.71.01 binary UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73` and executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`. These identify the inspected binary; they are not a cross-version compatibility contract.
- IPA v7 critical path, in dependency order:
  1. Resolve the factory callable's concrete ABI, result type, ownership transfer, and full lifecycle ordering from the bounded disassembly and existing metadata.
  2. Establish a fail-closed Game Adapter contract with no unverified vtable calls; if no safe read-only game data API can be proven, keep gameplay capabilities unavailable rather than fabricating them.
  3. Complete the minimal WASM runtime boundary: locked/pinned dependencies and license inventory; native-to-Rust/Swift linkage; bounded guest memory/fuel/stack/instance policies; typed import allowlist; per-call permission checks; bounded host callbacks; and failure containment.
  4. Implement only the first proven host capabilities (logging plus read-only diagnostics/snapshots where evidence supports them); defer player/world/render/input mutation APIs until their contracts are proven.
  5. Reconcile the packaging/source lists, signing and embedded-framework structure, app metadata, and version fingerprint with the actual IPA pipeline.
  6. Close the remaining source review and regression-test authoring gaps before the user's conditional build/test authorization becomes active.
  7. Only after all identified architecture/source blockers are resolved, perform the authorized build/test/CI/IPA/sign/install/device-validation sequence and record actual results. Do not pre-build or package merely to discover known blockers.
- Current status remains pre-build: WASM dispatch is not yet a complete game API; no safe game-thread or gameplay API contract is established; dependency lock/license review and native runtime integration are open; and source/test/device validation for the current candidate remains outstanding.
- Next static-analysis action: work only on the bounded `0x10001e410..0x10001e610` region and the referenced ivar-offset cells. Identify the internal routine boundary, decode register dataflow at `0x10001e468`, trace the factory target and return path, and map the post-start `+0xf8` call. Avoid another full-executable scan unless bounded evidence shows it is necessary.

## Bounded internal-routine disassembly helper (2026-12-30)

- Added `Tools/disassemble_minecraft_address_range.py` in commit `0ce739566bb28a822da78865a38b902cb449b368`.
- The helper reuses the existing partial ARM64 decoder, maps a user-specified VA range through the parsed `__TEXT,__text` section, and prints only that bounded instruction window. Default range is `0x10001e3e0..0x10001e640`, covering the internal factory-candidate routine and the neighboring Objective-C method boundary.
- This is read-only tooling and does not perform a full `__text` scan. It still streams the executable from the IPA into a temporary file to map the requested range; it does not infer function boundaries or resolve indirect calls.
- Next user-side command (from the `Tools` directory, with the same target IPA and existing decoder file):
  `python3 disassemble_minecraft_address_range.py './Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa' > minecraft-factory-window.json`
- Use the resulting bounded instructions to trace the `0x10001e468` indirect call, the return/move into `_minecraftGame`, and the unresolved post-start `+0xf8` virtual call. No build, test, CI, Cargo compile, XCFramework, IPA packaging/signing, installation, or device validation is authorized or performed by this source-only addition.
