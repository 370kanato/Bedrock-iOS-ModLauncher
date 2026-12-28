# MOD activation configuration

The built-in ModMenu runs inside the Minecraft process. It stores the user's explicitly enabled root MOD IDs in the Minecraft app container at `Library/Application Support/BedrockIOSMods/activation.json`. The matching dependency-first load order is written atomically to `Library/Application Support/BedrockIOSMods/activation-order.txt`, which is the path read by the native Bootstrap during startup. This is an in-process preference path; a separate launcher app still cannot read or write Minecraft's private container without an explicitly configured shared App Group.

The embedded ModMenu catalog scans only direct child Framework bundles in the host app's top-level `Frameworks/` directory. A MOD is listed only when its Framework contains a valid `mod.json` at the bundle root or under `Resources/`, and the manifest ID matches the Framework's `CFBundleIdentifier`. Frameworks without a valid matching manifest are not presented as selectable MODs. The IPA packaging step must preserve this manifest resource when embedding each MOD Framework.

The JSON activation file is written atomically and has strict size/count limits, schema version checks, ID validation, duplicate rejection, and symlink rejection. Missing configuration means no MODs are selected. The activation controller validates root selections against the embedded manifest catalog, resolves required dependencies, and writes a dependency-first order. Required dependencies are included automatically; optional dependencies are included only if present in the catalog. Conflicts and version mismatches fail resolution before any native code is loaded.

The C Bootstrap reads the activation-order file during startup and loads the corresponding already-embedded Frameworks in dependency-first order. If the user selection file is absent, Bootstrap falls back to the signed IPA's embedded `BedrockIOSMods/load-order.txt`. An existing but invalid user file fails closed rather than silently enabling the IPA default.

The ModMenu switches save the next-launch selection. They do not hot-toggle code in the running game. The C API has runtime enable/disable callbacks, but live toggle behavior is not exposed by this UI. The selection file is read on the next Minecraft process launch, so users do not need to rebuild the IPA for each selection change.

The separate launcher may prepare IPA contents and sign/install a package, but it cannot directly mutate the installed Minecraft app's private activation files. The in-game ModMenu is the component that updates those files.
