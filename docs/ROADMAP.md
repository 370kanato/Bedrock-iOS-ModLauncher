# 開発ロードマップ（BeMod汎用MODプラットフォーム）

> 全体設計: [BeMod Platform Foundation](PLATFORM_FOUNDATION.md)。API候補: [Capability Registry](API_CAPABILITY_REGISTRY.md)。本プロジェクトは特定MOD専用ではなく、第三者開発者向けの汎用MOD基盤を目指す。API v1は実機ライフサイクルと互換性ゲート通過まで凍結しない。

## 基盤方針（2026-12-28）
- [x] F3相当のデバッグ、HUD、Player / Entity / World、Block / Item、Render、Performance、Audio、UI、Network等をAPI候補領域として定義（利用可能性は個別検証）
- [x] SDK / CLI / manifest / .bemod / dependency / permission / diagnostics / mock hostを開発者向け基盤要件に追加
- [x] Bootstrap failure snapshot API（MOD ID / failure stage / error code）とModMenu bridgeの実装を追加
- [ ] failure snapshotをCIでビルド・テストし、実機でFailed表示と各失敗経路を検証
- [x] ModMenuで依存MODを自動選択し、依存としてのみ必要なMODの個別OFF操作をロック表示（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功・実機表示は別途確認）
- [x] Activation設定の読み込み失敗をModMenu上に理由付きで表示（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功・実機表示は別途確認）
- [x] Litematica風設計図MODの段階仕様を作成（.litematic import / material list / transform / world compare / ghost render / guided placement。実装は未着手）
- [ ] manifest capability / permission宣言とruntime API availability・authorizationを接続
- [ ] ABI / API領域ごとのversioning・capability discovery・threading contractを実装
- [ ] HelloModの実機lifecycleを検証し、Core ABIの契約を確定
- [ ] Game AdapterをMinecraft build単位で実証し、F3 Debug MODを最初の統合テストにする


## Update / Maintenance Foundation

- [x] Host / Bootstrap ABI / ModMenu / Minecraft Adapter / SDK / MODを独立versioningする方針を定義
- [x] signed release manifest、SHA-256、compatibility gate、staging、atomic activation、rollbackの設計を文書化（[UPDATE_ARCHITECTURE.md](UPDATE_ARCHITECTURE.md)）
- [ ] canonical signed release manifest schemaとtrusted-key rotationを実装・テスト
- [ ] SemVer / ABI / API namespace / Minecraft fingerprint compatibility plannerを実装・テスト
- [ ] HTTPS update feedと安全なstaging downloadを実装
- [ ] resource/data MODの更新・前version保持・rollbackを実装
- [ ] MOD data migration / backup / crash recoveryを実装
- [ ] ModMenuへ更新確認・changelog・更新・再起動要求・rollback UIを追加
- [ ] host IPAの新バージョン通知とSideStore等での再インストール導線を整備（silent self-updateは行わない）
- [ ] tampered feed/artifact、downgrade、途中失敗、disk full、互換性不一致、rollback、offline startupを検証

## Phase 0 — 技術成立条件の確認
- [x] Private GitHubリポジトリへの接続確認
- [x] LeviLauncher Android / Preloaderの公開ソース解析
- [x] iOSのApp Extension・コード署名制約をApple資料で確認
- [x] HynisLoaderのREADMEとソースを解析（汎用MODローダーではない）
- [x] Minecraft URLディープリンクとMicrosoft公式Bedrock拡張モデルを調査
- [x] BuildBox / SideSign / HyniSignの公開資料とSideSign/CodeSignKit署名コードを監査（実機互換性・ライセンス適合性は未検証）
- [x] Apple DTSのiOS Framework実行時ロード手順を確認
- [x] Bootstrap・ネイティブMODローダー仕様を作成
- [x] iPhone単体IPA取得候補を調査（Decryptonite 0.8.44は購入済みIPAのon-device取得をうたうがclosed-source beta・未実機検証）
- [x] iPhone単体署名候補を調査（BuildBox 2.0.2 .deb injection、2.2.0 Apple ID / certificate pair signing、SideStore 0.7.0-alpha profile exportを確認。実出力は未検証）
- [ ] Decryptoniteの配布物・権限・通信・pairing data取扱いを評価し、iOS 27.2.1 / Minecraftで安全に使えるか確認
- [ ] App Store版Minecraftと再署名版のapplication-identifier prefix不一致による上書き不可 / 再インストール条件を実証
- [ ] MinecraftのFile Storage Location（Application / External）を確認し、iPhoneだけで既存ワールドを退避・復元できることを実証（確認前に元アプリを削除しない）
- [ ] HyniSignのKeychain互換パッチがiOS 27.2.1 / 現行Minecraftで必要・有効か検証。App Attest / DeviceCheckの回避とは扱わない
- [ ] 通常のiOS環境でMinecraftゲームプロセス内コードを実行できる経路を実証

