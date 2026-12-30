# BeMod 基板完成ゲート / Foundation Freeze Checklist

状態: **IPA化を保留し、基板完成を先行するための作業ゲート**
対象ブランチ: `feature/bemod-settings-files-optimization-20261229`

このチェックリストは、IPAを作成する前にプラットフォーム基板の契約・実装・検証を揃えるためのもの。項目を設計書に書いただけでは完了にしない。各項目はソース実装、テスト、ビルド、実機確認の証拠を分けて管理する。

## 方針

- 基板の完成ゲートを通過するまで、IPAの最終組み立て・配布を進めない。
- 既存のMinecraft起動・ModMenu表示・HelloMod診断の動作を回帰基準として保持する。
- 新しいゲームAPIを未検証のまま「利用可能」と公開しない。
- ネイティブFrameworkの追加・更新はiOS署名済みIPAが必要。リソース/データ系はruntimeが対応した後に独立更新できるようにする。
- API追加で既存MODを壊さない後方互換ルールを先に定義する。
- 自動更新は署名、ハッシュ、互換性検査、staging、rollbackを通す。失敗時に現行版を失わない。
- ユーザーは「問題をすべて解決した後ならビルドしてよい」と条件付きで承認済み。未解決のソース/設計ブロッカーが残る間はビルド/テスト/Actionsを開始せず、解消後の検証に使用する。

## 直近の自動検証記録（2026-12-29）

- 対象commit: `56258ddf0eaa972ddf649144c9a9c39045934e56`
- GitHub Actions run: [52479960806](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52479960806) — **success**
- 17工程すべて成功。Swift package tests、IPA packager syntax、Bootstrap / ModMenu / HelloMod arm64 Framework build、archive/provenance/SHA-256検査、5成果物のuploadを含む。
- これはCI上のビルド・テスト証拠であり、最新IPAの署名・インストール、HelloModの最新Frameworkでの実機lifecycle、.bemodのFiles import/update/rollback実機動作を証明しない。
- CI artifactは期限付き（Framework等は2027-01-01、統合梱包artifactは2027-01-12まで）。再利用時は同じrunの統合artifactを取得し、同梱checksumとprovenanceを照合する。
- Gate 0〜7のチェックボックスは、CI成功だけを理由に完了へ変更しない。実装・自動テスト・実機検証の証拠を各項目ごとに確認する。

## 最新検証追記（2026-12-29）

- 現在の基準点はPR #9のhead `6542c625ea74c7340e0728a9466b0924ee0911bd`。GitHub Actions run [52487093158](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52487093158) の17工程がすべて成功。
- ただし、その後に公開ABIヘッダーの重複コピーを正本 `Sources/BedrockBootstrap/include/BIModAPI.h` と同期する修正を追加した（commit `7e5501872a5a7d8bc82a12859212950cce620274`）。この最新コミットのCIは別途必要であり、完了するまで最新headをCI greenとは扱わない。
- 同期した理由: ルート `include/BIModAPI.h` がABI 0.1の古い内容で、Bootstrap実装のABI 1.1と不一致だった。二重管理のズレを解消し、ルート側を正本の互換コピーとして明記した。
- この修正はヘッダー内容の同期であり、ABI v1のfreeze承認やMinecraft gameplay APIの実装を意味しない。

## Gate 0 — 基板仕様の一元化

- [ ] ABI、manifest、package schema、API namespace、permission、Minecraft Adapter、host versionの責務を分離して定義
- [ ] 各仕様にversion、互換範囲、deprecated/removal方針を定義
- [ ] activation order上限・依存順序・重複ID・循環依存の規約を一元化
- [ ] lifecycle状態遷移と各callbackの呼び出し条件・所有権・threading・error semanticsを定義
- [ ] すべての機能に証拠段階（設計/実装/テスト/CI/実機/ゲーム内）を表示
- [ ] 既存実装と文書の不一致を解消

## Gate 1 — Native Loader / ABI

- [ ] versioned C ABIとstruct sizeによる拡張規約
- [ ] registration → load → enable → disable → unloadの状態機械
- [ ] callback失敗・依存欠落・部分初期化時のrollback
- [ ] MODごとの独立ログ、エラーコード、failure stage、診断snapshot
- [ ] main/game/render threadの境界とscheduler契約
- [ ] re-entrancy、callback順序、重複登録、unload後参照の安全性
- [ ] BootstrapとSwift bridgeのactivation contract一致
- [ ] HelloModで全lifecycleを実機検証

## Gate 2 — Core API / SDK

- [ ] API discoveryとversion negotiation
- [ ] API namespace単位の独立versionとcapability ID
- [ ] required / optional API要求と非対応時の動作
- [ ] permission declaration、user decision、runtime enforcement
- [ ] logging、MOD storage、settings、localization
- [ ] event subscribe/unsubscribeと安全なcallback lifetime
- [ ] scheduler（main/game/render thread）とcancel semantics
- [ ] public C headers、SDK version、sample MOD、migration guide
- [ ] mock hostとAPI contract tests
- [ ] 新APIを追加しても既存MOD ABIを壊さない互換性テスト

## Gate 3 — Package / Dependency / Activation

- [ ] manifest schemaのversioningと厳格なvalidation
- [ ] dependency、optional dependency、conflict、load orderの一貫した解決
- [ ] native / resource-only / data / WASM payloadの種類と実行境界を明示
- [ ] import、inspect、install、enable、disable、removeのUIと状態遷移
- [ ] package単位の権限・API要求・Minecraft互換性表示
- [ ] atomic install/switch、既知正常版保持、manual rollback
- [ ] crash recovery、disk-full、途中終了、同時操作のテスト
- [ ] package storeのdesired stateと実際のruntime stateをUIで区別

## Gate 4 — Update / Distribution

