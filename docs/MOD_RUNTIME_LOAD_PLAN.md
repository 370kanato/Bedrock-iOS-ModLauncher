# MOD runtime load plan

ModRuntimeLoadPlanBuilder connects the saved enabled root IDs to installed manifests, resolves required dependencies in dependency-first order, and maps each selected MOD to its already-embedded Framework URL under the host app's top-level Frameworks directory.

It deliberately refuses to load code from the writable installed-package directory in Documents. iOS native code must already be embedded and signed as part of the host app; this plan only selects among those embedded Frameworks. Missing embedded Frameworks, duplicate Framework paths, symlinks, and paths outside the host app Frameworks directory stop the plan before the C Bootstrap is called.

The resulting plan exports `bootstrapLoadOrderText`, a newline-delimited list of MOD IDs to place at `BedrockIOSMods/load-order.txt` in the target IPA before signing. The C Bootstrap constructor reads this immutable file, finds top-level Frameworks by matching CFBundleIdentifier to MOD ID, and batch-loads them in dependency-first order. If any MOD fails, the batch loader rolls back MODs activated by that batch. This startup path is source-implemented but not yet compiled on iOS or tested in Minecraft.

The current C Bootstrap has a fixed capacity of 32 distinct MOD Frameworks per game process. The runtime plan enforces the same limit before loading begins. Disabled Framework mappings are retained for re-enable during the same process; the app process restart resets the table.

The launcher and Minecraft are separate app sandboxes. The launcher stores selection in its own Documents; it cannot directly change a file in Minecraft's Documents. Therefore changing the signed load order currently requires regenerating, re-signing, and reinstalling the Minecraft IPA. Runtime disable/re-enable APIs exist, but no in-game UI or App Group sharing path is implemented.

Before a plan entry is emitted, FrameworkBundleInspector re-validates the embedded bundle's FMWK Info.plist, CFBundleIdentifier == mod.json id, arm64 MH_DYLIB install name, and exported BIModGetRegistration symbol. This prevents a caller-supplied ID-to-URL map from silently pointing at an unrelated bundle.

`embeddedFrameworkURLs` and `appFrameworksDirectory` refer to the extracted/staged app bundle inside the IPA workspace, not the installed Minecraft app. iOS sandboxing prevents the separate launcher from reading or writing Minecraft's installed app bundle directly. The launcher must assemble the target IPA in its own sandbox, then sign and install it.