現時点で通常の非脱獄iOSにおける再現可能なMinecraftネイティブMODロード経路は未実証。

## Phase 1 — Android実装解析
- [x] LeviLauncher AndroidのMODロード処理を解析
- [x] Preloader Androidのmanifest / ABI / lifecycle / registryを解析
- [x] Android固有コードと移植可能な設計を分類

## Phase 2 — iOSローダー・SDK設計とパッケージ基盤
- [x] 独立ランチャーとゲーム内ローダーを分離する方式案
- [x] Framework同梱・署名条件の整理
- [x] MOD manifest / パッケージ構造のドラフト
- [x] Swift MOD Core（manifestモデル・検証・依存解決）
- [x] 展開済み .bemod のmanifest / Framework構造検査器
- [x] .bemod検査時にFrameworkBundleInspectorとarm64 Mach-O検査を統合（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] ZIP central-directory metadata preflight
- [x] ZIPFoundation 0.9.21の依存宣言
- [x] ZIPFoundationアーカイブ読込・staging展開アダプターのソース追加
- [x] raw ZIP central-directory scanner（暗号化・圧縮方式・multi-disk・ZIP64 sentinel・件数検査）
- [x] ZIP local headerとcentral directoryのflag / method / filename / CRC / sizes整合性検査、data descriptor検査、local record overlap検査をO(n log n)で実施（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] MOD archive 640 MiB、IPA archive 2 GiB / 50,000 entriesの上限設定
- [x] case-folded implicit parent path collision検査
- [x] symlinked package root拒否とテストソース追加（未実行）
- [x] arm64 Mach-O read-only inspector
- [x] fat32 / fat64 Mach-O slice検査のソース・テスト追加（未実行）
- [x] fat architecture tableとslice CPU type / subtypeの整合、重複architecture、slice overlap、FAT64 reserved field検査
- [x] iOS Framework bundle Info.plist / Mach-O / install name / dependency inspectorのソース追加
- [x] Framework path traversal / nested symlink拒否の強化とテスト追加（未実行）
- [x] Framework bundle内のsymlink列挙が失敗した場合に検査を継続せずfail closed（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] Framework Info.plist / executableの検査サイズ上限を追加し、oversized入力拒否テストを追加（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] iOS専用MOD runtimeとgame adapterの境界・安全ゲートを文書化（Minecraft hook未実装）
- [x] iPhone-only IPA取得・注入候補（Decryptonite / BuildBox）の公開ソース有無・release hash・秘密情報リスクを監査（実機検証未実施）
- [x] LC_SYMTAB nlist_64から定義済み外部symbolを検査
- [x] dyld export trieからstrip済みFrameworkのexported symbolを検査
- [x] BIModGetRegistrationのexport有無をFramework検査に統合
- [x] symbol table / export trieの正常系・欠落系テストソースを追加（未実行）
- [x] IPA ZIP構造・Info.plist・bundle ID・main executableの読み取り専用検査器を追加（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] IPA main executableのMH_EXECUTE / arm64検査を追加
- [x] IPA main executableのLC_LOAD_DYLIB / LC_RPATH / LC_CODE_SIGNATURE blob metadata検査
- [x] Mach-O load-command追加に必要なheader padding / encryptionのread-only preflight source追加（単体typecheck・合成実行済み）
- [x] Thin/FAT Mach-OへLC_LOAD_DYLIBをzero header paddingに追加するeditor source（RPATH必須・encrypted拒否・再署名必須・署名処理なし）
- [x] IPA内Framework配置・install name・CodeDirectory metadata・CodeResources構造のread-only inspection
- [x] Bootstrap main executableのFramework search RPATH有無をinspection reportに反映
- [x] Nested Framework/dylib → app extension → main appの署名順序plan source追加（iOS IPA検査ではstandalone dylibを除外）
- [x] MOD activation configの永続化・ON/OFF API
- [x] ModMenuの選択からmanifest依存を解決し、dependency-first `activation-order.txt` をApplication Supportへatomic保存
- [x] Bootstrap constructorがuser activation-orderを優先読込（O_NOFOLLOW / regular file / 8 KiB / ID・重複・32件・embedded Framework検査、空ファイルは全MOD無効、欠落時のみIPA内load-orderへfallback）
- [x] Swift/C共通のactivation-order format contractを追加し、Swift codecでUTF-8 / NUL / duplicate / 32件 / 8 KiBを検査、C parserもbounded readでNUL truncationを拒否（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] 必須依存MODをOFFにできないようModMenu選択とeffective selectionを整合（テストソース追加・未実行）
- [x] enabled MODとinstalled manifestsからembedded Frameworkのdependency-first runtime load planを作成
- [x] signed IPA内のload-order.txtを検査するBootstrap load-order inspector（重複Framework ID / entry symbolも検証）
- [x] C Bootstrap constructorのload-order自動起動・batch rollback・disable後の再enable source追加（iOS compile未確認）
- [x] Embedded code signature SuperBlob / CodeDirectory metadata parser source追加（署名検証ではない・Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] LC_CODE_SIGNATURE blob locatorとIPA main executable CodeDirectory metadata統合（署名検証ではない・Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [ ] ZIPFoundation依存を含むフルパッケージをビルド・テスト
- [ ] 追加したMach-O / Framework / IPA inspectorテストを実行
- [x] IPA inspectorにBootstrap LC_LOAD_DYLIB追加サイズ・全slice header padding・暗号化状態のread-only preflightを統合（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [ ] Mach-O patch preflight/editorが実際のMinecraft実行ファイルを正しく判定・編集できるか確認
- [ ] IPAEmbeddedFrameworkInspector / IPAArchiveInspector統合テストを実行
- [ ] MachOPatchReadinessInspector / MachOLoadCommandEditor / IPASigningPlanBuilder XCTestを実行
- [ ] ModActivationStore / ModRuntimeLoadPlanBuilder XCTestを実行
- [ ] ZIP malicious fixturesと実MODアーカイブのテスト
- [x] streaming SHA-256とChecksums/SHA256SUMSによるpackage-wide file hash検証ソース追加（Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [ ] IPAコード署名 / entitlements / Team IDの暗号学的・provisioning検査
- [ ] SideSign/CodeSignKitのライセンス条件とiPhone上のbuild可否を解決（GPL/AGPL依存のため導入保留）
- [x] CodeSignatureBlobInspectorを埋め込みFramework signature blobへ統合（暗号学的検証ではない）
- [ ] iOSの実行モデルとローダー境界を確定
- [x] CFBundleベースのC Bootstrap / MOD callback loader初期ソース追加（iOS build・Framework packaging・実行未検証）
- [x] Bootstrap constructorからのMOD実ロードをmain queueへ延期し、dyld constructor中の追加Framework loadを回避（iOS実機タイミング未検証）
- [x] Bootstrap registryのLoad / DisableAll / LoadedCountをmain threadに限定し、header contractを明記（iOS SDK build未実施）
- [x] 正規iOS Framework product typeのXcode project / shared scheme / umbrella headerを追加（Xcode project単体のbuildは未実施。Framework CI buildは別経路で成功）
- [ ] BedrockBootstrap.xcodeprojをApple toolchainでbuildし、正規Framework bundleのInfo.plist / Mach-O install name / public headersを検査
- [ ] Bootstrapを正規Framework形式でMinecraftへ組み込み、Minecraft内で起動実証
- [x] MachOLoadCommandEditorの安全側ソース初期実装（LC_RPATH・header padding・暗号化slice事前検査。Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [ ] BuildBox 2.2.xの.deb injectionが正規Framework bundle・load-order resource・LC_LOAD_DYLIBを正しく扱うか、テストアプリで出力IPAを検査
- [x] FairPlayed研究を調査（stock iPhone iOS 27.0.1の実績はあるが、標準pipelineはMac/Xcode必須のためiPhone単体条件には不適合）
- [ ] 同梱MOD Frameworkのロードと登録API呼び出しを実証
- [ ] Minecraft内部API / arm64 function hook / version-specific game adapterを設計・実証（Frameworkロードだけではゲーム機能MODの実行完了としない）
- [ ] launcher設定→load-order.txt埋め込み→IPA再署名・再インストールによるMOD ON/OFFを実証
- [x] BootstrapからModMenu向けの読み取り専用MOD registry API（ID / 表示名 / version / active状態）を追加（Apple toolchain build・実機未検証）\n- [ ] Bootstrap registry APIのiOS SDK compileとABI検証\n- [ ] runtime disable/re-enable callbackを呼ぶin-game UIまたは安全な制御経路を実装
- [ ] Decryptonite / BuildBoxのclosed-source配布物を安全性・署名・権限・出力IPAの観点で評価（ソース監査不可の範囲を明記）
- [ ] Minecraft IPA再署名後のMicrosoftサインイン互換性を確認

