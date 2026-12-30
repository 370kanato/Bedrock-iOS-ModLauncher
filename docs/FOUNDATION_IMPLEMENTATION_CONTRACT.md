# BeMod Foundation Implementation Contract

Status: implementation contract and build gates; this document does not claim that the runtime, adapter, or device behavior is implemented.
Branch baseline: `feature/bemod-settings-files-optimization-20261229`
Date: 2026-12-30

This contract keeps six parallel workstreams aligned around one product outcome: a distributable iOS Minecraft Bedrock MOD platform where users can install/manage safe MODs without rebuilding the IPA for every MOD. A feature is not considered complete merely because a manifest, UI row, policy struct, or mock exists.

## 0. Non-negotiable release invariants

1. Unknown or incompatible Minecraft builds expose no game-dependent API and load no game-dependent MOD.
2. Untrusted `.bemod` code is WASM only; no WASI, native dynamic library, arbitrary executable memory, or ambient filesystem/network access.
3. Every host operation is mediated, bounded, attributed to one MOD, and authorized against the current grant at call time.
4. A MOD's failure cannot corrupt another MOD's state or leave a partially committed package/update.
5. Data-only `.bedatapack` packages are never reported as active/applied until a verified adapter transaction confirms application.
6. Package installation, update, activation, permission changes, and rollback are serialized transactions with durable recovery records.
7. Build/test/device validation must be explicitly separated from source inspection. No source-only checkpoint is called a passing build.

## 1. WASM engine ↔ Host API

### 1.1 Runtime boundary

Use the existing Wasmi 2.0.6 integration-spike decision as a candidate, not a production dependency. The first implementation must live in an isolated Rust staticlib crate. It must not add WASI. Use exact dependency pins, committed Cargo.lock, pinned Rust toolchain, and a transitive license/provenance inventory.

C ABI surface (versioned and intentionally narrow):

- `bemod_runtime_abi_version() -> u32`
- `bemod_instance_create(config_ptr, config_len, wasm_ptr, wasm_len, out_handle) -> status`
- `bemod_instance_call(handle, export_name_ptr, export_name_len, input_ptr, input_len, output_ptr, output_capacity, out_output_len, out_trap_code) -> status`
- `bemod_instance_cancel_between_calls(handle) -> status`
- `bemod_instance_destroy(handle) -> status`

The final ABI must use opaque handles only. All lengths are explicit and capped before allocation/copy. No guest pointer, Rust reference, panic, or borrowed memory view may cross the ABI. Invalid handles fail closed. Destroy is idempotent or returns a documented stable status; handle reuse must not permit stale-handle access. Rust panics are caught inside the boundary and converted to a generic internal error without crossing FFI.

### 1.2 Module admission, before instantiation

- Enforce a strict module byte cap before parsing.
- Configure a minimal explicit Wasm proposal set; disable WAT, WASI, threads, shared memory, memory64, multi-memory, reference types/GC, tail calls, and other unneeded proposals for v1.
- Apply strict parser/translation limits.
- Reject start functions; lifecycle begins only after validation.
- Require one linear memory initially; reject imported memory/table/global and non-function imports.
- Validate every import as the complete tuple `(module, name, function signature)` against a versioned immutable registry before Linker construction.
- Validate exports and required lifecycle signatures before instance creation.
- Reject duplicate/unknown imports and unsupported ABI versions with a structured admission reason.

### 1.3 Call path

Every callback must pass this sequence:

1. Resolve opaque instance handle and immutable MOD identity.
2. Confirm instance is not disabled, stopping, quarantined, or stale.
3. Validate guest pointer + length using checked arithmetic against current linear-memory bounds; validate UTF-8/encoding and schema before copying.
4. Charge per-invocation and per-MOD aggregate host call count, payload bytes, work units, and host buffer budget before performing work.
5. Resolve capability and permission mapping from the immutable host registry.
6. Re-read current persisted permission grant for every protected operation; never cache grant decisions across calls.
7. Dispatch only onto the declared execution queue. Never synchronously block/re-enter the game or UI thread.
8. Return bounded copied output and a stable status code. Record duration and resource counters.

Fuel is the deterministic guest instruction limit. It does not limit host work. The existing `BeModWasmHostCallBudget` must be wired into every callback before memory copy or host work. Swift wall-clock timers cannot safely preempt a synchronous Wasmi call; the wall-clock threshold is diagnostic/soft. Cancellation is guaranteed only between calls unless the selected engine proves a safe interrupt.

### 1.4 Required limits

