# BeMod foundation completion plan

Date: 2026-12-30
Working branch: `feature/bemod-foundation-integration-20261230`
Base: `feature/bemod-settings-files-optimization-20261229`

## Direction
Complete the reusable BeMod foundation as a coherent system first, then iterate on Minecraft-version-specific adapter corrections. Do not keep the user blocked on repeated ad-hoc disassembly commands. Do not falsely label unknown Minecraft offsets or hooks as implemented.

## Product completion target
A foundation-complete build must provide:
1. Bootstrap startup, shutdown, recovery, and host identity.
2. Built-in Mod Menu with Mods and Settings navigation, package state, activation state, permission review, and clear runtime status.
3. Package ingestion, manifest validation, integrity checks, install/update/rollback/uninstall, data isolation, and safe file operations.
4. WASM runtime linked into the iOS host, with bounded fuel/memory/stack/instances, deterministic lifecycle, cancellation, trap handling, and per-import authorization.
5. A versioned game-adapter boundary with build fingerprint matching, capability negotiation, thread/lifetime contracts, and fail-closed behavior.
6. SDK lifecycle callbacks and capability APIs, initially logging plus adapter-provided game capabilities; never advertise a capability without an implementation.
7. Diagnostics, crash recovery/quarantine, structured logs, and performance/resource telemetry.
8. A repeatable packaging path that embeds Bootstrap, Mod Menu, and the runtime in a separate output IPA without modifying the source IPA.

## Required architecture boundaries
- Bootstrap owns process lifecycle and host-service discovery; it must not contain game-specific offsets.
- Mod Core owns package identity, permissions, runtime sessions, isolation, and API negotiation.
- WASM bridge owns only the versioned C ABI boundary; engine-specific code remains behind it.
- Game Adapter is a separately versioned module selected by exact executable/build fingerprint. No matching evidence means zero game-specific imports are exposed.
- Mod Menu is a presentation/controller layer over Core stores and runtime orchestration, not a second source of truth.
- Packaging is deterministic, path-safe, signature-aware, and separate from source IPA mutation.
- Every capability is registered in one authoritative registry with API version, permission, availability, thread contract, payload limits, and implementation status.

## Work packages (complete in this order, then revise together)
### A. Host lifecycle composition
- Define one composition root that creates stores, recovery gate, package manager, permission store, runtime bridge, runtime manager, adapter registry, and menu coordinator.
- Connect app/Bootstrap load, foreground/background, shutdown, and crash recovery to that root.
- Ensure idempotent start/stop and deterministic teardown.
- Expose host version and Minecraft fingerprint; fail closed on unknown build.

### B. Runtime delivery
- Make Rust Wasmi crate produce an iOS arm64 XCFramework through a reproducible script/workflow.
- Link it in the actual host target, not only conditionally in a package target.
- Provide a non-linked/unavailable bridge state that is visible in Settings and cannot falsely mark a MOD as running.
- Verify C ABI header, ABI version, memory accounting, cancellation, and Swift ownership contract before enabling it.

### C. Game adapter boundary
- Formalize adapter protocol: fingerprint, adapter version, declared capabilities, thread affinity, lifecycle, safe read/write operations, and teardown.
- Require evidence manifest and exact fingerprint match before registration.
- Add a disabled-by-default adapter for the current target until real callsite, object lifetime, and thread evidence is complete.
- First live adapter capabilities should be narrowly scoped and read-only where possible. Tick/render callbacks must be registered only after their actual contract is proven.
- Do not expose player/world/entity/render APIs as supported until each is implemented and reviewed.

### D. MOD execution orchestration
- Connect package installation/activation to runtime manager.
- Start only after package verification, consent, permission checks, adapter compatibility, and recovery gate.
- On disable/uninstall/update/background/shutdown, cancel and stop sessions safely.
- Ensure failed MODs are quarantined independently and do not disable other MODs.

### E. Mod Menu and Settings
- Mods screen: installed, enabled, compatibility, runtime state, errors, update state.
- Settings screen: runtime availability, host/game version, adapter status, permission management, diagnostics, resource limits, recovery status.
- All UI state must come from Core stores and live runtime events.
- Include explicit unavailable reasons; never show fake active states.

### F. SDK and capabilities
- Define stable C/WASM ABI and SDK package template.
- Keep logging as initial supported API.
- Add game APIs only through adapter-backed capability registrations.
- Add lifecycle callback semantics, version compatibility, and permission prompts.
- Document SDK examples and capability matrix.

