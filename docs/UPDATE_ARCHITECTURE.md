# BeMod Update Architecture

Status: partially implemented. The pure SemVer and compatibility-planning core is present; release-feed verification, downloads, activation, rollback, and UI remain unimplemented.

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

Use a versioned machine-readable release manifest served over HTTPS. It should contain:
- schemaVersion, channel (stable/beta/nightly), monotonically increasing sequence, and publishedAt.
- Component identity and SemVer version (host, Bootstrap ABI, ModMenu, Minecraft adapter, SDK, or MOD ID).
- Minimum/maximum compatible host version, ABI range, API/capability requirements, and supported Minecraft build fingerprints.
- Artifact URL, byte size, SHA-256, package format, and changelog URL.
- Optional, recommended, or security-critical update classification.
- Cryptographic signature over canonical manifest bytes. Pin and rotate trusted release keys through a documented trust-root update; TLS alone is not package authenticity.

Reject unknown schema versions, invalid signatures, downgrade sequence numbers, hash/size mismatches, unsupported channels, and incompatible host/API/Minecraft versions. Never install an artifact just because its URL is listed in a feed.

## Signed manifest wire format

The current verifier uses an envelope with three fields: keyID, payloadBase64, and signatureBase64. The decoded payload bytes are the exact Ed25519 signing input; consumers must not parse and re-encode JSON before verification. The payload is UTF-8 JSON for schemaVersion 1 and contains channel, monotonic sequence, component identity/version, compatibility constraints, supported Minecraft build fingerprints, and artifact URL/size/SHA-256/format.

The trusted key ring is supplied by the host application, not by the feed. Each key is identified by a stable keyID and contains a raw 32-byte Ed25519 public key. Key rotation is a host-trust update: ship the next key in a trusted host release, overlap old and new keys during the migration window, then revoke the old key in a later trusted host release. A feed cannot authorize its own signing key.

The verifier rejects unknown keys, invalid signatures, unsupported schema/channel, malformed identifiers or versions, non-HTTPS artifact URLs, invalid digest/size/format metadata, and sequence rollback. The verifier does not download or activate artifacts. A successful result only authenticates metadata; the downloader must still enforce byte limits and compare the downloaded artifact SHA-256 with the signed digest before package inspection or activation.

## Safe update transaction

1. Check a configured HTTPS release endpoint; show current/offered versions and changelog.
2. Download to a new staging location. Never overwrite the active package.
3. Enforce archive/file/total size limits and safe-path/symlink rules before extraction.
4. Verify feed signature, package signature policy, SHA-256, manifest identity, version, ABI/API requirements, Minecraft compatibility, dependencies, conflicts, and permissions.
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

A normal iOS app cannot replace its own signed executable or embedded Frameworks from Documents. BeMod host, Bootstrap, ModMenu, and newly introduced native Frameworks therefore require a new signed IPA and user installation through the supported signing/distribution path (for example, the user's SideStore workflow). Do not promise silent self-update of the host app. The app may notify the user that a new IPA is available and guide them through a safe export/install flow, but must not bypass code signing.

## Implementation gates

- [x] Add a shared SemVer 2.0.0 parser/comparator, including prerelease precedence and build-metadata-insensitive equality.
- [x] Add pure compatibility checks for host minimum/maximum, required API version, and Minecraft build fingerprint.
- [x] Reuse the shared version engine in MOD dependency resolution.
- [x] Define a raw-payload Ed25519 signed release-manifest envelope and fail-closed verifier; add signature, tamper, unknown-key, and sequence rollback tests.
- [ ] Integrate production trust-root provisioning and key rotation into signed host releases.
- [ ] Implement HTTPS feed and bounded artifact download into staging.
- [ ] Reuse existing archive preflight, checksum, and package inspectors.
- [ ] Implement atomic activation, rollback journal, and crash-safe data migration.
- [ ] Add ModMenu update UI: check, details, download, verify, install, restart-required state, and rollback.
- [ ] Add host IPA release notification separately from in-app MOD updates.
- [ ] Test tampered feed/artifact, downgrade, interrupted download, disk-full, incompatible update, failed migration, crash during commit, rollback, and offline startup.

No update component is considered implemented until its tests and device behavior are verified.
