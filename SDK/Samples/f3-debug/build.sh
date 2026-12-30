#!/bin/sh
set -eu
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
OUT="$ROOT/dist"
PACKAGE="$OUT/package"
STAGING="$OUT/.package.tmp.$$"
mkdir -p "$OUT"
if [ -e "$PACKAGE" ] || [ -L "$PACKAGE" ]; then
  echo "Output already exists: $PACKAGE" >&2
  exit 3
fi
command -v clang >/dev/null 2>&1 || { echo "clang with wasm32 support is required" >&2; exit 2; }
cleanup() { [ ! -d "$STAGING" ] || rm -rf "$STAGING"; }
trap cleanup EXIT
mkdir "$STAGING"
mkdir "$STAGING/Modules"
clang --target=wasm32-unknown-unknown -Oz -nostdlib \
  -Wl,--no-entry \
  -Wl,--export=bemod_on_start \
  -Wl,--export=bemod_on_tick \
  -Wl,--export=bemod_on_render \
  -Wl,--export=bemod_on_stop \
  -Wl,--strip-all \
  "$ROOT/src/mod.c" -o "$STAGING/Modules/mod.wasm"
cp "$ROOT/mod.json" "$STAGING/mod.json"
mv "$STAGING" "$PACKAGE"
trap - EXIT
echo "Created F3 observer package directory: $PACKAGE"
