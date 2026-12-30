# BeMod SDK

The SDK is intended to let independent developers create and distribute sandboxed MODs without modifying or rebuilding the BeMod host IPA.

## Quick start

Requirements: macOS or Linux, Swift 5.9+ for the package CLI, Clang with the wasm32-unknown-unknown target, Python 3, and the BeMod package CLI.

    bemod-package doctor
    bemod-package init MyFirstMod
    cd MyFirstMod
    # Edit mod.json and replace the Minecraft version placeholder.
    bemod-package build .
    bemod-package test .
    bemod-package pack dist/package dist/MyFirstMod.bemod
    bemod-package inspect dist/MyFirstMod.bemod

The commands have deliberately distinct meanings:
- init creates a project from the versioned WASM template and refuses to overwrite an existing directory.
- build runs the project's checked-in build.sh from its own directory.
- test runs the deterministic Mock Host contract simulation. It does not execute WASM or prove game hooks.
- pack creates a validated .bemod archive.
- inspect/validate checks an existing package archive.
- doctor checks for basic desktop prerequisites.

## Package template

The current template lives at Templates/wasm-v1. The package manifest declares its Minecraft target, runtime, API requirements and permissions. The default sample only imports bemod.log.

The current host API registry includes bemod.logging@1.0.0, bemod.game.snapshot@1.0.0, and bemod.game.events@1.0.0. The event dispatcher coalesces adapter events on a serial worker and invokes opted-in exports. Snapshot reads remain separately permission-gated. The exact-build Minecraft adapter is not registered yet; live player/world/entity values and Tick/Render callbacks must not be assumed available.

## Community examples

- Samples/f3-debug: planned first-party example showing the intended Java-like debug data groups and API requirements. It is gated on a verified game adapter and live telemetry.
- Templates/wasm-v1: runnable starter for the current logging ABI.
- Samples/f3-debug: example manifest/source that opts into bemod.game.events and permission-gated bemod.game.snapshot. It logs snapshots; it is not a renderer drawing sample.

## Authoring rules

- Use WASM and data-only resources for ordinary community packages. Do not bundle Mach-O, dylib, Framework, scripts, or arbitrary native executables.
- Request only the APIs and permissions actually needed. A capability declaration does not grant permission.
- Handle missing optional APIs and unavailable game data gracefully.
- Keep callbacks bounded and non-blocking; no file/network operations from Tick/Render callbacks.
- Use only host-owned copied snapshots and generation-checked handles. Never retain or expose Minecraft pointers.
- Include a README, compatibility declaration, and useful error messages.
- Publish .bemod artifacts as GitHub Releases and list them in a signed catalogue to make them discoverable in the in-game Store.

## Current limitations

The WASM runtime XCFramework is not generated or linked. Cargo.lock is a manually seeded lockfile awaiting Cargo verification. Minecraft Tick/Render hooks, live Game Adapter, HUD telemetry, render culling, and full public API families are not complete. The SDK is being structured ahead of those implementations; its docs must not imply that planned APIs are already live.
