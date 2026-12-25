# ZIP archive handling research

Status: ZIPFoundation adapter and real-archive test source added; dependency resolution and execution remain unverified.

## Selected library

ZIPFoundation 0.9.21 is pinned exactly in Package.swift.

- Swift Package Manager dependency: https://github.com/weichsel/ZIPFoundation.git
- The Archive API exposes each entry's path, type, compressed size and uncompressed size.
- The FileManager unzip API accepts `symlinksValidWithin` and `Progress`.
- 0.9.21 release notes include fixes for chained-symlink containment bypasses, malformed-archive crashes / endless loops, and ZIP64 handling.
- Versions through 0.9.17 were affected by CVE-2023-39138; 0.9.18 fixed it.

References:
- https://github.com/weichsel/ZIPFoundation/tree/0.9.21
- https://github.com/advisories/GHSA-c2cc-3569-6jh2
- https://swiftpackageindex.com/weichsel/ZIPFoundation

## Implemented adapter flow

1. Open the ZIP archive in read-only mode.
2. Convert every central-directory entry to metadata.
3. Reject symlinks, traversal, duplicate/case-colliding paths, file-directory collisions, excessive sizes and suspicious compression ratios before writing files.
4. Extract into a newly created staging directory, with ZIPFoundation symlink containment enabled as defense in depth.
5. Run the extracted package inspector.
6. Move the validated staging directory into the requested destination only after inspection succeeds.
7. Do not overwrite an existing destination; clean up staging on failure.

## Limits

- At most 2,048 entries.
- At most 256 MiB uncompressed per entry.
- At most 512 MiB uncompressed total.
- Maximum compression ratio 200:1.

These are initial policy limits and need real package-size samples before release.

## Verification still required

- Resolve the pinned dependency and compile on supported Swift toolchains.
- Run the real ZIP round-trip test and malicious ZIP fixtures (symlink, duplicate entry, traversal, oversized metadata).
- iOS SDK / iPhone device build.
- SHA-256 checksums and Mach-O / code-signature / Team ID validation.
- No native library is loaded into Minecraft by this archive installer.
