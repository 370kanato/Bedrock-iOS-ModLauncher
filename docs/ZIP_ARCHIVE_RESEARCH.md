# ZIP archive handling research

Status: ZIPFoundation 0.9.21 is pinned in Package.swift and a real archive installer adapter plus integration-test source are present. Dependency resolution and execution are not yet verified.

## Selected library

ZIPFoundation 0.9.21 is pinned exactly in Package.swift.

- Swift Package Manager dependency: https://github.com/weichsel/ZIPFoundation.git
- Archive entries expose path, type, compressed size and uncompressed size.
- FileManager unzip supports `symlinksValidWithin` and `Progress`.
- 0.9.21 includes fixes for chained-symlink containment bypasses, malformed-archive crashes / endless loops, and ZIP64 handling. <https://swiftpackageindex.com/weichsel/ZIPFoundation>

## Adapter flow in source

1. Open ZIP archive read-only.
2. Convert every central-directory entry into metadata.
3. Reject symlinks, traversal, duplicate/case-colliding paths, file-directory collisions, excessive sizes and suspicious compression ratios before filesystem writes.
4. Extract into a newly created staging directory, with ZIPFoundation symlink containment enabled.
5. Inspect the extracted MOD package and required Framework layout.
6. Move the validated staging directory into a destination that must not already exist.
7. Remove staging files on failure.

## Current limits

- At most 2,048 entries.
- At most 256 MiB uncompressed per entry.
- At most 512 MiB uncompressed total.
- Maximum compression ratio 200:1.

These are initial policy limits and need real MOD package samples before release.

## Verification still required

- Resolve ZIPFoundation and compile the full package on supported Swift toolchains.
- Run real ZIP integration tests and malicious ZIP fixtures (symlink, duplicate entry, traversal, oversized metadata).
- Verify archive-level limits against actual package size and consider a compressed archive byte cap.
- iOS SDK / iPhone device build.
- SHA-256 checksums and Mach-O code-signature / Team ID validation.
- No native library is loaded into Minecraft by this archive installer.
