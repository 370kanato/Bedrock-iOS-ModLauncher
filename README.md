# Bedrock iOS Native Mod Launcher

目的はMinecraft Bedrock iOS版のゲームプロセス内でC/C++ネイティブMODを実行できる環境を作ることです。公式アドオン管理アプリは完成目標ではありません。

## 現状
通常のiOSアプリは別アプリのプロセスやメモリへ自由にアクセスできません。Minecraft iOS版に第三者ネイティブMOD用の公式ローダーAPIがあるかも未確認です。実現性は未確認・高リスクとして最初に検証します。

## 目標
- Minecraft Bedrockを実際に起動する
- ゲームプロセス内でネイティブMODを実行する
- iOS向けMODローダーとC/C++ SDKを開発する
- MODの依存関係、互換性、有効・無効を管理する

## 方針
- LeviLauncher AndroidとPreloader Androidを解析する
- Android APK、Java/Kotlin、Android用.soはそのまま移植できない
- SideStoreで署名しても他アプリへのプロセスアクセス権は得られない
- 脱獄や非公開APIを前提にしない
- UIやファイル管理だけで完成扱いにしない
- GitHub Actionsは当面使わない

## ドキュメント
- [ロードマップ](docs/ROADMAP.md)
- [iOSの制約](docs/IOS_LIMITATIONS.md)
- [ネイティブMOD実現性](docs/IOS_NATIVE_MOD_FEASIBILITY.md)
- [Android Preloader解析](docs/ANDROID_PRELOADER_ANALYSIS.md)
- [MODパッケージ仕様](docs/MOD_FORMAT.md)
