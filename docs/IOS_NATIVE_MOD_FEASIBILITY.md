# iOS Native MOD 実現性の検証計画

## 検証したい問い
通常のiOS環境で、Minecraft Bedrock iOS版のゲームプロセス内に第三者のC/C++ネイティブMODをロードできる、公式かつ実証可能な経路が存在するか。

## 現在の仮説
通常のiOSアプリは他アプリのプロセスやメモリへ自由にアクセスできません。Minecraft iOS版に第三者ネイティブMODローダー用の公式APIがあることも未確認です。そのため、Android版Preloaderと同じ方式は通常のiOS環境では大きな障壁があると考えます。

## 検証項目
1. Minecraft iOS版の公式開発者向け資料にネイティブMOD / プラグインAPIがあるか。
2. Microsoft / Minecraftが第三者コードのゲームプロセス内ロードを正式にサポートしているか。
3. サポートがある場合、必要な署名、entitlement、配布条件、対応OS・ゲームバージョン。
4. AppleのApp Sandbox / アプリ拡張の仕組みと両立するか。
5. 公開された公式APIだけで最小のネイティブMODをロードできるか。

## 成功条件
- 公式に許可された連携経路が文書で確認できる。
- iPhone実機でMinecraftを起動できる。
- テスト用ネイティブMODがMinecraftプロセス内で実行されたことをログ等で確認できる。
- MODを無効化した状態で同じゲームが通常起動する。

## 失敗・保留条件
- 公式APIが存在しない、または第三者ネイティブコードのロードを許可していない。
- 必要な権限が一般のApp Store / SideStoreアプリでは得られない。
- Minecraftアプリの改変や他アプリへのプロセス注入を必要とする。

この場合は通常の非脱獄iOSでは実現不可または未解決と判定し、ランチャーUIだけを完成版と呼びません。

## 参考資料
- LeviLauncher Android Native Mod Quick Start: https://docs.levimc.org/LeviLauncher/android/guide/developer
- How Mods Are Loaded: https://levimc.org/LeviLauncher/concepts/mod-loading
- Apple App Sandbox: https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox
- Apple Platform Security: https://support.apple.com/guide/security/security-of-runtime-process-sec15bfe098e/web
