# Incremental implementation and verification plan

Updated: 2027-01-01
Branch: `rebuild/bedrock-mod-runtime-v3`

## User decisions

- The user already has the Minecraft IPA. Plan each completed integration slice against that locally held IPA; do not assume the assistant can access the IPA bytes.
- Work in small, independently verifiable increments. Do not batch unrelated features and defer all validation until the end.
- After each slice passes its focused checks, integrate that slice into the Minecraft IPA and perform an install/launch check before starting the next slice, where the current toolchain and device workflow permit it.
- Keep a clear distinction between source changes, successful local/unit tests, IPA structural inspection, installed-app launch, in-game UI visibility, and actual game-feature behavior.
- Record every meaningful design decision, implementation, test result, failure, unresolved blocker, and next step in this repository's docs. Never mark a step complete without evidence.
- Do not spend GitHub Actions runs as routine validation; follow the existing repository policy and obtain user approval before any exceptional workflow use.

## Incremental delivery gates

Every slice follows this exact loop:

1. **Inspect**: read the relevant source, tests, package manifest, and prior notes; identify the smallest coherent change and its dependencies.
2. **Implement**: change only that slice. Avoid unrelated refactors.
3. **Focused verification**: run the narrowest relevant tests/build available. Record exact commands, exit status, and limitations. If it fails, stop and isolate the cause before adding more changes.
4. **Integrate**: prepare the IPA integration delta for this slice only. Check bundle layout, load order, signing constraints, and rollback path.
5. **Device gate**: install/launch the resulting IPA and verify the expected visible behavior. A successful build or archive inspection is not a device launch. A successful launch is not proof that a MOD feature works.
6. **Record and freeze**: update this log with evidence and mark the slice accepted only after its stated acceptance criteria pass. Keep a known-good artifact/commit as the rollback point.
7. Only then begin the next slice.

If device-side integration cannot be performed at a particular point, do not silently skip the gate or claim completion. Record the exact missing action/tooling and keep the next dependent slice blocked unless the user explicitly chooses otherwise.

## Planned slices

The order is intentionally incremental; detailed sequencing may be adjusted only after recording the reason.

1. **Baseline and package contract** — inspect current v3 code and reconcile existing package-format work; define one unified BeMod package contract with distinct payload kinds rather than pretending all MOD types share one runtime.
2. **Package import and storage** — Files handoff/import, safe validation, install/list/remove, duplicate and rollback behavior.
3. **In-game entry point and MOD manager UI** — integrate the smallest visible UI slice into Minecraft; verify launch and screen appearance before adding controls.
4. **MOD state and lifecycle** — enable/disable and dependency handling, with explicit distinction between next-launch activation and live runtime control.
5. **Shared host API and first sample MOD** — define only APIs that have a real, tested game adapter; prove one observable in-game effect.
6. **F3-like diagnostics** — first build a telemetry adapter with verified live game values, then render the overlay. Never substitute fabricated or process-local counters for game telemetry.
7. **Bedrock data/resource pack adapters** — support formats only where Minecraft's actual import/activation mechanism is proven.
8. **Rendering extension / Entity Culling feasibility** — investigate renderer access and version-specific hooks separately; do not promise support before a proof of concept.
9. **Java compatibility work** — treat each Java mod as an individual compatibility project. Do not equate package import with Java bytecode/JVM compatibility.
10. **Simple Voice Chat compatibility client** — deferred until the common package, UI, network/game adapter, and audio foundation exist. Target protocol interoperability, not loading the Java .jar directly into the iOS Bedrock process.

## Simple Voice Chat technical note

Simple Voice Chat is a Java Edition client/server mod ecosystem, not a standalone client-only voice service. Its published project information says the client mod and matching server mod/plugin are both required, uses UDP (default port 24454), and includes audio features such as Opus and encrypted voice transport. The official project FAQ says it does not work with Bedrock Edition as-is.

Therefore:
- Directly loading the Java client .jar into Minecraft Bedrock iOS is not the proposed route.
- A future BeMod-native client that interoperates with a compatible Simple Voice Chat server protocol is a plausible research target, but is **not yet proven**.
- It would require protocol/version analysis, UDP transport, authentication/handshake and encryption compatibility, Opus encode/decode, iOS microphone permission and audio session handling, spatial/player identity mapping, and server-side support.
- Bedrock/Realms server limitations and server plugin availability must be checked for the user's intended multiplayer environment.
- First milestone should be a standalone protocol compatibility proof against a test server, not immediate Minecraft UI integration.
- Respect upstream licensing and do not copy proprietary or restricted implementation code.

References:
- https://github.com/Simple-Voice-Chat/Simple-Voice-Mod
- https://modrepo.de/minecraft/voicechat/faq
- https://www.curseforge.com/minecraft/mc-mods/simple-voice-chat

## Per-slice record template

For each completed or attempted slice, append:

- Date / branch / commit:
- Scope:
- Files changed:
- Design decision:
- Focused commands and results:
- IPA integration result:
- Device install/launch result:
- In-game behavior observed:
- Known limitations / blockers:
- Rollback point:
- Next single slice:

## Current status (2027-01-01)

- New rebuild branch: `rebuild/bedrock-mod-runtime-v3`.
- No implementation slice has yet been accepted under this incremental plan.
- The repository already contains substantial earlier native-loader, package-inspection, IPA-inspection, and UI source work. Those checkboxes/source files are not proof that they build, integrate, launch, or execute in Minecraft; re-audit the current branch and run focused verification slice by slice.
- The user's Minecraft IPA is available on the user's side; its bytes have not been supplied to this repository session.
- Simple Voice Chat is a deferred compatibility research item, not a current implementation commitment or a claim of compatibility.
