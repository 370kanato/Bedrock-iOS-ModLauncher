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
