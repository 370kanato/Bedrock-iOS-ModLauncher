# BeMod MOD Package & Runtime Architecture — Draft 0.2

状態: 実装と設計を区別したドラフト。実機検証前の機能を利用可能と表現しない。
基準: `feature/bemod-settings-files-optimization-20261229`

## 1. 最終目標

Minecraft IPAにBootstrap・標準Mod Menu・共通Host API・WASM runtimeを一度組み込み、以後は `.bemod` パッケージを追加・更新・削除できる汎用MOD環境を作る。通常のMOD追加でIPAの再構築・再署名・再インストールを不要にすることが目標。

## 2. 実行方式

- 通常の後付けMODはWASMまたはデータ専用resource package。
- WASM runtimeはIPAに事前同梱し、WASI・任意ファイル・ネットワークを初期状態で公開しない。allowlist形式のHost APIだけを公開する。
- 任意Mach-O / Framework / dylibをダウンロードして実行しない。上級ネイティブMODはIPA事前同梱・再署名の別経路。
- WASM runtimeはまだ採用・統合されていない。iOS arm64での実測、メモリ上限、fuel/命令予算、interrupt、threading、ライセンスを比較してから決める。

## 3. Installable package v2 (実装済みの静的契約)

ZIPコンテナ `.bemod` のルートに `mod.json` を置く。v2 manifestの必須項目は `schemaVersion: 2`、`id`、`name`、`version`、`target`、`runtime`。runtimeは `kind: "wasm"` と `Modules/*.wasm`、または `kind: "resources"` と `Resources`。API要求は `apiRequirements`、権限要求は `permissions`。

静的検査はmanifest・ID・semver・target・相対パス・symlink・payload・WASM magic/version headerを検査し、native/script payloadを拒否する。package treeは厳格に限定し、WASM packageはmod.jsonとmanifest記載の単一WASM moduleのみ、resource packageはmod.jsonとResources配下のdataのみを許可する。余分なroot file、未宣言のWASM module、symlink、Mach-O/ELF/PE、script payloadは拒否する。抽出済みディレクトリを再検査する際もentry数2,048、単一file 256 MiB、合計512 MiBの上限を再適用する。これはWASMを実行・検証するものではない。未知フィールドは拒否する。

## 4. Storage / package management

現在のcanonical保存先はMinecraft appのDocuments/BedrockIOSMods配下。IPA packagerはmain app Info.plistにUIFileSharingEnabled=trueとLSSupportsOpeningDocumentsInPlace=trueを設定・検査する。標準フォルダは次の通り。

- Documents/BedrockIOSMods/Packages — validated installed packages。package pathは <id>/<version>。
- Documents/BedrockIOSMods/Incoming — Filesアプリから .bemod / supported .zip を置くdrop folder。
- Documents/BedrockIOSMods/Imported — successful / duplicate archiveの保管先。
- Documents/BedrockIOSMods/State — package activationとupdate journalの永続状態。

installは一時領域へ展開・検査してから確定先へmoveし、既存versionを上書きしない。一覧表示時にもmanifestとpayloadを再検査する。削除はIDとversionを指定し、対象packageを再検査してから行う。package discovery時にIncomingを処理し、手動refreshとapp foreground復帰時にも再スキャンする。continuous filesystem watcherではない。

実装ソース: ZIP archive preflight、v2 static inspector、atomic archive installer、Documents配下のstore facade、Incoming import、Mod Menu import/remove、desired next-launch activation、journal recovery、Files変更後のactivation reconciliation。remove/deactivateとinstall/activateは同じtransaction lockで直列化する。現在のfeature branchの追加テストは未実行であり、Filesアプリ上の直接操作も実機未検証。WASM runtimeとの接続・実行は未実装。

## 5. Runtime / API

Host API capabilityはplanned/unverifiedとして管理する。core lifecycle/logging/storage/settings/events/schedulerから始め、player/world/entity/block/inventory、HUD/input、render/culling、performance、schematicの順に代表PoCで実現可能性を検証する。game-dependent APIはMinecraft build-specific adapter経由でのみ公開し、未検証buildではadvertiseしない。

