# MOD activation configuration

The launcher stores only the user's explicitly enabled root MOD IDs in Documents/BedrockIOSMods/config.json. Missing configuration means no MODs are selected. The JSON file is written atomically and has a strict size/count limit, schema version, ID validation, duplicate rejection, and symlink rejection.

At launch, ModActivationStore.resolveEnabledMods combines the saved selection with the installed manifest catalog and uses ModDependencyResolver to produce dependency-first load order. Required dependencies are automatically included; optional dependencies are included only if present in the catalog. Conflicts and version mismatches fail resolution before any native code is loaded.

This configuration controls which already-installed, already-embedded Frameworks the Bootstrap should load. It does not install or remove executable code from the read-only app bundle. Installing/removing a native MOD still requires rebuilding and re-signing the IPA.