- Module bytes: 16 MiB initial cap (review after representative modules).
- One memory per instance; 64 MiB default and 256 MiB hard per-instance cap.
- Global aggregate memory budget, compilation budget, active instance cap, and host-buffer budget in the Swift/Rust host; per-memory Wasmi limiter is insufficient.
- Fuel reset for each lifecycle callback; stack-height and recursion-depth limits both set.
- Bounded tables/instances and no unbounded cached stacks.
- No file/network imports in v1. Storage access must be capability-scoped virtual storage with quota and atomic writes, not raw paths.

### 1.5 Runtime admission remains disabled until

Pinned crate and lockfile exist; C ABI and panic boundary are implemented; imports are type-checked before instantiation; host calls are wired to budget and current permission checks; malformed modules/fuel/stack/memory/import/revoke/repeated-destroy tests exist; arm64 device and simulator static linking plus no-JIT behavior are proven.

## 2. Per-MOD state, failure attribution, and quarantine

### 2.1 Durable state model

Each MOD identity is `(id, packageVersion, packageDigest, runtimeABI)`. Persist:

- desired state: disabled / enabled;
- observed state: discovered / validated / awaitingConsent / ready / starting / running / stopping / failed / quarantined / incompatible;
- last transition timestamp and monotonic sequence;
- last failure class, stable code, bounded sanitized message, callback/export name, and timestamp;
- consecutive attributable failures and rolling failure window;
- quarantine reason, policy version, and explicit user-clear timestamp;
- last known-good package digest and activation transaction ID.

Do not use free-form exception text as the only failure identifier. Do not key quarantine by MOD id alone: a different package digest/version must not inherit an unrelated failure blindly. Retain a short audit history with strict size/count caps.

### 2.2 Failure classes

- packageRejected: archive/manifest/hash/path/type validation failed;
- incompatibleTarget: Minecraft build or Game Adapter contract mismatch;
- permissionDenied / permissionRevoked;
- resourceLimit: fuel, memory, stack, host budget;
- wasmTrap: unreachable, bounds, invalid conversion, bad indirect call;
- hostAPIError: bounded host service failure;
- lifecycleTimeout: soft diagnostic threshold exceeded (not proof of preemption);
- callbackRepeatedFailure: threshold crossed at a host-controlled boundary;
- hostIntegrityFailure: corrupted state/journal or internal invariant;
- processInterrupted: process ended during a marked startup/update transaction; attribution may be unknown.

### 2.3 Quarantine rules

- A Wasm trap/resource-limit violation is attributable to the current instance. Immediately stop scheduling callbacks, mark that instance failed/quarantined, revoke its ephemeral handles, and destroy it after leaving the active call.
- Host API errors are not automatically MOD faults; classify retryable service failures separately.
- Repeated callback failures use a configurable threshold and rolling window; first policy should quarantine after 3 attributable non-transient failures in 10 minutes, while deterministic resource-limit violations quarantine immediately.
- Permission revocation stops future protected calls immediately and transitions the MOD to awaitingConsent/disabled; it is not a crash.
- Quarantine is persisted atomically before another callback can be scheduled.
- User clear requires a deliberate action and revalidation of package digest, target compatibility, and permissions. Clearing quarantine does not auto-enable a MOD.
- Process-fatal native crashes cannot be caught reliably by in-process code. Native prebundled MODs remain trusted-code-only and outside the WASM sandbox. On startup interruption, use conservative safe mode and clearly label attribution unknown.

### 2.4 Required tests

State transition table tests; journal corruption; crash/relaunch at every transaction boundary; two MODs failing independently; one MOD exceeding fuel; host transient error not quarantined; permission revoke between calls; quarantine survives restart; user clear does not auto-enable; stale handle rejection; callback after destroy rejected.

## 3. SDK and CLI: actual MOD authoring

### 3.1 CLI contract

Target commands:

- `bemod init <directory> [--template wasm]`
- `bemod validate <package-directory|archive.bemod>`
- `bemod pack <package-directory> <output.bemod>`
- `bemod inspect <archive.bemod>`
- `bemod doctor` (toolchain, schema, ABI compatibility and dependency checks only; never runs untrusted MOD code)
- `bemod test <package-directory>` (runs deterministic host-contract tests in a mock host, not inside Minecraft)

Every command must have stable nonzero exit codes by error class, machine-readable `--json` output, no secret leakage, deterministic archive ordering/timestamps, and path/symlink protections. Build/pack must be reproducible given the same inputs. Existing inspect/pack commands are a base, not a complete SDK.

