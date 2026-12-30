# Hello BeMod — WASM SDK template

This starter follows the installable v2 .bemod package layout and uses the
Wasmi runtime ABI v2.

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

- The current Rust runtime ABI v2 admits only the bounded `bemod.log` diagnostic import when `bemod.logging@1.0.0` is declared and negotiated. All permission-bearing host APIs remain disabled. The Mock Host simulates a broader permission-aware contract; it does not imply those imports are available in the app.
- The Rust static library is not yet linked into the iOS app.
- The SDK package CLI can validate and pack v2 WASM packages, but the app does
  not yet execute them.
- No Minecraft player/world/entity/render APIs are exposed.
- .bedatapack files remain data-only and are not applied to Minecraft.
- The Game Adapter remains disabled until exact Minecraft binary, symbol,
  layout, and thread-safety evidence is supplied and reviewed.