### G. Packaging and release
- Build separate unsigned IPA from source IPA using validated embedded frameworks and load commands.
- Preserve original IPA; enforce path traversal, Mach-O architecture, install name, rpath, encryption, bundle metadata, and signing checks.
- Generate manifest/SBOM and reproducible report.
- User's build freeze remains in force: no build, test, CI, signing, packaging, installation, or device validation until source-side blockers and checks are complete. Once that condition is met, build use is authorized without asking again.

## Current facts / blockers
- Host lifecycle composition and package execution wiring have now been added: `BeModHostRuntimeComposition`, `BeModInstallableWasmRuntimeCoordinator`, and the built-in overlay's foreground/background lifecycle. Mod Menu exposes package enable/disable; live packages are stopped before disable, permission revoke, or removal.
- The host computes a fingerprint of the actual running Minecraft executable off the main thread (bundle ID, version/build metadata, architectures, arm64 UUIDs, SHA-256). The exact fingerprint is carried into the composition root and is the only registry key accepted for a game adapter.
- Bootstrap exposes the explicit `BeModMinecraftVersion` Info.plist key to native MODs; the IPA packager sets it only when the caller supplies `--minecraft-version`. It never infers the value from app bundle version metadata.
- The workflow now requires and links iOS + simulator WASM static-library slices; the Swift package has a release guard to refuse builds without the XCFramework.
- The adapter registry defines Tick/Render callback and read-only player/world/entity snapshot contracts. ABI v3 now carries a bounded JSON game snapshot into WASM through a permission-gated import; a serialized/coalescing event dispatcher updates each instance and invokes optional Tick/Render exports. These runtime/API paths are source-implemented, but no concrete Minecraft hook/adapter is registered, so no live gameplay values or events are available yet.
- Added `BeModInstallableWasmRuntimeCoordinator.swift` on this branch: exact enabled package versions are re-discovered, target-checked, bounded/read, identified by manifest+module digest, registered in the isolation store, and handed to the WASM session manager. Explicit disable updates both durable package selection and runtime desired state; host `stopAll` preserves the user's next-launch selection.
- This coordinator is a Core entry point, not yet wired into the live overlay/host composition root. It deliberately rejects permissioned packages because per-import permission dispatch is not yet connected, and it exposes no Minecraft gameplay APIs.
- Prior diagnostic IPA proved Minecraft starts and built-in Mod Menu can show Hello MOD. It did not prove gameplay API access or WASM gameplay execution.
- `BeModWasmRuntimeSession` and `BeModWasmModRuntimeManager` exist, but there is no confirmed app composition call path.
- Swift bridge has conditional native ABI v3 implementation, snapshot transport, and host link wiring, but the XCFramework is absent/not linked in the current source tree.
- Rust Wasmi implementation currently accepts only `bemod.log`; no player/world/entity/render imports exist. Manifest-declared permissions are checked against durable grants before package start, and the Swift API registry defines per-API permission metadata, but a per-import permission dispatcher for game/OS APIs is still absent.
- `BeModGameAdapterEvidenceGate` and `BeModGameAdapterRegistry` validate/activate an exact-build adapter only when an external evidence verifier approves it; there is still no concrete game adapter implementation.
- `BeModWasmHostAPIVersionRegistry` currently supports only `bemod.logging@1.0.0`.
- The existing Bootstrap Xcode project builds only the Bootstrap C source. The Swift Package contains Core/UI source but is not itself evidence of host app composition.
- The IPA's Minecraft-specific callback path remains unproven. Do not make up offsets, hooks, thread assumptions, or object ownership.

## Completion gates (source-only before build freeze lifts)
- All packages above have implementation, error paths, lifecycle teardown, and documentation.
- One composition root connects the components; no orphaned manager/protocol.
- No UI claims a runtime/capability is active unless the underlying bridge/adapter is present and enabled.
- Exact target game fingerprint and adapter evidence are checked fail-closed.
- Security review covers permissions on every host import, data isolation, package integrity, resource budgets, cancellation, and crash recovery.
- Static source review confirms project/package inclusion and link configuration.
- Build/test/device validation is deliberately deferred until the source-completion gate is satisfied.

## User-facing status rule
Report each area as implemented, partially implemented, or blocked. Never call the foundation complete merely because a diagnostic IPA launches. Prioritize shipping a coherent base over further standalone analysis reports.