- [ ] HTTPS release feedと署名付きmetadataの取得
- [ ] trust rootのhost provision、key rotation、revocation設計
- [ ] sequence downgrade、署名、SHA-256、size、format検証
- [ ] downloaderとpackage inspector/storeの接続
- [ ] 更新前互換性・権限差分・changelogの表示
- [ ] staging → validate → atomic switch → startup health check
- [ ] health check失敗時の自動rollback
- [ ] update journalのcrash recovery
- [ ] offline利用、manual update、foreground update check
- [ ] Host IPA更新とMOD package更新を別の導線・説明にする

## Gate 5 — Minecraft Game Adapter

- [ ] Minecraft build fingerprint/version detection
- [ ] buildごとのAdapter compatibility manifest
- [ ] unsupported buildではgame-dependent capabilityをadvertiseしない
- [ ] まずread-only APIを一つずつ実証
- [ ] game-thread event/schedulerと安全なsnapshot/handle
- [ ] F3 Debugを最初の統合サンプルとして実機検証
- [ ] Entity observer、HUD、performance metricsの順に検証
- [ ] render/culling/modify APIは個別の実機証拠が揃うまで未対応扱い

## Gate 6 — Security / Reliability / Developer Experience

- [ ] manifest/package署名とchecksum policy
- [ ] permission fail-closedとユーザー向け説明
- [ ] path traversal、symlink、zip bomb、重複パス、サイズ上限
- [ ] native codeのiOS署名境界を明確化
- [ ] MOD隔離・障害時に他MODとMinecraftを巻き込まない設計
- [ ] SDK templates、CLI validate/package/inspect/test
- [ ] API reference、compatibility matrix、release notes
- [ ] 既存ユーザーデータのbackup/migration/restore
- [ ] 失敗診断をユーザーがエクスポートできる仕組み

## Gate 7 — 基板凍結判定（IPA化の開始条件）

- [ ] Gate 0〜6の必須項目を実装または明示的に対象外とし、理由を記録
- [ ] 公開ABI/APIのfreeze reviewとbreaking-change policy承認
- [ ] 全unit / contract / integration tests成功
- [ ] Framework/IPA静的検査と依存・署名検査成功
- [ ] HelloMod lifecycleを実機確認
- [ ] package import / update / rollbackを実機確認
- [ ] ModMenuで状態・互換性・権限・失敗理由を確認
- [ ] 対応Minecraft buildと未対応buildの挙動を確認
- [ ] 既存機能の回帰確認
- [ ] 最終リリース構成・provenance・checksumを固定

**Gate 7のレビューが完了するまでは、IPAを最終成果物として作成・配布しない。**

## 実装優先順位

1. Gate 0: 既存仕様とコードの監査・一元化
2. Gate 1: ABI / lifecycle / diagnostics
3. Gate 2: Core API / discovery / permissions / SDK
4. Gate 3〜4: package runtime接続と更新フロー
5. Gate 5: Minecraft Adapterと実証済みGame API
6. Gate 6: セキュリティ・開発者体験・回帰テスト
7. Gate 7: freeze review後に初めてIPA工程へ進む

## 現在の注意

このチェックリスト自体は作業基準であり、機能実装や検証の完了を意味しない。既存のFoundation / API Capability / Update Architecture文書に書かれたplanned項目を、実装済みと誤認しないこと。


## Feature branch implementation update (2026-12-29)

- 作業ブランチは feature/bemod-settings-files-optimization-20261229。既存PR #9のhead/CI結果とは別の検証単位として扱う。
- ModMenuにMods/Settings左ナビゲーションを追加。Modsはステータス概要・カード型表示・検索・import/remove/refreshを持つ。SettingsにはSystem/Light/Dark、カード密度、MOD ID表示、advanced diagnostics、remove confirmation、package rescanを実装。
- Files共有の正確なsource contractはIPA packagerがmain app Info.plistへ UIFileSharingEnabled=true と LSSupportsOpeningDocumentsInPlace=true を設定・検査すること。canonical folderはDocuments/BedrockIOSMods/{Packages,Incoming,Imported,State}。実機Files操作は未確認。
- package activation reconciliationを追加し、fresh inspectionに合格しないID/versionのdesired activationを削除する。
- install/activateとremove/deactivateを同じtransaction lockで直列化するcoordinator APIを追加し、remove callbackをそのAPIへ接続。regression test sourceを追加。
- このbranchのUI/transaction変更はsource-only。ユーザーの許可がないため、build/test/CI/IPA/sign/installは実行していない。Gate 0〜7の完了扱いにはしない。
- 8領域ごとの実装/未実装と証拠状態は ENGINEERING_STATUS.md を参照。


## Source-only pre-build audit update (2026-12-29)

- Latest source review commit before this note: `bd6b97ba6fbde7cbaa0645943252102ac161511e`.
- Added Incoming per-file failure diagnostics, bounded issue rendering, human-readable localized error descriptions, and cleanup of abandoned private install staging directories.
- Added regression test source for interrupted staging cleanup. No tests or compiler checks have been run for this update.
- Gate 0–7 remain open. No IPA build or packaging is authorized or started. Do not infer readiness from the prior CI run recorded above; that run targets an earlier commit and does not validate this branch head.


## Recovery and Settings review (2026-12-29)

- Source-reviewed journal recovery, activation reconciliation, coordinated install/remove locking, and Settings control wiring.
- Custom package/archive errors now expose human-readable diagnostics through `LocalizedError`.
- Review is static only; no concurrency tests, compiler checks, builds, Actions, IPA, or device validation were run. All freeze gates remain open pending evidence.


## Activation reconciliation race review (2026-12-29)

- Replaced stale-snapshot activation reconciliation in ModMenu with a coordinator-locked fresh package-store scan. Incoming import is deliberately excluded from the fresh scan to avoid re-entering the transaction coordinator.
- Added a regression test source for external package removal/stale activation and preservation of a pending Incoming file. Not executed.
- Abandoned private staging cleanup is restricted to directories older than 24 hours; fresh staging and unrelated hidden directories are preserved.
- No compiler/test/build/CI/IPA/device validation. Freeze gates remain open.


## Pre-build handoff blockers (2026-12-29)

