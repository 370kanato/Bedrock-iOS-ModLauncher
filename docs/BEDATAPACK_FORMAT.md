# .bedatapack v1 — BeMod Data Package Contract (Draft)

Status: schema proposal only. No importer, runtime adapter, package manager, or in-game application path is implemented yet.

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

`BeModDataPackageInspector.inspect(extractedPackageAt:)` validates strict manifest keys and schema v1 fields, package identity/target/content, declared path uniqueness and collisions, exact payload file-set equality, per-file and total byte limits, SHA-256 digests, symlink/non-regular-file rejection, and common executable signatures/extensions. It is an extracted-directory validator only; it does not safely extract ZIP archives, install or activate packages, apply assets to Minecraft, or verify game compatibility. Regression test source covers a valid package, digest mismatch, unlisted file, and traversal path. Tests have not been run.

## Required implementation gates

1. Strict archive preflight and manifest parser.
2. Per-file size and SHA-256 verification; exact archive/manifest file-set equality.
3. Safe staged install, list, activate/deactivate, remove, and rollback.
4. Asset-type allowlist and schema validation for each supported resource class.
5. Build-specific Bedrock resource adapter with explicit capability discovery.
6. Offline operation after package acquisition.
7. Tests for traversal, symlink, Unicode/case collisions, oversized entries, hash mismatch, unlisted files, and interrupted commit.
8. Device verification before describing any asset class as active in Minecraft.

Until those gates are met, `.bedatapack` is a documented format proposal, not an operational feature.
