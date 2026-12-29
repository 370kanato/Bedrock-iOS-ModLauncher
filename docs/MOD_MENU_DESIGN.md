# IPA-embedded ModMenu design

## Product decision

The primary target is a ModMenu bundled inside the Minecraft IPA itself. It is not a separate launcher app and not a separately installed companion app. The menu, Bootstrap, and selected native MOD frameworks ship together in the same Minecraft app bundle and are signed as one installation unit.

This product direction has a device-verified baseline: the user installed a test IPA through SideStore, launched Minecraft, and confirmed the built-in Mod Menu showed Hello MOD active. This proves the specific embedded overlay/diagnostic path in that tested build only; it does not establish a stable public Minecraft UI API across game versions.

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

The ModMenu is built as an embedded framework and is not exposed as a third-party MOD. Its current Bootstrap bridge is a project-internal interface; the native MOD ABI remains a separate draft contract.

## Runtime architecture

1. Bootstrap starts from the host app and validates its configuration.
2. Bootstrap loads eligible MOD frameworks and records their metadata and lifecycle results.
3. ModMenu obtains a read-only snapshot through a versioned Bootstrap-to-menu interface.
4. The menu displays loaded, failed, disabled and incompatible entries without guessing from the package list alone.
5. User activation choices are saved to the Minecraft app's own persistent Documents/Application Support storage.
6. Before saving a selection, ModMenu resolves the selected root IDs through the validated manifest catalog, verifies every dependency is embedded, and atomically writes a dependency-first `Library/Application Support/BedrockIOSMods/activation-order.txt`. On the next launch, Bootstrap opens that file without following a symlink, enforces the 8 KiB / 32-MOD / ID / duplicate / embedded-framework checks, and loads exactly that order. A missing user file falls back to the signed IPA `BedrockIOSMods/load-order.txt`; an existing empty file explicitly disables all MODs; an existing invalid file fails closed without fallback.
7. A MOD not embedded in the IPA cannot be enabled by a settings toggle; adding/removing native frameworks still requires IPA rebuild, signing and reinstall.

## Bootstrap-to-menu registry interface (initial read-only slice)

The Bootstrap public header now declares:

- `BIModBootstrapRegisteredCount()`: number of MOD records registered in the current process, including inactive records.
- `BIModBootstrapGetModInfo(index, outInfo)`: returns the MOD ID, display name, version and active flag for one registered record.

The caller must initialize `outInfo.struct_size` to `sizeof(BIModRuntimeModInfo)`. Both functions are main-thread-only. The returned strings are borrowed from the registered Framework and must be copied by the menu if they need to outlive the immediate read. The existing `BIModBootstrapLoadedCount()` continues to count active MODs only.

This is deliberately read-only. It gives a future embedded menu a defined way to display actual runtime registrations rather than infer them from a load-order file. It does not yet expose failure records for MODs that never registered, settings, arbitrary callbacks, or live activation controls. Those require a separately versioned interface and lifecycle design.

The baseline Bootstrap/ModMenu/HelloMod path has been built and the user confirmed the menu and Hello MOD on device. Changes made on the current feature branch are not yet built or device-tested.

## First UI source slice

The SwiftUI ModMenu is embedded in the Minecraft app as BedrockModMenu.framework. It reads a Bootstrap registry snapshot and presents native MOD state, next-launch activation controls, package import/list/remove, recovery errors, and search. Native MOD selection resolves dependencies and persists a dependency-first activation order. It does not hot-toggle a running MOD.

The current feature branch adds a persistent left navigation rail for Mods and Settings. Mods uses a summary header, status tiles, card-style native/package rows, search, refresh, import and removal actions. Settings currently has working persisted controls for System/Light/Dark appearance, compact cards, MOD ID visibility, advanced diagnostics, and removal confirmation; it also shows canonical storage paths and a manual package rescan. Update feed, WASM runtime, and gameplay API controls are intentionally not exposed as fake settings.

The user-verified baseline confirms the built-in menu and Hello MOD status on the target iPhone/test IPA. The current feature-branch UI refinements and transaction changes remain source-only until separately built and verified.

## UI integration gate

A native UIKit overlay is one research candidate, not an established solution. Minecraft Bedrock may own its rendering and input stack; a UIKit window can be hidden, conflict with the game, or fail across OS/game versions. Do not inject private symbols, guessed offsets, or unverified hooks.

A reversible UI entry point has been demonstrated for the user's tested Minecraft build, but it is not a stable public Minecraft extension API. Re-check visibility, dismissal, startup safety and input behavior whenever the Minecraft build or host integration changes. Game-sensitive operations must still be dispatched only through a proven safe thread.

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
8. Continue improving the in-menu Settings, diagnostics and MOD controls while keeping every setting connected to a real subsystem; never ship decorative switches.

## Explicit current limitations

- The built-in ModMenu exists and has been confirmed in the user's tested IPA; current branch UI refinements still need build/device validation.
- No stable public Minecraft iOS UI/render/input API has been established; the current menu presentation is a tested project-specific integration path, not a general game API.
- Bootstrap now prefers the user activation-order file and falls back to the signed IPA load-order only when the user file is absent; invalid user config fails closed. This source path has not yet been compiled or exercised on iOS.
- Runtime disable/re-enable callbacks in the draft ABI are not proof of a safe user-facing live toggle.
- The current HelloMod is a diagnostic test MOD, not a game-content MOD.
- Minecraft internal gameplay APIs and safe hooks remain unimplemented and unverified.


## Current feature-branch status

See [ENGINEERING_STATUS.md](ENGINEERING_STATUS.md) for all eight workstreams and evidence labels. The current branch has not been compiled or tested by explicit user instruction. Do not treat source changes as validated until the user authorizes the build/test gate.
