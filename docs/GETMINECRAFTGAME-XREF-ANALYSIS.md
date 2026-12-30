# getMinecraftGame static cross-reference follow-up

Target: Minecraft Bedrock iOS 1.26.71, arm64 executable.

## Confirmed static inputs

- Objective-C class: `minecraftpeViewControllerBase`
- Selector: `getMinecraftGame`
- Implementation VA: `0x10001d5dc`
- Selector-reference slot VA: `0x11212ad08`
- The accessor's runtime ivar-offset storage was mapped to `__DATA,__objc_ivar`; its on-disk signed value is 16, matching the decoded `_minecraftGame` ivar declaration (`unique_ptr<IMinecraftGame>`, offset 16).
- The exact adjacent ADRP+LDR scan returned no selector-slot references.
- The broader page scan returned 512 entries (the scanner's output cap), all only page-level candidates; no exact derived slot was found.

## New read-only cross-reference helper

`Tools/scan_arm64_selector_xrefs.py` accepts the same IPA plus the exact selector-slot and implementation VAs. It streams the executable from the IPA to a temporary file, memory-maps it, and iterates ARM64 instructions without constructing a giant Python tuple. This reduces peak RAM use substantially compared with the initial implementation; it still needs temporary storage roughly equal to the executable size and may take time on-device. Then it performs a deliberately narrow scan:
- direct B/BL destinations equal to the implementation VA;
- simple ADRP -> ADD-immediate / MOV address provenance followed by an unsigned 64-bit LDR whose effective address equals the selector-reference slot.

Run in a-Shell:

```sh
cd ~/Documents
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/main/Tools/scan_arm64_selector_xrefs.py' -o scan_arm64_selector_xrefs.py
python3 scan_arm64_selector_xrefs.py './Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa' --selector-slot 0x11212ad08 --implementation 0x10001d5dc
```

Output fields of interest:
- `exact_selector_slot_loads`
- `direct_implementation_branches`

The memory-use improvement was committed after the initial version caused concern about repeated a-Shell crashes. The earlier implementation read the full executable into a Python bytes object and expanded the entire text section into a large tuple; the current version avoids both allocations. This is a mitigation, not proof that the iOS process cannot be terminated under memory or storage pressure.

## Interpretation and safety limits

This helper is a heuristic, not a full ARM64 disassembler. It does not prove Objective-C dispatch, receiver identity, method invocation, function boundaries, control flow, object initialization/lifetime, thread affinity, or safe use of any `IMinecraftGame` method. A zero-result scan is not proof that no references exist. Do not install hooks or expose the game pointer to MODs based on this report.

## Validation discipline

The helper is source-only analysis. User-side execution against the exact IPA is still required before treating its output as target-binary evidence. No build, tests, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation is authorized while the conditional build freeze remains active.


## Latest user-run result and next pivot

The lower-memory selector/implementation scan was run successfully against the exact IPA. It reported:
- `exact_selector_slot_loads: []`
- `direct_implementation_branches: []`
- no reported errors.

This narrows only the simple patterns supported by that helper. It does not show that the selector is unused or that the getter has no callers; Objective-C runtime dispatch, indirect calls, compiler transformations, and unmodelled instruction sequences remain outside its scope.

The next investigation pivots from trying to find callers of the getter to the ownership/lifecycle path for the `_minecraftGame` ivar. The ivar-offset cell for `_minecraftGame` is statically mapped at VA `0x11212daec`, and the getter itself uses an ADRP + LDRSW sequence to read that cell. A new read-only helper, `Tools/scan_ivar_offset_xrefs.py`, scans for simple ADRP/ADD/MOV provenance followed by LDRSW from that exact cell, and captures a small window of raw instructions around each match. It streams the executable through a temporary file and mmap and does not expand the entire text section into a Python list.

Run against the same IPA:

```sh
cd ~/Documents
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/22ed4f3242fa2bc6abf0618f9858330348e9417d/Tools/scan_ivar_offset_xrefs.py' -o scan_ivar_offset_xrefs.py
python3 scan_ivar_offset_xrefs.py './Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa' --ivar-offset-storage 0x11212daec
```

Interpretation remains conservative: a hit is a read of the Objective-C ivar-offset cell, not proof that the associated object field is accessed, initialized, retained, or safe to call. Raw context must be disassembled and correlated with class methods and lifecycle. This helper has not yet been run by the user; do not treat its output as evidence until returned.


## User-run ivar-offset scan result

The user ran `Tools/scan_ivar_offset_xrefs.py` against the exact Minecraft 1.26.71 IPA with target storage VA `0x11212daec`. The scanner reported eight exact simple-pattern LDRSW references:

- `0x10001c92c`
- `0x10001d138`
- `0x10001d280`
- `0x10001d5e0` (the known `getMinecraftGame` getter)
- `0x10001e2ec`
- `0x10001e42c`
- `0x10001e87c`
- `0x10001e8c8`

The first, second, and later sites show code loading the runtime ivar offset and then using indexed memory operations nearby. This is materially better evidence that multiple code paths access the `_minecraftGame` field, but the scanner does not recover function boundaries or prove which sites are constructors, accessors, moves, cleanup, or destructors. Raw words must be decoded and mapped to Objective-C method metadata before assigning semantics. The getter site at `0x10001d5e0` is a useful calibration point.

Next action: correlate each site with the nearest preceding/following Objective-C method implementation addresses from the extracted class metadata, then disassemble bounded windows and inspect branches/call targets. Do not infer a safe hook or expose the pointer yet. The previous selector xref scan still returned zero for its narrow patterns; that does not contradict these ivar-offset reads.