## 6. 目標機能と検証ゲート

- F3: player/world snapshot + performance metrics + HUD。
- Entity Culling: safe render observation hook + frame-time / draw-call comparison。
- Fly等: game-thread dispatch + player mutation + permission + server-authority gate。
- Litematica系: `.litematic` parser、rotate/mirror/translate、材料一覧、world diff、ghost preview。parser/transformはゲームAPIから分離して先行実装。
- SDK: package template、CLI packager、manifest/schema、API docs、sample MOD、compatibility matrix。

どの機能も設計目標であり、現時点で実装済みとは限らない。

## 7. 検証済み / 未検証

実機で確認済み: Bootstrap / Mod Menu表示、およびnative HelloModのload/enable callbackログ。
未検証: v2 package storeの実機動作、WASM execution、Minecraft app-private integration、player/world/render hooks、F3、Culling、Fly、Litematica。


## 8. Current implementation evidence (2026-12-29)

The branch adds persistent Mods/Settings navigation, package enable/disable selection, host lifecycle startup/suspension for enabled WASM packages, a native-runtime availability status, and exact-build adapter API contracts. The native WASM XCFramework is still absent until generated and linked; no live Minecraft game adapter is registered. These changes are source-only and have not been compiled or executed.

See [ENGINEERING_STATUS.md](ENGINEERING_STATUS.md) for the evidence-separated status of all eight workstreams.


## Runtime foundation update (2026-12-29)

- v2 installable package permissions now validate against a known ID set. Unknown permissions are rejected. The persistent grant store is deny-by-default and separate from manifest declarations.
- The package update coordinator checks requested permissions before installing/activating; Files Incoming and file-picker paths pass the app-owned grant store. Missing grants fail closed before package files are written.
- The source UI now includes permission review/consent and Settings grant revocation, with serialized install/activate and revoke/deactivate transactions. Incoming automatic import still leaves missing-grant archives pending for explicit Import-picker consent. This is not a WASM sandbox: no engine is embedded, no host imports are exposed, and no per-call enforcement exists. Stored WASM payloads remain inert.
- A first `bemod-package inspect|validate` host CLI target uses the same package store validation pipeline and emits a JSON manifest report. It has not been built or executed.
- For engine selection and trade-offs, see [WASM Runtime Decision](WASM_RUNTIME_DECISION.md).

 
## BeMod data-only package boundary

The draft `.bedatapack` v1 format is BeMod-specific and must not be presented as Java datapack or native Bedrock add-on compatibility. Source now includes bounded ZIP inspection/extraction, strict manifest/file-set validation, SHA-256 verification, and a host CLI report. A managed data-package store and Mod Menu Files-picker import/removal path now exist; activation, a resource-type adapter, and verified Minecraft asset application remain absent. See [BEDATAPACK_FORMAT.md](BEDATAPACK_FORMAT.md).


## Data package storage status

`BeModDataPackageStore` now provides validated install/list/remove under the app-owned `Documents/BedrockIOSMods/DataPackages/<id>/<version>` hierarchy. It stages on the same managed filesystem, serializes operations, preserves already-installed versions on duplicate rejection, and cleans stale private staging directories. The Mod Menu now lists these packages separately, accepts `.bedatapack` through its Files picker, and supports removal; Settings displays the store path. Incoming-folder auto-import, activation, and the Minecraft resource adapter remain absent.


## 3.1 Package authoring CLI (source implementation)

`bemod-package inspect|validate <archive>` validates `.bemod` and `.bedatapack` archives. `bemod-package pack <package-directory> <output.bemod>` validates the source package, builds a ZIP, then validates the generated archive through the install preflight before finalizing it. Existing outputs are never overwritten. The CLI and builder have source regression tests only; they have not been compiled or run.


## Six-workstream foundation implementation contract (2026-12-30)

