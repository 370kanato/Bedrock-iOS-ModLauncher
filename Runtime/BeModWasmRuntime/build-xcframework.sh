#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$ROOT/../.." && pwd)"
OUT="$ROOT/dist"
BUILD="$ROOT/target"

cd "$ROOT"

command -v cargo >/dev/null 2>&1 || { echo "cargo is required" >&2; exit 2; }
command -v rustc >/dev/null 2>&1 || { echo "rustc is required" >&2; exit 2; }
command -v rustup >/dev/null 2>&1 || { echo "rustup is required" >&2; exit 2; }
command -v xcodebuild >/dev/null 2>&1 || { echo "xcodebuild is required" >&2; exit 2; }

XCFRAMEWORK="$OUT/BeModWasmRuntime.xcframework"
if [ -e "$XCFRAMEWORK" ] || [ -L "$XCFRAMEWORK" ]; then
  echo "Output already exists: $XCFRAMEWORK (move it aside before rebuilding)" >&2
  exit 3
fi
case "$(rustc --version)" in
  "rustc 1.86.0 "*) ;;
  *) echo "Expected Rust 1.86.0 from rust-toolchain.toml; found: $(rustc --version)" >&2; exit 5 ;;
esac
cargo metadata --no-deps --format-version 1 --manifest-path "$ROOT/Cargo.toml" >/dev/null

# Resolve dependencies once for this build using the pinned Rust toolchain. The tests and both
# Apple targets then consume this same generated lockfile via --locked.
cargo generate-lockfile --manifest-path "$ROOT/Cargo.toml"
cargo test --locked --manifest-path "$ROOT/Cargo.toml" -- --test-threads=1

for target in aarch64-apple-ios aarch64-apple-ios-sim; do
  rustup target list --installed | grep -Fx "$target" >/dev/null || {
    echo "Missing Rust target: $target" >&2
    exit 6
  }
done

cargo build --locked --release --manifest-path "$ROOT/Cargo.toml" --target aarch64-apple-ios
cargo build --locked --release --manifest-path "$ROOT/Cargo.toml" --target aarch64-apple-ios-sim

test -s "$BUILD/aarch64-apple-ios/release/libbemod_wasm_runtime.a"
test -s "$BUILD/aarch64-apple-ios-sim/release/libbemod_wasm_runtime.a"
mkdir -p "$OUT"
xcodebuild -create-xcframework \
  -library "$BUILD/aarch64-apple-ios/release/libbemod_wasm_runtime.a" \
  -headers "$ROOT/include" \
  -library "$BUILD/aarch64-apple-ios-sim/release/libbemod_wasm_runtime.a" \
  -headers "$ROOT/include" \
  -output "$XCFRAMEWORK"

test -s "$XCFRAMEWORK/Info.plist"
test -s "$XCFRAMEWORK/ios-arm64/libbemod_wasm_runtime.a"
test -s "$XCFRAMEWORK/ios-arm64-simulator/libbemod_wasm_runtime.a"
test -s "$XCFRAMEWORK/ios-arm64/Headers/bemod_wasm_runtime.h"
test -s "$XCFRAMEWORK/ios-arm64-simulator/Headers/bemod_wasm_runtime.h"
echo "Created and structurally verified $XCFRAMEWORK"
echo "The host Xcode target must still link this XCFramework and call the C ABI."
