# Inspect the target Minecraft IPA from a-Shell

The original IPA does not need to be uploaded to ChatGPT. Run the repository's
read-only Python inspector on the iPhone and share only the resulting JSON
evidence report.

## Requirements

- a-Shell with Python 3 available (`python3 --version`).
- The exact target Minecraft IPA accessible in a-Shell's Files/Documents area.
- Enough free memory for the decompressed main executable (the IPA itself is
  never copied or extracted to a second on-disk file).

## Commands

Run these in a-Shell. Replace the IPA filename with the exact filename shown
in the a-Shell file browser.

```sh
cd ~/Documents
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/feature/bemod-settings-files-optimization-20261229/Tools/inspect_minecraft_ipa.py' -o inspect_minecraft_ipa.py
python3 --version
python3 inspect_minecraft_ipa.py './Minecraft.ipa' > minecraft-evidence.json
```

If the IPA is in another folder, use its full path in the final command.
The script hashes the IPA by streaming it in 1 MiB chunks, reads the app's
Info.plist, extracts the main executable in memory, selects the arm64 slice,
and reports the executable SHA-256, arm64-slice SHA-256, Mach-O UUID,
__TEXT segment SHA-256, load commands, and exported symbol names.

## Share back

Send only `minecraft-evidence.json` (or paste its contents if small). Do not
send the IPA. The report may contain many exported names; that is expected.

## Important limits

This is static binary evidence only. Exported symbols do not prove callable
semantics, private function behavior, class layouts, ownership, game-thread
requirements, or reversible hook safety. The report is a starting point for
manual binary analysis, not permission to activate a Game Adapter. No guessed
offsets or guessed signatures may be promoted to production API contracts.

If Python is unavailable, do not install random packages or run an unverified
script. Report the exact error and use a-Shell's built-in tools as a fallback.


## Follow a chained-fixup slot to its actual import

After the section-aware disassembler identifies an ADRP/LDR/BR stub and the GOT slot VA, use the exact-slot resolver. This is required before associating an import-table ordinal with that slot.

For the current investigation:

```sh
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/feature/bemod-settings-files-optimization-20261229/Tools/resolve_macho_chained_slot.py' -o resolve_macho_chained_slot.py
python3 resolve_macho_chained_slot.py './Minecraft.ipa' --segment-name __DATA_CONST --slot-va 0x111996960
```

The resolver follows the requested segment's page-start metadata and chained-pointer links. It reports a symbol only if the requested VA is actually encountered as a bind node in that chain. It currently supports arm64 `DYLD_CHAINED_PTR_64` (pointer format 2); other pointer formats fail closed. Replace the IPA path if needed.

Paste the complete JSON output. Do not infer a binding from an import ordinal looked up separately: an import table entry is not proof that a particular GOT slot uses it.


## Find direct callers of a confirmed stub

After confirming a stub's chained GOT binding, find direct `BL` instructions in `__TEXT,__text` that target that stub. For the confirmed `_dispatch_async` stub:

```sh
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/feature/bemod-settings-files-optimization-20261229/Tools/find_macho_arm64_bl_xrefs.py' -o find_macho_arm64_bl_xrefs.py
python3 find_macho_arm64_bl_xrefs.py './Minecraft.ipa' --target-va 0x10fbc1418
```

Share the complete JSON. This scanner reports only direct `BL` immediate callsites in `__TEXT,__text`; it does not find indirect calls, tail branches, data references, or identify complete caller functions. Each reported callsite must be inspected in a bounded disassembly window before drawing conclusions about queue use or threading.


## Follow the confirmed dispatch GOT slot from code references

The direct-`BL` scan for stub VA `0x10fbc1418` returned zero matches in the user's exact IPA. This does not rule out indirect dispatch calls. The next bounded scan looks for the GOT slot VA `0x111996960` being materialized by an `ADRP` followed by a 64-bit unsigned-immediate `LDR` using the same base register:

```sh
curl -L 'https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/feature/bemod-settings-files-optimization-20261229/Tools/find_macho_arm64_got_slot_refs.py' -o find_macho_arm64_got_slot_refs.py
python3 find_macho_arm64_got_slot_refs.py './Minecraft.ipa' --slot-va 0x111996960
```

Share the complete JSON. The scanner emits raw instruction windows around matching address materialization. It does not follow register copies or prove that the loaded pointer is called; interpret the output only after independent disassembly.


### GOT-reference scanner correction: preserve ADRP base liveness

The first user-run result produced one syntactic ADRP/LDR candidate at `0x105bb78b0` → `0x105bb78d0`, but inspection of the raw window shows `0x105bb78b4` is itself an LDR writing `x8`, the ADRP destination register. Therefore the later LDR does **not** use the page address created by the ADRP; the first result is a false positive and is not evidence that the GOT slot is referenced. The scanner was corrected to reject candidates when recognized intervening instructions overwrite the ADRP base. Re-download the updated script from the same URL and rerun the same command. The liveness check recognizes common instruction classes and remains conservative, not a full ARM64 dataflow analysis.