- Latest implementation source head: `6545c550a073ab8a95665cae8a918d9244a7c629`.
- Static text-level re-fetch checks found balanced brace counts and no literal escaped-newline sequences in the reviewed source/test files. This is not a parser/compiler result.
- Current branch remains uncompiled and untested. Actual iPhone Files visibility/import/removal, latest embedded framework behavior, and device runtime remain unverified.
- WASM execution, stable Minecraft game APIs, trusted update-feed integration, startup health checks, and full SDK/CLI contract remain incomplete. Gates 0–7 remain open.
- Do not start build until the user explicitly authorizes the validation/build stage.


## Continued pre-build handoff audit (2026-12-29, 20:02 JST)

- Re-reviewed current ModMenu scan/import/remove state sequencing, overlay recovery entry, transaction coordinator, journal read/write/recovery paths, and the update/API/foundation documents.
- Source review only: foreground rescan resets the one-shot load guard; in-flight scan requests are queued; import/remove completion performs a post-operation refresh. This is not proof of concurrency correctness.
- Source review only: coordinator call paths serialize install/activate, remove/deactivate, fresh activation reconciliation, and journal recovery with the package-store lock. Incoming import lock ordering was checked in the reviewed paths.
- API capability registry and platform foundation remain candidate/design documents. Game API, WASM execution, trusted feed integration, startup health checks, SDK/CLI, and target-device Files workflow remain incomplete or unverified.
- No additional source change was justified by this pass. Do not mark any freeze gate complete based on static review.
- No compiler, tests, CI, build, IPA, signing, install, or device validation was run. Build/test authorization remains withheld.


## Release-input hardening review (2026-12-29)

- Artifact downloader staging-directory creation now avoids recursive directory creation and rejects a missing/unsafe immediate parent or a symlink/non-directory staging path.
- Signed manifest verification now caps payload size at 1 MiB before and after Base64 decoding and rejects Ed25519 signatures that are not exactly 64 bytes. Regression test source was added for both cases.
- These changes are uncompiled and untested. No freeze gate is complete based on this source-only change. Full staging path race review and device validation remain open.


## Staging-path regression test source (2026-12-29)

- Added tests for rejecting symlinked immediate parent and symlinked final staging directories in the artifact downloader.
- The test file is under the Swift Package Manager test target's declared path. This is a manifest/source-layout inspection only; test discovery and execution remain unverified.
- No test, compiler, build, CI, IPA, signing, or device validation was performed.


## Framework source-list consistency (2026-12-29)

- Added the release manifest verifier and artifact downloader source files to the explicit BedrockModCore source list in the manual iOS Framework workflow. They were already in the Swift Package target but previously absent from the manually assembled Framework source list.
- Workflow trigger configuration was inspected; the current feature branch does not match the workflow's `audit/**` push/PR filter. No workflow was dispatched or run.
- Framework compile/link correctness remains unverified until authorized build validation.


## Additional pre-build audit (2026-12-29)

- Artifact downloader now preserves task cancellation instead of converting it to a generic transport failure; source change is uncompiled and untested.
- Direct GitHub Actions references in both workflows are pinned to full commit SHAs. Format audit: 6/6 direct references in `build-hello-mod.yml`, 3/3 in `one-shot-ipa-validation.yml`; this does not verify upstream provenance or transitive dependencies.
- No build/test/CI/IPA/sign/install/device operation was performed. Gate 0–7 remain open.


## Signed-envelope allocation bound (2026-12-29)

- Added a pre-decode maximum Base64 input length for the Ed25519 signature field, in addition to the existing signed-payload bound, and added an oversized-signature regression test source.
- Source-only; test and compiler validation remain pending. Gate 0–7 remain open.


## Release verifier negative-test precision (2026-12-29)

- Tightened the malformed Ed25519 signature test to assert the exact `invalidSignature` diagnostic.
- Updated the unknown-key test to use a correctly sized 64-byte signature so it reaches and actually covers the unknown-key validation branch rather than failing earlier on signature length.
- Test source only; no test or compiler execution. Foundation freeze gates remain open.


## Runtime and tooling progress (2026-12-29)

- [x] Add bounded HTTPS signed-feed transport client and source-level endpoint/redirect tests.
- [x] Add deny-by-default permission store, permission declaration validation, and coarse activation/import gates; tests added but not executed.
- [x] Add first `bemod-package inspect|validate` CLI source target; not built or run.
- [ ] Integrate a maintained iOS-compatible WASM interpreter with explicit resource limits and host-import sandbox. Wasmi 2.0.6 is the preferred integration-spike candidate only; it is not pinned, embedded, or validated on iOS arm64.
- [ ] Connect every WASM host import to per-call capability and permission checks; consent/revocation UI source integration is present but still unvalidated.
- [ ] Implement verified Minecraft build adapter and at least one reversible, read-only game API.
- [x] Add persistent marker and safe-mode quarantine for synchronous startup MOD load interruption (source only; not device validated).
- [ ] Add runtime crash monitoring and post-startup quarantine/rollback.
- [ ] Complete SDK templates, stable ABI/API contract, package builder, and CLI build/package commands.
- [ ] Verify Files folder visibility and add/move/delete/import/rollback on the actual installed iPhone.
- No item above is a freeze gate pass until tests/build/device evidence is recorded. WASM execution, Game API, runtime health rollback, full SDK, and Files device verification remain open.

## Permission consent UI source integration (2026-12-29)

- [x] Add file-picker archive preview that shows every requested permission ID and reason before package installation; require explicit allow or cancel.
- [x] Persist the consented grant set atomically and restore the previous set if package installation fails; report a rollback failure rather than silently ignoring it.
- [x] Add Settings grant inventory and revoke action; disable that MOD ID's selected package activation before removing the grant.
- [ ] Add an interactive consent queue for archives dropped into the Files-visible Incoming folder (current automatic import leaves missing-grant archives pending and the user must select them via Import).
- [ ] Add per-WASM-host-import authorization and a real execution sandbox; current checks only gate coarse install/activation and do not sandbox native in-process code.
- Source changes and source tests are not build/test evidence. No Swift compiler, tests, CI, Framework build, IPA, signing, installation, or device validation was run. All freeze gates remain open.

