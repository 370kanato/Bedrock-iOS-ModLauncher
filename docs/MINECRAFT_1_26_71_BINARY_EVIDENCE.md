# Minecraft Bedrock iOS 1.26.71 — binary evidence ledger

## Exact target identity (user-supplied read-only extraction results)

- IPA filename: `Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa`
- IPA archive SHA-256: `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`
- Bundle ID: `com.mojang.minecraftpe`
- Version/build: `1.26.71` / `1.26.71.01`
- Architecture: `arm64`
- Main executable: `Payload/minecraftpe.app/minecraftpe`
- Executable size: `312,005,344` bytes
- Main executable SHA-256: `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`
- Mach-O UUID: `2420A368-8C38-342D-BB29-73DDDF3B0D73`
- `__TEXT` SHA-256: `6e39ea75cd706de32b6ef0975a4303e7c989db4238ad16885e7fa0c2ab081e33`
- Main `__TEXT,__text` VA: `0x10000c000`; file offset: `49152`; size: `263,917,648` bytes
- RPATH: `@executable_path/Frameworks`
- Bundle ID / version / UUID / hashes above are reported from the user's exact local IPA inspection output. They are static identity evidence, not runtime proof.

## Objective-C and lifecycle evidence

- `minecraftpeViewControllerBase` metadata reports `_minecraftGame` as `unique_ptr<IMinecraftGame>` at ivar offset `0x10`, `_platform` at `0x18`, and `mCreateGame` as `move_only_function<std::unique_ptr<IMinecraftGame> ()>` at `0x20` (reported size 64).
- `getMinecraftGame` implementation is reported at VA `0x10001d5dc`; its short implementation appears to return the pointer stored at `self+0x10`. Treat it as a borrowed-pointer candidate only. Retainability, thread, lifecycle validity and call safety are not established.
- `startApp` is reported at `[0x10001e374, 0x10001e410)`. It reads the game pointer from `self+0x10` and performs an indirect vtable call at byte offset `+0xf8`; the method identity/signature and required state are unresolved.
- `0x10001e410` is reported as an `LC_FUNCTION_STARTS` boundary. In the `mCreateGame`-related function, `0x10001e468: blr x11` is interpreted as an erased callable invoke loaded through runtime state, not a direct fixed-VA call.
- The exact erased-call ABI, x8 indirect-return role, register dataflow, transfer into `_minecraftGame`, and destruction/ownership semantics still require raw-instruction cross-checking. The C++ metadata type is not a C ABI contract.
- `shutdownApp` and `.cxx_destruct` remain teardown candidates; exact destruction ordering and object lifetime need complete call-path evidence.

## Current interpretation and safety boundary

- The exact executable fingerprint is now available; the previous statement that the executable SHA-256 was missing is superseded.
- A complete fingerprint is only an identity gate. It does not authorize hooks or prove object safety.
- No game hook, gameplay API, resource-pack activation API, or persistent raw-pointer cache is authorized by this metadata.
- Keep game-dependent capabilities fail-closed. Do not expose C++ objects, STL types, raw pointers or vtables to WASM.
- Adapter research should first establish exact call dataflow, callers, ownership, destruction, and owning thread. A read-only observation point must be proven before any reversible hook is considered.

## Still required

- Preserve the raw disassembly windows and independent cross-reference outputs supporting every reported instruction interpretation.
- Decode the complete caller/callee dataflow around the erased `mCreateGame` invocation and store into `_minecraftGame`.
- Identify the `startApp` vtable `+0xf8` slot target, signature, preconditions, and thread.
- Establish `shutdownApp` / destructor call order, object invalidation point, allocator and ownership rules.
- Identify a game-thread scheduling primitive and prove it with call-path evidence; selector names alone are insufficient.
- Build positive and negative compatibility fixtures keyed to the exact executable fingerprint.
- Only after source-level blockers are resolved: separate test-host, no-op adapter, read-only callback, reversible hook, and disposable-world recovery gates. These runtime gates remain frozen.

## Provenance and limits

The identity values and lifecycle interpretations above are based on user-supplied a-Shell extraction output and the user's supplied bounded ARM64 analysis report for this exact IPA. They have not been independently recomputed from the original IPA bytes in this chat. Do not claim independent verification. Static metadata and disassembly do not prove runtime behavior, ABI correctness, thread affinity, safe object lifetime, or reversible hooks.

