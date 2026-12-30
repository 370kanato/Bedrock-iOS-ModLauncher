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
signature `() -> ()`. Its default manifest declares only `bemod.logging@1.0.0`.
The optional `bemod_on_tick` and `bemod_on_render` exports are invoked only when
a verified game adapter supplies those events; missing exports are harmless.

## Mock Host

Run `python3 mock-host/mock_host.py --self-test` from this directory.
The Mock Host simulates declared imports, per-call permission checks (including
revocation), and aggregate host-call budgets. It does not execute Wasm and is
not connected to the iOS runtime.

## Runtime and packaging limitations

- ABI v3 admits bounded `bemod.log` and a read-only `bemod.game_snapshot(ptr, capacity) -> i32` import. The latter requires `bemod.game.snapshot@1.0.0` and the explicit `permission.game.snapshot.read` grant.
- The host copies player/world/entity snapshots into a bounded JSON buffer before optional Tick/Render exports. No raw engine pointers or mutation APIs are exposed.
- The Swift host composition, Mod Menu lifecycle, package activation, and runtime link flags are implemented. A Wasmi 2.0.6 Cargo.lock seed is checked in but still needs `cargo build --locked` verification. The iOS/simulator XCFramework is not generated, so the native binary link has not been produced or validated.
- No concrete Minecraft adapter is registered. The snapshot API returns empty/missing fields until exact-build Tick/Render and player/world/entity read hooks are implemented and evidence-verified.
- .bedatapack files remain data-only and are not applied to Minecraft.
- The Game Adapter remains disabled until exact Minecraft binary, symbol,
  layout, and thread-safety evidence is supplied and reviewed.


## Optional read-only game snapshot API

A MOD that needs game state must add this API and permission to its manifest (and the user must grant it):

```json
{
  "apiRequirements": [
    { "id": "bemod.logging", "version": "1.0.0", "optional": true },
    { "id": "bemod.game.snapshot", "version": "1.0.0", "optional": false }
  ],
  "permissions": [
    {
      "id": "permission.game.snapshot.read",
      "reason": "Read copied player, world, and nearby entity state for an in-game debug overlay."
    }
  ]
}
```

C import declaration:

```c
__attribute__((import_module("bemod"), import_name("game_snapshot")))
extern int32_t bemod_game_snapshot(uint8_t *destination, int32_t capacity);

__attribute__((export_name("bemod_on_tick")))
void bemod_on_tick(void) {
    uint8_t snapshot[65536];
    int32_t length = bemod_game_snapshot(snapshot, (int32_t)sizeof(snapshot));
    if (length > 0) {
        /* Parse the UTF-8 JSON snapshot; do not retain pointers into guest memory. */
    }
}
```

The JSON envelope contains `schemaVersion`, `event`, optional `tick`/`render` contexts, optional copied `player`/`world` snapshots, and a bounded `entities` array. The exact fields available depend on the active adapter capabilities. This API is defined in ABI v3, but real Minecraft values remain unavailable until the adapter hooks are implemented.
