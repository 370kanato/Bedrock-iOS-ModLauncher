# iOS Native MOD File Management

## Goal

Provide a Files-app-friendly MOD workflow for the existing Minecraft Bedrock iOS native loader project. This is a design and implementation boundary, not a claim that arbitrary native code can be loaded from Files after installation.

## Two MOD classes

### 1. Data-only packages (post-install import)

These may be imported from the Files app into a loader-owned data directory when their format is supported by an implemented runtime. Examples include manifests, configuration, assets, and other non-executable data. Importing a package must validate its manifest, identifier, version, size, path traversal, duplicate IDs, and declared dependencies. Removal must delete only the package's own managed directory.

A data package is not automatically a native MOD. Resource/behavior packs and Script API packages remain distinct formats and must not be represented as C/C++ native modules.

### 2. Native modules (pre-signed and embedded)

On stock iOS, native executable code must be part of the signed app bundle and satisfy the platform's code-signing and library-validation rules. A user cannot generally copy an arbitrary dylib/framework into Documents with Files and expect Minecraft to execute it.

Native MODs therefore enter through a build/repackaging pipeline: include the module in the app bundle, generate the loader manifest/load order, sign nested code and the host app consistently, then install the resulting IPA. A newly added native module generally requires rebuilding, re-signing, and reinstalling the IPA.

## Runtime enable/disable model

The loader may read a configuration file from its own container to choose among native modules already embedded and signed into the app. This can support toggling prebundled modules without downloading executable code. It cannot make an unbundled native binary executable. Configuration changes must be validated and failures must fall back safely without preventing Minecraft startup.

## Files app integration

The app must explicitly expose a document-import location or document picker workflow. Do not assume the Files app can browse Minecraft's private container automatically. Imported data packages should be copied into a loader-managed directory and tracked by manifest. Native module installation is handled by IPA rebuild, not by ordinary file copy.

## Verified Minecraft 1.26.71 Info.plist findings

The user-supplied `Info.plist` for the target app was parsed directly. It reports:

- `CFBundleIdentifier = com.mojang.minecraftpe`
- `CFBundleExecutable = minecraftpe`
- `CFBundleShortVersionString = 1.26.71`
- `CFBundleVersion = 1.26.71.01`
- `MinimumOSVersion = 14.0`
- `DTSDKName = iphoneos26.1`
- `UIFileSharingEnabled = true`
- `LSSupportsOpeningDocumentsInPlace = true`

This is positive evidence that the app opts into Files file sharing and opening documents in place. Therefore the existing bootstrap data path `Documents/BedrockIOSMods` is a reasonable Files-facing location for configuration and data packages; a custom document picker is not a prerequisite for the basic shared-Documents workflow. The actual appearance and read/write behavior in Files still require an on-device check. These plist keys do not grant access to the app bundle's `Frameworks` directory and do not permit executable MODs to be installed from Documents.

The supplied plist does not include `UISupportsDocumentBrowser`; this project does not depend on that key for the basic file-sharing design.

## Security and reliability requirements

- Never execute code from an arbitrary user-writable directory.
- Reject path traversal, symlinks escaping the package root, duplicate IDs, malformed manifests, and unsupported ABI/build targets.
- Bind native modules to an exact Minecraft build fingerprint and compatible arm64 ABI.
- Verify the actual code signature and Team ID using platform-supported mechanisms; plist metadata alone is not signature verification.
- Keep game hooks disabled until a version-specific adapter is validated.
- Preserve a no-mod startup path if a module fails.
- Do not overwrite or delete Minecraft world data during install/update.
- Require a verified world backup/restore procedure before any destructive reinstall test.

## Acceptance gates

1. A signed test host loads a trivial embedded framework on a real supported iOS device.
2. The Minecraft IPA packaging pipeline embeds and signs the bootstrap and a no-op native module.
3. Minecraft launches with the bootstrap present and no gameplay hooks enabled.
4. The loader reads a manifest and safely skips an incompatible module.
5. A prebundled module can be enabled/disabled through configuration.
6. A supported data-only package can be imported and removed through the Files-facing workflow.
7. Only after the above gates pass, implement and test a build-specific game adapter and first real gameplay MOD.

## Current status

This document defines the intended boundary. The supplied Minecraft 1.26.71 Info.plist confirms file-sharing/open-in-place opt-ins, but actual Files visibility and read/write behavior remain untested. The bootstrap has been built as a diagnostic framework, but Minecraft IPA modification/re-signing, bootstrap execution inside Minecraft, and all Minecraft native hooks remain unproven.
