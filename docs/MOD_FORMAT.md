# Native MOD Package Format (.bemod)

Status: draft native-Framework package format. The current inspector validates an extracted native package; it does not load code and does not install a Framework into a running Minecraft app.

## Package layout

```text
ExampleMod.bemod
├── mod.json
├── Frameworks/
│   └── ExampleMod.framework/
│       ├── Info.plist
│       └── ExampleMod
├── Resources/
│   └── icon.png
└── Checksums/
    └── SHA256SUMS
```

The authoritative manifest shape is [schemas/ios-mod-manifest.schema.json](../schemas/ios-mod-manifest.schema.json), with the explanatory draft in [MOD_MANIFEST_DRAFT.md](MOD_MANIFEST_DRAFT.md).

## Validation

The current package inspector checks:
- manifest schema and bounded field sizes;
- safe relative paths and symlink rejection;
- archive entry counts, size limits, compression ratios, path collisions and local/central ZIP header consistency;
- package-wide SHA-256 checksum list;
- Framework Info.plist, CFBundleIdentifier, arm64 Mach-O, install name, dependencies and exported `BIModGetRegistration` symbol.

A successful inspection is static metadata validation only. It does not prove the binary can be loaded by iOS, that its signature is trusted, or that its callbacks work in Minecraft.

## iOS signing and installation boundary

- Native executable MODs must currently be embedded in the host Minecraft app's signed private Frameworks directory.
- The app's authorized signing flow must produce compatible signatures for the host app and embedded Frameworks.
- Copying a Framework or a `.bemod` file into Files/Documents does not make Minecraft load that native code.
- Adding, removing, or updating a native Framework currently requires rebuilding, signing and reinstalling the host IPA.
- Resource-only MOD import without IPA reconstruction is a separate planned package/runtime path and is not implemented by this native Framework inspector.

## Integrity and trust

SHA256SUMS detects accidental corruption and mismatched package contents. It does not authenticate the publisher because anyone replacing the package can recompute the hashes. A publisher trust/signature model remains a separate requirement.

## Compatibility

The package declares platform, architecture, Minecraft versions, loader/API version, dependencies, capabilities and signature policy. A declaration is not a compatibility guarantee. The host must compare it against verified Minecraft-build adapters and actual runtime capability availability.

## Current status

- Extracted-package inspector and ZIP installer source exist.
- Automated package and malicious-archive tests are in the repository.
- Native Framework runtime execution by HelloMod is still awaiting device verification.
- A stable released `.bemod` contract, resource-only package type, publisher authenticity and user-facing importer are not complete.
