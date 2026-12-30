# F3 Snapshot Observer sample

This sample demonstrates the current event/snapshot API contract, not a complete Java F3 overlay.

- Requires bemod.game.events@1.0.0 to receive host-dispatched Tick and render-frame notifications.
- Requires bemod.game.snapshot@1.0.0 and permission.game.snapshot.read to read copied JSON snapshots.
- Exports bemod_on_tick and bemod_on_render. Both execute on BeMod's bounded serial worker queue; the render callback is a frame observer, not a drawing hook.
- The sample logs the JSON snapshot. It never receives raw Minecraft pointers or C++ objects.

Replace the Minecraft version placeholder, then run bemod-package build ., bemod-package pack dist/package dist/F3Observer.bemod, and bemod-package inspect dist/F3Observer.bemod.

The target Minecraft 1.26.71.01 exact-build Game Adapter and actual Tick/Render hooks are not yet implemented or registered. Until that exact-build adapter is verified, the MOD will not receive real game callbacks. In the MOD manifest, use the compatibility short version `1.26.71`; exact-build support is separately pinned by executable UUID and SHA-256. A host-owned F3 Debug page is built separately in Settings and consumes the same telemetry sink.