詳細: [SIGNING_BACKEND_AUDIT.md](SIGNING_BACKEND_AUDIT.md)、[BOOTSTRAP_AND_MOD_LOADER_SPEC.md](BOOTSTRAP_AND_MOD_LOADER_SPEC.md)、[MOD_PACKAGE_INSPECTION.md](MOD_PACKAGE_INSPECTION.md)、[ZIP_ARCHIVE_RESEARCH.md](ZIP_ARCHIVE_RESEARCH.md)、[ON_DEVICE_IPA_INJECTION_RESEARCH.md](ON_DEVICE_IPA_INJECTION_RESEARCH.md)。

- [x] MOD manifestのtarget / loader / capability / signature metadataをpackage inspectorで検証（ソース追加・Swift全テストはCI run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) で成功）
- [x] Mach-O arm64実行ファイル / FrameworkのLC_UUIDをslice単位で抽出（テストソース追加・未実行）
- [x] BootstrapのMODデータ領域をMOD IDごとに分離し、pthread mutex / onceと0700 permission checkを追加（C source only）
- [x] ZIP preflightでsymlink archive URLとread時のfile size変化を拒否し、installerはサイズ制限付きのapp-private read-only temporary snapshotをpreflight / enumerate / extractで共用（テストソース追加・未実行）

