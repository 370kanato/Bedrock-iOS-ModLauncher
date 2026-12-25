# .iosmod package inspection

Status: directory inspection, ZIP metadata preflight, and a ZIPFoundation-backed archive installer are present in source. The complete dependency-backed package has not yet been built and tested in this environment. No native code is loaded.

## Implemented source

- Strict package-relative POSIX paths and root containment checks.
- Symbolic-link rejection for the package root and the manifest/framework path chain.
- 256 KiB manifest limit and regular-file requirement.
- Manifest decoding and validation.
- Requires `binary.kind = framework` and `Frameworks/Name.framework` with Info.plist and the named executable.
- ZIP central-directory metadata preflight: symlinks, traversal, duplicates, case collisions, file/directory collisions, excessive entry counts, large entries/archive totals and suspicious compression ratios are rejected.
- `ModArchiveInstaller` opens ZIPFoundation Archive read-only, checks every entry before extraction, extracts to a new staging directory with symlink containment enabled, inspects the package, then moves it into a destination that must not already exist.
- `FrameworkBundleInspector` checks FMWK bundle metadata, bundle identifier, executable name, arm64 Mach-O type, expected `@rpath/Name.framework/Name` install name, and rejects non-system absolute dependencies.

## Deliberate boundaries

- ZIPFoundation integration is in source and pinned in Package.swift, but its dependency resolution and full package test run remain unverified.
- Framework inspection is static metadata validation only. It does not verify code signatures, provisioning profiles, Team ID, exported symbols, ABI compatibility, or actual iOS loadability.
- The archive adapter relies on ZIPFoundation for ZIP parsing and extraction; the preflight validates metadata exposed by its Archive API.
- A Framework inside a user-writable MOD directory is not thereby loadable by Minecraft. The iOS host-app embedding and signing problem remains unresolved.
- No native code is loaded or executed.

## Test status

The earlier 24-test Linux run predates the ZIPFoundation dependency. Separate Mach-O parser tests passed 4/4 in an isolated Linux package. FrameworkBundleInspector tests have been added but not yet executed. No iOS SDK or iPhone test has been completed.
