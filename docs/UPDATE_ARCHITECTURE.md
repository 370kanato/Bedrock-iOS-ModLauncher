# BeMod Update Architecture

Status: partially implemented. Shared SemVer and compatibility planning, signed release-manifest verification, bounded artifact download, durable package enablement, install-then-switch, manual rollback, and a persistent recovery journal are source components. The WASM coordinator is connected to host startup and Mod Menu enable/disable actions. Settings now provides Stable/Beta selection, manual signed-feed check, and optional check-on-menu-open. The IPA packager can embed an HTTPS feed endpoint and host-pinned Ed25519 public keys. No production endpoint/key is configured here; the check UI therefore fails closed until the release operator supplies them. Core can download, inspect, and install signed MOD artifacts through the update coordinator, but the Settings UI does not yet provide one-tap apply for an offered release. Host IPA/Bootstrap/ModMenu updates remain a new signed IPA installed through SideStore or another supported installer. Source changes are not built or device-tested.

## Goals

Keep the platform maintainable and let each independently updateable layer move at its own pace. An update must never silently replace a working installation with an incompatible or unverifiable package.

## Update domains

| Domain | Update path | Requires Minecraft IPA rebuild/re-sign? |
|---|---|---|
| Resource/data-only MOD payload | Package manager stages and activates a new package version | No, once the runtime supports that package kind |
| WASM MOD payload | Package manager validates a versioned package against ABI/capabilities | No, once a WASM runtime is implemented |
| Native Framework MOD already embedded in host | Replace through a newly signed host IPA | Yes |
| Bootstrap / ModMenu / native host ABI | Versioned host release delivered as a new signed IPA | Yes |
| Developer SDK / CLI / templates | Independent versioned developer-tool release | No |
| Minecraft build adapter | Ship with a compatible host release; gate by supported Minecraft build fingerprint | Normally yes |

Do not describe arbitrary native Frameworks copied into Documents as dynamically executable. iOS code signing and the current host loader require embedded, signed code.

## Release metadata

Use a versioned machine-readable release manifest served over HTTPS. It should contain schemaVersion, channel (stable/beta/nightly), monotonically increasing sequence, and publishedAt; component identity and SemVer version; minimum/maximum compatible host version, ABI/API/capability requirements, supported Minecraft build fingerprints; artifact URL, byte size, SHA-256, package format, and changelog URL; and update classification.

Reject unknown schema versions, invalid signatures, downgrade sequence numbers, hash/size mismatches, unsupported channels, and incompatible host/API/Minecraft versions. Never install an artifact just because its URL is listed in a feed.

## Signed manifest wire format

The verifier uses an envelope with keyID, payloadBase64, and signatureBase64. The decoded payload bytes are the exact Ed25519 signing input; consumers must not parse and re-encode JSON before verification. The payload is UTF-8 JSON for schemaVersion 1 and contains channel, monotonic sequence, component identity/version, compatibility constraints, supported Minecraft build fingerprints, and artifact URL/size/SHA-256/format.

The trusted key ring is supplied by the host application, not by the feed. Each key is identified by a stable keyID and contains a raw 32-byte Ed25519 public key. Key rotation is a host-trust update: ship the next key in a trusted host release, overlap old and new keys during migration, then revoke the old key in a later trusted host release. A feed cannot authorize its own signing key.

The verifier rejects unknown keys, invalid signatures, unsupported schema/channel, malformed identifiers or versions, non-HTTPS artifact URLs, invalid digest/size/format metadata, and sequence rollback. It authenticates metadata only; the artifact must still be downloaded with strict byte limits and checked against the signed SHA-256 before inspection or activation.

## Safe update transaction

1. Check a configured HTTPS release endpoint; show current/offered versions and changelog.
2. Download to a new staging location. Never overwrite the active package.
3. Enforce archive/file/total size limits and safe-path/symlink rules before extraction.
4. Verify feed signature, package SHA-256, manifest identity, version, ABI/API requirements, Minecraft compatibility, dependencies, conflicts, and permissions.
5. Present permission changes and breaking changes before activation.
6. Commit by atomic directory rename or activation-pointer change where supported. Keep the previous known-good version until the new version passes startup health checks.
7. On startup failure or health-check timeout, restore the previous activation and record a diagnostic.
8. Keep bounded rollback history and allow manual rollback. Never delete user MOD data as part of a package update.
9. Serialize updates per component and prevent concurrent update/install/remove operations from racing.

## Compatibility and migration

- Keep MOD ID immutable; use SemVer for package versions.
- Distinguish package schema, native ABI, individual API namespace versions, host app version, and Minecraft build fingerprint. They are not interchangeable.
- Require explicit migration identifiers and versioned migration steps for persistent MOD data. Back up data before migration; migrations must be restart-safe and must not run twice after a crash.
- Surface changes to required permissions, dependencies, capabilities, or data schema before activation.
- If a package is incompatible, leave the currently active version untouched and explain why.

## Offline and privacy behavior

