# Bedrock iOS Native Mod Launcher

目的はMinecraft Bedrock iOS版のゲームプロセス内でC/C++ネイティブMODを実行できる環境を作ることです。公式アドオン管理アプリは完成目標ではありません。

## 現状（2026-12-25）

**通常の非脱獄iOSで、独立ランチャーから別アプリのMinecraftプロセス内へ任意のネイティブMODをロードする、公開・公式・再現可能な経路はまだ確認できていません。** そのためローダー実装は保留し、実現性の調査を優先しています。

iOS向けの既存例 HynisLoader は確認しましたが、RenderDragonリソース読み込みを変更する特定用途のtweakであり、汎用C/C++ MODローダーではありません。非脱獄向け手順もMinecraft IPAへのライブラリ注入を前提とするため、独立ランチャー方式とは異なります。

「iOSでは絶対に不可能」と断定しているわけではありません。公開資料で通常のiOSアプリとして成立する正式なロード経路を確認できていない、という現在の調査結果です。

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
- GitHub Actionsは当面使わない
- Privateリポジトリを維持する

## ドキュメント
- [ロードマップ](docs/ROADMAP.md)
- [iOSの制約](docs/IOS_LIMITATIONS.md)
- [SideStoreの役割とIPA方式の成立条件](docs/SIDESTORE_ROLE_AND_IPA_PIPELINE.md)
- [Swift MOD Core](docs/SWIFT_CORE.md)
- [検証ログ（実施済み／未実施）](docs/VALIDATION_LOG.md)
- [Microsoft公式Bedrock拡張モデル調査](docs/MICROSOFT_OFFICIAL_EXTENSIBILITY.md)
- [ネイティブMOD実現性と調査結果](docs/IOS_NATIVE_MOD_FEASIBILITY.md)
- [iOSアーキテクチャ案（独立ランチャー／ゲーム内ローダー）](docs/IOS_ARCHITECTURE_OPTIONS.md)\n- [iPhone上でのIPA加工・dylib注入調査](docs/ON_DEVICE_IPA_INJECTION_RESEARCH.md)
- [Bootstrap・ネイティブMODローダー仕様](docs/BOOTSTRAP_AND_MOD_LOADER_SPEC.md)
- [iOSネイティブMOD manifest案](docs/MOD_MANIFEST_DRAFT.md)
- [Android Preloader解析](docs/ANDROID_PRELOADER_ANALYSIS.md)
- [Android MOD Runtime API詳細解析](docs/MOD_RUNTIME_API_ANALYSIS.md)
- [iOS manifest Schema案](docs/MOD_MANIFEST_SCHEMA.md)
- [manifest JSON Schema](schemas/ios-mod-manifest.schema.json)
- [manifestサンプル](examples/sample-mod.json)
- [Android実装のソース解析](docs/ANDROID_SOURCE_FINDINGS.md)
- [MODパッケージ仕様](docs/MOD_FORMAT.md)

- [iOSランチャーのデータモデル案](docs/IOS_LAUNCHER_DATA_MODEL.md)
- [Minecraft URLディープリンク実機テスト計画](docs/IOS_DEEPLINK_TEST_PLAN.md)
- [ネイティブMOD ABIヘッダー案（未検証ドラフト）](include/BIModAPI.h)

- [Swift MOD Coreの仕様とテスト範囲](docs/SWIFT_CORE.md)

Swift Package: [Package.swift](Package.swift) · [MOD manifest model](Sources/BedrockModCore/ModManifest.swift) · [manifest validator](Sources/BedrockModCore/ModManifestValidator.swift) · [dependency resolver](Sources/BedrockModCore/DependencyResolver.swift) · [Minecraft URL handoff helper](Sources/BedrockModCore/MinecraftDeepLink.swift) · [unit tests](Tests/BedrockModCoreTests/DependencyResolverTests.swift)
