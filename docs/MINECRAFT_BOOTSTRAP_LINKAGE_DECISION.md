# Minecraft iOS Bootstrap linkage decision

Status: design/preflight only. No Minecraft executable has been modified and no Minecraft runtime load has been demonstrated.

## Current binary facts

The inspected Minecraft executable is `minecraftpe`, arm64, `MH_EXECUTE`, with an existing `LC_RPATH @executable_path/Frameworks`. The observed executable had 52 load commands and `LC_ENCRYPTION_INFO_64.cryptid = 0`. These facts are useful but do not establish that the executable has enough header padding, that its signature can be regenerated for the installed copy, or that dyld will accept a newly embedded image.

## Candidate linkage mechanism

For a user-owned, locally modified IPA, the least invasive candidate to test is an ordinary Mach-O dependency:

1. Embed `BedrockBootstrap.framework` at `Payload/minecraftpe.app/Frameworks/BedrockBootstrap.framework`.
2. Confirm its executable is arm64, has install name `@rpath/BedrockBootstrap.framework/BedrockBootstrap`, and is signed consistently with the host app by the final signing step.
3. Add one `LC_LOAD_DYLIB` (or an equivalent required-load command) to the `minecraftpe` Mach-O naming that install name. The already observed `@executable_path/Frameworks` run path is the intended resolution path.
4. Add the framework to the app bundle before signing. Re-sign the complete modified app bundle; the original code signature must not be treated as valid after any Mach-O or bundle modification.
5. Install only after the modified IPA passes structural validation and the user has a verified Minecraft-world backup.

This is a candidate to validate, not a claim that a patch will work. The preflight must confirm the exact command size fits existing header padding in every architecture slice. If it does not fit, stop; do not shift file data or improvise a binary rewrite. A positive padding result still does not validate dyld fixups, code-signature generation, entitlements, provisioning, or runtime behavior.

## Bootstrap execution timing

A dependency load makes dyld map the framework as part of process startup; its image constructor is then eligible to run. The current constructor only logs and dispatches startup work to the main queue. That avoids loading MOD bundles from inside dyld's constructor phase, but it does not mean Minecraft's engine is initialized when the queued task executes. Native game hooks must not be enabled until a build-specific, verified engine-ready signal exists.

## Required proof gates

- [ ] Inspect the actual `minecraftpe` Mach-O bytes and run the existing read-only header-padding preflight for the exact load-command size.
- [ ] Verify the Bootstrap framework install name, arm64 slice, minimum OS, and final Team ID/signature metadata.
- [ ] Demonstrate the dependency-load constructor in the separate diagnostic host on a physical iPhone.
- [ ] Produce a modified Minecraft IPA, re-sign it through a legitimate local signing workflow, and confirm dyld loads Bootstrap without crashing.
- [ ] Confirm a safe engine-ready point before exposing any game-facing API.
- [ ] Back up and restore a test world before any gameplay test.

## Explicit non-goals

- Do not use `dlopen` from a separate launcher process as a substitute for loading code inside Minecraft.
- Do not claim that SideStore grants process injection, entitlement escalation, or signature bypass.
- Do not label Script API, resource packs, or behavior packs as native C/C++ MOD execution.
- Do not ship a patcher that edits the game executable until the read-only preflight and a repeatable re-sign/install test both pass.

## Current blocker

The repository has a diagnostic IPA pipeline, but the actual Minecraft executable bytes are not present in the build workspace. The previously reported metadata is not enough to run the byte-level padding check. Therefore no patch is safe to produce yet. The next useful artifact is a small read-only Mach-O report (header, load-command table, first file-backed segment offset, encryption metadata), not the full IPA.
