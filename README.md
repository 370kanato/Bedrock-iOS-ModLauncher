# Bedrock iOS Native Mod Launcher

目的はMinecraft Bedrock iOS版のための汎用MODプラットフォームを作ることです。プレイヤーがMODを導入・管理できるだけでなく、第三者の開発者がF3相当のデバッグ、HUD、ゲームプレイ拡張、エンティティ、描画最適化、パフォーマンス計測など、多様なMODを開発・配布できるSDKと基盤を目指します。

このプロジェクトは、技術的にネイティブMODを動かすことだけが目的ではありません。拡張性や遊び方の選択肢が限られがちなMinecraft統合版プレイヤーの不自由を減らし、統合版でもより自由に遊べる環境を作ることを目指します。プレイヤーを置き去りにせず、安全性・互換性・導入のしやすさも含めて「統合版勢を救う」ための基盤を作ります。

## 現状（2026-12-30）

- BootstrapとModMenuを組み込んだ別テストIPAをiPhone 16e / iOS 27.2.1で起動し、Minecraft内のModsボタンとModMenu表示を確認済み。
- HelloMod / Bootstrap / ModMenuのarm64 FrameworkはCIでビルド済み。実機ではHelloModのregistration取得とload/enable callbackログを確認済み（ログ上で各callbackが複数回記録された理由は未確定）。disable/unloadや一般的なゲームAPIは未検証。
- 現在の実機確認はModMenu統合までであり、Fly・F3・HUD・Entity・Render等のMinecraftゲームAPIが利用可能になったことを意味しない。
- **通常の非脱獄iOSで、任意のネイティブMODを自由に追加・実行できる汎用環境はまだ完成していない。** 現行ネイティブMODは署名済みホストアプリ内のFramework同梱を前提としている。

### 更新・保守方針

BeMod本体、Bootstrap ABI、ModMenu、Minecraft Adapter、SDK、各MODを独立してversioningする設計に加え、署名付きfeed検証、Ed25519鍵ローテーション・失効、bounded artifact download、互換性検査、sequence anti-replay、.bemodのhealth-gated install/rollbackに対応する更新クライアントのソースを実装済み。詳細は [Update Architecture](docs/UPDATE_ARCHITECTURE.md) を参照。ただし、production trust rootの組み込み、Keychain等に固定したanti-rollback state、アプリ起動時の復旧ゲート接続、更新UI、ホストFramework/IPAの置換は未完了であり、更新クライアントはまだアプリに統合されていない。現状の更新ソースは.wasm/.bedatapackを含むinstallable .bemodパッケージ向けで、ホスト本体やネイティブFrameworkの更新はiOS署名制約により新しい署名済みIPAが必要。

### Filesアプリからの .bemod 取り込み（実装済みソース・未実機検証）

- IPAパッケージャーはMinecraft本体のInfo.plistに `UIFileSharingEnabled` と `LSSupportsOpeningDocumentsInPlace` を設定し、アプリのDocumentsをFilesアプリに公開する。
- FilesアプリでMinecraftのDocuments内にある `BedrockIOSMods/Incoming/` へ `.bemod` または `.zip` をコピーする。
- ゲーム内ModMenuを開くとパッケージストアがIncomingを走査し、manifestとアーカイブを検証して `BedrockIOSMods/Packages/<MOD-ID>/<VERSION>/` に保存する。
- 取り込み成功または同一ID・versionの重複ファイルは `BedrockIOSMods/Imported/` へ移動する。不正なファイルはIncomingに残す。
- ModMenuからの直接Importと、保存済みパッケージの削除にも対応する。
- **この経路はv2 resource/WASM packageの検証・保存まで。WASM実行やゲームプレイへの反映は未実装。** ネイティブFramework MODは引き続き署名済みIPAへの同梱が必要。
- 過去のPR head（commit `9ded73070f53e8be864a9cd4407e44f09f025439`）ではGitHub Actions run [52482339164](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52482339164) の全17工程が成功し、Swift全テスト、IPA packager構文検査、Bootstrap / ModMenu / HelloMod arm64 Framework build、archive / provenance / SHA-256検査、成果物uploadを確認済み。これは過去のCI検証であり、現在のfeature branchや今回の追加変更を検証したものではない。最新IPAの再パッケージ・署名・インストールやFilesアプリからの実機取り込み成功も意味しない。今回のビルド凍結中は新たなCI・build・testを実行していない。

