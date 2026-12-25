# Mach-O load-command patch preflight

This is a conservative, read-only check for whether an arm64 Mach-O executable appears to have enough existing header padding to add a requested load command.

## What it checks

- 64-bit arm64 MH_EXECUTE thin or universal slices.
- Load-command table bounds and alignment.
- LC_SEGMENT_64 command and section table structure.
- Earliest non-zero segment file offset or section file offset.
- Available bytes between the current load-command end and that first payload boundary.
- LC_ENCRYPTION_INFO_64 cryptid; an encrypted slice is never marked ready.

Required command size is rounded up to an 8-byte boundary. Universal binaries are considered ready only if every contained architecture slice has sufficient room.

## What a positive result does not mean

This is not an IPA patcher and does not edit bytes. It does not prove that the new load command is semantically correct, that all slices are supported by the destination device, or that segment protections, code-signature data, dyld fixups, embedded frameworks, bundle metadata, entitlements, provisioning profiles, Team IDs, or resource seals will remain valid. It does not decrypt App Store executables. Any executable change invalidates its existing code signature and requires a valid re-signing workflow.

A zero-padding or malformed result should be treated as a hard stop. A positive result is only one necessary precondition for a later, separately tested patcher.
