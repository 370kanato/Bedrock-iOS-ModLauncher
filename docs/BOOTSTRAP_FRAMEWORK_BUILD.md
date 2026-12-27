# BedrockBootstrap.framework build target

Status: The Xcode target was successfully built for generic iOS arm64 in GitHub Actions run #6 (commit 6673562fbd1cd2a15d523a37dc51883cb042b9bb). Subsequent Bootstrap diagnostic changes on PR #4 have not yet been rebuilt. This document records the build contract and checks; it is not evidence that the current PR head has passed Xcode.

## Project

- Xcode project: `BedrockBootstrap.xcodeproj`
- Shared scheme: `BedrockBootstrap`
- Product type: `com.apple.product-type.framework`
- Framework executable: `BedrockBootstrap`
- Bundle identifier: `org.bedrockios.BedrockBootstrap`
- Install name: `@rpath/BedrockBootstrap.framework/BedrockBootstrap`
- Public umbrella header: `Sources/BedrockBootstrap/include/BedrockBootstrap.h`
- Public API headers: `BIBootstrap.h`, `BIModAPI.h`
- Linked system frameworks: CoreFoundation, OSLog
- SwiftPM `BedrockBootstrap` product is static and intended for package/test integration only. The iOS Framework bundle for IPA embedding must come from the Xcode Framework target.

## Expected build output

An unsigned iOS device Framework bundle should contain:

```text
BedrockBootstrap.framework/
  Info.plist
  BedrockBootstrap
  Headers/
    BedrockBootstrap.h
    BIBootstrap.h
    BIModAPI.h
  Modules/
    module.modulemap
```

The Info.plist must identify the bundle as `FMWK`. The executable must be a device arm64 `MH_DYLIB` whose LC_ID_DYLIB is exactly `@rpath/BedrockBootstrap.framework/BedrockBootstrap`.

## Build command (for a later authorized Apple-toolchain build)

```sh
xcodebuild \
  -project BedrockBootstrap.xcodeproj \
  -scheme BedrockBootstrap \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/BedrockBootstrap \
  CODE_SIGNING_ALLOWED=NO \
  build
```

This command is documented for local reproduction; the equivalent project/scheme build did execute successfully in Actions run #6, but the latest PR changes still require a fresh Apple-toolchain build. It requires Xcode and the iOS SDK. Do not spend the user's single authorized GitHub Actions run on this isolated framework build. The Actions run is reserved for the actual IPA creation stage if it becomes necessary.

## Required post-build checks

Before embedding it into Minecraft, inspect the generated artifact:

1. Confirm `Info.plist` has `CFBundlePackageType=FMWK`, `CFBundleIdentifier=org.bedrockios.BedrockBootstrap`, and `CFBundleExecutable=BedrockBootstrap`.
2. Confirm the Mach-O is an iOS device arm64 `MH_DYLIB`.
3. Confirm LC_ID_DYLIB equals the exact install name above.
4. Confirm public headers and module map are present.
5. Confirm dependencies are only Apple system frameworks.
6. After embedding, sign this Framework with the same Team ID as the Minecraft host app, generate its CodeResources, and sign the containing app last.
7. Confirm Minecraft's main executable has an LC_LOAD_DYLIB for the exact install name and an LC_RPATH resolving `@executable_path/Frameworks`.

A successful Framework build does not prove that Minecraft's executable can be modified, re-signed, installed, or launched. It also does not prove that a MOD callback can access Minecraft game APIs.
