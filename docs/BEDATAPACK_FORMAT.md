# .bedatapack v1 — BeMod Data Package Contract (Draft)

Status: BeMod-defined draft format with source-level inspection, archive import, validated storage, and Mod Menu management implemented. It remains data-only: no Minecraft resource adapter or in-game application path is implemented or verified.

## Purpose and compatibility boundary

`.bedatapack` is a BeMod-defined, data-only package intended to carry resource/configuration/localization assets without executable code. It is **not** a Java Edition datapack, and it is not automatically a native Minecraft Bedrock `.mcpack` / `.mcaddon`. A future adapter must explicitly map supported asset classes to verified Bedrock resource interfaces.

## Archive layout

```text
Example.bedatapack
├── bedatapack.json
└── Resources/
    ├── textures/
    ├── sounds/
    ├── texts/
    └── config/
```

The root manifest is validated against [bedatapack-v1.schema.json](../schemas/bedatapack-v1.schema.json). Every payload entry is explicitly listed with a lowercase SHA-256 digest and exact byte size. The extracted-directory inspector rejects unlisted files. The archive must not contain symlinks, path traversal, Mach-O, dylib, Framework, WASM, scripts, or other executable payloads.

## Limits proposed for v1

- 4,096 manifest file entries maximum.
- 16 MiB per file; 256 MiB total uncompressed payload.
- `Resources/` is the only payload root.
- Case-insensitive and Unicode-normalized path collisions are rejected.
- Duplicate manifest paths and duplicate archive entries are rejected.
- Installation is staged, hash-verified, then atomically committed; interrupted staging is recoverable.
- No package is applied to a live world until a versioned, build-compatible resource adapter exists.

## Current source implementation (2026-12-29)

- `BeModDataPackageInspector.inspect(extractedPackageAt:)` validates strict manifest keys and schema v1 fields, package identity/target/content, declared path uniqueness and case-folded file/directory collisions, exact payload file-set equality, per-file and total byte limits, SHA-256 digests, symlink/non-regular-file rejection, and common executable signatures/extensions, content-kind path/extension allowlisting, and bounded structural payload checks (JSON object syntax, UTF-8 localization key/value lines, PNG/TGA headers, and Ogg page signature). These checks do not replace full media decoding or game-specific semantic validation.
- `BeModDataPackageArchiveInspector.inspect(archiveAt:extractingTo:)` performs raw ZIP central-directory checks, ZIPFoundation entry metadata checks with .bedatapack-specific limits, staged extraction, then the full extracted-directory validation before moving the validated directory to the requested destination.
- `bemod-package inspect <archive.bedatapack>` reports manifest identity, content kind, file count, and successful SHA-256 validation.
- `BeModDataPackageStore` provides validated install/list/remove under `Documents/BedrockIOSMods/DataPackages/<id>/<version>`, rejects duplicate versions without replacing the existing package, serializes filesystem operations, and removes stale private staging directories. It also scans `Documents/BedrockIOSMods/Incoming`; valid and duplicate archives move to `Imported`, while invalid archives remain in `Incoming` and are surfaced in the Mod Menu. The Mod Menu lists data packages separately, imports via Files picker, supports removal, and Settings shows the store location. All of this is source-level implementation; tests and iPhone Files behavior are unverified.
- The inspector now applies a content-kind-specific allowlist: localization accepts only `Resources/texts/*.lang`; configuration accepts only `Resources/config/*.json`; resource/mixed packages accept only the documented asset directories and file extensions. This is a BeMod package-format safety allowlist, not proof of Minecraft compatibility.
- Regression test source covers a valid directory package, digest mismatch, unlisted file, traversal path, file/directory prefix collision, valid ZIP extraction, store install/list/remove, duplicate-install preservation, Incoming import/retention, unsupported content-kind paths, malformed localization lines, and malformed configuration JSON. Tests have not been run.

## Required implementation gates

1. ~~Strict archive preflight and manifest parser.~~ Source implemented; build/test evidence pending.
2. ~~Per-file size and SHA-256 verification; exact archive/manifest file-set equality.~~ Source implemented; build/test evidence pending.
3. ~~Safe staged install, list, and remove.~~ Core store source implemented; tests pending. Activation/deactivation and rollback policy remain.
4. ~~Asset-type allowlist and basic payload validation.~~ Source-level path/extension allowlist plus basic JSON/localization/image/audio signature checks implemented; full media decoding and game-specific semantic validation remain.
5. Build-specific Bedrock resource adapter with explicit capability discovery.
6. Offline operation after package acquisition.
7. Tests for traversal, symlink, Unicode/case collisions, oversized entries, hash mismatch, unlisted files, and interrupted commit.
8. Device verification before describing any asset class as active in Minecraft.

Until activation, a verified Bedrock resource adapter, and device validation exist, `.bedatapack` is storable and inspectable but not an operational in-game feature.
