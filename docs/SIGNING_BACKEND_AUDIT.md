# Signing backend source audit

Audit date: 2026-12-26

## SideSign

The current SideSign main branch Package.swift declares Swift tools 6.0 and iOS 15 minimum. It exports a static library and a dynamic library product. Its package graph includes CodeSignKit, GSACryptoKit, AnisetteKit, libdeflate, and swift-crypto. Several dependencies are declared by moving branch names in Package.swift; Package.resolved records concrete revisions for the inspected snapshot, but a new resolver run without a committed lockfile could change them.

The SideSign README identifies GPL-3.0. CodeSignKit, which SideSign imports and links, identifies AGPL-3.0 in both its README and LICENSE. The CodeSignKit README states that linked applications must be distributed under AGPL-3.0. This repository is private today, but distribution or incorporation into another app needs a deliberate license review. Do not add SideSign or CodeSignKit as dependencies before resolving those obligations.

SideSign's AppBundleSigner:
- Parses the .app bundle and its PlugIns/*.appex bundles.
- Selects a provisioning profile by bundle ID, but falls back to the first supplied profile if no exact match is found. A caller must not rely on that fallback for multiple distinct bundle IDs.
- Writes embedded.mobileprovision into the app and each extension.
- Filters profile entitlements against app entitlements and rewrites keychain-access-groups with the profile Team ID prefix.
- Calls CodeSignKit CodeSigner.sign to sign the app bundle.

This is relevant to the Xbox/Keychain issue, but it is not evidence that Minecraft's required access groups are authorized by a particular profile or that Microsoft sign-in will work after re-signing. A successful signature alone cannot grant unavailable entitlements.

## CodeSignKit signing order

The inspected CodeSigner.swift uses this order:
1. Embedded frameworks and dylibs, deepest paths first.
2. App extensions.
3. Main application bundle.

For each bundle it builds _CodeSignature/CodeResources, signs the Mach-O executable, and writes the result. This is a useful reference for the signing plan now represented by IPASigningPlanBuilder.

## Reasons not to adopt this backend as-is

### Resource hashing memory use

CodeResourcesBuilder enumerates the bundle and loads each resource with Data(contentsOf:) inside DispatchQueue.concurrentPerform. It computes SHA-1 and SHA-256 in parallel. For a large game bundle this can cause high peak memory use. If a file read fails, the implementation falls back to Data() and hashes empty data rather than propagating the read error. This is not acceptable for a robust on-device Minecraft IPA pipeline without changes and tests.

### Mach-O mutation needs additional validation

MachOSigner is a useful reference for CodeDirectory, SuperBlob, and LC_CODE_SIGNATURE construction, but the inspected implementation has gaps that prevent treating it as a production-ready patcher here:
- When LC_CODE_SIGNATURE is absent, it inserts the command only if 16 bytes fit at the end of the existing load-command table. If the space check fails, the shown path does not throw; it continues and appends a signature blob without a corresponding load command.
- The load-command scan does not consistently reject malformed command sizes before advancing.
- FAT architecture count, alignment exponent, and 32-bit offset conversions need stricter bounds checks before shifts and integer conversions.
- The FAT signature-removal path reads slice offset/size using 32-bit fields even when the FAT64 header format is selected.
- It requires independent tests against real thin and FAT binaries, existing and absent signature commands, non-default segment layouts, and malformed input.

The current project therefore keeps its own conservative read-only Mach-O preflight and does not copy or link CodeSignKit code.

## Decision

- Keep SideSign and CodeSignKit as audited reference implementations, not dependencies.
- Keep BuildBox as a candidate external signing app only after a test IPA demonstrates correct top-level Framework placement, same-Team-ID signing, valid resource seals, and successful on-device loading.
- Do not ask the user to export or share private keys, .p12 passwords, or provisioning credentials for this audit.
- A signing backend is not considered ready until it verifies profile-to-bundle matching, entitlement authorization, all nested code signatures, and actual iOS device acceptance.