## Permission workflow transaction hardening (2026-12-29)

- [x] Replace the permission prompt with a scrollable review sheet that shows MOD identity, all permission IDs, declared reasons, and a trust warning.
- [x] Serialize consent, install, activation, rollback, and revoke/deactivation through the package transaction coordinator.
- [x] Add source regression tests for consent validation, successful consent installation, revocation deactivation, and rollback after duplicate-install failure.
- [ ] Validate Swift compilation and run the complete test suite after the user authorizes build/test work.
- [ ] Add consent handling for Incoming-folder imports and implement actual per-host-call enforcement in a sandboxed WASM runtime.
- These source checks do not establish buildability. No compiler, tests, CI, Framework build, IPA, signing, installation, or device validation was run. All freeze gates remain open.

## Native MOD startup recovery source integration (2026-12-29)

- [x] Add a bounded startup-pending marker before the synchronous native MOD load transaction and clear it after a normal return.
- [x] Detect a leftover marker on the next launch, persist a recovery state, and skip all native MODs in safe mode until resolved.
- [x] Show recovery state in ModMenu and provide an explicit action that clears all selected native MODs before clearing the recovery marker.
- [ ] Validate marker durability, symlink handling, safe-mode startup, and recovery UI on the installed iPhone.
- [ ] Add runtime crash monitoring for failures after startup returns; the current guard does not cover later runtime crashes and cannot identify one failing MOD.
- Source inspection is not C/Swift compilation or runtime proof. No compiler, tests, CI, Framework build, IPA, signing, installation, or device validation was run. All freeze gates remain open.

## Final source-only permission and recovery corrections (2026-12-29)

- [x] Make permission-store write failure attempt to restore the previous grant file contents and permissions.
- [x] Add a source regression test for clearing all native MOD selections as part of startup recovery.
- [ ] Verify the permission-store rollback path and startup marker behavior through authorized test/build/device validation.
- No compiler, tests, CI, Framework build, IPA, signing, installation, or device validation was run. All foundation freeze gates remain open.


## .bedatapack source implementation and Mod Menu integration (2026-12-29)

- [x] Add strict schema-v1 extracted-directory validation, bounded ZIP central-directory preflight, staged extraction, exact manifest/file-set checks, SHA-256 verification, and executable/symlink/path-collision rejection.
- [x] Add a validated local data package store with versioned paths, duplicate protection, list/remove, and stale staging cleanup.
- [x] Add host CLI inspection and Mod Menu Files-picker import/list/remove with a DATA ONLY state and Settings path display.
- [x] Add shared Files-visible Incoming-folder `.bedatapack` import with a shared archive-scan lock, regular-file/symlink checks, validated install, duplicate handling, Imported archival, and invalid-file retention; surface scan issues in Mod Menu.
- [x] Add a narrow resource-type/path allowlist and bounded basic JSON/lang/PNG/TGA/Ogg header checks (source only; not full media decoding or game-semantic validation).
- [ ] Implement data-package activation and a verified Minecraft Bedrock resource adapter.
- [ ] Verify Files visibility, import/remove, recovery, and actual resource application on the installed iPhone.
- Source tests are added but not executed. These checkmarks indicate source implementation only; they do not close a freeze gate. No compiler, tests, CI, Framework build, IPA, signing, installation, or device validation was run.

## Wasmi 2.0.6 tagged-source audit (2026-12-29)

- [x] Inspect the exact upstream v2.0.6 Cargo manifest and Config/Module import APIs.
- [x] Record the Rust 1.86 / Edition 2024 toolchain requirement and broad default feature set; do not inherit defaults for the plugin sandbox.
- [x] Record that fuel bounds guest instructions but not arbitrary host work, synchronous execution has no safe Swift-timer preemption, stack-height and recursion are separate controls, and memory limits need host-wide aggregation.
- [x] Record pre-instantiation import enumeration and the need to compare typed imports against the immutable BeMod registry before Linker construction.
- [ ] Create a pinned isolated Rust staticlib integration spike with Cargo.lock, toolchain pin, dependency/license inventory, no WASI, explicit minimal Wasm features, portable dispatch, strict parser limits, and opaque C ABI.
- [ ] Implement and source-review host callback pointer/range checks, current permission re-authorization, host-operation budgets, bounded callbacks, trap isolation, and cleanup.
- [ ] Add source tests for malformed imports/modules, fuel exhaustion, stack/recursion, memory/table/instance caps, aggregate budget, and repeated create/destroy.
- [ ] Obtain explicit user authorization before any Rust/Swift compilation, tests, CI, iOS static-library build, or device validation.
- This section records source research only. No Rust dependency or bridge is integrated; .bemod WASM remains inert and all execution-related freeze gates remain open.


## .bedatapack Incoming folder source integration (2026-12-29)

- [x] Scan the shared `Documents/BedrockIOSMods/Incoming` folder for `.bedatapack` files during Mod Menu package discovery.
- [x] Reuse the MOD package store's shared Incoming scan lock and preserve lock ordering: release the data-store filesystem lock before waiting for the Incoming lock; acquire filesystem access only inside each validated install.
- [x] Validate regular-file/non-symlink status, install through the existing bounded ZIP preflight + manifest/file-set/hash validation pipeline, move successful and duplicate archives to `Imported`, and leave invalid files in `Incoming` with a surfaced issue.
- [x] Add source regression cases for successful import, invalid-file retention, and duplicate preservation.
- [ ] Execute the tests and verify Files-provider behavior only after explicit user authorization.
- Incoming integration is source-only; no test, compiler, CI, IPA, signing, install, or device validation was run. Data packages remain stored only and are not applied to Minecraft.


## Conditional build authorization update (2026-12-29)

