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
- dependency-first activation and reverse-order cleanup (a pure resolver exists, but the startup caller must currently supply its result; Bootstrap does not resolve dependency graphs itself);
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

This project therefore keeps the candidate module format as signed `.framework` bundles embedded in the host app, with an explicit C ABI entry point. The current Bootstrap explicitly calls `CFBundleLoadExecutableAndReturnError` before resolving `BIModGetRegistration`, then retains the loaded bundle for the process lifetime after successful activation. Executable-load failures currently return the generic initialization result but are recorded with the dedicated `BI_MOD_FAILURE_STAGE_EXECUTABLE_LOAD` stage; missing/invalid `BIModGetRegistration` and invalid registration metadata are recorded as `BI_MOD_FAILURE_STAGE_REGISTRATION`. Other path, capacity, and callback activation failures remain in the general load stage. The failure snapshot still exposes a result code rather than the underlying `CFError` text. `BedrockModMenu/NativeModActivationOrderStore` now provides the missing persistence adapter: it accepts the selected root IDs plus the complete native manifest catalog, invokes `ModDependencyResolver`, and atomically writes the resolved dependency-first IDs to the exact user activation-order path consumed by Bootstrap. It returns the selected roots, resolved load order, and required dependency IDs for the ModMenu callback/UI. This is a reusable integration component with focused tests, but the app composition/root callback still must instantiate it and supply the real embedded native manifest catalog; no current source-level call site was found in the IPA host wiring. This is a packaging/loading hypothesis only; it still requires an Apple SDK build and a harmless test-host runtime proof.

Source: https://developer.apple.com/forums/thread/820251

### Bootstrap load-order and failure-stage boundary

`BIModBootstrapLoadFrameworks` is transactional for the registry records it creates: on a failure it disables and releases newly created records and restores previously disabled records to their prior inactive state. It does not parse MOD dependency declarations or sort a graph. Its input must already be dependency-first. The startup `activation-order.txt` / embedded `load-order.txt` is therefore an explicit ordered list, not proof that dependency constraints were resolved or validated. The parser rejects duplicate IDs and now records the offending MOD ID in the configuration failure snapshot. A pure `ModDependencyResolver` already exists in `BedrockModCore`: it includes required dependencies, includes optional dependencies when present, checks SemVer requirements, rejects missing required dependencies, conflicts, and cycles, and returns dependency-first deterministic order. It now validates the complete supplied catalog before traversal, including unselected entries. The host composition is already wired in `ModMenuOverlay`: it discovers the embedded Framework catalog through `EmbeddedModCatalog` using the same primary `<App>.app/Frameworks` directory as Bootstrap, constructs `ModMenuActivationController` with the complete discovered manifest map, loads the user's explicit root selections and derived dependency set, and passes `selectionChangeHandler()` into `ModMenuView`. On each toggle, the controller validates the complete catalog, resolves dependencies with `ModDependencyResolver`, checks that every resolved Framework is embedded, then persists the dependency-first `activation-order.txt` and root-selection JSON with rollback if the second write fails. Bootstrap reads `~/Library/Application Support/BedrockIOSMods/activation-order.txt`, which is the same directory used by `ModMenuActivationController.defaultConfigurationURL()`. The separate `NativeModActivationOrderStore` prototype was removed to avoid two competing writers. The embedded default `load-order.txt` remains a build-time fallback, not a dynamically resolved list. The Swift host-composition path now has focused tests, but still requires an Apple SDK build and device verification.

Failure snapshots distinguish configuration (`1`), framework resolution (`2`), general load/activation (`3`), executable loading (`4`), and registration lookup/validation (`5`). The stage is diagnostic classification; the `BIModResult` remains the machine-readable result, and dyld's detailed `CFError` is currently released rather than persisted.

## 4. Current draft ABI status

`Sources/BedrockBootstrap/include/BIModAPI.h` is explicitly marked DRAFT ONLY. It currently provides:
- ABI version and structure sizes;
- MOD descriptor;
- load/enable/disable/unload callbacks;
- host logging, a reserved (currently NULL) Minecraft game-version callback, host app bundle version metadata, and mod data-directory callback.

