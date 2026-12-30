# BeMod deep static analysis update — 2026-12-30

## Scope and safety
Read-only inspection of user-supplied `BeMod_IPA_OneShot_Report_Deep.zip`. No build, compile, test, CI, signing, packaging, installation, patching, or device validation was performed. Build freeze remains active.

IPA identity in report:
- IPA SHA-256: `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`
- Executable SHA-256: `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`

All six report passes returned `ok`: IPA inspection, chained slot, direct BL xrefs, lifecycle disassembly, ivar offset refs, deep function windows.

## Confirmed new observations
- `0x10001e628` forms `self + mMainQueue offset` and calls `0x100022418`; null return branches to return, non-null path tail-branches to `0x100023a7c`. The callee semantics remain unresolved.
- `0x10001e668` returns the address of `mMainQueue` at ivar offset 2764.
- `0x100020754` is a nontrivial queue teardown routine. It iterates internal structures, performs indirect calls and calls `0x107c117c4` repeatedly. Its full semantics are not proven.
- `0x10002082c` initializes a large internal structure and calls `0x107c117c0`; partial decoder emits several raw words, so do not infer exact container type or thread contract.
- `0x103465c28` performs multiple vtable-shaped indirect calls, clears a stored pointer before a final virtual-destruction-shaped branch. Exact classes/methods and ownership remain unresolved.
- Several requested helper addresses are one-instruction unconditional branch veneers, not implementations:
  - `0x107c22014 -> 0x10fbc1418`
  - `0x107c21ed0 -> 0x10fbc0c8c`
  - `0x107c21f08 -> 0x10fbc1ebc`
  - `0x107c21f70 -> 0x10fbc1eb0`
  - `0x107c126d0 -> 0x10fbc4e40`
  - `0x107c12634 -> 0x10fbc4960`
  - `0x107c12b20 -> 0x10fbc70c0`
  - `0x107c12b40 -> 0x10fbc71c0`
  - `0x107c21ebc -> 0x10fbbee2c`
  - `0x107c22014` is the thunk to the already known chained target `0x10fbc1418`.
- Correction: do not describe `0x107c117c4` as a decoded implementation yet. The report shows calls to it but does not include its own function window.

## Next analysis batch
The one-shot report orchestrator was updated to inspect:
- `0x10001e410`, `0x100022418`
- the above branch destinations
- `0x107c117c4`, `0x107c115a4`, `0x107c10ccc`

This is static analysis only. It does not resolve indirect BLR/BR dataflow, complete CFG, C++ ABI, ownership, or thread affinity. No safe Minecraft gameplay API/hook is established. Factory ABI/implementation, queue operation/thread contract, platform virtual target, lifecycle hook safety, and BeMod integration audit remain build blockers.
