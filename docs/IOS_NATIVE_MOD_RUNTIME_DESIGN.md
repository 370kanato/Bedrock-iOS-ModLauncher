# iOS Native MOD Runtime Design (research baseline)

Status: design constraints only; no Minecraft game hook is implemented or verified.

## 1. Scope and non-goals

The target is a genuine native module executing inside the Minecraft iOS process. Behavior Packs, Resource Packs, Script API add-ons, and file-only content management do not satisfy this target.

The iOS runtime is a separate platform implementation. It must not claim binary compatibility with LeviLauncher Android mods.

## 2. What can be reused from the Android ecosystem

Current LeviLauncher documentation states that Android native mods are loaded as in-process `.so` libraries through the Preloader SDK. The Android API uses `<pl/Mod.hpp>`, `PL_REGISTER_MOD`, and a long-lived C++ mod instance. Its lifecycle separates `load`, `enable`, `disable`, and `unload`; the Android context also exposes a Java VM pointer and Android-oriented package paths.

Reusable design concepts:
- stable MOD identifier and manifest metadata;
- explicit lifecycle phases;
- dependency-first activation and reverse-order cleanup;
- mod-owned configuration/data directories;
- logging and structured error results;
- hooks/events owned by a MOD and removed on disable/unload.

Not reusable as-is:
- Android `.so` binaries, ELF linker assumptions, JNI/JavaVM APIs, Android filesystem layout, Android ABI registration, and Preloader-specific headers/macros;
- Android game offsets, function addresses, signatures, or native wrappers.

Sources:
- https://levimc.org/LeviLamina/developer_guides/android/api/mod/
- https://levimc.org/LeviLamina/concepts/events_and_hooks/
- https://levimc.org/LeviLamina/developer_guides/how_to_guides/hook_guide/

## 3. iOS loading boundary

Apple DTS guidance says bundled C functions/data should use bundle APIs such as CFBundle; iOS frameworks are loaded by resolving the framework bundle's executable, not by treating a loose standalone dylib as the supported package form. Apple generally prefers load-time imports, but supports runtime loading when the bundle path is discovered at runtime.

This project therefore keeps the candidate module format as signed `.framework` bundles embedded in the host app, with an explicit C ABI entry point. The current Bootstrap uses CFBundle symbol lookup. This is a packaging/loading hypothesis only; it still requires an Apple SDK build and a harmless test-host runtime proof.

Source: https://developer.apple.com/forums/thread/820251

## 4. Current draft ABI status

`Sources/BedrockBootstrap/include/BIModAPI.h` is explicitly marked DRAFT ONLY. It currently provides:
- ABI version and structure sizes;
- MOD descriptor;
- load/enable/disable/unload callbacks;
- host logging, game-version placeholder, and mod data-directory callback.

The ABI does not yet expose Minecraft objects, game events, function hooks, render/input integration, or a stable game-version fingerprint. Consequently it can load a module lifecycle but cannot yet implement meaningful gameplay modifications.

## 5. Required iOS game-adapter layer

Do not add guessed offsets or copied Android addresses. Before any game hook is enabled, the adapter must be built for an exact Minecraft iOS build and must record:
- app version/build number and executable UUID (per Mach-O slice);
- executable cryptographic hash where obtainable;
- arm64 architecture and Mach-O load-command layout;
- symbol/export evidence or reproducible signature evidence for every target;
- target function ABI, argument/return layout, calling convention, and owning thread;
- install/uninstall behavior and safe rollback;
- a startup compatibility gate that refuses unknown builds.

The adapter should expose a small versioned C interface to the MOD host. Prefer typed events over exposing arbitrary game pointers. Keep low-level hooks private to the adapter. Every hook must have a corresponding unhook path, owner identity, and disable cleanup.

## 6. Runtime safety gates

Before a game hook can be considered usable:
1. A separate signed test host loads a trivial Framework and resolves its C entry point.
2. A no-op game adapter identifies the exact target Minecraft build without modifying game state.
3. One read-only game callback is verified on the correct thread.
4. One reversible test hook is installed, observed, removed, and checked for clean shutdown.
5. A test MOD demonstrates load/enable/disable/unload and rollback.
6. A crash/relaunch test is completed with disposable worlds only.

Do not test hooks against the user's only world. Do not remove or replace the App Store Minecraft installation until world export/restore is demonstrated.

## 7. Current blockers

- No verified iOS Minecraft internal API or hook target.
- No iOS 27.2.1 runtime load test.
- No Xcode/iOS SDK build of the Bootstrap framework.
- No cryptographic signature verifier or iPhone-only IPA signing/injection proof.
- No demonstrated world backup/restore workflow for this user's device.
- Current MOD host API is a loader lifecycle sketch, not a gameplay API.

## 8. Decision

Continue the independent iOS loader and package-management implementation, but keep game hooks disabled until the exact-build adapter and test-host gates pass. Treat Android Preloader as a source of architectural ideas, not a drop-in iOS solution.