iOS向けの既存例 HynisLoader は確認しましたが、RenderDragonリソース読み込みを変更する特定用途のtweakであり、汎用C/C++ MODローダーではありません。

「iOSでは絶対に不可能」と断定しているわけではありません。Decryptonite 0.8.44は購入済みIPAのiPhone上での取得・復号をうたいますが、closed-source public betaでiOS 27.2.1 / Minecraftでは未検証です。BuildBoxは.debからFramework / bundleを注入して署名する機能をうたい、Apple ID署名にも対応しますが、公開ソースがなくMinecraft向けFramework bundle形式は未検証です。FairPlayedの標準手順はMac/Xcodeを必要とします。通常のiOSアプリとして成立するロード経路とMinecraft実機でのMOD実行はまだ実証できていません。

## 目標
- Minecraft Bedrockを実際に起動する
- ゲームプロセス内でネイティブMODを実行する
- iOS向けMODローダーとC/C++ SDKを開発する
- MODの依存関係、互換性、有効・無効を管理する

## 方針
- LeviLauncher AndroidとPreloader Androidを解析する
- Android APK、Java/Kotlin、Android用.soはそのまま移植できない
- SideStoreで署名しても他アプリへのプロセスアクセス権は得られない
- 脱獄や非公開APIを前提にしない。方式変更には別途判断が必要
- UIやファイル管理だけで完成扱いにしない
- GitHub Actionsは `workflow_dispatch`、`audit/**` へのpush、`audit/**` をbaseとするPR更新で起動する。PRブランチへのpushはPRイベントとして自動検証されるため、Actionsの実行回数を抑える場合は変更をまとめてからpushする。IPA作成・実機テスト用の実行前には事前に伝える
- Privateリポジトリを維持する