- ユーザーは「問題をすべて解決した後ならビルドしてよい」と条件付きで承認済み。これは未解決ブロッカーが残る現時点でのビルド・テスト・Actions実行を許可するものではない。
- `.bedatapack` Incoming自動取込はソース実装済み。resource/content-kind path-extension allowlist、JSON object/UTF-8 lang/PNG・TGA header/Ogg signatureの基本検査も追加した。完全なmedia decodeやMinecraft側semantic validationではない。いずれもテスト未実行・実機未確認。
- `.bedatapack` のMinecraft適用、WASM実行エンジン、実ゲームAPI/Game Adapter、Updater trust-root/health loop、SDK/package builder等は未解決。Gate 0〜7を完了扱いにしない。
- 条件を満たすまで、コンパイラ、テスト、Cargo build、GitHub Actions、Framework/IPA、署名、インストール、実機検証を実行しない。


## .bemod exact-tree source hardening (2026-12-29)

- `InstallableModPackageInspector` now enforces exact package roots: WASM packages contain only `mod.json` and the manifest-declared WASM module (plus its required parent directories); resource packages contain only `mod.json` and data below `Resources/`.
- Added rejection for unlisted root entries, extra WASM modules, common script file extensions, and Mach-O/ELF/PE/shebang/WASM executable sidecars. Existing resource test fixtures using inert `.bin` data remain supported.
- Added source regression cases for an unexpected root file, script sidecar, and unlisted WASM module. Tests have not been executed; this is not compiler evidence.
- Found and fixed a non-exhaustive error-description switch while adding the new package-tree error cases; source review only, compile not run.

- `ModMenuActivationController` のactivation-order保存先について、symlink parentを作成前に拒否するsource fixと回帰テストを追加。テスト未実行。

- 権限付き `.bemod` のIncoming自動有効化を停止し、pickerでの明示レビュー必須化。最終version削除時の権限grant cleanupと回帰テストソースを追加。テスト未実行。

- `.bemod` のインストール後ディレクトリ再検査にもentry 2,048・単一file 256 MiB・合計512 MiBの上限を適用。超過entry数のテストソースを追加。未実行。

- `.bemod` 再検査のディレクトリ列挙をstreaming方式に変更し、entry上限が単一ディレクトリの巨大配列で無効化されないようにした。enumeration errorも伝播。ソースのみ。
- `BeModPackageBuilder` はsymlink output parentを拒否し、回帰テストソースを追加。CLI packはソースのみで未ビルド。
- `build-hello-mod.yml` の直接 `uses:` 6件はfull commit SHA形式と確認。参照commitやtransitive dependencyの検証ではなく、CI未実行。

- Persisted activation/package activation/update journal/permission storesでdangling symlinkを検出し、`fileExists`前に拒否。旧 `ModActivationStore` のrecursive directory creationも安全な一段階作成に変更。回帰テストソース追加、未実行。

- `ModActivationStore` / package activation / update journal / permission storeのstate pathについて、dangling symlinkを含むsymlink検査を`fileExists`より前に実施。再帰mkdirも安全な一段階作成へ変更。関連回帰テストソース追加、未実行。

- Permission storeのancestor symlinkをload時にも拒否し、外部に存在する有効なgrant fileを読むケースの回帰テストを追加。`.bedatapack` localization/configのpath depthも直下に制限し、nested path拒否テストを追加。未実行。

- `BeModPackageBuilder` now checks the output directory entry for a symbolic link before using `fileExists`, closing the dangling-output-symlink case where `fileExists` follows the link and reports false. Added a regression test source; not executed.


## .bedatapack required-directory validation correction (2026-12-30)

- Static review found an off-by-one/range error in the extracted-directory validator: it omitted the deepest required directory from the computed allowlist. This rejected valid direct-child assets such as `Resources/texts/en_US.lang` and valid nested resource paths even though their manifest and payload were valid.
- Corrected the required-directory set to include every directory component below the package root, including the direct parent directory of each declared file.
- Added a regression source case for a valid nested resource path (`Resources/models/entity.json`). The existing valid localization test also exercises the direct-child case. Tests have not been executed.
- Source commits: validator `57a02ca3058305dc74a1b21ff0a06bb534419631`; regression test `1d45d63519c8aab82d04de52409949bd81f13ffa`.
- No compiler, tests, CLI, CI, IPA, signing, install, or device validation was run. This correction is source-only.

## Parallel six-workstream source pass (2026-12-30)

- [x] WASM foundation: add thread-safe per-invocation host callback budget for call count, aggregate payload bytes, and host work units; reject overflow and exhausted charges. Added source regression cases; not executed. This is not connected to a runtime dispatcher yet.
- [ ] WASM runtime: integrate pinned Wasmi staticlib/C ABI, validate typed imports before instantiation, enforce fuel/stack/recursion/memory/table/instance limits, validate guest-memory ranges, and prove iOS linkage.
- [ ] Game Adapter: obtain the actual target Minecraft binary/build identity and verified reversible API/game-thread integration evidence. Do not invent offsets or symbols.
- [ ] Data packages: keep .bedatapack data-only until a verified Bedrock resource adapter and safe activation/rollback are implemented.
- [x] Updater transport: remove arbitrary public URLSession injection so production release-feed sessions always use the same-origin HTTPS redirect delegate. Trust-root lifecycle, durable sequence state, artifact transport policy, end-to-end integration, and post-update health checks remain open.
- [x] SDK CLI: reject symlink/dangling-symlink and non-regular archive input paths before inspect/validate. The CLI has not been built or executed.
- [ ] Crash quarantine: implement attributable per-MOD runtime callback failure handling and persistent quarantine; current startup marker does not cover later callbacks or process-fatal native crashes.
- [ ] Re-fetch and inspect all changed source/test/docs files, then resolve remaining source-level blockers before considering the conditional validation/build authorization.
- No compiler, tests, CLI, Rust build, CI, Framework/IPA build, signing, installation, or device validation was run during this pass.

## Six-workstream implementation contract checkpoint (2026-12-30)

