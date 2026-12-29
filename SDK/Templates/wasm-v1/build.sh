#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
OUT="$ROOT/dist"
PACKAGE="$OUT/package"
STAGING="$OUT/.package.tmp.$$"

mkdir -p "$OUT"
if [ -e "$PACKAGE" ] || [ -L "$PACKAGE" ]; then
  echo "Output already exists: $PACKAGE (move it aside before rebuilding)" >&2
  exit 3
fi
if ! command -v clang >/dev/null 2>&1; then
  echo "clang with wasm32-unknown-unknown support is required" >&2
  exit 2
fi

cleanup() {
  if [ -d "$STAGING" ]; then
    rm -rf "$STAGING"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ -e "$STAGING" ] || [ -L "$STAGING" ]; then
  echo "Temporary staging path already exists" >&2
  exit 3
fi
mkdir "$STAGING"
mkdir "$STAGING/Modules"

clang --target=wasm32-unknown-unknown -Oz -nostdlib \
  -Wl,--no-entry \
  -Wl,--export=bemod_on_start \
  -Wl,--export=bemod_on_stop \
  -Wl,--strip-all \
  "$ROOT/src/mod.c" -o "$STAGING/Modules/mod.wasm"

cp "$ROOT/mod.json" "$STAGING/mod.json"
mv "$STAGING" "$PACKAGE"
trap - EXIT HUP INT TERM

echo "Created package directory: $PACKAGE"
echo "Edit mod.json and replace REPLACE_WITH_MINECRAFT_VERSION before packing."
echo "Pack with: bemod-package pack \"$PACKAGE\" \"$OUT/hello.bemod\""
