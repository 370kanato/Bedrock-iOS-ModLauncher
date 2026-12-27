# IPA-embedded ModMenu design

## Product decision

The primary target is a ModMenu bundled inside the Minecraft IPA itself. It is not a separate launcher app and not a separately installed companion app. The menu, Bootstrap, and selected native MOD frameworks ship together in the same Minecraft app bundle and are signed as one installation unit.

This is the chosen product direction. The implementation is not yet complete: no Minecraft UI entry point or safe rendering/input integration has been proven.

## Intended user experience

- Open the ModMenu from a deliberate in-game entry point.
- Show installed MODs with display name, ID, version, compatibility and runtime state.
- Show load/enable errors and recent diagnostics.
- Let users configure which MODs should be active on the next app launch.
- Explain clearly when a change requires restarting Minecraft.
- Keep the game usable if the menu or an individual MOD fails.

## IPA layout target

The eventual IPA layout is expected to contain:

- `Frameworks/BedrockBootstrap.framework`
- `Frameworks/BedrockModMenu.framework`
- `Frameworks/<ModID>.framework` for each included native MOD
- `BedrockIOSMods/load-order.txt` as the signed default/fallback load order

The current framework bundle identifier is `org.bedrockios.BedrockModMenu`; the catalog resource path inside that framework is `BedrockIOSMods/catalog.json`. The menu is a host UI framework, not a MOD, and is not registered through the native MOD ABI.

## Runtime architecture

1. Bootstrap starts from the host app and validates its configuration.
2. Bootstrap loads eligible MOD frameworks and records their metadata and lifecycle results.
3. ModMenu obtains a read-only snapshot through a versioned Bootstrap-to-menu interface.
4. The menu displays loaded, failed, disabled and incompatible entries without guessing from the package list alone.
5. User activation choices are saved to the Minecraft app's own persistent Documents/Application Support storage.
6. Before saving a selection, ModMenu resolves the selected root IDs through the validated manifest catalog, verifies every dependency is embedded, and atomically writes a dependency-first `Library/Application Support/BedrockIOSMods/activation-order.txt`. On the next launch, Bootstrap opens that file without following a symlink, enforces the 8 KiB / 32-MOD / ID / duplicate / embedded-framework checks, and loads exactly that order. A missing user file falls back to the signed IPA `BedrockIOSMods/load-order.txt`; an existing empty file explicitly disables all MODs; an existing invalid file fails closed without fallback.
7. A MOD not embedded in the IPA cannot be enabled by a settings toggle; adding/removing native frameworks still requires IPA rebuild, signing and reinstall.

## Embedded MOD catalog resource

The runtime inventory catalog is a UTF-8 JSON array of `ModManifest` values at the app-bundle resource path `BedrockIOSMods/catalog.json`. A starter catalog matching the diagnostic HelloMod is provided at [`Examples/BedrockIOSMods/catalog.json`](../Examples/BedrockIOSMods/catalog.json).

`EmbeddedModCatalog` reads this resource from `Bundle.main` (or an injected bundle for tests), requires a regular file, limits it to 64 KiB and 32 MOD entries, rejects duplicate IDs, and validates each manifest with `ModManifestValidator`. `ModMenuPresentation.makeBundledViewController` composes that catalog with the Bootstrap registry and next-launch activation controller. The IPA packaging step must still copy the resource into the app bundle; the current GitHub Actions framework build does not package a Minecraft IPA or install this resource.

## Bootstrap-to-menu registry interface (initial read-only slice)

The Bootstrap public header now declares:

- `BIModBootstrapRegisteredCount()`: number of MOD records registered in the current process, including inactive records.
- `BIModBootstrapGetModInfo(index, outInfo)`: returns the MOD ID, display name, version and active flag for one registered record.

The caller must initialize `outInfo.struct_size` to `sizeof(BIModRuntimeModInfo)`. Both functions are main-thread-only. The returned strings are borrowed from the registered Framework and must be copied by the menu if they need to outlive the immediate read. The existing `BIModBootstrapLoadedCount()` continues to count active MODs only.

This is deliberately read-only. It gives a future embedded menu a defined way to display actual runtime registrations rather than infer them from a load-order file. It does not yet expose failure records for MODs that never registered, settings, arbitrary callbacks, or live activation controls. Those require a separately versioned interface and lifecycle design.

The declarations and C implementation are source changes only; no Apple toolchain build or iPhone runtime test has been run for this interface.

## First UI source slice

A SwiftPM module named `BedrockModMenu` now contains a SwiftUI list view, a platform-neutral snapshot model, and `BootstrapSnapshotBridge`, which reads the Bootstrap C registry on the main thread and copies borrowed C strings into Swift-owned values. `ModMenuActivationController` stores selected root IDs as JSON and writes the dependency-first effective load order to the same Minecraft app container. It rejects missing manifests, dependencies not embedded in the IPA, more than 32 runtime MODs, and attempts to turn off a MOD still required by another selected MOD. The view has next-launch ON/OFF switches wired through the controller, with save-error display; initialize its checked state using `loadEffectiveSelection()` so dependencies appear enabled. These switches do not hot-toggle a running MOD. A conditional UIKit `ModMenuPresentation.makeViewController` adapter now wraps the SwiftUI view in a `UIHostingController`; this is only a host-app presentation API, not a proven Minecraft in-game entry point. The current C registry only reports successfully registered MODs, so it cannot identify why an embedded MOD is missing. The inventory bridge now merges a separately supplied embedded manifest catalog with runtime registrations and labels catalog entries absent from the registry as `NOT REGISTERED` (not `FAILED`). This row can be selected for the next launch only when its MOD ID is confirmed as embedded by the activation controller; the registry still does not provide failure diagnostics. The catalog provider and composition factory now exist. The GitHub Actions framework packaging step now copies the sample catalog into the signed `BedrockModMenu.framework` artifact, and the loader resolves it from that framework bundle rather than `Bundle.main`. The catalog is not yet copied into a Minecraft IPA, and no Minecraft-side caller invokes the factory or presents the view; this remains an integration-ready framework artifact, not an end-to-end in-game feature. The SwiftUI view and handler are source-only and have not yet passed an Apple toolchain build.