- [x] Define the WASM staticlib/C ABI boundary, typed pre-instantiation import validation, host callback budget placement, memory/stack/fuel limits, and explicit no-WASI policy in docs/FOUNDATION_IMPLEMENTATION_CONTRACT.md.
- [x] Define per-MOD identity/state/failure classes, attributable quarantine behavior, restart persistence, explicit recovery, and limits of native process-crash attribution.
- [x] Define SDK project template, CLI command contract, reproducible packaging, mock-host and API compatibility requirements.
- [x] Define signed update-feed trust/rotation/replay policy, durable update transaction phases, health checks, and rollback invariants.
- [x] Define the strict separation between portable .bedatapack validation/storage and a Minecraft-build-specific resource application adapter.
- [x] Define the exact Minecraft binary/API/thread/lifetime/reversibility evidence required before any Game Adapter capability can be enabled.
- [ ] Implement and source-review the Rust runtime bridge and connect every host import to live permission/budget checks.
- [ ] Implement and test persistent per-MOD quarantine and recovery at attributable callback boundaries.
- [ ] Implement SDK init/template, mock host, ABI negotiation, and contract test tooling.
- [ ] Complete updater trust-root lifecycle, monotonic feed state, end-to-end transaction/health UI, and fault-injection tests.
- [ ] Implement and verify a resource adapter for an exact supported Minecraft build.
- [ ] Obtain the exact target Minecraft binary and prove a reversible, thread-safe Game Adapter on that build.
- [ ] Complete source/static review and only then consider the conditional build authorization; compiler/tests/device validation remain separate gates.
- The six checked items above mean the design contract was written and linked, not that any runtime behavior was implemented or validated.


## Parallel implementation checkpoint (2026-12-30)

- [x] Add initial Wasmi 2.0.6 Rust staticlib/C ABI source with no-WASI, no-import fail-closed admission, bounded module size, per-instance fuel/stack/recursion/memory/table limits, aggregate reserved memory/module byte limits, opaque handles, and between-call cancellation.
- [ ] Generate and review Cargo.lock/transitive licenses; compile and test Rust for arm64 iOS and simulator; link the XCFramework into the iOS app; implement typed host imports, Swift dispatch, guest buffers and live permission/budget enforcement.
- [x] Add persistent per-MOD state/quarantine policy and source regression cases.
- [ ] Connect quarantine checks and failure attribution to actual runtime callbacks; implement UI recovery and prove behavior across relaunch.
- [x] Add SDK WASM project template, Mock Host simulator, bundled resources, and `bemod-package init` scaffolding source.
- [ ] Run CLI init/build/pack/inspect and Mock Host contract checks; add ABI contract tests against the real runtime; finish API negotiation and SDK docs.
- [x] Add Ed25519 release-key rotation/revocation and per-channel sequence persistence; connect feed client to trust store; close arbitrary URLSession injection for both feed and artifact download.
- [x] Add a durable post-update health gate with required host checks, relaunch detection and rollback-required state; add source regression tests.
- [ ] Wire health gate into update journal/installer/startup; run the checks on real host launch and automatically restore the previous package on failure. Anchor production trust roots and anti-rollback state in app-owned secure storage; complete endpoint/channel configuration.
- [x] Strengthen .bedatapack Bedrock JSON document-envelope checks and add negative test sources.
- [ ] Implement full resource semantic validation and a reversible Minecraft-build-specific resource adapter; keep DATA ONLY until this is proven.
- [x] Expose exact IPA main-executable SHA-256 and Mach-O UUID/build metadata; add a fail-closed exact-fingerprint matcher and source tests.
- [ ] Obtain the exact target Minecraft IPA, validate binary provenance, prove symbols/layout/thread/lifetime safety, and implement the adapter for that exact build.
- [ ] Re-fetch and statically review all changed files; resolve the remaining integration/security issues before the conditional build authorization can become active.
- No Swift/Rust build, tests, CLI, Mock Host, Cargo, CI, IPA, signing, install, or device validation was run in this checkpoint.


## Parallel integration pass (2026-12-30, latest)

- [x] Add bounded `bemod.log` guest-to-host diagnostic import, C ABI log polling, and reject every other import. This is only the first permission-free Host API function, not the full Host API.
- [x] Add Swift runtime bridge/session source with ABI version check, create/call/read-log/cancel/destroy operations, explicit start/stop, and per-MOD callback gate integration.
- [ ] Generate Cargo.lock and transitive license inventory; compile Rust for arm64 iOS/simulator; link XCFramework into the actual app target; enable the native bridge compile condition; implement permission-bearing host imports and general guest buffers.
- [x] Route host-controlled callback invocations through persistent per-MOD identity/state checks and record attributable failures; add source regression tests.
- [ ] Run the actual app-linked runtime; add UI recovery; prove per-MOD quarantine and restart behavior on the target device.
- [x] Add health coordinator for candidate activation, required health checks, failure rollback and pre-startup interrupted-update recovery.
- [x] Connect health checks to MOD package install/activate and restore previous MOD activation/package state on failure.
- [ ] Connect the health coordinator to the concrete host/app updater and mandatory startup recovery entry point; secure-anchor trust and anti-rollback state; complete endpoint/channel and UI integration.
- [x] Add build-gated .bedatapack adapter contract, application phase receipts and rollback orchestration with source tests.
- [ ] Implement a concrete adapter against an exact supported Minecraft build; keep DATA ONLY until that adapter is proven on device.
- [x] Record prior 1.26.71 IPA archive identity and Mach-O UUID in `docs/MINECRAFT_1_26_71_BINARY_EVIDENCE.md`; preserve the distinction between IPA archive hash and executable hash.
- [ ] Obtain exact IPA bytes; calculate executable and __TEXT hashes; prove symbols, layouts, lifetimes, thread scheduling and reversible adapter behavior. Do not infer offsets.
- [ ] Re-fetch and statically review all touched sources/tests/docs; resolve build/link/security issues before conditional build authorization can activate.
- No Swift/Rust compiler, Cargo, tests, CLI, Mock Host, CI, XCFramework, IPA, signing, install or device validation was run. All checkmarks above mean source additions only, not test/build passes.


## ABI v2 and update transaction integration (2026-12-30)

