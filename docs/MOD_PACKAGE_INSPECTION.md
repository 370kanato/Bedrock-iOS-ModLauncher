# .iosmod package inspection

Status: directory inspection, ZIP metadata preflight, raw ZIP central-directory validation, and a ZIPFoundation-backed archive installer are present in source. The complete dependency-backed package has not yet been built and tested in this environment. No native code is loaded.

## Implemented source

- Strict package-relative POSIX paths and root containment checks.
- Rejects a symlinked package root before resolving it.
- Symbolic-link rejection for the package root and the manifest/framework path chain.
- 256 KiB manifest limit and regular-file requirement.
- Manifest decoding and validation, including required checksums.algorithm=sha256 and Checksums/SHA256SUMS.
- Dependency-free streaming SHA-256 implementation with standard test vectors.
- Package-wide checksum verifier hashes mod.json, Framework files, and every other regular package file; it rejects missing/extra entries, malformed lines, duplicates, symlinks, oversized manifests, and checksum mismatches. SHA256SUMS itself is excluded to avoid a circular hash.
- Requires binary.kind = framework and Frameworks/Name.framework with Info.plist and the named executable.
- ZIP metadata preflight: symlinks, traversal, duplicates, explicit and implicit case collisions, file/directory collisions, excessive entry counts, large entries/archive totals and suspicious compression ratios are rejected.
- Raw ZIP central-directory scanner runs before ZIPFoundation iteration.
- Raw ZIP central-directory scanner also cross-checks each local header's signature, flags, method, name bytes, and compressed-data bounds. It rejects encrypted entries, compression methods other than store/deflate, multi-disk archives, ZIP64 sentinels, malformed record boundaries, and count inconsistencies. The raw count must match ZIPFoundation's enumerated entry count.
- Compressed ZIP input is capped at 640 MiB before memory mapping.
- ModArchiveInstaller extracts into a new staging directory with symlink containment enabled, inspects the package, then moves it into a destination that must not already exist.
- FrameworkBundleInspector checks the .framework directory suffix, FMWK bundle metadata, ASCII reverse-DNS bundle identifier, safe executable name (including rejecting . / ..), arm64 Mach-O type, expected @rpath/Name.framework/Name install name, non-system absolute dependencies, and symbolic links throughout the bundle tree.
- MachOFrameworkInspector parses thin Mach-O and fat32/fat64 universal containers, validates that each fat architecture-table CPU type matches its slice header, and checks slice bounds/alignment before parsing arm64 load commands.
- MachOFrameworkInspector parses external defined nlist_64 symbols from LC_SYMTAB and exported names from LC_DYLD_EXPORTS_TRIE / LC_DYLD_INFO_ONLY. It excludes undefined/private symbols and reexports.
- FrameworkBundleInspector now requires the arm64 slice to export _BIModGetRegistration; a matching manifest string alone is not sufficient.
- ModPackageInspector runs package-wide SHA-256 verification before parsing the native Framework binary.
- ModPackageInspector now calls FrameworkBundleInspector; a package is no longer accepted merely because placeholder Info.plist and executable files exist.

## Deliberate boundaries

- ZIPFoundation integration is in source and pinned in Package.swift, but its dependency resolution and full package test run remain unverified.
- SHA-256 implementation and checksum integration are source-complete only; the known-vector and tamper tests have not been executed.
- SHA256SUMS is packaged alongside the files, so it detects accidental corruption and inconsistent content but does not authenticate the publisher: an attacker able to replace the package can recompute the hashes. A trusted signature / distribution trust root is still required.
- ZIP64 is deliberately rejected by the current raw preflight; support can be added later if real package requirements justify it.
- The current scanner requires the central directory to end immediately before EOCD; uncommon archives with intervening digital-signature records are rejected.
- Package SHA-256 hashes provide content consistency, not publisher authenticity; the checksum list is not digitally signed.
- Exported-symbol validation confirms only the presence of a matching defined export name in the arm64 slice. It does not validate function signature, ABI structure layout, callback behavior, code signature, provisioning profile, Team ID, or actual iOS loadability.
- Framework inspection is static metadata validation only.
- No native code is loaded or executed.

## Test status

The earlier 24-test Linux run predates the ZIPFoundation dependency. Separate Mach-O parser tests passed 4/4 in an isolated Linux package. New raw ZIP, path-collision, symbol-table, export-trie, SHA-256 known-vector, checksum-tampering and package-level tests have been added but not executed. No iOS SDK or iPhone test has been completed.


## 2026-12-26 manifest contract audit

The package inspector now validates the complete required schema shape before accepting a native MOD package: target platform/game/arm64 architecture and non-empty game-version declarations; loader ID/API version; exact binary metadata keys; dependency object shape; unique capability identifiers; required same-Team-ID signing policy; SHA-256 checksum metadata; and unknown top-level/nested keys. The JSON Schema MOD version grammar was narrowed to the numeric three-part form actually accepted by the Swift validator. These are source changes and new tests; the package test suite has not been executed in this environment.

The Framework bundle's CFBundleIdentifier must exactly equal the MOD manifest `id`. The Bootstrap discovers MOD Frameworks by CFBundleIdentifier, so this identity binding is required for startup selection and avoids ambiguous name-to-package mapping.
