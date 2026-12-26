# MOD runtime load plan

ModRuntimeLoadPlanBuilder connects the saved enabled root IDs to installed manifests, resolves required dependencies in dependency-first order, and maps each selected MOD to its already-embedded Framework URL under the host app's top-level Frameworks directory.

It deliberately refuses to load code from the writable installed-package directory in Documents. iOS native code must already be embedded and signed as part of the host app; this plan only selects among those embedded Frameworks. Missing embedded Frameworks, duplicate Framework paths, symlinks, and paths outside the host app Frameworks directory stop the plan before the C Bootstrap is called.

The resulting entries can be passed in order to BIModBootstrapLoadFramework. The Bootstrap currently performs load and enable immediately; the runtime plan does not yet implement rollback if a later MOD fails, game API hooks, or startup auto-run.

The current C Bootstrap has a fixed capacity of 32 distinct MOD Frameworks per game process. The runtime plan enforces the same limit before loading begins. Disabled Framework mappings are retained for re-enable during the same process; the app process restart resets the table.
