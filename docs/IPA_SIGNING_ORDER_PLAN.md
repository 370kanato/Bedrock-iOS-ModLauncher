# IPA signing order plan

IPASigningPlanBuilder creates a deterministic order for a future signing backend. It sorts embedded Frameworks and dynamic libraries deepest-first, then app extensions deepest-first, and signs the containing app last. This allows each parent bundle's CodeResources seal to include the already-signed nested code.

The builder validates that all nested paths remain within the app bundle and rejects traversal and duplicate paths. It is a plan only: it does not create signatures, profiles, entitlements, or CodeResources. The actual signing backend must still prove correct Mach-O CodeDirectory generation, CMS signatures, resource seals, profile matching, Team ID consistency, and device acceptance.
