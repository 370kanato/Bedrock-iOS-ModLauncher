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

The v2 .bemod format is a ZIP container with a root mod.json. The current inspector validates manifest identity, target/runtime metadata, archive paths and payload structure. WASM payloads are checked as package data; they are **not executed** because no WASM runtime has been selected or integrated. The package tree is strict: a WASM package may contain only `mod.json` and its single declared module under `Modules/`; a resource package may contain only `mod.json` and data under `Resources/`. Extra root files, undeclared modules, symlinks, native executable signatures, and common script payload types are rejected.

The current app storage model is Documents/BedrockIOSMods:
- Packages: validated installed package files under <id>/<version>.
- Incoming: place .bemod, supported .zip, or .bedatapack archives here for automatic import on the next package scan. Permission-bearing .bemod packages are deliberately left in Incoming with a review-required issue; import those through the Mod Menu file picker so the current permission request is shown. Data-only .bedatapack archives do not request executable MOD permissions.
- Imported: successful and duplicate source archives are moved here.
- State: desired package activation and update journal data.
- DataPackages: validated .bedatapack files under <id>/<version>; these are stored data only and are not applied to Minecraft.

The Mod Menu source includes file-picker import and removal. Import installs and records desired next-launch selection; removal clears desired activation and removes the validated package. Files-folder changes are reconciled on menu load, manual refresh, and app foreground. This is not a continuous watcher. Direct Files app operations have not yet been verified on the installed device.

Do not confuse desired next-launch selection with runtime-active status. The UI labels stored packages as STORED and states that execution is unavailable. For the full current state see [Engineering Status](ENGINEERING_STATUS.md).


## Package CLI (source added; not yet built)

The host-side CLI now supports package validation and building:

```sh
bemod-package inspect ./MyMod.bemod
# validate is an alias for inspect
bemod-package validate ./MyMod.bemod

# build a validated package directory into a distributable archive
bemod-package pack ./MyMod ./dist/MyMod.bemod
```

The `inspect`/`validate` command validates an archive in a private temporary directory and prints a JSON report. The `pack` command validates an extracted package directory, creates a ZIP archive, then re-opens it through the same ZIP preflight and package inspector used at install before moving it to the requested `.bemod` output path. It refuses to overwrite existing output and cannot write the archive inside its source package. It does not execute WASM, activate the package, access Minecraft, or sign an IPA. The executable target is `BeModPackageCLI`; it has not been compiled or run.

## Permission declarations (source foundation)

Installable v2 package permission entries must use a known permission ID and include a non-empty reason. Unknown IDs are rejected. The host stores grants separately in an app-owned permission file and denies activation/import when a package requests permissions that have not been granted. The current source UI includes a permission review sheet, explicit consent, Settings grant inventory/revocation, and serialized revoke/deactivate. Incoming-folder automatic import cannot display the consent sheet; all permission-bearing archives remain in Incoming until selected through the Import picker, regardless of previously stored grants. No WASM host-import call path or per-call enforcement exists, so this is not a runtime sandbox.

## Update feed client (transport foundation)

`BeModReleaseFeedClient` fetches an envelope from an HTTPS endpoint, enforces a 2 MiB response cap, rejects credentials/fragments and cross-origin/downgrade redirects, and passes the envelope to the existing Ed25519 verifier. Production endpoint/key provisioning, update UI, download-to-install wiring, and device validation are still absent.

 
## BeMod data packages (.bedatapack)

`.bedatapack` is a BeMod-defined data-only archive, not a Java datapack and not a native Bedrock `.mcpack` / `.mcaddon`. The current host CLI accepts:

```sh
bemod-package inspect path/to/Example.bedatapack
```

The command performs bounded ZIP preflight, extracts to a temporary staging directory, validates the v1 manifest and exact payload file set, verifies declared SHA-256 hashes, and prints a JSON report. It does not install the data package, activate it, or apply resources to Minecraft. A verified Bedrock resource adapter and package-store workflow are still required.

 
## Data package store API

`BeModDataPackageStore` exposes validated `install(archiveAt:)`, `installedPackages()`, and exact-version `remove(id:version:)` operations under `Documents/BedrockIOSMods/DataPackages/<id>/<version>`. It rejects duplicate versions and preserves the already-installed package. The Mod Menu now accepts `.bedatapack` through its Files document picker, lists stored data packages separately from executable MOD packages, and supports removal. Settings displays the `DataPackages` location. Incoming-folder auto-import is implemented and shares the package scanner's import lock; successful and duplicate archives move to Imported, while invalid archives remain in Incoming and surface a scan issue. Stored data packages are not activated or applied to Minecraft.