## Phase 3 — ランチャー本体
- [ ] インストール済みMOD一覧・詳細・検証状態を表示するLauncher-side ModMenu
- [ ] ModActivationStoreと依存解決を接続し、選択MODのload-orderを出力
- [ ] IPA再構築・再署名・再インストールが必要なことをUI上で明示
- [ ] 実機でMOD選択変更→再構築→起動時反映を検証
- [x] BedrockModMenu SwiftPM source slice（read-only SwiftUI list / Bootstrap registry bridge / snapshot tests source）を追加（SwiftPM CIでコンパイル・テスト済み。実機動作は未検証）
- [x] BedrockModMenuに次回起動用ON/OFFスイッチと保存エラー表示を追加（controller handler / test source追加、SwiftUIを含むModMenu arm64 Framework CI build成功・実機操作は未検証）
- [x] Minecraft app containerのApplication Supportへ次回起動用MOD選択を保存するcontroller sourceと未同梱ID拒否testsを追加（Bootstrap側での設定読込・load-order反映は未実装）
- [ ] IPA内蔵ModMenu dynamic Framework targetを作成・buildしMinecraft IPAへ組み込む
- [ ] ゲーム内ModMenuはMinecraft UI/render/input連携方式が実証されてから実装
- [ ] iOSネイティブUI
- [ ] MOD導入・削除・有効化・無効化
- [ ] 依存関係・競合・ゲームバージョン管理
- [ ] Minecraft URL handoffをiPhone実機で検証