- [x] Version the Rust runtime boundary to ABI v2 and pass an explicit host API mask; require exact Swift API negotiation for `bemod.logging@1.0.0` before admitting the `bemod.log` import.
- [x] Update the SDK WASM template to declare the versioned logging API and use the bounded diagnostic import.
- [x] Make Package.swift conditionally include/link the generated Wasmi XCFramework and enable the native bridge compile condition only when the XCFramework exists.
- [x] Add signed release-feed → bounded artifact download → compatibility/package/permission preflight → deferred sequence commit → health-gated MOD install/activate/rollback coordinator.
- [x] Add exact executable + text/symbol/layout/thread/lifetime/positive-negative/reversible evidence completeness gate for trusted Game Adapter registrations.
- [ ] Generate Cargo.lock and transitive license inventory; build the XCFramework; verify SwiftPM links the actual arm64/simulator archives.
- [ ] Implement permission-bearing Host APIs, live Swift dispatch, game API adapter and startup recovery integration.
- [ ] Obtain original target IPA bytes and independently reproduce the reported executable fingerprint; prove the resource adapter and Game Adapter on that build.
- No compiler, Cargo, tests, CLI, Mock Host, CI, XCFramework, IPA, signing, install or device validation was run. Checkmarks indicate source only.


## Runtime ownership and binary evidence tooling (2026-12-30)

- [x] Add per-MOD runtime manager with one owned session per MOD ID, explicit start/stop and destroyed-session pruning.
- [x] Require a startup recovery gate before any manager-created WASM instance; restore callback receives the full component transaction record and gate stays closed on failure.
- [x] Persist normal stop transitions; preserve quarantine/failed states; disable package-rejected identities; destroy runtime handles after quarantine/failure.
- [x] Extend IPA inspection to list common arm64 main-executable exports from symbol table and dyld export trie; report exact names/count in JSON.
- [ ] Wire the recovery gate and manager into the actual injected host startup/Mod Menu flow with a concrete component restore callback.
- [ ] Supply exact Minecraft IPA bytes; reproduce executable SHA-256 and UUID; review exported symbols and binary sections, then prove hook addresses/layout/thread/lifetime/reversibility.
- [ ] Generate Cargo.lock/licenses, build and link XCFramework, implement remaining Host APIs, and run full source/build/test/device validation after all blockers are resolved.
- No build, test, Cargo, CI, IPA packaging/signing/install or device validation was run.


## 2026-12-30 exact target IPA evidence checkpoint

- [x] Run the read-only inspector against the exact local Minecraft 1.26.71 IPA and validate the generated JSON on-device.
- [x] Record exact archive and executable SHA-256, arm64 identity, Mach-O UUID, and __TEXT SHA-256.
- [x] Extract dylib dependencies, RPATH, build-version fields, segment/section inventory, and exported names.
- [x] Perform a first bounded keyword classification of exported names; record that it does not identify callable gameplay APIs.
- [ ] Inspect bounded Objective-C class/protocol/selector metadata and string/reference relationships; distinguish app-owned classes from platform and embedded SDK surfaces.
- [ ] Establish callable gameplay API contracts, ABI/layout, game-thread scheduling, lifetime, and reversible hook evidence for the exact binary. Until then, keep Game Adapter activation disabled.
- The checked items above mean read-only IPA evidence was collected and reviewed, not that BeMod runtime behavior was built or tested. No compiler, tests, CI, Cargo, XCFramework, IPA packaging/signing, install, or BeMod device validation was performed.


## Objective-C metadata evidence tooling (2026-12-30)

- [x] Add bounded NUL-terminated string extraction for `__objc_classname`, `__objc_methname`, and `__objc_methtype` sections to the read-only IPA inspector.
- [ ] Run the updated inspector against the exact target IPA and classify extracted class/selector/type names, separating platform/SDK UI surfaces from Minecraft-owned classes.
- [ ] Resolve any candidate class/protocol/selector references and independently establish ABI, thread, lifetime, and reversibility before considering Game Adapter integration.
- Tool change is source-only until the updated report is generated and reviewed. No BeMod build or test is authorized by this checklist update.


## Objective-C metadata review (2026-12-30)

- [x] Run updated inspector on exact target IPA and validate JSON.
- [x] Record counts and initial class/selector leads: 246 class-name strings, 3,922 method-name strings; candidates include `BedrockExtensions`, `ApplicationInit_Apple`, `getMinecraftGame`, `_minecraftGame`, `mCreateGame`, and `queueToGameThread:`.
- [ ] Resolve Objective-C class/ro/protocol/method-list references and map candidate selectors to declaring classes and exact method types.
- [ ] Verify ownership, ABI, thread affinity, lifetime, and reversible behavior before any Game Adapter integration.
- Names are investigation leads only; they do not authorize invocation or hook activation.


## Objective-C class/method-type review checkpoint (2026-12-30)

- [ ] Resolve class/protocol ownership for candidate selectors such as `getMinecraftGame`, `queueToGameThread:`, and `setLevel:`.
- [ ] Parse class_ro/class_rw, method lists, ivar lists, and protocol metadata with safe handling of chained fixups, pointer authentication, and relative method entries; reject unresolved pointers rather than guessing.
- [ ] Associate each candidate selector with its exact declaring class, type encoding, implementation address (if resolvable), and any documented access/thread/lifetime contract.
- [ ] Establish an independent, reproducible safe-call/rollback contract before any game hook or game-dependent capability can be enabled.

**Evidence received:** 246 class-name strings and 15 method-type strings from the target IPA. These are unassociated global strings only; no candidate is approved as callable. This checkpoint is open and source/evidence-only. No build or test authorization condition is satisfied by this output.


## Objective-C section-map tooling checkpoint (2026-12-30)

- [ ] Run the updated read-only inspector and capture `objc_sections` and `dyld_chained_fixups` output.
- [ ] Determine pointer format and image-relative mapping from actual fixup metadata before resolving Objective-C class/method references.
- [ ] Keep unresolved/authenticated/unsupported pointer formats explicitly unresolved; do not guess file offsets.

