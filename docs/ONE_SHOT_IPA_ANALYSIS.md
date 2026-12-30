# One-shot IPA static report (a-Shell)

Use `Tools/run_ipa_one_shot_report.py`. It refreshes only the analyzer dependencies needed for the selected mode from a pinned immutable commit.

## Fast path: pthread_create only

This is the next required investigation. It avoids the full IPA inventory and unrelated disassembly. From the Documents directory, refresh the runner once:

```sh
mkdir -p Tools
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/4c2ef569b7259c745384bf1e82fd609662628b31/Tools/run_ipa_one_shot_report.py' -o Tools/run_ipa_one_shot_report.py
python3 Tools/run_ipa_one_shot_report.py --only-pthread-create \
  "Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa" \
  --output-dir BeMod_Pthread_Create_Report
```

The focused mode downloads only `disassemble_minecraft_lifecycle.py` and `find_macho_import_callers.py`, resolves the `_pthread_create` import through Mach-O symbol stubs and the indirect-symbol table, finds direct `BL` callsites, and emits bounded caller windows plus a conservative trace of `x2` (AArch64's third pointer argument / pthread start-routine argument).

Output:
- `BeMod_Pthread_Create_Report/README_REPORT.md`: compact callsite and x2 summary.
- `pthread_create_callers.json`: bounded instruction windows and full provenance candidates.
- `report.json`: run status and analyzer hashes.
- `BeMod_Pthread_Create_Report.zip`: compact report bundle.

Only send the short `README_REPORT.md` summary first. If a callsite is found, the JSON has the instruction context needed for the next focused trace. Do not paste the full JSON into chat unless requested.

## Full inventory mode

```sh
python3 Tools/run_ipa_one_shot_report.py \
  "Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa"
```

The full mode runs:
- `inspect_minecraft_ipa.py` (IPA identity, hashes, Mach-O metadata, exports, Objective-C metadata, chained-fixups)
- known chained-slot and direct-BL reference checks
- Objective-C lifecycle disassembly and ivar-offset reference scans
- bounded function windows, indirect branch inventory, and selected stub inspection
- focused `pthread_create` caller analysis

## Analysis limits and safety

The runner and analyzers are read-only. They do not build, compile, test, run CI, sign, patch, install, or validate on-device.

The pthread helper only resolves direct `BL` calls to named symbol stubs. It can miss tail branches, wrappers, pointer-authenticated calls, or function pointers stored outside the stub table. Its x2 trace is conservative and stops when it encounters an unsupported register definition or an indirect memory slot. A callsite and x2 candidate do not prove runtime thread identity or Tick/Render safety.

The ADRP/LDR candidate at `0x105bb78b0` remains rejected as proof of a GOT reference because `x8` is overwritten at `0x105bb78b4`. The chained slot binding to `_dispatch_async` does not by itself prove a callsite or thread.

This is a focused static-analysis improvement, not a claim that binary analysis is complete.
