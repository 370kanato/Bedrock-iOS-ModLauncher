# Phase 1–4 hardening status

Branch: `work/phase-1-4-hardening-20261227`

This note distinguishes source changes from device/binary proof. No Minecraft executable was uploaded or modified during this phase.

## 1. Source hardening applied

- Startup Framework discovery now uses the explicit app bundle child `<App>.app/Frameworks`, validates that it exists as a real directory, and no longer calls `CFBundleCopyPrivateFrameworksURL` for the startup MOD scan.
- Bootstrap emits stable `os_log` event labels for constructor entry, main-queue entry, Framework symbol lookup, and MOD load/enable callbacks.
- Failed batch activation now records the original registry count, disables newly activated records in reverse order, releases only records appended by the failed transaction, clears those slots, and restores the original count.
- ABI header and design documentation agree on draft ABI 1.0. The earlier external review's claim that the header was 0.1 is stale relative to the reviewed branch.
- ABI 1.x lifecycle contract is documented: load must not publish asynchronous work; disable must unregister callbacks/hooks, stop workers, and synchronously drain in-flight callbacks before returning; unload may release state only after quiescence. The host cannot enforce this contract for untrusted native code.

## 2. Diagnostic Host

The repository already contains an iOS diagnostic host and a CI workflow that builds:
- an iOS device `BedrockBootstrap.framework`;
- a diagnostic host app embedding the Framework;
- a HelloMod Framework with the same C ABI;
- an unsigned/ad-hoc-signed diagnostic IPA artifact.

This verifies compilation and package layout in GitHub Actions only. It does not prove that the app installs or that constructor/callback events appear on a physical iPhone. The diagnostic host explicitly displays that it is not connected to Minecraft.

## 3. Minecraft Mach-O preflight

The read-only inspector now reports, per architecture slice:
- load-command table end;
- available header padding;
- whether the exact proposed insertion bytes are zero;
- the embedded code-signature byte range, if present;
- whether that signature range overlaps the proposed insertion range;
- encryption status.

The readiness decision rejects non-zero insertion bytes, insufficient padding, encrypted slices, and code-signature overlap. Fixture tests cover zero-padding rejection and signature-range overlap.

**Not completed:** the actual Minecraft `minecraftpe` binary was not available to this branch's CI. Therefore no real padding measurement, editability result, or Minecraft patch has been produced.

## 4. IPA and signing pipeline

The current CI pipeline assembles a diagnostic-only IPA and runs structural checks. It uses ad-hoc signing for structural validation, not a developer identity suitable for SideStore installation.

Not implemented or proven:
- a production signing backend;
- cryptographic verification of CodeDirectory page hashes, CMS signature, certificate chain, and provisioning entitlements;
- generation of a modified Minecraft IPA;
- SideStore acceptance or Minecraft launch.

No private key, P12, provisioning profile, Apple ID password, or signing backup is requested or stored. A production-signed IPA cannot be honestly marked complete without a legitimate signing path and device verification.

## Current gate

Source hardening and CI validation are actionable here. The remaining external inputs are (a) a small report from the actual Minecraft executable's read-only preflight, and (b) a legitimate signing/install test path. Until those exist, do not patch or replace the user's working Minecraft app.