No BeMod build, compiler, tests, CI, Cargo, XCFramework, IPA packaging/signing, installation, or device validation was performed during this evidence-ledger update.


## Bounded factory-window follow-up (2026-12-30; user-supplied report cross-check)

The user supplied `minecraft-factory-window.json` and a 13-page follow-up analysis report that re-decodes the raw instruction words against the exact IPA using Capstone 5.0.7. This is user-provided analysis evidence; it has not been independently recomputed from the original IPA bytes in this chat.

- The `LC_FUNCTION_STARTS` sequence places an independent function at `0x10001e410`, ending at the next start `0x10001e628`: `[0x10001e410, 0x10001e628)`.
- The JSON decoder's stack-base rendering is incorrect for several `LDP/STP` instructions: e.g. raw words at `0x10001e400`, `0x10001e404`, and `0x10001e414` use `sp`, not `xzr`. Raw instruction words plus the report's independent Capstone decode take precedence over the partial decoder's textual rendering.
- In the function at `0x10001e410`, `x0` is the incoming view-controller pointer and `[x0+0x20]` is the `mCreateGame` storage. The function first checks the callable's internal target state. On the empty-target path it loads an internal target pointer, then loads `x11 = [target+0x10]` and calls `blr x11` at `0x10001e468`. This is an erased-callable invoke path, not a fixed VA, Objective-C dispatch, or `IMinecraftGame` vtable call.
- Immediately before that call, `x8 = sp+0x18` is set as a local result area, while `x0) is set to the callable target/storage address. This strongly indicates an indirect result buffer for the logical `std::unique_ptr<IMinecraftGame>()` result under the platform C++ ABI. The exact erased wrapper ABI and object ownership transfer still must not be exposed as a public C ABI.
- After the invoke, the function moves the result through the callable's target/local state and destroys a previous owned value if present. It does **not** contain a direct store to `self+0x10` in the reviewed window. Correct the earlier overstatement: do not say this function itself directly writes `_minecraftGame`.
- Separately, `startApp` at `0x10001e374) reads `self+0x10` and calls the object's vtable slot at byte offset `+0xf8` (`0x10001e3f8` load, `0x10001e3fc` indirect call). The slot's semantic name, concrete class, preconditions, thread and reversibility remain unknown.
- `0x11212daec = 0x10` is the compiler-generated ivar offset for `_minecraftGame`; `0x11212db08 = 0x20` is a separate compiler-generated offset-table entry used to access the callable's internal target, not the `mCreateGame` ivar offset itself.
- Keep `getMinecraftGame` as a borrowed-pointer candidate only. The initial adapter experiment remains limited to exact-build fingerprint plus NULL/non-NULL observation at a proven lifecycle point; no persistent pointer, vtable invocation, hook, or guest pointer exposure.

No build, compiler, tests, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation was performed.


## Shutdown and queue lifecycle cross-check (2026-12-30; user-supplied static report)

The earlier 15-page static analysis report adds these details for the same exact IPA. Provenance remains user-supplied analysis; original executable bytes have not been independently re-read in this chat.

- `getMinecraftGame` has Objective-C type encoding `^v16@0:8` and implementation body at `0x10001d5dc`; it loads the ivar offset `0x10), returns the pointer stored at `self+0x10), and does not transfer `unique_ptr` ownership. It is a borrowed pointer only.
- `shutdownApp` selector IMP is reported at `0x10001e2c0`, with the normal body beginning at `0x10001e2c8`. The report's instruction analysis says it first saves the `_platform` and `_minecraftGame` pointer values, clears the instance fields at `+0x18` and `+0x10`, then destroys the saved game object and platform, tears down `mCreateGame`, and releases associated shared/queue temporaries. This supports invalidating any BeMod snapshot before teardown begins; never wait for a post-destruction NULL read to invalidate a cached pointer.
- `.cxx_destruct` IMP is reported at `0x10001e780); it destroys callback/queue state and then platform/game ownership. Treat it as object destruction, not a safe callback for using the game object.
- `enqueueForMainThread:` is reported at `0x10001e628`, with `getMainThreadQueue` at `0x10001e668). The selector and queue-related field support a scheduling-candidate hypothesis only. The actual consumer thread, execution ordering relative to game tick/render, reentrancy, and object-lifetime guarantees remain unproven. Do not call it a verified game-thread scheduler.
- `drawFrame` is not a first hook candidate: its body includes global-state checks and virtual calls, and rendering context/thread/reentrancy safety are not established.