- Installed packages remain usable offline when runtime requirements are met.
- Update checks are configurable and can be manual or scheduled when the app is foregrounded. Do not rely on iOS background execution for guaranteed checks.
- Never send world data, account credentials, or MOD data in update requests. Send only minimal release/channel/version metadata if telemetry is explicitly enabled.
- Cache the last verified feed with its signature and sequence; stale cached data may be displayed but must not be treated as a fresh security update.

## iOS distribution boundary

A normal iOS app cannot replace its own signed executable or embedded Frameworks from Documents. BeMod host, Bootstrap, ModMenu, and newly introduced native Frameworks therefore require a new signed IPA and user installation through the supported signing/distribution path (for example, the user's SideStore workflow). Do not promise silent self-update of the host app.

## Implementation gates

- [x] Bound signed manifest payload decoding to 1 MiB and reject malformed Ed25519 signature lengths (source/test added; test execution pending).
- [ ] Validate artifact staging path behavior against symlink/race cases on supported iOS filesystems; source rejects recursive creation and symlinked immediate-parent/final staging paths, with regression test source added but not executed.

- [x] Add a shared SemVer 2.0.0 parser/comparator, including prerelease precedence and build-metadata-insensitive equality.
- [x] Add pure compatibility checks for host minimum/maximum, required API version, and Minecraft build fingerprint.
- [x] Reuse the shared version engine in MOD dependency resolution.
- [x] Define a raw-payload Ed25519 signed release-manifest envelope and fail-closed verifier with tests.
- [x] Persist desired enablement for exact installable package ID/version pairs with atomic file replacement and validation tests. This is state persistence only; it does not execute packages.
- [ ] Integrate production trust-root provisioning and key rotation into signed host releases.
- [ ] Implement HTTPS release-feed retrieval and signed-envelope verification integration.
- [x] Stream signed artifacts into unique staging files with a hard byte cap, HTTPS final-response enforcement, exact size checks, and SHA-256 verification.
- [ ] Connect the downloader to the package store's inspect/install pipeline.
- [ ] Reuse existing archive preflight, checksum, and package inspectors for downloaded artifacts.
- [x] Add an install-then-switch coordinator and manual rollback helper for package enablement; retain the previous package version. ModMenu file-picker imports and Files Incoming-folder imports call the coordinator (source integration only; not yet built or device-tested).
- [x] Add a persistent update journal with pending-transaction rollback and committed-transaction cleanup recovery.
  - Journal records persist whether the exact package version existed before the transaction. Older journal records without this ownership field are treated as unknown; recovery restores prior activation but never deletes a package whose ownership cannot be proven.
  - New transactions begin with conservative ownership (preserve on recovery); the journal records transaction ownership only after the package store confirms installation. A duplicate-install race therefore cannot cause recovery to delete a package created by another installer.
  - Package-store filesystem operations are serialized across store instances within the process. The update coordinator holds the shared store lock for the complete install/activation transaction; a concurrent duplicate-install regression test covers two independent store instances. Cross-process coordination remains outside this in-process lock and is not claimed as solved.
- [ ] Implement runtime activation, startup health checks, and crash-safe data migration.
- [x] Wire journal recovery into the built-in ModMenu overlay startup path before package enablement is consumed. Recovery is exercised for transactions written by the two integrated import paths; end-to-end behavior remains unverified until build/device testing.
- [x] Display persisted package next-launch enablement state in ModMenu (read-only; package toggling and runtime activation remain unimplemented).
- [ ] Connect package enablement to the future runtime.
- [x] Add signed feed checking UI with Stable/Beta channel selection and opt-in check-on-menu-open. The endpoint and public keys are provisioned by the IPA packager; no production configuration is included by default.\n- [x] Add one-tap apply for a verified MOD release, with compatibility checks, permission fail-closed behavior, journaled install, runtime startup proof, and health-gated rollback.\n- [ ] Add permission-diff consent UI so users can explicitly approve newly requested permissions before retrying.\n- [ ] Add host IPA release notification separately from in-app MOD updates.
- [ ] Test tampered feed/artifact, downgrade, interrupted download, disk-full, incompatible update, failed migration, crash during commit, rollback, and offline startup.

No update component is considered complete until its tests and device behavior are verified.


## Cancellation and workflow supply-chain notes

- Artifact download cancellation is propagated as cancellation rather than reported as a generic transport failure; incomplete staging files remain covered by deferred cleanup. Source-only correction; cancellation behavior still needs automated and device validation.
- Both repository workflows now pin their direct checkout and artifact-upload actions to full commit SHAs. A format-only audit classified all direct references as SHA-pinned; it does not validate upstream commit provenance or transitive action dependencies.


- Signed-envelope decoding now bounds both the payload Base64 input (1 MiB decoded payload ceiling) and signature Base64 input (maximum encoding length for a 64-byte Ed25519 signature) before decoding. Oversized signature regression test source added; no test execution or compiler validation has occurred.


## Release verifier negative-test precision (2026-12-29)

- Tightened the malformed Ed25519 signature test to assert the exact `invalidSignature` diagnostic.
- Updated the unknown-key test to use a correctly sized 64-byte signature so it reaches and actually covers the unknown-key validation branch rather than failing earlier on signature length.
- Test source only; no test or compiler execution. Foundation freeze gates remain open.


## Signed release-feed transport foundation (2026-12-29)

- Added `BeModReleaseFeedClient`: HTTPS-only endpoint validation, credential/fragment rejection, 30-second request timeout, JSON Accept header, 2 MiB streaming response cap, final-response HTTPS/same-origin enforcement, and delegation to the existing Ed25519 signed-envelope verifier.
- Preserves verifier diagnostics and cooperative cancellation rather than collapsing them into transport errors.
- Added source-level tests for endpoint validation, cross-origin/downgrade/port redirect rejection, and the envelope byte cap. Tests are not executed.
- Added the new feed client to the explicit manual BedrockModCore Framework source list.
- The packager now provisions a configured HTTPS feed URL and host-pinned Ed25519 public-key ring into the main app Info.plist. Settings exposes Stable/Beta selection, manual signed-feed checks, and opt-in checks when opening Mod Menu. The updater refuses to run without a valid endpoint and pinned keys. One-tap application of an offered MOD update, feed caching, and production release infrastructure remain pending.


## Redirect handling hardening (2026-12-29)

- Default release-feed and artifact-download clients now create an ephemeral URLSession with a redirect delegate that rejects cross-origin, port-changing, and HTTPS-downgrade redirects before the redirected request is sent.
- The existing post-response origin check remains as defense in depth. A caller-supplied URLSession is a custom transport and must enforce the same redirect policy; the default production path is protected.
- Artifact URLs containing embedded credentials or fragments are rejected before download. Source regression coverage was added for credential-bearing artifact URLs; tests remain unexecuted.
- This does not complete trust-root provisioning/rotation/revocation, release channel configuration, update UI, install/activation integration, or post-update health/rollback verification.


## Update UI and host trust provisioning (2026-12-30)

- Added Settings channel selection (`stable` / `beta`), manual check, and opt-in check-on-menu-open. No background task is promised; iOS does not guarantee arbitrary background execution.
- Added IPA packager arguments `--release-feed-url https://...` and repeatable `--release-public-key KEY_ID=BASE64`. The packager validates HTTPS origin shape, key IDs, Base64 encoding, and exact 32-byte Ed25519 public-key length, then writes `BeModReleaseFeedURL` and `BeModReleasePublicKeys` to the app Info.plist. It strips stale values if no new configuration is provided.
- ModMenu reads trust roots only from the host Info.plist and uses the persistent trust store to verify the signed feed without committing the anti-replay sequence during a read-only check. The UI reports the signed component/version/channel/sequence and whether the configured Minecraft version appears in the release compatibility list.
- The UI now exposes a signed MOD update action. It downloads and verifies the artifact, checks compatibility and already-granted permissions, installs through the journaled transaction, starts the candidate runtime, and records host/package/runtime/trust health checks. Any failed health check restores the previous activation and restarts the previous MOD where possible. New permissions are not silently granted; if the update requests a new permission, it fails closed and reports the missing grant. Permission-diff consent UI remains a follow-up. Host IPA replacement is never self-applied: the user installs a new signed IPA through SideStore or an equivalent authorized installer.


## One-tap MOD update path (2026-12-30)

- Settings now has a separate `Download and install signed MOD update` action. It only applies `.bemod` releases in the `mod.<id>` component namespace. Host IPA artifacts are identified and directed to SideStore instead of attempting in-app replacement.
- Before applying, the host must have an active WASM composition, configured HTTPS feed, host-pinned Ed25519 keys, explicit BeMod host/API versions, and exact Minecraft version metadata.
- The update coordinator verifies signed metadata, compatibility, artifact size/hash, package manifest identity, package target, and existing durable permission grants. Newly requested permissions are denied until explicit consent is added; no silent grant.
- The currently running instance of the target MOD is stopped without clearing its persisted package selection. The package is installed/activated through the update journal. The host then starts the candidate via the installable WASM coordinator and checks that it is active before recording health success.
- The health proof checks host/menu availability captured before update, settings store readability, candidate package presence, runtime bridge ABI, candidate runtime activation, and release trust store readability.
- On failure, the health coordinator restores the previous activation set; the overlay then stops any candidate session and attempts to restart the restored package. If the process dies mid-transaction, host startup recovery restores the previous enabled version from the durable health record. The candidate package is left inert for diagnosis/cleanup.
- The one-tap flow is source-only and unverified. Do not treat it as operational until tests and device validation are permitted and completed.


### IPA packager update configuration

When publishing a host with update support, pass `--bemod-version 0.1.0`, `--bemod-api-version 3.0.0`, `--release-feed-url https://your-hosted-feed.example/stable.json`, and one or more `--release-public-key KEY_ID=BASE64` arguments to the IPA packager. The endpoint and public key are trust metadata, not secrets. The private signing key must remain in the release operator's secure signing environment and must never be embedded in the IPA. Use a new signed host IPA to rotate or revoke trusted keys. The example URL is illustrative and is not configured by this repository.
