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

`Tools/scan_arm64_selector_xrefs.py` accepts the same IPA plus the exact selector-slot and implementation VAs. It extracts the arm64 slice and `__TEXT,__text` from Mach-O metadata, then performs a deliberately narrow scan:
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

## Interpretation and safety limits

This helper is a heuristic, not a full ARM64 disassembler. It does not prove Objective-C dispatch, receiver identity, method invocation, function boundaries, control flow, object initialization/lifetime, thread affinity, or safe use of any `IMinecraftGame` method. A zero-result scan is not proof that no references exist. Do not install hooks or expose the game pointer to MODs based on this report.

## Validation discipline

The helper is source-only analysis. User-side execution against the exact IPA is still required before treating its output as target-binary evidence. No build, tests, CI, Cargo compilation, XCFramework generation, IPA packaging/signing, installation, or device validation is authorized while the conditional build freeze remains active.