## ドキュメント
- [開発環境・再現可能なビルド手順](docs/DEVELOPMENT_ENVIRONMENT.md)
- [MOD開発者ガイド（ドラフト）](docs/DEVELOPER_GUIDE.md)
- [プラットフォーム全体設計](docs/PLATFORM_FOUNDATION.md)
- [API Capability Registry](docs/API_CAPABILITY_REGISTRY.md)
- [F3 Debug MOD仕様](docs/F3_DEBUG_MOD_SPEC.md)
- [Entity Culling / Performance MOD仕様](docs/PERFORMANCE_CULLING_MOD_SPEC.md)
- [Litematica風設計図・建築支援MOD仕様](docs/LITEMATICA_STYLE_SCHEMATICS_SPEC.md)
- [初回実機MOD runtime検証チェックリスト](docs/FIRST_RUNTIME_TEST_CHECKLIST.md)
- [ロードマップ](docs/ROADMAP.md)
- [IPA内蔵ModMenu設計](docs/MOD_MENU_DESIGN.md)
- [iOSの制約](docs/IOS_LIMITATIONS.md)
- [SideStoreの役割とIPA方式の成立条件](docs/SIDESTORE_ROLE_AND_IPA_PIPELINE.md)
- [Swift MOD Core](docs/SWIFT_CORE.md)
- [検証ログ](docs/VALIDATION_LOG.md)
- [Microsoft公式Bedrock拡張モデル調査](docs/MICROSOFT_OFFICIAL_EXTENSIBILITY.md)
- [ネイティブMOD実現性](docs/IOS_NATIVE_MOD_FEASIBILITY.md)
- [iOSネイティブMOD runtime設計・安全ゲート](docs/IOS_NATIVE_MOD_RUNTIME_DESIGN.md)
- [iOSアーキテクチャ案](docs/IOS_ARCHITECTURE_OPTIONS.md)
- [iPhone上でのIPA加工・dylib注入調査](docs/ON_DEVICE_IPA_INJECTION_RESEARCH.md)
- [Bootstrap・ネイティブMODローダー仕様](docs/BOOTSTRAP_AND_MOD_LOADER_SPEC.md)
- [Bootstrap Framework build target](docs/BOOTSTRAP_FRAMEWORK_BUILD.md)
- [iOSネイティブMOD manifest案](docs/MOD_MANIFEST_DRAFT.md)
- [Android Preloader解析](docs/ANDROID_PRELOADER_ANALYSIS.md)
- [Android MOD Runtime API詳細解析](docs/MOD_RUNTIME_API_ANALYSIS.md)
- [iOS manifest Schema案](docs/MOD_MANIFEST_SCHEMA.md)
- [manifest JSON Schema](schemas/ios-mod-manifest.schema.json)
- [manifestサンプル](examples/sample-mod.json)
- [Android実装のソース解析](docs/ANDROID_SOURCE_FINDINGS.md)
- [MODパッケージ仕様](docs/MOD_FORMAT.md)
- [MODパッケージ検査](docs/MOD_PACKAGE_INSPECTION.md)
- [後付けMOD runtimeパッケージ v2 validator](Sources/BedrockModCore/InstallableModPackageInspector.swift)
- [後付けMOD ZIP installer](Sources/BedrockModCore/InstallableModArchiveInstaller.swift)
- [後付けMOD ZIP installer tests](Tests/BedrockModCoreTests/InstallableModArchiveInstallerTests.swift)
- [後付けMOD manifest v2 schema](schemas/installable-mod-manifest-v2.schema.json)
- [後付けMOD validator tests](Tests/BedrockModCoreTests/InstallableModPackageInspectorTests.swift)
- [ZIPアーカイブ処理](docs/ZIP_ARCHIVE_RESEARCH.md)

## 実装
- [Swift Package](Package.swift)
- [manifest model](Sources/BedrockModCore/ModManifest.swift)
- [manifest validator](Sources/BedrockModCore/ModManifestValidator.swift)
- [dependency resolver](Sources/BedrockModCore/DependencyResolver.swift)
- [Mach-O inspector](Sources/BedrockModCore/MachOFrameworkInspector.swift)
- [Framework bundle inspector](Sources/BedrockModCore/FrameworkBundleInspector.swift)
- [MOD package inspector](Sources/BedrockModCore/ModPackageInspector.swift)
- [MOD package inspection contract](docs/MOD_PACKAGE_INSPECTION.md)
- [SHA-256 implementation](Sources/BedrockModCore/SHA256Hasher.swift)
- [Package checksum verifier](Sources/BedrockModCore/ModPackageChecksumVerifier.swift)
- [ZIP archive installer](Sources/BedrockModCore/ModArchiveInstaller.swift)
- [ZIP metadata preflight](Sources/BedrockModCore/ModArchivePreflight.swift)
- [Raw ZIP central-directory preflight](Sources/BedrockModCore/ZIPCentralDirectoryPreflight.swift)
- [Raw ZIP preflight tests](Tests/BedrockModCoreTests/ZIPCentralDirectoryPreflightTests.swift)
- [IPA read-only inspector](Sources/BedrockModCore/IPAArchiveInspector.swift)
- [IPA inspection scope and limitations](docs/IPA_ARCHIVE_INSPECTION.md)
- [Mach-O load-command patch preflight](docs/MACHO_PATCH_PREFLIGHT.md)
- [Mach-O load-command editor](docs/MACHO_LOAD_COMMAND_EDITOR.md)

