# HelloMod sample

This is the first native MOD ABI conformance sample. It currently tests host logging, the per-MOD data directory, and lifecycle callbacks. It does not implement Fly, F3, HUD, entity culling, or any other Minecraft gameplay feature because those game APIs are not available in the current host contract.

See [BeMod MOD Developer Guide](../../docs/DEVELOPER_GUIDE.md) before using this as a template. The ABI is draft-only; the sample must pass the on-device lifecycle gate before the SDK contract is frozen.