The workflow builds a standalone arm64 `BedrockModMenu.framework` artifact and includes the catalog resource. It is not yet linked into a Minecraft IPA and has no proven in-game presentation/entry point. The artifact still requires re-signing with the same signing identity as the host app before embedding.

## UI integration gate

A native UIKit overlay is one research candidate, not an established solution. Minecraft Bedrock may own its rendering and input stack; a UIKit window can be hidden, conflict with the game, or fail across OS/game versions. Do not inject private symbols, guessed offsets, or unverified hooks.

Before building the visible menu, prove a version-specific and reversible UI entry point on the target Minecraft build. The menu must be dismissible, must not block startup, and must dispatch game-sensitive operations only on a proven safe thread. If no safe UI hook is found, keep diagnostics accessible through a documented fallback rather than claiming an in-game menu works.

## Security and resilience

- Validate configuration schema, size, IDs, duplicates and file type; reject symlinks and malformed input.
- Never load a framework merely because a settings file names it; it must be embedded, validated and signed as part of the app.
- Treat menu state as preferences, not proof that a MOD loaded successfully.
- Keep load/enable state separate from selected-for-next-launch state.
- A menu failure must not prevent Minecraft from launching.
- Do not expose arbitrary file access or unrestricted native calls to MODs through the menu.

## Delivery gates

1. Prove Bootstrap constructor and HelloMod callbacks on device.
2. Stabilize the MOD manifest, compatibility checks and runtime status reporting.
3. Define and test a versioned Bootstrap-to-menu data interface.
4. Research and prove a safe Minecraft UI integration point for the target game version.
5. Build the ModMenu framework and bundle it into a test IPA.
6. Implement persistent next-launch activation preferences and safe fallback to the bundled load order.
7. Validate nested signing, installation, startup and menu behavior on the iPhone.
8. Only then add in-menu settings, log viewer and broader MOD controls.

## Explicit current limitations

- The in-game ModMenu does not exist yet.
- No stable Minecraft iOS UI/render/input API has been established.
- Bootstrap now prefers the user activation-order file and falls back to the signed IPA load-order only when the user file is absent; invalid user config fails closed. This source path has not yet been compiled or exercised on iOS.
- Runtime disable/re-enable callbacks in the draft ABI are not proof of a safe user-facing live toggle.
- The current HelloMod is a diagnostic test MOD, not a game-content MOD.
- Minecraft internal gameplay APIs and safe hooks remain unimplemented and unverified.


## In-game entry-point investigation (2026-12-27)

A repository-wide source-tree inspection found no Minecraft host application target, `UIApplicationDelegate`, `SceneDelegate`, `UIWindow` owner, game UI controller, or existing Minecraft-specific presentation callback. The embedded catalog provider and composition factory are now implemented in source, but the IPA packaging step does not yet install `BedrockIOSMods/catalog.json`, and no Minecraft-side caller invokes the factory or presents the view. The repository currently builds reusable Swift/C modules; it does not own Minecraft's application lifecycle. `ModMenuPresentation.makeViewController` only constructs a `UIHostingController`; `presentBundledMenu(from:)` can present it only when a caller supplies a visible host controller. No Minecraft-side caller or verified controller has been identified.

This rules out wiring the menu through an app delegate in this repository. It does **not** prove that Minecraft has no usable entry point; it means one has not been identified from the available project sources.

Investigation order:
1. First prove the Bootstrap constructor and harmless HelloMod callbacks in the exact target app. A UI experiment before this gate would be testing a different/unproven execution path.
2. Record the installed Minecraft app version, executable `LC_UUID`, architecture and hash from the user's own working IPA. Do not identify a build by the App Store marketing version alone.
3. Inspect only evidence tied to that exact executable: exported symbols, linked frameworks, class metadata where available, and reproducible call sites. Keep a record of the evidence and build fingerprint.
4. Prefer a documented/public callback or an app-owned view-controller route if one exists. A UIKit overlay is only a candidate after proving the game uses a compatible UIKit scene/window and that presentation/dismissal does not interfere with render/input.
5. Do not add guessed offsets, private selector calls, global-window hacks, or render/input hooks. If no safe route is proven, retain an external diagnostics fallback and mark the in-game menu blocked.

Acceptance criteria for a future entry point: exact-build fingerprint match; explicit user activation; presentation and dismissal tested; no startup dependency; no input/render regression; game-sensitive work dispatched on a verified thread; and a safe fallback if the menu cannot be shown.


## Bootstrap device diagnostic

The Bootstrap writes fixed event strings to the app-private file `Documents/BedrockIOSMods/bootstrap-status.txt` after its deferred main-queue startup callback runs. It uses `O_NOFOLLOW`, checks that the opened target is a regular file, sets mode 0600, and truncates the log after it exceeds 16 KiB. Events distinguish the startup callback, absent/empty load order, successful MOD sequence, rollback, and rejected configuration. This breadcrumb is diagnostic only; it does not prove Minecraft hooks or game-content functionality. If the file is absent, that alone is not conclusive evidence that the constructor did not run (the app container may be inaccessible or the write may fail).
