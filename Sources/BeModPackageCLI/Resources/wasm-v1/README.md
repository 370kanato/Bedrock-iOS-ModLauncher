# Hello BeMod — WASM SDK template

This starter follows the installable v2 .bemod package layout and uses the
Wasmi runtime ABI v3.

## Requirements

- Clang with the wasm32-unknown-unknown target
- Python 3 (Mock Host simulation only)
- The BeMod package CLI built from this repository

## Build and package

1. Edit `mod.json` and replace `REPLACE_WITH_MINECRAFT_VERSION` with the
   exact Minecraft version you are targeting.
2. Run `sh build.sh`. It creates `dist/package/mod.json` and
   `dist/package/Modules/mod.wasm`.
3. Run `bemod-package pack "dist/package" "dist/hello.bemod"`.
4. Validate the result with
   `bemod-package inspect "dist/hello.bemod"`.

The C starter exports `bemod_on_start` and `bemod_on_stop`, each with
signature `() -> ()`. Its manifest declares the exact `bemod.logging` API
version `1.0.0`; the guest uses only the bounded `bemod.log(ptr, len) -> i32` import.

## Mock Host

Run `python3 mock-host/mock_host.py --self-test` from this directory.
The Mock Host simulates declared imports, per-call permission checks (including
revocation), and aggregate host-call budgets. It does not execute Wasm and is
not connected to the iOS runtime.

## Runtime and packaging limitations

- The Rust runtime ABI v3 admits bounded `bemod.log` and a permission-gated `bemod.game_snapshot` read import. The latter requires `bemod.game.snapshot@1.0.0` and `permission.game.snapshot.read`. The Mock Host simulates permission checks and revocation; it does not imply that a concrete Minecraft adapter is registered.
- The Wasmi static library has a pinned Cargo.lock seed and a manual XCFramework workflow, but the XCFramework has not been generated or linked into an IPA.
- The SDK package CLI can validate and pack v2 WASM packages, but the app does
  not yet execute them.
- The Swift guest snapshot schema includes copied player/world/entity data and optional Tick/Render contexts, but no live values are supplied until an exact-build adapter is verified and registered.
- .bedatapack files remain data-only and are not applied to Minecraft.
- The Game Adapter remains disabled until exact Minecraft binary, symbol,
  layout, and thread-safety evidence is supplied and reviewed.
