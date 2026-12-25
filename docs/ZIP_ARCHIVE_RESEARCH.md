# ZIP archive handling research

Status: ZIPFoundation 0.9.21 is pinned in Package.swift and a real archive installer adapter plus raw central-directory preflight are present. Dependency resolution and execution are not yet verified.

## Selected library

ZIPFoundation 0.9.21 is pinned exactly in Package.swift.

- Swift Package Manager dependency: https://github.com/weichsel/ZIPFoundation.git
- Archive entries expose path, type, compressed size and uncompressed size.
- FileManager unzip supports symlinksValidWithin and Progress.
- 0.9.21 includes fixes for chained-symlink containment bypasses, malformed-archive crashes / endless loops, and ZIP64 handling. https://swiftpackageindex.com/weichsel/ZIPFoundation

## Important API behavior found in source audit

In ZIPFoundation 0.9.21, Entry.CentralDirectoryStructure.isEncrypted is internal, and the public Entry initializer rejects encrypted entries. The Archive iterator therefore does not provide an ordinary public Entry for such records. Relying only on for entry in archive is insufficient to prove that every central-directory record was inspected.

To close that gap, this project now scans the raw central directory before iterating ZIPFoundation entries. It rejects encrypted flags, unsupported compression methods, multi-disk archives, ZIP64 sentinel records, malformed central-directory bounds, and any mismatch between raw record count and the library's yielded entry count.
It also verifies each local file header's signature, flags, compression method, filename bytes, and compressed-data bounds against its central-directory record.

Source reference: https://github.com/weichsel/ZIPFoundation/blob/0.9.21/Sources/ZIPFoundation/Entry.swift

## Adapter flow in source

1. Scan raw ZIP central directory and reject unsupported or malformed records.
2. Open ZIP archive read-only and require the yielded entry count to match the raw record count.
3. Convert every entry into metadata.
4. Reject symlinks, traversal, duplicate/case-colliding paths, file-directory collisions, excessive sizes and suspicious compression ratios.
5. Extract into a newly created staging directory, with ZIPFoundation symlink containment enabled.
6. Inspect the MOD package and required Framework layout.
7. Move the validated staging directory into a destination that must not already exist.
8. Remove staging files on failure.

## Current limits

- At most 2,048 entries.
- At most 256 MiB uncompressed per entry.
- At most 512 MiB uncompressed total.
- Maximum compression ratio 200:1.
- Compressed archive file maximum 640 MiB.
- ZIP64 is not supported yet.

These are initial policy limits and need real MOD package samples before release. ZIPCentralDirectoryPreflight also exposes explicit per-call limits for the read-only IPA inspector, which currently uses a 2 GiB compressed-file cap and 50,000-entry cap without relaxing the stricter .iosmod installer policy.

## Verification still required

- Resolve ZIPFoundation and compile the full package on supported Swift toolchains.
- Run real ZIP integration tests and malicious ZIP fixtures (symlink, duplicate entry, traversal, oversized metadata).
- iOS SDK / iPhone device build.
- SHA-256 checksums and Mach-O code-signature / Team ID validation.
- No native library is loaded into Minecraft by this archive installer.
