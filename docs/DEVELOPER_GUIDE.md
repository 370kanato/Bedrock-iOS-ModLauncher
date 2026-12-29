# BeMod MOD Developer Guide (Draft)

Status: early developer documentation. The native ABI is not frozen and no stable Minecraft game API is currently available. The user has confirmed a test IPA launches Minecraft and the built-in Mod Menu shows Hello MOD active; this is evidence for that embedded diagnostic MOD path, not proof of general game APIs or external .bemod execution.

## What can be developed today

The current draft host ABI provides only:
- lifecycle registration callbacks: load, enable, disable, unload;
- host logging;
- a per-MOD private data-directory path;
- a game-version query that currently returns unavailable.

It does **not** currently provide player, entity, world, block, inventory, render, HUD, input, or performance APIs. Do not ship a MOD that assumes these exist.

## First sample

Start from [Examples/HelloMod](../Examples/HelloMod). It demonstrates:
- a C registration function exported as `BIModGetRegistration`;
- a descriptor whose MOD ID must match the Framework `CFBundleIdentifier`;
- lifecycle callbacks;
- host logging and per-MOD diagnostic storage.

The CI workflow can compile an arm64 iOS Framework and include a minimal `mod.json`. The previously user-verified test IPA showed Hello MOD active in the built-in menu. CI build success alone is not proof of device loading, and the current feature-branch UI/package changes have not been built or tested.

## Native Framework requirements

A native MOD Framework currently must:
1. target iOS arm64;
2. use a framework bundle with a valid `Info.plist`;
3. have a unique reverse-DNS `CFBundleIdentifier`;
4. set `mod.json.id` to exactly the same identifier;
5. export the C symbol `BIModGetRegistration`;
6. declare the ABI version supported by the host;
7. be embedded directly in the host app's private `Frameworks` directory;
8. be signed as part of the host app's authorized signing flow.

Placing an arbitrary Framework in Files or Documents does not make iOS load it into Minecraft. The current loader deliberately resolves only Frameworks embedded in the signed host app.

## Lifecycle contract (draft)

- `load`: validate host API compatibility, allocate MOD-owned state, acquire host services. Return nonzero on failure.
- `enable`: begin active behavior. Return nonzero on failure; the host will call `unload` for the failed activation path.
- `disable`: stop callbacks and release active-only resources. It must be safe to call before `unload`.
- `unload`: release all remaining MOD-owned state. Do not retain host pointers after unload.

Callbacks currently execute through the host's main-thread loader path. This is not yet a general game-thread or render-thread scheduler. Do not access Minecraft internals or assume callback threading beyond the current implementation.

## Package format

The native package inspector currently validates an extracted package containing:
- `mod.json` (full native package metadata);
- `Frameworks/Name.framework`;
- `Checksums/SHA256SUMS`.

The package schema is at [schemas/ios-mod-manifest.schema.json](../schemas/ios-mod-manifest.schema.json). The lightweight `mod.json` used by the embedded catalog / HelloMod build is sufficient for discovery but is **not** a complete distributable native package manifest. A package builder and stable `.bemod` release contract are still in progress.

## Before distributing

- Run the repository's full Swift test suite and CI framework build.
- Inspect the Framework's arm64 slice, install name, dependencies, and exported registration symbol.
- Validate the package manifest, all file paths, checksums, and Framework identity.
- Confirm host-app signing compatibility.
- Test install, activation, restart, disable, rollback, and uninstall on a real device.
- State the exact Minecraft/iOS build combinations actually tested.

## Planned SDK improvements

The next SDK work is to add a versioned function-table contract, capability discovery, permission requests, event and scheduler APIs, mock-host tests, a CLI for create/build/validate/package/inspect, and separate resource-only MOD support. Game APIs will be added only through verified Minecraft-build adapters.


## Installable .bemod packages (current source behavior)

The v2 .bemod format is a ZIP container with a root mod.json. The current inspector validates manifest identity, target/runtime metadata, archive paths and payload structure. WASM payloads are checked as package data; they are **not executed** because no WASM runtime has been selected or integrated.

The current app storage model is Documents/BedrockIOSMods:
- Packages: validated installed package files under <id>/<version>.
- Incoming: place .bemod or supported .zip files here for automatic import on the next package scan.
- Imported: successful and duplicate source archives are moved here.
- State: desired package activation and update journal data.

The Mod Menu source includes file-picker import and removal. Import installs and records desired next-launch selection; removal clears desired activation and removes the validated package. Files-folder changes are reconciled on menu load, manual refresh, and app foreground. This is not a continuous watcher. Direct Files app operations have not yet been verified on the installed device.

Do not confuse desired next-launch selection with runtime-active status. The UI labels stored packages as STORED and states that execution is unavailable. For the full current state see [Engineering Status](ENGINEERING_STATUS.md).
