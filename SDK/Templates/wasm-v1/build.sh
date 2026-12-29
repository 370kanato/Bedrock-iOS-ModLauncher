#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
OUT="$ROOT/dist"
mkdir -p "$OUT"

if ! command -v clang >/dev/null 2>&1; then
  echo "clang with wasm32-unknown-unknown support is required" >&2
  exit 2
fi

clang --target=wasm32-unknown-unknown -Oz -nostdlib \
  -Wl,--no-entry \
  -Wl,--export=bemod_on_start \
  -Wl,--export=bemod_on_stop \
  -Wl,--strip-all \
  "$ROOT/src/mod.c" -o "$OUT/mod.wasm"

echo "Created $OUT/mod.wasm"
echo "This is a WASM module only; packaging/installation into Minecraft is not implemented yet."
