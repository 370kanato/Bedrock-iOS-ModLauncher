# Minecraft Bedrock iOS 1.26.71 — binary evidence ledger

## Evidence source already present in the project Library

The prior feasibility report records the following analysis target:

- IPA filename: `Minecraft_PlaywithFriends!_1.26.71_14.0_ipalibrary.me.ipa`
- IPA archive SHA-256: `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`
- Bundle ID: `com.mojang.minecraftpe`
- Display version: `1.26.71`
- Minimum iOS: `14.0`
- Architecture: `arm64`
- Main executable Mach-O UUID: `2420A368-8C38-342D-BB29-73DDDF3B0D73`
- Main executable: `minecraftpe.app/minecraftpe`
- Main executable type: `MH_EXECUTE`, PIE enabled
- RPATH: `@executable_path/Frameworks`
- `LC_ENCRYPTION_INFO_64.cryptid = 0`
- `LC_CODE_SIGNATURE` present
- The report observed 3,689 exported symbols and did not find stable exported game API symbols for types such as `ScriptModuleMinecraft`, `Scripting`, `ServerInstance`, `ClientInstance`, `GameMode`, `ResourcePack`, or `BehaviorPack`.

The report explicitly describes this as static IPA analysis. It did not verify a running Minecraft process, signed installed state, or runtime hook behavior.

## Critical distinction

The SHA-256 above is the **IPA archive hash**, not the extracted `minecraftpe` executable hash and not the `__TEXT` segment hash. Do not place it in `BeModGameBuildFingerprint.executableSHA256`.

The UUID is useful evidence that can be compared against a freshly extracted executable, but UUID + app version alone is not sufficient to activate a Game Adapter.

## Required evidence still missing

- The original IPA bytes matching the archive SHA-256 above, or a newly supplied exact target IPA.
- Freshly extracted main executable SHA-256 and `__TEXT` segment hash.
- Re-parsed Mach-O UUID, load commands, sections, symbol table and export trie from those exact bytes.
- Candidate hook symbol/address evidence, instruction bytes and cross-reference proof.
- Type/layout, vtable/RTTI, ownership/lifetime and allocator evidence for every exposed object.
- Game-thread identification and a safe scheduling proof for every callback.
- Positive and negative compatibility fixtures for the exact binary.
- Runtime validation on the matching Minecraft build.

## Activation rule

`BeModGameBuildFingerprint.isComplete` remains false until an extracted executable SHA-256 is supplied. Even after that, a matching fingerprint is only the binary identity gate; it does not prove hook safety or authorize game APIs. No offsets, function signatures, object layouts or thread contracts may be inferred from the report's strings or symbol counts.

## Source provenance

This ledger was transcribed from the previously uploaded Library document `Minecraft Bedrock iOS 1.26.71 ネイティブMOD実現性分析.pdf`. The original IPA itself was not present in the Library search results available during this implementation pass.


## Updated evidence tooling

The read-only `bedrock-ipa-inspect` source now also extracts the common exported-symbol names across arm64 main-executable slices from both `LC_SYMTAB` and the dyld export trie, bounded to 100,000 names. The JSON report includes the symbol count and names. This does not recover private/non-exported symbols, prove function semantics, provide object layouts, or establish safe thread/lifetime contracts. The inspector has not been run against the target IPA during this pass.
