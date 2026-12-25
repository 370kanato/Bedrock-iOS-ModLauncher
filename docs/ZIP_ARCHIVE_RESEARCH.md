# ZIP archive handling research

Status: preflight policy implemented; ZIP parser/extractor integration is not yet implemented.

## Candidate library

The current candidate is ZIPFoundation 0.9.21, pinned to an exact version when integration begins.

- The project README documents Swift Package Manager support for Swift 5.9 through 6.3 and iOS 12.0+, compatible with this package's Swift tools 5.9 / iOS 15 target.
- The library exposes central-directory entry path, type, compressed size, and uncompressed size for preflight checks.
- Its 0.9.21 extraction API supports a `symlinksValidWithin` destination boundary. The default for `FileManager.unzipItem` is the destination directory.
- The 0.9.21 release notes report fixes for chained-symlink containment bypasses and malformed-archive crashes / endless loops.
- ZIPFoundation versions through 0.9.17 were affected by CVE-2023-39138; 0.9.18 fixed that issue. Do not use older versions.

References:
- https://github.com/weichsel/ZIPFoundation/tree/0.9.21
- https://github.com/advisories/GHSA-c2cc-3569-6jh2
- https://swiftpackageindex.com/weichsel/ZIPFoundation

## Required extraction sequence

1. Open the archive without extracting entries.
2. Convert every central-directory entry to `ModArchiveEntryMetadata`.
3. Run `ModArchivePreflight.validate` over the complete entry list.
4. Reject symbolic links entirely for this package format.
5. Extract into a newly-created, private temporary directory with symlink containment explicitly set to that directory.
6. Run `ModPackageInspector.inspect` on the extracted result.
7. Only then consider checksum, Mach-O, code-signature, Team ID, and loader-compatibility checks.

## Preflight limits currently encoded

- At most 2,048 entries.
- At most 256 MiB uncompressed per entry.
- At most 512 MiB uncompressed total.
- Maximum compression ratio 200:1.
- Reject traversal, absolute paths, backslashes, NUL, drive-like paths, duplicate paths, case-insensitive collisions, file/directory collisions, and symlink entries.

These are initial safety limits, not proven ideal limits for all MODs. They should be revisited with real package-size samples before release.

## Still not implemented

- Reading a real ZIP archive.
- ZIPFoundation dependency integration and iOS build verification.
- Extraction progress / cancellation and temporary-directory cleanup.
- Checksums and Apple code-signature / Team ID / Mach-O validation.
- Loading any native library into Minecraft.
