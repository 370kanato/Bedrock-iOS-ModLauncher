# ModMenu design (future target)

## Goal

Provide a clear UI for discovering installed native MODs, reviewing metadata and compatibility, resolving dependencies/conflicts, and choosing which MODs are included in the next Minecraft launch package.

The long-term target may include an in-game overlay, but that is a separate integration milestone and must not be represented as available today.

## Two distinct surfaces

### 1. Launcher-side MOD manager (first UI milestone)

- Installed MOD list: display name, ID, version, package validation state, and compatibility status.
- Detail view: description, dependencies, conflicts, permissions/capabilities, and validation warnings.
- Enable/disable selection backed by `ModActivationStore`.
- Dependency-first resolution backed by `ModDependencyResolver`.
- Clear errors for missing dependencies, version mismatch, duplicate IDs, conflicts, invalid signatures, and unsupported architectures.
- Export the selected dependency-resolved order to `BedrockIOSMods/load-order.txt` as part of a separately signed IPA build.
- Never silently claim that a selected MOD is active in the currently installed Minecraft app.

### 2. In-game MOD menu (later milestone)

Potential features:
- Show loaded MODs and their runtime states.
- Show per-MOD diagnostics and recent log messages.
- Request safe disable/re-enable where the MOD lifecycle supports it.
- Expose settings only through an explicit, versioned MOD settings contract.

This requires a proven Minecraft UI/render/input integration point and a safe game-thread dispatch model. No such stable Minecraft API or overlay hook has been established. Do not inject UI by guessing private symbols or offsets.

## Activation semantics and current limitation

The present Bootstrap reads `BedrockIOSMods/load-order.txt` from the signed app bundle at startup. The launcher's `ModActivationStore` lives in the launcher's own sandbox and cannot directly change the already installed Minecraft app's bundle resources.

Therefore, today a selection change means:
1. Update the launcher's activation configuration.
2. Resolve required dependencies and conflicts.
3. Build a new Minecraft IPA containing the selected Frameworks and load-order file.
4. Re-sign the nested code and host app with a compatible signing identity.
5. Install the rebuilt app.

It is not a live in-game toggle. Runtime disable/re-enable callbacks exist in the draft Bootstrap source, but there is no established in-game control path and they have not been exercised on device.

## Delivery order

1. Prove Bootstrap constructor and HelloMod callbacks on device.
2. Stabilize manifest, compatibility, dependency, conflict, and package validation.
3. Implement the launcher-side MOD manager UI.
4. Implement safe IPA assembly/signing and demonstrate that selection changes survive reinstall.
5. Research a version-specific Minecraft UI integration contract.
6. Only then prototype an in-game ModMenu, with a fallback that never blocks Minecraft startup.

## Non-goals

- Do not confuse Bedrock add-ons (`.mcpack` / `.mcaddon`) with native MOD Frameworks.
- Do not claim an in-game ModMenu exists before it is integrated and tested.
- Do not promise immediate enable/disable when the current activation model requires IPA rebuild and reinstall.
