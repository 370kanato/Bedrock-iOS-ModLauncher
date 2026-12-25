# .iosmod package inspection — first implementation

Status: implemented as a Swift package inspector for an **already-extracted directory**. This is not a ZIP reader, installer, signature verifier, or native-code loader.

## Implemented

- Strict package-relative POSIX paths: reject absolute paths, `..`, `.`, empty components, backslashes, NUL, colon/drive-like paths, trailing slash, and overlong components.
- Resolve the declared Framework path under the package root and verify component-based containment.
- Reject symbolic links in the manifest/framework path chain.
- Limit `mod.json` to 256 KiB and require a regular file.
- Decode and validate the existing MOD metadata model.
- Require `binary.kind = framework`, a `Frameworks/Name.framework` path, `Info.plist`, and the framework executable named after the framework.

## Deliberate boundaries

- The inspector accepts an already-extracted directory. It does **not** parse or extract ZIP archives.
- The archive extraction stage must independently reject traversal entries, symlink entries, duplicate/conflicting paths, encrypted entries, and decompression bombs before this inspector is called.
- A ZIP library must be assessed for current vulnerabilities and configured to reject symlinks; path validation after extraction cannot undo files already written outside the destination.
- The current implementation does not verify SHA-256 checksums, code signatures, Team ID, Mach-O architecture, entry-symbol presence, or Minecraft ABI compatibility.
- Finding a Framework directory does not mean iOS can load it from an external MOD folder. The iOS code-signing and host-app embedding problem remains unresolved.
- No native code is loaded or executed.

## Tests

Linux Swift Package test run: 18 tests passed, 0 failed (12 existing core tests + 6 package-inspector tests). This is not an iOS SDK build or iPhone test.

See also [MOD_MANIFEST_DRAFT.md](MOD_MANIFEST_DRAFT.md) and [IOS_NATIVE_MOD_FEASIBILITY.md](IOS_NATIVE_MOD_FEASIBILITY.md).
