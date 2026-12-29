# BeMod Wasmi runtime boundary

This crate is the first isolated Rust interpreter boundary. It pins Wasmi 2.0.6
and builds a Rust staticlib/rlib; it is not yet linked into the iOS Swift
package or IPA.

## Deliberate v1 admission policy

- No WASI and no ambient filesystem/network APIs.
- All module imports are rejected until the typed, versioned host import
  registry and per-call permission/budget dispatcher are connected.
- Module bytes are copied at the FFI boundary and capped at 16 MiB; aggregate admitted module bytes are capped at 64 MiB.
- One memory per instance, capped at the caller-supplied value (maximum 256 MiB); aggregate reserved memory is capped at 512 MiB.
- At most 16 instances, 2 simultaneous module compilations and 4 simultaneous guest calls are admitted process-wide.
- Wasmi strict parser/compiler limits and eager deterministic translation are enabled; memory64, SIMD, bulk-memory, reference-types, multi-memory, tail-call, WASI and all imports are disabled.
- Fuel is reset for every exported lifecycle call; eager translation keeps compilation cost out of the first guest call.
- Start functions are disabled; host must explicitly call an exported lifecycle
  function after admission.
- Stack height, recursion, table, instance and memory limits are configured.
- Opaque handles only; no Rust reference or guest-memory pointer crosses FFI.
- Panic unwinding is caught at each exported boundary.
- Cancellation is between calls only; it cannot interrupt synchronous Wasmi.

## C ABI

See include/bemod_wasm_runtime.h. ABI v1 intentionally exposes only no-argument,
no-result lifecycle exports. The complete host API ABI and guest input/output
buffer protocol are not implemented. Do not enable downloaded MOD execution
from this crate until the Swift dispatcher, host import registry, aggregate
resource accounting, quarantine integration, ABI tests and iOS arm64 linking
are complete.

## Toolchain and license

Rust is pinned in rust-toolchain.toml; Wasmi is exactly pinned in Cargo.toml.
Wasmi is dual-licensed MIT OR Apache-2.0. A generated Cargo.lock, full
transitive license inventory, reproducible XCFramework packaging and
arm64/simulator linking evidence are still release gates.