The concrete runtime/host ABI, per-MOD state and quarantine rules, SDK/CLI contract, updater trust and recovery transaction, .bedatapack adapter boundary, and Minecraft Game Adapter evidence gate are specified in [FOUNDATION_IMPLEMENTATION_CONTRACT.md](FOUNDATION_IMPLEMENTATION_CONTRACT.md). This contract is normative design work, not implementation evidence. All currently missing engine/adapter/health/SDK gates remain open.


## Host/runtime integration checkpoint (2026-12-30)

- `BeModHostRuntimeComposition` is the composition root for package store, activation store, permission store, isolation store, startup recovery gate, WASM manager/coordinator, and exact-build game-adapter registry.
- The built-in overlay starts enabled WASM packages after package recovery when (and only when) the native runtime is linked and the host IPA explicitly contains `BeModMinecraftVersion`. It stops sessions on background and starts them again on foreground. The explicit value is checked against the running executable fingerprint; package `target.minecraftVersions` is normalized to the fingerprint's `CFBundleShortVersionString` (for example `1.26.71`), while the full `CFBundleVersion` (for example `1.26.71.01`), UUID, and executable SHA-256 remain part of exact-build identity.
- Mod Menu now exposes installable-package next-launch enablement. Disabling a currently active package, revoking its permissions, or removing it first stops its live runtime session.
- The package coordinator validates the target against the canonical Minecraft short version (`CFBundleShortVersionString`), package payload path/type/size, manifest and module digest, supported API versions, declared permissions, and durable user grants before runtime creation. Unknown APIs fail closed.
- The Swift API registry maps every admitted API to a permission policy. ABI v3 admits `bemod.logging@1.0.0` and permission-gated `bemod.game.snapshot@1.0.0`; Rust admits only `bemod.log` and the bounded `bemod.game_snapshot` import. No file, network, or game-mutation imports exist.
- Bootstrap's native host API now returns the explicitly packaged `BeModMinecraftVersion` key through `get_game_version`; absent/invalid metadata returns NULL.
- The IPA packager accepts optional `--minecraft-version X.Y.Z[.W]`. Prefer the source IPA's `CFBundleShortVersionString` (for this target, `1.26.71`); the `CFBundleVersion` (`1.26.71.01`) may also be accepted as an identity input, but the runtime normalizes it to the short version for MOD target matching. Without the option, the packager removes the key and runtime target matching fails closed.
- `Package.swift` has `BEMOD_REQUIRE_WASM_RUNTIME=1` release guard, which refuses a host package build if the XCFramework is missing. A Wasmi 2.0.6 Cargo.lock seed is checked in but not yet Cargo-verified. The XCFramework is not currently generated; iOS/simulator linkage remains outstanding.
- `BeModGameAdapterRegistry` now defines exact-build evidence-verified activation, Tick/Render callback contracts, and copied read-only player/world/entity snapshot interfaces with generation-checked opaque handles. It contains no concrete Minecraft adapter and exposes no game capability by default. A real adapter remains blocked on verified callsites, ABI, object lifetime, and thread evidence.
- No build, test, CI, XCFramework generation, IPA packaging, signing, installation, or device validation was performed due to the user's standing freeze.


## ABI v3 game snapshot/event bridge (2026-12-30)

- The Rust runtime now defines `bemod.game_snapshot(ptr, capacity) -> i32` behind host API mask bit 2. It copies at most 64 KiB of JSON into guest memory and has a per-guest-call read/byte budget. No raw game pointer crosses the ABI.
- `bemod.game.snapshot@1.0.0` maps to `permission.game.snapshot.read`. The coordinator checks manifest declaration and durable consent before instance creation; the session rechecks the grant on every snapshot update and clears the prior snapshot when access is revoked.
- The adapter event dispatcher coalesces Tick/Render events, copies player/world/entity snapshots during the game-thread callback, serializes them off-thread, updates each authorized WASM instance, then invokes optional `bemod_on_tick` / `bemod_on_render` exports. Missing optional exports do not quarantine a MOD.
- The ABI and guest API path are implemented in source and have Rust/Swift regression tests added, but tests were not run. The actual iOS XCFramework is still missing, and no concrete Minecraft adapter exists. Therefore no live game snapshot or Tick/Render callback can occur yet.
