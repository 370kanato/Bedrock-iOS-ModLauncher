# WASM Runtime Selection Record

Status: Wasmi 2.0.6 is the preferred integration-spike candidate; production runtime is NOT integrated and .bemod WASM remains non-executable.

Date: 2026-12-29

## Current package boundary

The v2 .bemod inspector validates the manifest, target, runtime entry, file type, WASM magic/version header, payload size, package paths, symlinks, and native Mach-O rejection. It does not parse, instantiate, execute, or sandbox WASM. A package with runtime.kind = wasm is currently stored and inspected only.

## Candidate comparison

| Candidate | Relevant evidence | BeMod assessment |
|---|---|---|
| Wasm3 / WasmInterpreter | iOS/Swift support exists. | Upstream describes minimal-maintenance mode; not preferred for a new third-party-code trust boundary. |
| WAMR | Embeddable C runtime and interpreter modes. | iOS is not in the upstream supported-platform list reviewed; would require a project-owned port/build/security burden. |
| WasmKit | Pure Swift runtime. | Direct adoption conflicts with current Swift tools 5.9 / iOS 15 baseline; its published package requires a newer toolchain/deployment target. |
| Wasmi 2.0.6 | Pure interpreter; no_std support; fuel metering; stack-height and recursion limits; Store resource limits; C API crate; MIT/Apache-2.0. | Best current candidate for a pinned Rust static-library bridge. Rust lists aarch64-apple-ios as Tier 2 with std, so cross-compilation is supported but not Tier-1 guaranteed. A project-owned bridge and iOS build spike are still required. |

References reviewed:
- Wasmi 2.0.6 release: https://github.com/wasmi-labs/wasmi/releases/tag/v2.0.6
- Wasmi runtime overview / license / audit scope: https://github.com/wasmi-labs/wasmi
- Wasmi Config fuel and stack controls: https://docs.rs/wasmi/2.0.6/wasmi/struct.Config.html
- Wasmi StoreLimitsBuilder memory / instance limits: https://docs.rs/wasmi/2.0.6/wasmi/struct.StoreLimitsBuilder.html
- Wasmi ResourceLimiter scope: https://docs.rs/wasmi/2.0.6/wasmi/trait.ResourceLimiter.html
- Rust target support: https://doc.rust-lang.org/rustc/platform-support.html

## Why Wasmi is preferred, not yet production-approved

Wasmi 2.0.6 is an interpreter, not a native-code JIT. Its documented controls map to several BeMod policy requirements:
- Config.consume_fuel(true) and Store.set_fuel bound guest instruction execution; out-of-fuel traps stop the invocation.
- Config.set_max_stack_height and Config.set_max_recursion_depth bound guest stack growth.
- StoreLimitsBuilder.memory_size, instances, memories, and tables constrain guest resource growth/creation.
- Linker only receives host imports explicitly registered by BeMod. The wasmi_wasi crate must not be linked or exposed to .bemod modules.
- One Store per MOD provides a natural resource and trap ownership boundary.
- Config.allow_start_fn(false) is the conservative initial policy; lifecycle starts only through explicit BeMod exports after import validation.

Important limitations:
- Store resource limits do not account for every byte of interpreter/host overhead; the host must also cap module bytes, compilation work, host buffers, active instances, and total process use.
- Fuel is the hard deterministic execution bound. A synchronous interpreter call cannot be safely force-killed by a Swift wall-clock timer; wall-clock duration can be measured and treated as a soft policy/diagnostic threshold, while fuel remains the hard stop.
- Wasmi's published security-audit table covers 0.31.0 and 0.36.0–0.38.0, not 2.0.6. The current major version needs a separate security review and fuzzing before production.
- Rust's aarch64-apple-ios target is Tier 2, not Tier 1. The actual Xcode/iOS static-library integration has not been built.
- The upstream C API crate is a Rust library, not a ready-made BeMod XCFramework/static archive. BeMod needs its own narrow C ABI wrapper/staticlib and reproducible build integration.
- This repository has not pinned Wasmi in Cargo.lock, vendored sources, linked a static library, or added a runtime bridge. No engine has been run in this project.

## Required integration spike

1. Pin Wasmi exactly to 2.0.6 and preserve Cargo.lock, upstream source commit, license texts, and dependency provenance.
2. Build a minimal Rust staticlib wrapper for aarch64-apple-ios and simulator targets, without WASI and without JIT/native executable memory.
3. Expose only opaque instance handles and bounded create/call/destroy C ABI functions. Do not expose raw Wasmi internals to Swift.
4. Configure fuel, stack height, recursion, memory/table/instance limits, parser/translation limits, and disable start functions by default.
5. Parse module imports before instantiation; reject all imports not in BeMod's immutable allowlist.
6. Route every host call through BeModWasmHostImportPolicy and current ModPermissionStore authorization. Enforce pointer/range/length checks before copying any guest memory.
7. Add per-MOD instance accounting, trap quarantine, deterministic cleanup, host-call reentrancy rules, and cancellation between lifecycle calls.
8. Add wasm spec tests, malformed-module tests, fuel exhaustion, stack overflow, memory growth, unknown imports, permission revoke between calls, oversized host payload, repeated create/destroy, and fuzzing.
9. Only after the iOS staticlib build and the security review pass should Package.swift / IPA packaging link the bridge.

## Current BeMod policy foundation