Implementation implication: the earliest viable diagnostic adapter remains exact-build fingerprinting plus a bounded read-only observation after `startApp` and before shutdown, with immediate invalidation at `shutdownApp` entry. Do not invoke the `+0xf8` virtual slot or use the main-thread queue as a game-thread contract until its target/consumer semantics are independently established.

## Callable cleanup instruction refinement (2026-12-30)

Raw words in the user-supplied factory-window JSON also show repeated exclusive atomic update loops. With ARM64 decoding corrected, the sequences at `0x10001e4c8`, `0x10001e578`, and `0x10001e5b4` decode as `LDAXR` / decrement / `STLXR` / retry patterns. They are consistent with reference-count release of internal callable/temporary state. Nearby indirect calls and direct helper calls perform additional cleanup. This reinforces that `[0x10001e410,0x10001e628)` is a complex callable/result/cleanup routine, not a safe single-purpose hook. The specific C++ wrapper types and exact ownership graph remain unresolved; do not attribute these counters to `IMinecraftGame` without further evidence.


## Chained-fixup slot investigation (2026-12-30; user-supplied a-Shell output)

The user inspected stub VA `0x10fbc1418` in `__TEXT,__stubs` and supplied the following decoded instructions:

```asm
adrp x16, 0x111996000
ldr  x16, [x16, #2400]
br   x16
```

The corresponding GOT slot is `0x111996960`. The user supplied its raw file word as `0x801000000000052b`. The chained-fixups header reports `DYLD_CHAINED_PTR_64` (pointer format 2) for `__DATA_CONST`; import-table ordinal 1323 (0x52b) resolves to `_dispatch_async`, library ordinal 33 resolves to `/usr/lib/libSystem.B.dylib`.

**Important evidence qualification:** the first-generation inspector only looked up import ordinal 0x52b independently. It did not walk the page's fixup chain to prove that the target slot itself carries that ordinal. Therefore the slot-to-symbol association remains provisional until the new `Tools/resolve_macho_chained_slot.py` walks the exact page chain and reports the requested VA. Do not treat the prior import-table lookup as proof of the slot's binding.

The new resolver supports arm64 `DYLD_CHAINED_PTR_64` (format 2), resolves the requested segment/page start including multi-start entries, follows next-pointer deltas, and only reports an import symbol when the requested slot is encountered as a bind node. It is a read-only static parser and does not resolve runtime slides or authenticated pointers. User execution and output are still required.

The current stub is a system dispatch trampoline candidate, not evidence of a Minecraft gameplay function or safe MOD hook. This path must not be promoted as a game API.

No build, compiler, tests, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation was performed.


## Exact chained-fixup slot resolution confirmed (2026-12-30; user-run resolver output)

The user ran `Tools/resolve_macho_chained_slot.py` against the target IPA and supplied the complete JSON result. This closes the prior slot-to-import uncertainty:

- Segment: `__DATA_CONST`, VM address `0x111994000`, file offset `0x11994000`, file size `0x784000`.
- Starts-in-image segment index: 2; segment offset `0x11994000`.
- Pointer format: 2 (`DYLD_CHAINED_PTR_64`); page size: 16384; page index: 0; page start: `0x0`.
- Chain traversal visited 1325 pointers and encountered the exact requested slot VA `0x111996960`.
- The exact slot has raw word `0x801000000000052b`, `bind=true`, `next=2`, import ordinal 1323 (0x52b), pointer addend 0.
- Import ordinal 1323 resolves to `_dispatch_async`, library ordinal 33 resolves to `/usr/lib/libSystem.B.dylib`, weak import false, import addend 0.

**Conclusion:** the `__TEXT,__stubs` trampoline at `0x10fbc1418` reaches a GOT slot that is definitively bound to `_dispatch_async` in `/usr/lib/libSystem.B.dylib`. The previous provisional qualification is superseded by this exact-chain result. This is a system dispatch import, not a Minecraft game API and not a safe MOD hook target. It may help trace dispatch callsites and queue usage, but does not alone establish which queue is used or its consumer thread.

The resolver is now user-executed on the target IPA; this validates this specific reported path. It does not substitute for independent automated test coverage of every malformed Mach-O edge case.