### 3.2 Starter project

Template contains:
- `mod.json` with schemaVersion, stable id, semver, target, runtime, API requirements and least-privilege permissions;
- `src/` with a minimal WASM module and typed host API wrappers;
- `tests/` for host contract tests;
- `README.md`, `LICENSE`, `CHANGELOG.md`;
- lockfile/toolchain metadata for reproducible compilation;
- generated `.bemod` output only under `dist/`.

Provide a minimal sample MOD that logs, reads/writes only its own quota-scoped storage, registers one event, and exposes a settings entry. It must not claim player/world/render functionality until a matching Game Adapter API is verified.

### 3.3 API and compatibility

Publish a versioned host ABI and capability registry. API requirements are negotiated before load. Optional API requirements may be absent only if the MOD declares and handles that absence. A host API must never be advertised merely because a permission ID exists. Add schema compatibility fixtures, migration policy, SDK/API reference, and an example MOD tested against the mock host.

## 4. Updates, transactions, and recovery

### 4.1 Trust model

- Configure a first-party HTTPS feed endpoint and explicit channel; do not accept arbitrary feed origins from a MOD.
- Signed envelope includes schema, channel, sequence, issuedAt, expiresAt, release digest, package digest, supported host/API/game ranges, and signing key ID.
- Verify signature over canonical bytes before trusting any field other than bounded envelope framing.
- Persist highest accepted sequence per channel to prevent replay/downgrade. Reject expired, wrong-channel, wrong-host, wrong-target, duplicate, and rollback sequence unless an explicit recovery policy authorizes it.
- Pin root keys in the app; define key rotation with overlapping old/new signatures, revocation, emergency cutoff, and recovery release. Do not ship an unchangeable single key without rotation plan.
- Feed redirects must remain same HTTPS origin and port; response size and timeouts remain bounded.

### 4.2 Update transaction

Stages: prepare -> download -> verify envelope -> verify package digest -> inspect package -> review changed permissions -> stage install -> durable journal -> activate next launch -> health check -> commit. Never overwrite the last known-good version before the new one passes validation and activation health checks.

Journal records transaction ID, MOD id, old/new digest/version, staged/final/backup paths, previous desired state, permissions snapshot, current phase, monotonic sequence, and checksums. Each phase must be idempotent and recoverable after interruption. Path fields are validated relative to an app-owned root; no absolute or traversal path is trusted from journal input.

### 4.3 Health and rollback

- Health check means Bootstrap initialized, runtime ABI matches, Game Adapter compatibility passed, built-in Mod Menu is responsive, and each MOD's startup callback completed within its deterministic fuel/resource budget.
- Keep old package until health success and journal commit.
- On failure, atomically restore previous package/state and quarantine only the attributable new package when attribution is available.
- If attribution is unknown, enter safe mode without deleting package data.
- User can inspect recovery reason and retry/rollback. Never silently loop the same failed update.
- Feed retrieval alone is not update completion; no update UI should say installed before transaction commit.

## 5. .bedatapack validation vs application adapter

### 5.1 Layer A — portable data package (no Minecraft dependency)

Keep `BeModDataPackageInspector`, archive preflight, store and CLI responsible only for:
- safe ZIP and filesystem structure;
- schema, identity, target, content-kind/path allowlist;
- exact file set, size and SHA-256;
- strict parsing/decoding of each allowed file format, with limits;
- data-only classification and package inventory.

No activation flag and no claim of in-game effect. Basic PNG/TGA/Ogg signatures are not full decoding. JSON syntax is not semantic schema validation.

### 5.2 Layer B — Minecraft-specific resource adapter

Separate protocol, e.g. `BeModResourceAdapter`, with a versioned capability descriptor:
- adapter ID/version;
- exact Minecraft build fingerprint;
- supported content kinds and asset schema versions;
- supported resource namespaces/paths;
- install/remove transaction capabilities;
- conflict policy and ownership markers;
- health check and rollback support.

Adapter stages assets in an isolated temporary root, validates Bedrock-specific JSON schemas and asset references, checks collisions with base game/other MOD packages, applies only on a supported game thread or documented resource reload boundary, and reports an application receipt containing package digest, adapter version, game fingerprint, applied asset count, and transaction ID. Removal/rollback must restore only assets owned by that package.

### 5.3 Status semantics

`stored` != `validated` != `compatible` != `staged` != `applied` != `active`.
UI may say "Applied" only with a verified receipt matching current package digest and game fingerprint. A game update invalidates compatibility and requires revalidation. No adapter means the package remains DATA ONLY.