## Phase 4 — 実機検証
- [ ] iPhone実機でMinecraft起動を確認
- [ ] テスト用ネイティブMODのロードを確認
- [ ] ログ・クラッシュ診断
- [ ] Minecraft更新後の互換性検証

## ルール
- アドオン（.mcpack / .mcaddon）をネイティブMODと混同しない。
- UIやパッケージ展開だけでMOD実行済みとしない。
- SideStore署名は他アプリへのプロセスアクセス権を与えない。
- 脱獄や非公開APIを前提にしない。方式変更にはユーザーの明示的な選択が必要。
- 未検証機能を実装済みと表現しない。
- GitHub Actionsは通常使用しない。IPA作成段階で必要になった場合だけ、ユーザーへ事前通知して一度だけ使用する。それまでは利用枠を温存する。iOS SDK / Xcode buildを実行できない場合は未検証と明記する。


## 2026-12-31 WASM manager teardown race audit
- Found a second lifecycle race in `BeModWasmModRuntimeManager.stop(modID:)`: it removed the old session from the manager and released the manager lock before `session.stop()` completed. A concurrent `start()` could therefore admit a replacement session for the same MOD while the previous session was still running its stop export and native-handle destruction.
- Fixed stop/stopAll to retain the manager lifecycle lock through session teardown, serializing replacement starts against completion of the prior generation. Source-only commit: `04c4831370ac94d4b6751fa74acd3a7dd4ee8c99`.
- This fix does not close the separate live-permission-revocation gap: the permission coordinator/UI still needs a guaranteed host callback that stops the matching active session and clears its snapshot before reporting revocation complete. Keep that P1 open.
- Regression coverage for stop/start races and concurrent stopAll remains required after Phase 4 exits. No tests/build/CI/Cargo/XCFramework/IPA/sign/install/device validation were run. Phase 4 remains OPEN; Phase 5 freeze remains unchanged; preserve original Minecraft app/worlds.


## 2026-12-31 WASM manager teardown race audit
- Found a second lifecycle race in `BeModWasmModRuntimeManager.stop(modID:)`: it removed the old session from the manager and released the manager lock before `session.stop()` completed. A concurrent `start()` could therefore admit a replacement session for the same MOD while the previous session was still running its stop export and native-handle destruction.
- Fixed stop/stopAll to retain the manager lifecycle lock through session teardown, serializing replacement starts against completion of the prior generation. Source-only commit: `04c4831370ac94d4b6751fa74acd3a7dd4ee8c99`.
- This fix does not close the separate live-permission-revocation gap: the permission coordinator/UI still needs a guaranteed host callback that stops the matching active session and clears its snapshot before reporting revocation complete. Keep that P1 open.
- Regression coverage for stop/start races and concurrent stopAll remains required after Phase 4 exits. No tests/build/CI/Cargo/XCFramework/IPA/sign/install/device validation were run. Phase 4 remains OPEN; Phase 5 freeze remains unchanged; preserve original Minecraft app/worlds.


