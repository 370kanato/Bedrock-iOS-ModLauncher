# IPA read-only inspection

Status: source implementation and synthetic ZIP tests are present. They have not yet been run. This component does not patch, sign, or install an IPA.

## Inspection flow

1. Read the ZIP end record and central directory with ZIPCentralDirectoryPreflight.
2. For IPA files, allow up to 50,000 entries and a 2 GiB compressed archive. The .iosmod installer retains its stricter 2,048-entry / 640 MiB limits.
3. Compare raw central-directory count with ZIPFoundation's Entry sequence.
4. Reject encrypted / unsupported ZIP records, symlinks, unsafe paths, duplicate names, case-folded collisions, and file/directory path collisions.
5. Require exactly one top-level Payload/<App>.app root.
6. Read only that app's Info.plist, with a 2 MiB cap.
7. Validate CFBundlePackageType=APPL, CFBundleIdentifier, and a safe single-component CFBundleExecutable.
8. Find the exact main-executable entry, enforce metadata bounds, and stream only that file to a private temporary file while enforcing the 1.5 GiB actual-output cap and checking the final byte count against ZIP metadata.
9. Inspect the Mach-O header and load-command bounds. Require MH_EXECUTE and an arm64 slice; collect linked dylib names, LC_RPATH values, and whether an LC_CODE_SIGNATURE blob is present.
10. Delete the temporary directory. The source IPA is never modified.

## Scope and limitations

- It does not extract the full app bundle. The main executable is streamed to a temporary file with an actual decompressed-byte cap, preventing a ZIP entry from expanding beyond the metadata limit.
- It only detects the presence and bounds of an LC_CODE_SIGNATURE blob. It does not cryptographically validate the signature, CMS blobs, embedded.mobileprovision, entitlements, Team ID, keychain groups, or app integrity.
- It does not modify LC_LOAD_DYLIB, inject a Bootstrap, repackage, re-sign, or install.
- The current raw ZIP scanner rejects ZIP64 and archives with uncommon central-directory trailing records.
- The 2 GiB IPA limit and 50,000 entry limit are initial safety bounds, not confirmed limits for every Minecraft release.
- A valid MH_EXECUTE header does not prove that iOS will accept the signature or launch the app.

## Test coverage added (not run)

- A synthetic Payload/Minecraft.app with an APPL Info.plist and arm64 MH_EXECUTE executable.
- Reject a dylib masquerading as the main executable.
- Reject an unsafe CFBundleExecutable.
- Accept a synthetic IPA with more than the .iosmod-specific 2,048-entry limit.
- Mach-O executable parser tests for arm64, non-MH_EXECUTE, missing arm64, malformed load-command bounds, linked dylib names, runpaths, and signature-blob presence.

The IPA report also exposes `bootstrapLoadCommandPresent`, `bootstrapFrameworkRunPathPresent`, `embeddedBootstrapFramework`, `bootstrapLoadOrder`, and `bootstrapBundleLayoutLooksComplete`. The latter is only a structural summary: it requires the Bootstrap LC_LOAD_DYLIB, an app-level Frameworks search path, exactly one embedded Bootstrap Framework with matching Team ID metadata, parseable CodeResources plists, and an embedded load-order file. It does not cryptographically verify signatures, entitlements, or provisioning authorization.

## ZIP payload integrity

The IPA inspector streams Info.plist, the main executable, embedded Framework Info.plist/executables, CodeResources and Bootstrap load-order data through ZIPFoundation. Each direct `Archive.extract` result is now compared with `Entry.checksum`; a payload whose decompressed CRC32 differs from the central-directory/data-descriptor checksum is rejected. This complements raw local-header / central-directory CRC and size agreement checks. It is not a cryptographic publisher-authentication mechanism; the IPA's Apple code signature still requires separate cryptographic verification, which is not implemented.
