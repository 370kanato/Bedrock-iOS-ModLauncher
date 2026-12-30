# Deep analysis 2 findings — 2026-12-30

The uploaded report `BeMod_Deep_Analysis_2.zip` confirms six successful original passes for Minecraft 1.26.71.01. IPA SHA-256 `9a99ef6b7aa00eb98c988038715330026cb03413652ca7dfab4261014cac4654`; executable SHA-256 `a3fd046fb9eceec2efe52414d66eba75e6692304bcae0baf2ed1fcfbd0acd1f2`.

### Key static observations
- Factory function `0x10001e410` range `[0x10001e410,0x10001e628)`; loads `mCreateGame` through ivar offset storage and indirect-calls callable field at `0x10001e468` via `blr x11`. Invocation confirmed; concrete target/ABI/ownership not.
- Queue function `0x100022418` range `[0x100022418,0x1000227e4)`; called from mMainQueue accessor path. It repeatedly calls `0x107c117c0` and manipulates internal structures. Queue operation likely, but exact semantics and thread contract not proven.
- Queue init `0x10002082c` and teardown `0x100020754` are now fully bounded by function-start metadata; element cleanup calls `0x107c117c4`.
- Shutdown helper `0x103465c28` includes vtable-shaped indirect calls and pointer clearing; exact target and ownership unresolved.

### Section boundary correction
Addresses previously labelled `outside_text` (e.g. `0x10fbc1418`) are inside `__TEXT,__stubs`, not `__TEXT,__text`. Section base `0x10fbbd050`, size `0x5784`. They must be decoded as stubs and linked to chained-fixup slots before assigning imported symbols.

### Tool commits
- Stub inspector: `994bbb22138b55728ba5eeba59201f7382e2ace8`
- One-shot report integration: `83744350710f0a9ad9c21f98bd705253d6e85c0a`

Build freeze remains in force. No build/test/CI/sign/package/install/device validation was performed.