## 2026-12-31 permission-revocation and UI-thread audit update
- Closed the previously recorded P1 live-permission-revocation wiring gap at source level. `BeModInstallableWasmRuntimeCoordinator.revokePermission(_:from:)` now serializes with activation transactions, persists grant revocation and next-launch deactivation, stops the matching live WASM session through idempotent `stopIfRunning`, then marks any remaining isolation record disabled. Session teardown clears the cached game snapshot and destroys the native handle before the call returns. Exposed through `BeModHostRuntimeComposition.revokePermission` and wired the Mod Menu callback to use it whenever a live composition exists; the no-composition fallback persists the deny/deactivation because no composition-owned WASM session can be active.
- Added `BeModWasmModRuntimeManager.stopIfRunning` as an idempotent, manager-lock-serialized teardown operation; retained throwing `stop` semantics for callers that require a live instance. Added a regression assertion for repeated stop idempotency. Source commits: `25f923102697d4e14da2f51a7412745bacdb0c6d`, `a93de59aa3dbf9ea506955233f6f89008f918af2`, `add408dd7288b628cf029d70c5f38f2c2062ad49`, `debf7af227a384fd4478731f141af3c3387f98fb`, `3b94bfc018e1b94ec84e8effd8a47b7fc2a7ab33`.
- Found and fixed another UI responsiveness issue: package enable/disable performed package-store and activation file I/O synchronously from the SwiftUI toggle handler. The callback is now `@Sendable` and invoked in a detached user-initiated task; UI state is updated on the view task after completion. Source commits: `c3bac4032b6fa15c766c70c85a883ed9a3f37ff8`, `2cd173c8e938057ebf4fd0c5fe88953180cf3b68`, `5abeeeda0ae2bbf8d9d6465c00304ae06d29a5e2`.
- Static review confirms package-removal and permission-revocation UI paths already run their file operations in detached tasks; file picker imports likewise run archive inspection/import off the main actor and use scoped URLs.
- Remaining required proof: run regression tests for revocation while a session is receiving events, stop/start races, callback queue ordering, and snapshot clearing after Phase 4 exits. These edits are source-only and have not been built or tested. Phase 4 remains OPEN; Phase 5 build/test/CI/Cargo/XCFramework/IPA/sign/install/device freeze remains unchanged. Preserve original Minecraft app/worlds.


## 2026-12-31 permission-revocation and UI-thread audit update
- Closed the previously recorded P1 live-permission-revocation wiring gap at source level. The WASM coordinator now serializes revocation with activation transactions, persists grant revocation and next-launch deactivation, stops the matching live WASM session through idempotent `stopIfRunning`, then marks any remaining isolation record disabled. Session teardown clears its cached game snapshot and destroys the native handle before return. Exposed through host composition and wired the Mod Menu callback to use it whenever a live composition exists; the no-composition fallback persists deny/deactivation because no composition-owned WASM session can be active.
- Added `stopIfRunning` as idempotent manager-lock-serialized teardown and a repeated-stop regression assertion. Source commits: `25f923102697d4e14da2f51a7412745bacdb0c6d`, `a93de59aa3dbf9ea506955233f6f89008f918af2`, `add408dd7288b628cf029d70c5f38f2c2062ad49`, `debf7af227a384fd4478731f141af3c3387f98fb`, `3b94bfc018e1b94ec84e8effd8a47b7fc2a7ab33`.
- Found and fixed a UI responsiveness issue: package enable/disable performed package-store and activation file I/O synchronously from the SwiftUI toggle. The callback is now `@Sendable` and runs in a detached user-initiated task; UI state updates after completion. Source commits: `c3bac4032b6fa15c766c70c85a883ed9a3f37ff8`, `2cd173c8e938057ebf4fd0c5fe88953180cf3b68`, `5abeeeda0ae2bbf8d9d6465c00304ae06d29a5e2`.
- Static review confirms package-removal and permission-revocation UI paths already run file operations in detached tasks; file-picker imports likewise run archive inspection/import off the main actor and use scoped URLs.
- Required proof remains: tests for revocation during event delivery, stop/start races, callback queue ordering, and snapshot clearing after Phase 4 exits. Source-only edits; no build/test/CI/Cargo/XCFramework/IPA/sign/install/device validation. Phase 4 OPEN; Phase 5 freeze unchanged; preserve original Minecraft app/worlds.

- Follow-up static concurrency review caught a non-Sendable activation-store object being captured by the newly backgrounded `@Sendable` callback. The callback now captures only the immutable activation-file URL and constructs the store on its worker thread. Commit: `2ca30fc0ea8c317b9ea4a6b2c3f9d4330a196430`. No build/test was run; compiler validation remains pending after Phase 4.