Inspector source commit: `2062f39fa92fa738ca8fc05a75224ed772af51d6`. This adds section/fixup inventory only, not Objective-C graph resolution or callable API proof. No build/test validation was performed.


## Chained-fixups format discovery checkpoint (2026-12-30)

- [ ] Capture parsed fixups version, segment pointer formats, page sizes, and page-start entries from the target IPA.
- [ ] Confirm pointer-format semantics and image/segment address mapping before decoding any pointer chain.
- [ ] Decode only supported pointer formats with strict bounds; explicitly report authenticated, bind, multi-start, and unsupported entries without guessing.
- [ ] Use resolved pointers to associate Objective-C class, method, selector, and type records; require reproducible ownership/signature evidence before any candidate is considered.

Inspector commit `6272908bc11001169c96d4c310a52362f5d5fb5a` parses chained-fixups header and segment-start metadata only. Pointer chains remain undecoded; no game API is approved.



## Raw chained-pointer decoder checkpoint (2026-12-30)

- [x] Record target pointer format 2 and 16 KiB page metadata for present segments 2 and 3.
- [x] Add bounded format-2 raw chain traversal, including multi-start page entries and explicit unsupported/error reporting.
- [ ] Run the updated read-only inspector on the exact IPA and review decode totals, errors, bind/rebase samples, and segment mapping.
- [ ] Resolve Objective-C class/method/ivar records from validated pointers; preserve unresolved entries rather than guessing.
- [ ] Establish class ownership, exact ABI, thread/lifetime guarantees, and reversible call contracts before Game Adapter integration.

Source-only decoder commit: `0a2df1f6481ab6ec03426281950643abf02e7595`. No build/test authorization condition is satisfied.

## Objective-C pointer-slot evidence checkpoint (2026-12-30)

- [x] User ran raw format-2 chain decoder against exact IPA: 779,585 pointers; 43,014 binds; 736,571 rebases; zero unsupported segments/errors.
- [x] Add bounded collection of raw pointer words whose file locations fall in aligned Objective-C section slots.
- [ ] Run the new Objective-C slot collector on the exact IPA and inspect per-section counts/samples.
- [ ] Decode and validate pointer target mapping, then associate classlist entries with class_ro, method lists, selectors, type encodings, ivars, and protocols.
- [ ] Confirm exact ownership/ABI/thread/lifetime/reversibility before approving any Game Adapter hook.

Source commit `20a7ed08df7579f8fe0c878d777558d21f71f167` is source-only and unvalidated. The user's successful raw-chain run does not satisfy build/test freeze gates.
## Objective-C class metadata extraction checkpoint (2026-12-30)

- [x] User confirmed full raw chain decode and Objective-C pointer-slot counts with zero decoder errors.
- [x] Add bounded classlist → class_t → class_ro_t static metadata/name extraction and absolute-VM-address mapping.
- [ ] Run source commit `5343451e8abe19867f257d728c09a32874e46916` on the exact IPA; inspect class count, names, and mapping errors.
- [ ] Resolve method-list encodings and associate selectors/type strings with owning classes; separately validate relative method-list formats.
- [ ] Establish real ABI/thread/lifetime/reversibility contracts before any Game Adapter hook.



- [ ] Run the new bounded Objective-C method-list extractor on the exact Minecraft 1.26.71 IPA and review method counts, selectors, type encodings, and implementation address mappings.
- [ ] Cross-check relative-pointer formats and associate methods with owning class metadata before considering any game API contract.


## Objective-C selector pointer diagnosis (2026-12-30)

- [x] Record that the prior method-list run produced corrupted selector strings; discard those strings as invalid evidence.
- [x] Add raw relative-offset and indirect-slot diagnostics for small method-list entries (commit `dcf83503bfa76d2bd36e4bd138ea6720f91446bb`).
- [ ] Run this exact diagnostic revision on the same Minecraft 1.26.71 IPA and inspect the first several entries for affected classes.
- [ ] Correct selector resolution only after the raw evidence identifies the failure point; rerun and verify readable selectors against the Objective-C string/selector-reference sections.
- [ ] Keep all build/test/CI/package/sign/install/device actions frozen until all project blockers are resolved.


## Objective-C selector indirection correction (2026-12-30)

- [x] User ran diagnostic revision `dcf83503bfa76d2bd36e4bd138ea6720f91446bb` and supplied selector pointer target diagnostics.
- [x] Identify sampled selector targets as addresses inside `__DATA,__objc_selrefs`; these are pointer slots, not selector C strings.
- [x] Add section-aware dereferencing for selector targets inside `__objc_selrefs` (source commit `28676a419731ebd09aa8440e560fb5a491568b6f`).
- [ ] Rerun the corrected inspector on the same IPA and verify readable selectors and resolved pointer targets.
- [ ] Cross-check selector names and method signatures before considering any API evidence.
- [ ] Keep all build/test/CI/package/sign/install/device actions frozen until all project blockers are resolved.


## Objective-C selector indirection correction — user validation (2026-12-30)

- [x] Run corrected inspector commit `28676a419731ebd09aa8440e560fb5a491568b6f` against the exact Minecraft 1.26.71 IPA.
- [x] Confirm readable selectors and decoded method lists for `DocumentManager_iOS`, `GameControllerHandler_apple`, and `minecraftpeViewController`; supplied parser error list is empty.
- [x] Confirm sample selector targets inside `__DATA,__objc_selrefs` are dereferenced to readable selector strings.
- [ ] Generate a compact summary for all 174 class records, including method-list status/count and relevant selector/type-encoding pairs; classify app/Bedrock classes separately from UIKit and embedded SDK classes.
- [ ] Inspect protocol and ivar metadata only after validating their pointer encodings and class ownership; retain unresolved entries explicitly.
- [ ] Establish exact callable game API contracts, ABI, thread affinity, lifetime, and reversible behavior before any Game Adapter integration.

This closes the selector-string decoding checkpoint for the three sampled classes only. It does not establish a gameplay API or satisfy the conditional build authorization. Build/test/CI/Cargo/XCFramework/IPA package/sign/install/device actions remain frozen.