The draft ABI is now version 1.1 and exposes a per-instance MOD data-directory callback. `get_game_version` remains NULL until a verified Minecraft-specific source exists. `get_host_app_version` reports the host app's `CFBundleShortVersionString`, falling back to `CFBundleVersion`; this is bundle metadata only, not a Minecraft version, executable UUID/hash, or compatibility fingerprint. ABI minor is 1; the new callback is appended and consumers must check `struct_size` before reading it. The ABI still does not expose Minecraft objects, game events, function hooks, render/input integration, or a stable game-build fingerprint. Consequently it can load a module lifecycle but cannot yet implement meaningful gameplay modifications.

## 5. Required iOS game-adapter layer

Do not add guessed offsets or copied Android addresses. Before any game hook is enabled, the adapter must be built for an exact Minecraft iOS build and must record:
- app version/build number and executable UUID (per Mach-O slice); the read-only Mach-O inspector exposes raw CPU subtype plus `LC_UUID` for each arm64 executable and Framework slice, preserving missing UUIDs as `nil`. The `bedrock-ipa-inspect` JSON report now includes the arm64 slice identities so the values are available to the iPhone-side inspection workflow;
- `LC_UUID` is a build-identity input only: it does not prove signature validity, hook safety, or compatibility on its own;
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

## 9. Minecraft build targeting (current research)

The Japanese App Store listing currently shows Minecraft version 26.71 (listed December 15, 2026). This is a store-facing version label, not a verified executable build fingerprint, and it does not establish which build is installed on the target iPhone.

A separate public Mac Catalyst research project reports running a decrypted Minecraft iOS 1.26.62 build on macOS through a Catalyst runtime. That is useful evidence that a specific iOS build can be inspected and hosted on macOS, but it is not evidence of native iPhone runtime injection, iOS 27 compatibility, or a reusable iOS MOD loader. Its version 1.26.62 must not be treated as equivalent proof for the current 26.71 listing.

Therefore, all game-adapter work must key off the actual installed IPA's executable UUID/hash and version metadata, not a guessed version string or Android offsets.

Sources:
- https://apps.apple.com/jp/app/minecraft-%E3%82%AF%E3%83%A9%E3%83%95%E3%83%88-%E5%BB%BA%E7%AF%89-%E3%82%B5%E3%83%90%E3%82%A4%E3%83%90%E3%83%AB/id479516143
- https://github.com/multision/BedrockOnMacOS/blob/main/docs/ios-backend-phase1.md

## 10. iPhone-only IPA pipeline candidate audit (2026-12-26)

### Decryptonite 0.8.44

- Latest GitHub release is v0.8.44, published 2026-12-24; release asset SHA-256 reported by GitHub: `74d037f5e83799083473fe8fe19abb2e18d9c5ca73600258c1b47154cbaaa0f5`.
- Its public repository tree contains only README.md and version.json; no application implementation source is available for review.
- README requires an Apple ID with purchased apps, a pairing file, and an on-device tunnel for decryption.
- Conclusion: promising acquisition candidate, but not independently auditable. Do not ask the user to install it or enter Apple ID credentials until binary permissions, network behavior, pairing-file handling, and deletion behavior have been reviewed.

### BuildBox 2.2.1 / 2.2.0

- Latest release v2.2.1 was published 2026-12-25 and has no IPA asset. The latest direct IPA asset inspected in release metadata is v2.2.0, published 2026-12-18; GitHub reports SHA-256 `8568902e63dd66f2a5fd905c31f7f1df0c605b4545829a76ebd9aeea956c68c8`.
- v2.2.0 release notes claim on-device signing and injection, but the public repository tree exposes README/docs/assets/version metadata rather than the implementation source. Its README also still describes older 2.0.0 behavior.
- v2.2.0 release notes say Backup & Restore exports certificate, provisioning profile, and password together in one backup file. Treat that backup as containing private signing material; never upload it to the repo, send it in chat, or share it.
- Conclusion: a possible iPhone-side packaging candidate, not a verified IPA injector/signer. Framework bundle placement, LC_LOAD_DYLIB, CodeResources regeneration, Team ID consistency, and install acceptance remain unproven.

### Gate

No IPA has been modified, signed, or installed. No Apple ID, pairing file, P12, provisioning profile, password, or private key has been requested. No GitHub Actions have been run.
