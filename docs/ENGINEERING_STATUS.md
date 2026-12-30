

## Refreshed IPA report: lifecycle boundaries and ivar mapping (2026-12-30)

The user supplied a refreshed `BeMod_IPA_OneShot_Report(2).zip`. All four bounded analyzers completed with status `ok`. The IPA and executable hashes match the previously inspected target (IPA SHA-256 `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`; executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`; Mach-O UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73`).

Confirmed new evidence:
- `minecraftpeViewControllerBase` has 19 decoded ivars; ivar list status is `decoded`.
- `_minecraftGame` is declared as `unique_ptr<IMinecraftGame, std::default_delete<IMinecraftGame>>`, ivar offset 16, size 8. Its compiler-emitted offset storage address is `0x11212daec`, i.e. relative offset-global location 0xAEC from the `0x11212d000` page.
- `_platform` is declared as `unique_ptr<AppPlatform_apple, std::default_delete<AppPlatform_apple>>`, ivar offset 24, size 8. Its offset storage address is `0x11212dadc` (relative 0xADC).
- This maps the lifecycle code's global offset loads: `LDRSW [page + 2780]` resolves to `_platform` (object offset 24), and `LDRSW [page + 2796]` resolves to `_minecraftGame` (object offset 16). This mapping is supported by the decoded ivar records, not guessed from code.
- `getMinecraftGame` at `0x10001d5dc` is an exact `LC_FUNCTION_STARTS` entry, bounded by `0x10001d5ec`. Its four-instruction body loads the pointer stored in the `_minecraftGame` unique_ptr and returns it. The Objective-C encoding remains `^v16@0:8`; this is a raw pointer return, not evidence of ownership transfer or a stable lifetime.
- `startApp` at `0x10001e374` is an exact function start, bounded by `0x10001e410`. It reads `_platform` and makes an indirect call through a vtable-like field at byte offset 248 of the loaded object (`BLR x8` at `0x10001e3fc`). The exact C++ virtual method and its safety/semantics remain unresolved.
- `shutdownApp` at `0x10001e2c8` is an exact function start, bounded by `0x10001e374`. It clears the `_platform` and `_minecraftGame` unique_ptr storage fields, then performs indirect cleanup calls. This is strong static evidence that the game pointer is lifecycle-owned and can be invalidated during shutdown; it is not a runtime/thread-safety proof.
- `.cxx_destruct` and `.cxx_construct` also exactly match function-start entries. Their full C++ cleanup/initialization semantics are not fully decoded; several instructions remain `.word`.

Remaining constraints:
- `getMinecraftGame` is a borrowed-looking raw pointer accessor into a `unique_ptr`; do not expose it to WASM or retain it across lifecycle transitions. Any future internal use needs a verified lifetime/thread model and invalidation on shutdown.
- Do not hook the indirect vtable call at `0x10001e3fc` based only on this evidence. Resolve the exact target and call contract first.
- The report is static and bounded, not a complete disassembler, CFG, symbolic executor, or runtime proof. Indirect dispatch, ownership, thread affinity, and safe hook semantics remain unresolved.
- No build, compile, tests, CI, Cargo, XCFramework, IPA packaging/signing, install, or device validation was performed. Build/test freeze remains active.
