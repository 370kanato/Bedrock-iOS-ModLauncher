#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$ROOT/../.." && pwd)"
LOCKFILE="$ROOT/Cargo.lock"
OUT="$ROOT/dist"
BUILD="$ROOT/target"

if [ ! -f "$LOCKFILE" ]; then
  echo "Cargo.lock is required before reproducible XCFramework packaging." >&2
  exit 4
fi
command -v cargo >/dev/null 2>&1 || { echo "cargo is required" >&2; exit 2; }
command -v xcodebuild >/dev/null 2>&1 || { echo "xcodebuild is required" >&2; exit 2; }

cargo build --locked --release --manifest-path "$ROOT/Cargo.toml" --target aarch64-apple-ios
cargo build --locked --release --manifest-path "$ROOT/Cargo.toml" --target aarch64-apple-ios-sim

mkdir -p "$OUT"
XCFRAMEWORK="$OUT/BeModWasmRuntime.xcframework"
if [ -e "$XCFRAMEWORK" ] || [ -L "$XCFRAMEWORK" ]; then
  echo "Output already exists: $XCFRAMEWORK (move it aside before rebuilding)" >&2
  exit 3
fi
xcodebuild -create-xcframework \
  -library "$BUILD/aarch64-apple-ios/release/libbemod_wasm_runtime.a" \
  -headers "$ROOT/include" \
  -library "$BUILD/aarch64-apple-ios-sim/release/libbemod_wasm_runtime.a" \
  -headers "$ROOT/include" \
  -output "$XCFRAMEWORK"

echo "Created $XCFRAMEWORK"
echo "The host Xcode target must still link this XCFramework and call the C ABI."