BeModWasmHostImportPolicy.swift defines bounded policy values (64 MiB default linear memory, 1 MiB stack, 10M fuel/invocation, 1s wall-clock diagnostic threshold, 64 KiB host payload, max 16 instances), an immutable host-import allowlist, and per-call checks for registered import, declared capability, declared permission, current persisted grant, and payload size. Source tests cover invalid limits, duplicate/unknown imports, grant/revoke between calls, payload bounds, and invalid MOD identity for permission-free imports. These tests are not executed.

This policy is not an execution engine and does not enforce limits by itself. No parser, instantiator, fuel meter, memory limiter, stack guard, host import dispatcher, or module lifecycle adapter is connected. Until the integration spike is implemented and validated, WASM activation must remain fail-closed.

## Decision

Proceed with Wasmi 2.0.6 as the preferred candidate for a bounded integration spike, not as an already integrated or production-approved runtime. Do not silently claim WASM execution support. The integration spike must prove iOS arm64 static linking, no-JIT behavior, all limits, import mediation, and failure isolation before the runtime can be enabled.

## Wasmi 2.0.6 source-level API audit (2026-12-29)

The tagged upstream source was inspected directly at `v2.0.6`; this is source/API inspection only, not a Rust build or iOS compatibility proof.

### Confirmed API and integration constraints

- The `wasmi` crate declares Rust `1.86` and Edition 2024. BeMod's Rust toolchain and CI must pin a compatible toolchain explicitly; Swift tools 5.9 does not establish that Rust toolchain.
- Its default Cargo features are `stable`, `std`, `wat`, `validate`, `memory64`, and `auto-dispatch`. The default set is too broad to inherit blindly for an untrusted plugin runtime. The integration crate should use `default-features = false` and explicitly select only audited features; prefer `portable-dispatch` rather than relying on target/compiler tail-call behavior. Do not enable WAT parsing for installed .bemod payloads.
- The default `Config` enables several Wasm proposals, including multi-memory, reference types/GC types, tail calls, extended const, and floating point. The runtime must construct an explicit minimal feature profile and disable proposals not required by the BeMod ABI. Do not treat crate feature flags alone as the complete Wasm language-feature policy.
- `Config::consume_fuel(true)` enables deterministic instruction fuel; `Store::set_fuel` supplies the budget. Fuel exhaustion traps. Fuel must be reset per lifecycle invocation, and host functions must also be charged/bounded because guest fuel does not bound arbitrary host work.
- `Config::set_max_stack_height` bounds the value stack in bytes; `Config::set_max_recursion_depth` is a separate call-depth limit. Both must be configured, with cached stack count bounded as well.
- `Store::limiter` and `StoreLimitsBuilder` constrain growable memories/tables/instances. The documented memory-size limit is applied per linear memory, not as an aggregate process-wide budget. Enforce a single-memory module policy initially, a per-instance limit, a global instance count, and a host-side aggregate budget.
- `Config::allow_start_fn(false)` can prohibit implicit module start execution. Lifecycle must begin only after import and export validation.
- `Module::imports()` exposes each import's module name, field name, and external type before instantiation. The bridge must reject non-function imports initially unless explicitly designed, compare the complete (module,name,type) tuple against the immutable registry, and only then construct a Linker containing the approved host functions. Merely leaving an import undefined is not an adequate policy/reporting layer.
- `EnforcedLimits::strict()` is available for parser/translation hardening (including limits on functions, tables, memories, globals, segments, parameters/results, and average function-body size). It is a conservative implementation preset, not a substitute for BeMod's smaller archive/module byte cap or host-wide memory accounting.
- The tagged crate's dependency tree includes `wasmi_core`, `wasmi_collections`, `wasmi_ir`, `wasmparser`, and `spin`; optional `wat` is enabled by default. All transitive versions and licenses must be locked and included in dependency provenance.

### Updated integration gate

Before adding any Wasmi source to the shipping Package.swift/manual framework source list:
1. Add an isolated Rust staticlib crate with exact Wasmi `=2.0.6`, a committed Cargo.lock, pinned Rust toolchain, dependency/license inventory, and no WASI crate.
2. Implement an opaque-handle C ABI with strict input/output size limits, no Rust panic unwinding across FFI, deterministic destroy semantics, and no borrowed guest pointers escaping a call.
3. Configure explicit Wasm feature flags, `EnforcedLimits::strict()`, fuel, stack-height, recursion, memory/table/instance caps, and start-function denial.
4. Parse and validate imports before instantiation; register only typed, approved host functions. Each host callback must validate guest pointer ranges and lengths, re-authorize current grants, enforce host-operation budgets, and avoid blocking/re-entrant UI or game threads.
5. Resolve execution scheduling: Wasmi's synchronous call cannot be safely terminated by a Swift timer. Fuel is the deterministic guest bound; host calls need bounded work and cancellation points between invocations. The 1-second wall-clock value remains diagnostic/soft, not a hard preemption guarantee.
6. Add host-side aggregate memory and compilation-work budgets; Wasmi's per-memory limiter alone does not cap all interpreter, module, stack-cache, or host allocations.
7. Prove iOS device and simulator static-library linking, no JIT/executable-memory use, and failure isolation in an explicitly authorized validation phase. Until then the engine remains disabled and .bemod remains inert.

No Wasmi dependency, Cargo manifest/lockfile, Rust source, Xcode linkage, compiler, test, CI workflow, IPA, signature, or device artifact was added or executed by this audit.
