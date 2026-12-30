# BeMod Wasmi runtime boundary

This crate is the first isolated Rust interpreter boundary. It pins Wasmi 2.0.6
and builds a Rust staticlib/rlib; it is not yet linked into the iOS Swift
package or IPA.

## Deliberate ABI v2 admission policy

- No WASI and no ambient filesystem/network APIs.
- Only the built-in `bemod.log(ptr, len) -> i32` import is admitted. The Swift host API registry negotiates the declared `bemod.logging` version exactly (`1.0.0`); unknown required APIs and version mismatches fail closed, while unknown optional APIs are ignored. It reads at most 4 KiB from the guest's exported `memory`, validates bounds before copying, caps each instance at 128 calls / 64 KiB total log input, and retains at most 32 records / 16 KiB for Swift polling. Every other import is rejected. This diagnostic import grants no filesystem, network, game-state or other ambient access.
- Module bytes are copied at the FFI boundary and capped at 16 MiB; aggregate admitted module bytes are capped at 64 MiB.
- One memory per instance, capped at the caller-supplied value (maximum 256 MiB); aggregate reserved memory is capped at 512 MiB.
- At most 16 instances, 2 simultaneous module compilations and 4 simultaneous guest calls are admitted process-wide.
- Wasmi strict parser/compiler limits and eager deterministic translation are enabled; memory64, SIMD, bulk-memory, reference-types, multi-memory, tail-call and WASI are disabled; only the explicitly masked `bemod.log` function import is enabled.
- Fuel is reset for every exported lifecycle call; eager translation keeps compilation cost out of the first guest call.
- Start functions are disabled; host must explicitly call an exported lifecycle
  function after admission.
- Stack height, recursion, table, instance and memory limits are configured.
- Opaque handles only; no Rust reference or guest-memory pointer crosses FFI.
- Panic unwinding is caught at each exported boundary.
- Cancellation is between calls only; it cannot interrupt synchronous Wasmi.

## C ABI

See include/bemod_wasm_runtime.h. ABI v1 intentionally exposes only no-argument,
no-result lifecycle exports. The permission-bearing game/OS host API and general guest input/output buffer protocol are not implemented. The only guest-to-host function is the bounded diagnostic log import. Do not enable downloaded MOD execution
from this crate until the Swift dispatcher, host import registry, aggregate
resource accounting, quarantine integration, ABI tests and iOS arm64 linking
are complete.

## Toolchain and license

Rust is pinned in rust-toolchain.toml; Wasmi is exactly pinned in Cargo.toml.
Wasmi is dual-licensed MIT OR Apache-2.0. A generated Cargo.lock, full
transitive license inventory, reproducible XCFramework packaging and
arm64/simulator linking evidence are still release gates.
