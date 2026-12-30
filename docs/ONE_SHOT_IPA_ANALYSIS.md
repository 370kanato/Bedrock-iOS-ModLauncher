# One-shot IPA static report (a-Shell)

The repeated one-script-at-a-time workflow is superseded by `Tools/run_ipa_one_shot_report.py`.

From the directory containing the IPA and the downloaded tool files:

```sh
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/feature/bemod-settings-files-optimization-20261229/Tools/run_ipa_one_shot_report.py' -o run_ipa_one_shot_report.py
python3 run_ipa_one_shot_report.py "Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa"
```

The runner automatically downloads its four required analyzer dependencies from the same branch when they are missing. You only need to download this one script.

It runs:
- `inspect_minecraft_ipa.py` (IPA identity, hashes, Mach-O metadata, exports, Objective-C metadata, chained-fixups header)
- `resolve_macho_chained_slot.py` for the known `0x111996960` slot, resolving its containing segment from the inspector output
- `find_macho_arm64_bl_xrefs.py` for the known stub target `0x10fbc1418`
- `disassemble_minecraft_lifecycle.py` using the generated IPA evidence JSON

Output directory: `BeMod_IPA_OneShot_Report/`
- `report.json`: combined machine-readable report
- `ipa_inspection.json`: complete base IPA/Mach-O inspection
- `README_REPORT.md`: short interpretation and run status
- `BeMod_IPA_OneShot_Report.zip`: all report files packaged as one upload

The runner is read-only. It does not build, compile, test, run CI, sign, patch, install, or validate on-device.

Important: the ADRP/LDR candidate at `0x105bb78b0` remains explicitly rejected as proof of a GOT reference because `x8` is overwritten at `0x105bb78b4`. The existing GOT scanner has a correctness discrepancy and is intentionally not used by this runner. The chained slot binding to `_dispatch_async` does not by itself prove a callsite or thread.

This is a consolidation step, not a claim that static analysis is complete. It does not yet perform full ARM64 symbolic execution, resolve indirect `BLR/BR` call chains, prove C++ factory/store semantics, or establish a safe game hook/API.
