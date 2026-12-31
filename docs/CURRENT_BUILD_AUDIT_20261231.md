# Current BeMod source and build audit — 2026-12-31

This file supersedes older freeze/status statements in historical notes. It records the state of the feature branch after the latest source audit; it is not a build or device-validation certificate.

## Exact repository state

- Branch: `feature/bemod-foundation-integration-20261230`
- Audited head: `6482cd3298a203aaa4378914c93a42f4eb38bedc`
- Repository tree at the audited base contained 274 files: 83 under `Sources/`, 57 XCTest files, 3 GitHub Actions workflows, 31 Python files, and the remaining project, Rust, C, SDK, schema, and documentation assets.
- No GitHub Actions run was triggered by the audit commits. The latest run remains #201 on commit `5b4d94ce5372642ac9610a64715c9030ecb20c85`.

## Latest CI result

Run #201 failed during `swift test`.

- iOS WASM XCFramework generation: succeeded.
- Rust unit tests: 10 passed, 0 failed.
- Swift package tests: failed to compile because `BeModGameAdapterRegistry.withActiveAdapter` did not return the generic operation result at line 378.
- That exact source defect was corrected in commit `b832a319ffc77f72077dc1fcb4fb107746e7b98e` by adding `return try operation(adapter)`.
- The run stopped before the Bootstrap framework, IPA-embeddable ModMenu framework, HelloMod framework, provenance bundle, or IPA packaging-input bundle were built/uploaded.
- A second pass through the complete compiler log found additional blockers beyond the first reported error: an invalid `session.stop(invokeStopExport:)` call, incorrect `InstallableModManifest.manifest` member accesses, an optional `ModPermissionStore` passed to a non-optional parameter, and an incorrect `moveImportedArchive` argument label. These were corrected together with the two unused-result warnings.
- The corrections are source edits only until the next full CI run compiles them. Do not describe the branch as CI-green.

## Source and packaging boundaries

- Bootstrap source loads the embedded ModMenu framework and resolves `BIModMenuInstallOverlay`; the iOS workflow contains an exported-symbol check. This is source/build design, not proof that the current branch's IPA displays the button on-device.
- The ModMenu source contains Mods and Settings UI. Prior device confirmation belongs to earlier test IPA builds; it does not validate the current branch head.
- The native MOD ABI header remains explicitly marked DRAFT. No concrete, evidence-verified Minecraft 1.26.71.01 Game Adapter is registered; the composition root defaults the evidence verifier to deny. Tick/Render, live player/world/entity data, F3 telemetry, and render culling must remain unavailable.
- The IPA packager performs structural packaging only. It does not sign, install, or prove runtime compatibility. The output retains `com.mojang.minecraftpe` and is a single-install replacement; it cannot coexist with the official app. The user has authorized this replacement model. Keep the original XAL scheme unchanged; successful Xbox sign-in after SideStore signing remains unverified.
- The packager's success output is not an install-ready IPA. SideStore signing and actual device validation are separate gates.

## Reproducibility and documentation findings

- `Runtime/BeModWasmRuntime/build-xcframework.sh` runs `cargo generate-lockfile` before `cargo test --locked` and the two release builds. Therefore the committed `Cargo.lock` is regenerated in CI rather than serving as the fixed dependency graph for that run. Run #201's log showed transitive package versions newer than those in the checked-in lockfile. Capture and pin the resolved lockfile before treating the runtime build as reproducible.
- Several historical docs still say build/test/CI is frozen, identify an older feature branch, or state that the WASM XCFramework has not been generated. Those are historical records and must not override this current audit.
- The latest packager message was corrected to describe the user's approved single-install replacement instead of warning that replacement itself is prohibited.

## Action policy

Do not rerun Actions for individual edits. Finish the source/configuration/documentation audit, group any remaining corrections, then use one deliberate validation run. The `build-hello-mod.yml` workflow produces framework and IPA-packaging inputs; it does not itself produce the final Minecraft IPA. The final IPA is assembled from the user's original IPA and same-run framework artifacts, then signed through the user's authorized SideStore workflow and checked on-device.

## Additional audit corrections after the initial report

- The SDK starter's `bemod.project.json` disagreed with the actual WASM runtime ABI: the standalone SDK template declared ABI v1 and no imports, while the CLI-bundled copy declared ABI v2; the Rust runtime and SDK documentation specify ABI v3, and the C starter imports `bemod.log`. Both project templates now declare ABI v3 and `bemod.log`.
- The SDK template and CLI-bundled template copies were compared after correction; README, project manifest, build script, mod manifest, C source, and Mock Host are now byte-identical.
- The packager's final warning was corrected: same-Bundle-ID replacement is the user's approved single-install model, while the output remains unsigned and must be signed before installation.
- SDK and runtime READMEs were updated to distinguish the successful Rust/XCFramework build inside run #201 from the failed overall workflow and missing uploaded artifact.


## Batched compile-log corrections after run #201

The complete run #201 compiler log was re-read rather than stopping at its first visible error. The following source corrections were committed on the validation branch:

- `BeModGameAdapterRegistry`: return the generic adapter operation result.
- `BeModWasmModRuntimeManager`: implement the stop-export flag by calling `session.stop()` when enabled and `session.destroy()` when disabled; the session API does not accept an `invokeStopExport` argument.
- `InstallableModPackageUpdateCoordinator`: use the direct `InstallableModManifest` fields (`id` and `permissions`) returned by archive inspection, and make the permission store optional at the public entry point because the health-install path already models it as optional. Permission-bearing packages still fail closed when no permission store is supplied.
- `InstallableModPackageStore`: use the declared `into:` argument label for moving imported archives.
- `BeModInstallableWasmRuntimeCoordinator` and `ModActivationStore`: explicitly discard the return values of side-effect/validation calls where the result is intentionally unused.

These are targeted fixes derived from compiler diagnostics. They have not yet passed a new Swift build. The Cargo build script still regenerates Cargo.lock before locked tests/builds; reproducible lockfile pinning remains a separate unresolved audit item.

- A final source re-read caught one remaining `preview.manifest.id` reference in the permission-denial branch; it was corrected to `preview.id` on both the feature and validation branches before accepting the next CI result.
