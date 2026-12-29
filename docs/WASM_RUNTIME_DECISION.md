# WASM Runtime Selection Record

Status: no production runtime selected; no WASM payload is executed.

Date: 2026-12-29

## Current package boundary

The v2 `.bemod` inspector validates the manifest, target, runtime entry, file type, WASM magic/version header, payload size, package paths, symlinks, and native Mach-O rejection. It does not parse, instantiate, execute, or sandbox WASM. A package with `runtime.kind = wasm` is currently stored and inspected only.

## Candidates reviewed

| Candidate | Relevant evidence | Constraint for BeMod |
|---|---|---|
| Wasm3 / WasmInterpreter | Wasm3 explicitly lists iOS and Swift use; the Apple Swift wrapper declares iOS 14 support. | Upstream Wasm3 README states the project is in minimal-maintenance mode. This is a concern for a security boundary that will execute third-party MOD payloads. |
| WAMR | Embeddable C VM core with interpreter modes and host-native API registration. | Current upstream platform list does not list iOS as a supported platform; an iOS port and build integration would be project-owned. |
| WasmKit | Pure Swift embeddable runtime; package declares iOS 18 and Swift tools 6.3. | Current BeMod package uses Swift tools 5.9 and iOS 15 deployment. Adopting it directly requires a toolchain/deployment upgrade and a wider compatibility review. |

References:
- https://github.com/wasm3/wasm3
- https://github.com/shareup/wasm-interpreter-apple
- https://github.com/wasm-micro-runtime/wasm-micro-runtime
- https://github.com/swiftwasm/WasmKit

## Decision

Do not silently add a runtime dependency yet. The runtime is the trust boundary for untrusted `.bemod` code; selecting a maintenance-mode interpreter or an upstream runtime without an iOS support contract would trade schedule for security and long-term maintenance risk.

Before implementation, the engine must satisfy:
1. iOS arm64 interpreter mode with no JIT or executable-memory generation.
2. Explicit fuel/instruction budget, wall-clock cancellation, stack limit, linear-memory maximum, and bounded host-call payloads.
3. No default WASI filesystem, process, socket, clock, or random imports. Host imports are allowlisted individually.
4. Every host import checks the MOD's capability and persisted permission grant on every call.
5. A MOD trap/timeout disables only that WASM instance and reports a bounded diagnostic; it must not corrupt the host or other MOD state.
6. Runtime version and enabled WebAssembly proposals are pinned and reported in diagnostics.
7. Upstream source, license, release provenance, vulnerability process, iOS build settings, and fuzz/test suite are reviewed before vendoring or adding a package dependency.

## Required runtime architecture

### Source policy foundation added (2026-12-29)

`BeModWasmHostImportPolicy.swift` now defines validated upper bounds for linear memory, stack, fuel, wall-clock budget, host-call payload size, and instance count. It also provides an immutable host-import allowlist and a per-call authorization function that checks import registration, manifest-declared capability, manifest-declared permission, current persisted grant, and payload size. Source-level test cases cover invalid limits, duplicate/unknown imports, grant/revoke between calls, and payload bounds. These tests are not executed.

This is **not an execution engine** and does not enforce runtime limits by itself. No WASM parser, validator, compiler/interpreter, fuel meter, interrupt mechanism, linear-memory allocator cap, stack guard, module lifecycle adapter, or actual host import dispatch is connected. Until a concrete engine adapter calls this policy on every import and enforces every numeric limit, `.bemod` WASM remains inert and activation must fail closed.

## Required runtime architecture

- `BeModWasmRuntimeEngine`: engine adapter contract (load validated module, instantiate with bounded limits, call lifecycle exports, stop/dispose).
- `BeModWasmHostImports`: only explicit BeMod host functions; no ambient filesystem/network access.
- `BeModWasmExecutionPolicy`: per-MOD memory, stack, fuel, and execution-time budgets.
- `BeModWasmInstanceRegistry`: per-instance lifecycle, ownership, trap state, and cleanup.
- The package inspector remains static-only. Activation must fail closed until a concrete engine is embedded and all required policy checks are available.

No runtime dependency, engine binary, or WASM execution code has been added in this checkpoint.