## 6. Minecraft Game Adapter evidence gate

Do not derive offsets from version strings or guessed symbols. For each supported game build, collect:

1. exact IPA/app version and bundle identity;
2. Mach-O architecture and executable UUID / cryptographic hash;
3. binary source provenance and repeatable extraction procedure;
4. symbol/metadata evidence for every proposed API, with address provenance and confidence;
5. calling convention, argument/return layout, ownership/lifetime, nullability and thread-affinity evidence;
6. game-thread scheduling proof and safe callback lifetime;
7. reversible adapter implementation with feature flags off by default;
8. compatibility test against the exact build and a negative test against a different UUID;
9. crash-safe shutdown/reload and no stale pointer after scene/world transition;
10. measured behavior on a real device for representative read-only and mutating calls.

Each adapter manifest pins exact executable UUID/hash and host ABI. Unknown build, missing symbol, failed signature, or failed probe returns incompatible and exposes no game-dependent capabilities. No fallback to approximate offsets.

### API rollout order

1. Host-independent logging, lifecycle, storage, settings, event bus and scheduler.
2. Read-only game/build metadata and safe snapshots.
3. Player/world/entity read-only snapshots.
4. HUD/render observation hooks.
5. Controlled mutation only after game-thread and authority checks.
6. Multiplayer-affecting operations only with explicit server-authority and user consent.
7. F3 overlay, entity culling and FPS optimization only after the corresponding data/render hooks are proven and profiled.

For performance claims, record baseline and post-change frame-time distributions, CPU, memory, thermal state, draw calls where available, and battery impact on the same device/build. Do not infer FPS improvement from code inspection.

## 7. Cross-workstream build gates

### Source gate
All contracts, types, state transitions, schema fixtures, mock host and failure paths exist. No placeholder is presented as functional.

### Static gate
Review complete file lists, package targets, generated sources, Swift/Rust ABI declarations, linker settings, entitlement/Info.plist behavior, dependency licenses, and release workflow source enumeration. Check for stale API callsites and inconsistent docs.

### Test gate
Run Swift tests, Rust unit/spec tests, fuzz corpus, CLI contract tests, transaction fault injection and negative compatibility tests. Test output is preserved with commit SHA and toolchain identity.

### Platform gate
Build simulator and arm64 iOS static runtime, prove no JIT/executable-memory dependency, sign/install only after authorization, validate on target iPhone/Minecraft build, exercise Files import, permission revocation, update rollback, and quarantine recovery.

### Release gate
All gates pass on the exact release commit; signed artifact hash, provenance, SBOM/license inventory, release notes and recovery instructions are recorded. Any unresolved game-dependent capability stays disabled and is disclosed.

## 8. Current disposition

This contract does not make the current branch build-ready. The known missing foundations are still substantial: actual Wasmi bridge and dispatcher; evidence-backed Game Adapter; .bedatapack application adapter; updater trust-root provisioning and full transaction health loop; complete SDK/mock host; attributable callback quarantine. The existing source-only tests have not been executed. The build permission is conditional and therefore does not authorize build/test/CI/IPA operations until these blockers are genuinely closed and the user has been informed of the remaining validation boundary.


## 9. Implementation checkpoint (2026-12-30)

The contract is now partially represented in source, with the following exact boundary:

- Wasmi 2.0.6 Rust staticlib/C ABI source exists, but ABI v1 rejects all imports and only invokes no-argument/no-result lifecycle exports. The crate is not linked to Swift/Xcode, Cargo.lock is absent, and it has not been compiled. No downloaded MOD may be enabled in the app.
- Per-MOD persistent quarantine state exists, but no runtime dispatcher calls it yet. The store alone does not isolate an executing MOD.
- SDK v2 WASM project template, Mock Host simulator, and `bemod-package init` source exist. The Mock Host is simulation-only and no CLI or template command has been executed.
- Release key rotation/revocation, per-channel sequence persistence, and feed integration source exist. A durable post-update health gate now records required host checks and rollback-required state, but it is not wired to the update journal/installer/startup and does not itself restore the previous package. Trust state is file-backed and not yet anchored to hardware-backed/rollback-resistant storage.
- .bedatapack JSON document-envelope checks are stronger, but full Bedrock semantic validation and application remain unimplemented. DATA ONLY is still the only truthful UI status.
- IPA inspection exposes main executable SHA-256 and Mach-O UUID/build identity; the exact target Minecraft binary has not been supplied. No Game Adapter symbols, layouts, thread/lifetime proof, or reversible adapter exist.

