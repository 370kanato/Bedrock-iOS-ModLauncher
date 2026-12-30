# F3 Debug sample — API consumer design

This directory records the first community-facing example target for a Java Edition-inspired Debug screen. It is intentionally not advertised as a working gameplay MOD yet.

The sample should eventually demonstrate:
- read-only game/build and player/world/entity snapshots;
- FPS and frame-time metrics with provenance;
- a configurable HUD group layout;
- capability discovery and graceful fallback when an API is unavailable.

Current blocker: the host has no verified Minecraft 1.26.71.01 Tick/Render hooks or concrete Game Adapter. Do not implement this sample against guessed offsets or display fabricated coordinates/FPS. The built-in host HUD currently has a presentation surface only; live game telemetry is not connected.

Once the adapter and stable UI/HUD API are available, this folder becomes a runnable project generated from Templates/wasm-v1 with explicit API requirements and permission review.