## 2026-12-30 — Manus static analysis: platform correction and frame/queue evidence

This section records the user's supplied Manus report for the exact executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`, Mach-O UUID `2420A368-8C38-342D-BB29-73DDDF3B0D73`. The report is static-only (Mach-O metadata, chained fixups, Capstone disassembly and strings); it does not include runtime thread traces. The findings have not been independently recomputed in this chat.

### Corrected startApp interpretation

- **Supersedes the earlier incorrect interpretation:** `0x10001e3fc` is a virtual call on `_platform`, not `_minecraftGame`.
- Ivar offset cells resolve to `_minecraftGame = self+0x10`, `_platform = self+0x18`, `mCreateGame = self+0x20`, and `mMainQueue = self+0xb8`.
- At `0x10001e3ec`, the code reads the `_platform` offset cell (`0x18`); `0x10001e3f0` loads `*(self+0x18)`; `0x10001e3f4` loads its vptr; `0x10001e3f8` loads vtable byte offset `+0xf8`; `0x10001e3fc` calls it. The target VA and semantic method remain unknown. Never use this call as a MinecraftGame Tick/Render hook.
- `getMinecraftGame` at `0x10001d5dc` returns the borrowed pointer at `self+0x10`; it does not transfer ownership. Never retain it across callbacks or shutdown.
- `shutdownApp` (body `0x10001e2c8`) clears the platform/game owner fields before destroying saved objects. Any adapter state tied to the game must be invalidated at shutdown entry, before destruction.

### Main queue and frame callback

- `mMainQueue` is reported as `MPMCQueue<std::function<void()>>` at `self+0xb8`; constructor `0x10002082c`, destructor `0x100020754`.
- `enqueueForMainThread:` body `0x10001e628` reaches producer-side reserve candidate `0x100022418`; `drawFrame` body `0x10001d05c` calls `try_dequeue` at `0x100023524` and invokes a dequeued callback at `0x10001d104` through callable vtable byte offset `+0x30`.
- This establishes the reported callback drain path in `drawFrame`; it does **not** prove UIKit main-thread identity, game-thread identity, Tick ordering, render-context safety, or a safe hook/reentrancy contract. The queue's concurrent design does not establish a game scheduler.
- The report describes `drawFrame` as a frame-side observation candidate, but prior lifecycle review notes its global-state checks and virtual calls. Resolve this conservatively: do not hook or execute MOD code from `drawFrame` yet. At most, treat the call path as a static investigation lead until runtime thread/reentrancy/lifetime evidence exists.

### Tick and Render remain unresolved

- Strings identify `MinecraftGame::update()`, `_update()`, `onTick()`, `startFrame()`, `updateGraphics(...)`, and `endFrame()`; these are symbol-name strings, not implementation VAs or caller proof.
- `pthread_create` imports and the string `RunPlatformThread` do not identify an actual create callsite/start routine. Tick implementation, Render implementation, game-thread scheduler and synchronization with `drawFrame` remain unproven.

### Adapter implementation constraints

- Exact-build gate: bundle `com.mojang.minecraftpe`, version `1.26.71`, build `1.26.71.01`, arm64, UUID and executable SHA-256 above.
- A diagnostic accessor may only make a one-shot NULL/non-NULL observation through the known borrowed getter at a lifecycle point whose owning thread and shutdown ordering are established. Do not expose or persist the raw pointer, invoke its vtable, or pass it to WASM.
- Keep `.gameTick`, `.renderFrame`, player/world/entity reads, F3 live game data, and entity draw suppression unavailable. Do not register fake callbacks to satisfy the existing dispatcher.
- `enqueueForMainThread:` is not a verified game-thread scheduler. The `drawFrame` queue drain is not a proven Tick or safe Render hook.

### Next efficient static-analysis target

Prioritize only the missing proof chain: (1) find actual `pthread_create` callsites and resolve the start-routine pointer; (2) trace that routine to the C++ update/onTick implementation and back to its callers; (3) resolve the C++ frame path and caller chain for `startFrame/updateGraphics/endFrame`; (4) establish how the game object is published into `self+0x10` and invalidated on shutdown. Preserve raw instruction windows and xrefs. Stop broad BLR frequency scans and unrelated queue internals unless they directly close one of these proof gaps.

No build, test, CI, Cargo, XCFramework generation, IPA packaging/signing, installation, or device validation was performed. Build/test freeze remains active.
