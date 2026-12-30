# Minecraft 1.26.71 IPA — Objective-C method decoding result (2026-12-30)

## Evidence source
- Target: `Minecraft_ Play with Friends!_1.26.71_14.0_ipalibrary.me.ipa`
- User ran the read-only inspector from source commit `28676a419731ebd09aa8440e560fb5a491568b6f` in a-Shell.
- Output file: `minecraft-evidence-objc-fixed.json`.
- This is target-binary static metadata inspection only, not a BeMod build or runtime test.

## Result
- `DocumentManager_iOS`, `GameControllerHandler_apple`, and `minecraftpeViewController` all report `method_list_status=decoded`.
- The sampled selector names are now readable:
  - DocumentManager_iOS: `loadFromContents:ofType:error:`, `data`, `setData:`.
  - GameControllerHandler_apple: `onConnectController:`, `onDisconnectController:`, `setupController:`, `processButton:withState:`, `processStick:x:y:`.
  - minecraftpeViewController: `viewDidLoad`, `pickSkinImage:`, `imagePickerController:didFinishPickingMediaWithInfo:`, `imagePickerControllerDidCancel:`, `popoverControllerDidDismissPopover:`.
- Sample Objective-C type encodings are syntactically plausible, e.g. `v24@0:8@16`, `v24@0:8i16B20`, and `v28@0:8i16f20f24`.
- Selector relative targets inside `__DATA,__objc_selrefs` are now treated as indirect pointer slots and dereferenced through the chained-fixup reader before reading the selector C string.
- The supplied output reports an empty error list (`errors=[]`).

## Interpretation and limits
- The previous garbled selector output was caused by treating selref slots as direct strings. The section-aware indirection correction is supported by the new readable results for all three sampled classes.
- This confirms successful decoding of the sampled Objective-C method metadata, not the semantic behavior of the implementations.
- Type encodings and implementation addresses do not establish complete ABI correctness, ownership/lifetime, thread affinity, runtime availability, or rollback-safe invocation.
- These app-facing classes and methods are not evidence of player/world/entity/gameplay APIs. Do not enable hooks or call internal methods on this evidence alone. Keep game-hook activation fail-closed.

## Next source/evidence-only work
- Expand bounded extraction across the remaining class records and categorize app-owned versus SDK/UIKit classes.
- Map candidate selectors, type encodings, ivars, and class ownership using complete cross-references before considering any integration seam.
- Continue searching for an official/supported Bedrock integration surface; do not infer a supported game API from names.
- Build/test/CI/Cargo/XCFramework/IPA packaging/signing/install/device validation remain frozen until all previously identified blockers are resolved under the user's conditional authorization.