This checkpoint does not authorize builds. No Swift/Rust compilation, tests, Cargo, CLI, Mock Host, CI, IPA packaging, signing, installation, or device validation has been performed. The conditional build authorization remains inactive until all implementation blockers are resolved and source review is complete.


## 10. Latest source integration boundary (2026-12-30)

- Rust ABI v1 now has one bounded diagnostic import `bemod.log(ptr,len)->i32` and a log polling function. The import validates guest memory before copying, limits message/call/aggregate bytes, and uses a bounded queue. Every other import is still rejected. This is not the permission-bearing Host API or general guest buffer protocol.
- Swift bridge/session source now declares the C ABI, checks ABI version, owns opaque handles, provides explicit start/stop/log draining, and routes every lifecycle invocation through the persistent per-MOD isolation store. The native implementation is behind `BEMOD_WASM_RUNTIME_LINKED`; the XCFramework is not linked and the condition is not enabled in the app.
- Per-MOD callback isolation now checks desired/observed state and records callback-attributed failures at the Swift session boundary. It remains source-only until the actual Rust library is linked into the app and invoked in Minecraft.
- Update health now has an orchestration coordinator that calls candidate activation, executes all required checks, restores the previous version on failure, and recovers pending updates before host startup. MOD package updates are connected through `installAndActivateWithHealth`. The app's real host updater and startup entry point still need to call the coordinator with concrete activate/restore primitives.
- .bedatapack now has a trusted build-specific adapter protocol, exact fingerprint gate, durable phase receipts, and rollback orchestration. No concrete Minecraft resource adapter exists; data packages remain DATA ONLY.
- A prior static-analysis report supplies the 1.26.71 IPA archive hash and main executable Mach-O UUID, but not the original IPA bytes or executable SHA-256. The evidence ledger records these facts without treating the archive hash as the executable hash. Symbol/layout/thread/lifetime/reversibility proof remains open.
- No builds, tests, CLI, Cargo, CI, IPA packaging, signing, install, or device validation have been run. Cargo.lock, transitive licenses, XCFramework linkage, full permission-bearing Host API, app startup/update wiring, concrete .bedatapack adapter, and exact Minecraft binary evidence remain release gates.


## 11. ABI v2 and release/application wiring update (2026-12-30)

- ABI v2 adds an explicit host API mask to instance creation. The Rust interpreter rejects unknown bits and admits `bemod.log` only when the Swift host has validated the exact required `bemod.logging@1.0.0` API version. This remains a single permission-free diagnostic import, not the complete Host API.
- Swift runtime session validates the host API requirement before creating the Wasmi instance, checks the exact MOD is enabled and in a ready/starting state, marks it running, and sends every guest callback through the persistent quarantine store.
- Package.swift conditionally links the generated XCFramework and enables the native bridge compile condition only after the artifact exists. Cargo.lock and the actual XCFramework are still absent.
- Signed MOD updates now have a source coordinator for feed verification, bounded download, compatibility/package/permission preflight, deferred sequence commit, health checks and rollback. App IPA/host framework installation still requires a separate authorized signing/install backend and mandatory startup recovery callsite.
- .bedatapack application receipts preserve adapter evidence and phase transitions; adapter registration requires exact fingerprint and complete evidence metadata. The concrete Minecraft resource adapter is still absent.
- The 1.26.71 target is partially identified by a prior static report, but the original IPA bytes and executable SHA-256 are missing. The evidence ledger records this gap; no symbols, offsets, layouts or thread contracts are fabricated.


## 12. Runtime manager and Mach-O evidence tooling (2026-12-30)

- `BeModWasmModRuntimeManager` owns one instance per MOD ID and requires `BeModHostStartupRecoveryGate` to complete update recovery before creating a Wasmi instance. Shutdown transitions and quarantine teardown are persisted; failed package identities are disabled.
- The recovery gate passes the full pending update record to a component-aware restore callback, remains closed if restore fails, and is tested to execute before native bridge creation. The app's actual host startup still must instantiate this gate with real package/app restoration behavior.
- IPA inspection now extracts the common arm64 main-executable exported symbols from LC_SYMTAB and the dyld export trie, bounded to 100,000 evidence symbols, and includes them in read-only JSON output. Exported symbols are not proof of safe API semantics or ABI compatibility.
- The original target IPA remains unavailable in Library; the prior static report's IPA hash and Mach-O UUID are not a substitute for executable bytes and executable SHA-256.
