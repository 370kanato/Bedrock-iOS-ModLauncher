#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
OUT="$ROOT/dist"
PACKAGE="$OUT/package"
rm -rf "$PACKAGE"
mkdir -p "$PACKAGE/Modules"

if ! command -v clang >/dev/null 2>&1; then
  echo "clang with wasm32-unknown-unknown support is required" >&2
  exit 2
fi

clang --target=wasm32-unknown-unknown -Oz -nostdlib \
  -Wl,--no-entry \
  -Wl,--export=bemod_on_start \
  -Wl,--export=bemod_on_stop \
  -Wl,--strip-all \
  "$ROOT/src/mod.c" -o "$PACKAGE/Modules/mod.wasm"

cp "$ROOT/mod.json" "$PACKAGE/mod.json"

echo "Created package directory: $PACKAGE"
echo "Edit mod.json and replace REPLACE_WITH_MINECRAFT_VERSION before packing."
echo "Pack with: bemod-package pack \"$PACKAGE\" \"$OUT/hello.bemod\""
