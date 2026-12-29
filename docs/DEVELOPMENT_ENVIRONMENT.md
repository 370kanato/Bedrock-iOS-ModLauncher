# BeMod Development Environment & Build Contract

Status: baseline hardening plan, 2026-12-28. This document distinguishes automated checks from device-only validation.

## Supported development lanes

### iPhone-only packaging lane
- Device: iPhone 16e, iOS 27.2.1 (current validated device).
- Apps/tools: a-Shell and SideStore.
- Inputs: original Minecraft IPA plus the single `BeMod-IPA-Packaging-Inputs` artifact from one successful GitHub Actions run. It contains the matching Bootstrap, ModMenu and HelloMod framework ZIPs, provenance, checksums, and a short instruction file.
- Extract the artifact and verify `SHA256SUMS.txt` before use. Keep `prepare_minecraft_ipa_dual.py` beside the extracted framework ZIPs.
- Run the IPA preparation script in a-Shell, preserve the original IPA, and write to a new output filename.
- The resulting IPA is structurally packaged but unsigned; install only after signing it through the user's authorized SideStore workflow.
- This lane is for packaging and device validation; it does not compile the iOS frameworks locally.

### CI / framework build lane
- GitHub Actions macOS runner with Xcode, Apple iOS SDK, Swift, clang, lipo, otool, codesign and ditto.
- Swift package minimum tools version: 5.9; package platform floor: iOS 15.
- ZIPFoundation is pinned in Package.swift to exact version 0.9.21.
- CI runs the complete Swift test suite, Python syntax validation, arm64 iOS framework builds, framework signature/architecture/dependency checks, and HelloMod symbol checks.
- The workflow is manually, push, and PR triggered. Concurrency is isolated by PR/ref; a newer run for the same PR/ref supersedes its older run.

## Baseline commands

From the repository root on a compatible macOS/Xcode host:

```sh
swift --version
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
swift package resolve
swift test
python3 -m py_compile tools/prepare_minecraft_ipa_dual.py
```

The framework build and packaging checks should be run through the repository workflow until a separately maintained local build script is available. Do not assume a successful `swift test` alone proves the IPA framework build is valid.

## Artifact provenance and device gate

Treat framework ZIPs as a matched set from the same successful workflow run and commit. Before using them:
1. Confirm the run conclusion is success and record its commit SHA.
2. Download the `BeMod-IPA-Packaging-Inputs` artifact from that successful run only; it bundles the three framework archives and the matching provenance/checksum files.
3. Verify `SHA256SUMS.txt` with `shasum -a 256 -c SHA256SUMS.txt`. Confirm `git_commit` matches the exact checked-out SHA for the run, the run ID matches, and for PR runs `pull_request_head_sha` / `pull_request_base_sha` match the PR revision that was validated.
4. Inspect archive contents and ZIP integrity; reject mixed-run artifacts.
5. Run `python3 prepare_minecraft_ipa_dual.py --ipa Minecraft.ipa --bootstrap-framework-zip BedrockBootstrap-framework.zip --modmenu-framework-zip BedrockModMenu-framework.zip --mod-framework-zip HelloMod-framework.zip --output Minecraft_BeMod.ipa`. Use the actual filenames in Files; never overwrite the source IPA.
6. Verify the generated IPA archive structure and embedded framework metadata before signing.
7. Sign the generated IPA with the user's authorized SideStore workflow, then install and verify Minecraft launch, built-in Mod Menu, and diagnostic MOD state.
8. Record the exact source commit, workflow run, artifact name, checksums, IPA output name, device/OS, and observed behavior in the validation log.

A green CI run proves only the checks encoded in that workflow. It does not prove runtime hooks, player/world APIs, WASM execution, or gameplay MOD behavior on device.

## Branch and change policy

- Keep the device-verified loader baseline separate from experimental package/runtime work.
- Batch related changes; feature branch pushes are validated through the pull-request event to avoid duplicate push/PR builds. Base `audit/**` pushes and manual dispatch remain available.
- Do not merge stacked draft PRs until their base PR is reviewed and merged, CI is green, and device validation is complete where applicable.
- Do not create a release IPA from a branch with failing, pending, or missing CI.
- Keep secrets, signing credentials, provisioning profiles, and personal IPA files out of Git.
- Prefer exact dependency versions and commit-pinned third-party Actions. Any action pin update must be reviewed as a separate supply-chain change.
- Never claim background execution, runtime support, or compatibility beyond what is actually tested.

## Current known gaps

- `Package.resolved` is now committed for ZIPFoundation 0.9.21 at revision `e7048f0569f0ba37df26f8357f560b9d25e9a284`; CI runs `swift package resolve` and fails if it modifies the lockfile. The first successful CI run must confirm SwiftPM accepts this lockfile as committed.
- `actions/checkout` and `actions/upload-artifact` are pinned to reviewed full commit SHAs in the workflow; their v4 tag targets were checked against GitHub's API on 2026-12-28.
- CI builds and validates the iOS frameworks and now uploads a single 14-day `BeMod-IPA-Packaging-Inputs` bundle. It deliberately does not produce a final Minecraft IPA because the user's original Minecraft IPA must remain local; the a-Shell packager creates an unsigned output that must be signed with SideStore.
- No automated end-to-end iPhone install/test lane exists.
- The package import UI and store need successful CI and a fresh device test before being treated as stable.
