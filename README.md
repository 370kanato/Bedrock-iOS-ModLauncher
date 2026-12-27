# Bedrock iOS Native Mod Launcher

目的はMinecraft Bedrock iOS版のゲームプロセス内でC/C++ネイティブMODを実行できる環境を作ることです。公式アドオン管理アプリは完成目標ではありません。

このプロジェクトは、技術的にネイティブMODを動かすことだけが目的ではありません。拡張性や遊び方の選択肢が限られがちなMinecraft統合版プレイヤーの不自由を減らし、統合版でもより自由に遊べる環境を作ることを目指します。プレイヤーを置き去りにせず、安全性・互換性・導入のしやすさも含めて「統合版勢を救う」ための基盤を作ります。

## 現状（2026-12-27）

**通常の非脱獄iOSで、独立ランチャーから別アプリのMinecraftプロセス内へ任意のネイティブMODをロードする、公開・公式・再現可能な経路はまだ確認できていません。** ローダー実装と並行して、IPA加工・署名条件の成立性を調べています。

iOS向けの既存例 HynisLoader は確認しましたが、RenderDragonリソース読み込みを変更する特定用途のtweakであり、汎用C/C++ MODローダーではありません。

「iOSでは絶対に不可能」と断定しているわけではありません。Decryptonite 0.8.44は購入済みIPAのiPhone上での取得・復号をうたいますが、closed-source public betaでiOS 27.2.1 / Minecraftでは未検証です。BuildBoxは.debからFramework / bundleを注入して署名する機能をうたい、Apple ID署名にも対応しますが、公開ソースがなくMinecraft向けFramework bundle形式は未検証です。FairPlayedの標準手順はMac/Xcodeを必要とします。通常のiOSアプリとして成立するロード経路とMinecraft実機でのMOD実行はまだ実証できていません。

### 直近の実装状態

- GitHub Actions run #6では、当時のmain commitでSwift testsとBootstrap / ModMenu / HelloMod framework buildが成功した。
- その後のModMenu catalog・presentation・Bootstrap diagnostic追加はPR #4で作業中。PR headのApple SDK build / XCTestはまだ未実行。
- BedrockModMenu.frameworkのbuild workflowにはcatalog resource同梱を追加済み。Minecraft IPAへのframework配置・再署名・Minecraft側の呼び出し元・ゲーム内UI entry pointは未実証。
- Bootstrapのstartup breadcrumbは Documents/BedrockIOSMods/bootstrap-status.txt に出力する設計。実機での出力は未確認。
## 最初の配布版

最初の配布版の範囲・合格条件・未対応機能は [v0.1.0 最初の配布版計画](docs/FIRST_RELEASE_PLAN.md) を参照。Minecraft内ModMenuとMinecraft IPAへの自動注入・再署名は未完成であり、検証前に完成版として配布しない。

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
- GitHub Actionsは通常使わない。IPA作成段階で必要な場合だけ事前通知し、一度だけ使用する
- Privateリポジトリを維持する

## ドキュメント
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