- [IPA embedded Framework inspection](docs/IPA_EMBEDDED_FRAMEWORK_INSPECTION.md)
- [IPA signing order plan](docs/IPA_SIGNING_ORDER_PLAN.md)
- [Signing backend source audit](docs/SIGNING_BACKEND_AUDIT.md)
- [MOD activation configuration](docs/MOD_ACTIVATION_CONFIGURATION.md)
- [MOD runtime load plan](docs/MOD_RUNTIME_LOAD_PLAN.md)
- [Embedded Bootstrap load order](docs/IPA_BOOTSTRAP_LOAD_ORDER.md)
- [Embedded code-signature metadata](docs/CODE_SIGNATURE_METADATA.md)
- [SideSign / CodeSignKit source audit](docs/SIDESIGN_CODE_AUDIT.md)
- [IPA inspector tests](Tests/BedrockModCoreTests/IPAArchiveInspectorTests.swift)
- [Mach-O patch readiness inspector](Sources/BedrockModCore/MachOPatchReadinessInspector.swift)
- [Mach-O patch readiness tests](Tests/BedrockModCoreTests/MachOPatchReadinessInspectorTests.swift)
- [Mach-O load-command editor](Sources/BedrockModCore/MachOLoadCommandEditor.swift)
- [Mach-O load-command editor tests](Tests/BedrockModCoreTests/MachOLoadCommandEditorTests.swift)
- [IPA signing plan builder](Sources/BedrockModCore/IPASigningPlanBuilder.swift)
- [IPA signing plan tests](Tests/BedrockModCoreTests/IPASigningPlanBuilderTests.swift)
- [IPA embedded Framework inspector](Sources/BedrockModCore/IPAEmbeddedFrameworkInspector.swift)
- [IPA embedded Framework tests](Tests/BedrockModCoreTests/IPAEmbeddedFrameworkInspectorTests.swift)
- [MOD activation store](Sources/BedrockModCore/ModActivationStore.swift)
- [MOD activation tests](Tests/BedrockModCoreTests/ModActivationStoreTests.swift)
- [MOD manifest validator tests](Tests/BedrockModCoreTests/ModManifestValidatorTests.swift)
- [MOD runtime load plan builder](Sources/BedrockModCore/ModRuntimeLoadPlanBuilder.swift)
- [MOD runtime load plan tests](Tests/BedrockModCoreTests/ModRuntimeLoadPlanBuilderTests.swift)
- [Bootstrap load-order inspector](Sources/BedrockModCore/IPABootstrapLoadOrderInspector.swift)
- [Bootstrap load-order validation](docs/IPA_BOOTSTRAP_LOAD_ORDER.md)
- [Bootstrap load-order tests](Tests/BedrockModCoreTests/IPABootstrapLoadOrderInspectorTests.swift)
- [Mach-O code-signature blob locator](Sources/BedrockModCore/MachOCodeSignatureBlobLocator.swift)
- [Mach-O code-signature locator tests](Tests/BedrockModCoreTests/MachOCodeSignatureBlobLocatorTests.swift)
- [Code-signature blob inspector](Sources/BedrockModCore/CodeSignatureBlobInspector.swift)
- [Code-signature inspector tests](Tests/BedrockModCoreTests/CodeSignatureBlobInspectorTests.swift)
- [Minecraft URL handoff helper](Sources/BedrockModCore/MinecraftDeepLink.swift)
- [native MOD ABI draft](include/BIModAPI.h)
- [Bootstrap C loader source](Sources/BedrockBootstrap/Bootstrap.c)
- [Bootstrap Framework Xcode project](BedrockBootstrap.xcodeproj/project.pbxproj)
- [Bootstrap Framework umbrella header](Sources/BedrockBootstrap/include/BedrockBootstrap.h)
- [Bootstrap public API](Sources/BedrockBootstrap/include/BIBootstrap.h)
