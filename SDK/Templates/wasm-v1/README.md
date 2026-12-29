# Hello BeMod — WASM project template

This is a source project for the initial BeMod Wasmi ABI v1 prototype.

## Requirements

- Clang with the wasm32-unknown-unknown target
- Python 3 (Mock Host simulation only)

## Build

Run `./build.sh`. The output is written to `dist/mod.wasm`.

The module intentionally imports nothing. It exports only
`bemod_on_start` and `bemod_on_stop`, each with signature `() -> i32`.
The current Rust runtime bridge only calls no-argument/no-result exports, so
these starter exports must be adapted to `() -> ()` before execution. This
template documents the package direction but is not yet a directly loadable
.bemod package.

## Mock Host

Run `python3 ../../MockHost/mock_host.py --self-test` from this directory.
The Mock Host simulates capability declaration, per-call permission checks,
and aggregate host-call budgets. It does not execute Wasm or Minecraft APIs.

## Current limitations

- No .bemod WASM package inspector/packer yet.
- No host imports are admitted by runtime ABI v1.
- No player/world/entity/render API is advertised.
- The Game Adapter is unavailable until an exact Minecraft binary is fingerprinted.
