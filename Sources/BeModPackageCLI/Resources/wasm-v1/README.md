# Hello BeMod — WASM SDK template

This starter follows the installable v2 .bemod package layout and uses Wasmi runtime ABI v3.

## Requirements

- Clang with the wasm32-unknown-unknown target
- Python 3 (Mock Host simulation only)
- The BeMod package CLI built from this repository

## Build and package

1. Edit mod.json and replace REPLACE_WITH_MINECRAFT_VERSION with the Minecraft `CFBundleShortVersionString` used by MOD compatibility matching (for this target, `1.26.71`). Do not use `CFBundleVersion` such as `1.26.71.01` in `target.minecraftVersions`.
2. Run bemod-package doctor to check desktop prerequisites.
3. Run bemod-package build . (or sh build.sh). It creates dist/package/mod.json and dist/package/Modules/mod.wasm.
4. Run bemod-package test . to execute the deterministic Mock Host contract self-test.
5. Run bemod-package pack dist/package dist/hello.bemod.
6. Run bemod-package inspect dist/hello.bemod.

The C starter exports bemod_on_start and bemod_on_stop, each with signature () -> (). Its default manifest declares only bemod.logging@1.0.0. To subscribe to host events, add bemod.game.events@1.0.0 to apiRequirements and export bemod_on_tick and/or bemod_on_render with signature () -> (). These callbacks run on BeMod's bounded serial worker queue; bemod_on_render is a frame observer, not a drawing hook. To read copied player/world/entity snapshots, also declare bemod.game.snapshot@1.0.0 and request permission.game.snapshot.read.

## Mock Host

The Mock Host simulates declared imports, per-call permission checks (including revocation), and aggregate host-call budgets. It does not execute Wasm and is not connected to the iOS runtime.

## Runtime and packaging limitations

- ABI v3 admits bounded bemod.log and a read-only bemod.game_snapshot(ptr, capacity) -> i32 import. The latter requires bemod.game.snapshot@1.0.0 and permission.game.snapshot.read.
- No raw engine pointers or mutation APIs are exposed.
- CI run #201 generated the iOS/simulator WASM XCFramework and passed 10 Rust tests, but then failed during Swift package compilation before framework artifacts were uploaded. The checked-in Cargo.lock still needs to be reconciled with the lockfile regenerated during CI; no current downloadable XCFramework artifact is available.
- No concrete Minecraft adapter is registered. Snapshot values remain unavailable until exact-build Tick/Render and player/world/entity hooks are implemented and evidence-verified.
- .bedatapack files remain data-only and are not applied to Minecraft.
