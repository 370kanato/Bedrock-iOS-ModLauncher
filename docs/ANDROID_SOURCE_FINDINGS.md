# LeviLauncher Android ソースコード解析 — 詳細調査

調査対象：公開リポジトリ LiteLDev/LeviLauncher-Android と LiteLDev/preloader-android の公開ソース。調査時点の確認内容を記録する。これはiOSで実装可能という証明ではない。

## 1. Android側の実際のロード経路

### ランチャー側（Java）

`app/src/main/java/org/levimc/launcher/core/mods/ModNativeLoader.java` を確認。

処理の流れ：
1. 現在のMinecraftインスタンスとMODディレクトリを確認する。
2. 有効化されたMOD一覧を取得する。
3. Minecraftバージョン互換性を判定する。
4. MODのネイティブライブラリを作業用キャッシュへ準備する。
5. ライブラリを読み取り専用にする。
6. `System.load(absolutePath)` で共有ライブラリをロードする。
7. Preloaderが利用可能なら、MODの初期化処理を呼ぶ。
8. ロード結果をUIへ通知し、古いキャッシュを整理する。

このコードはAndroidのJavaランタイムとAndroidアプリ内のネイティブライブラリロード機構を使う。iOSから同じJavaコードを使うことはできない。

## 2. Preloader側（C++）

`src/pl/internal/NativeModLifecycle.cpp` を確認。

主な処理：
- `dlopen()` でMODライブラリのハンドルを取得する。
- `dlsym()` でエントリポイントを解決する。
- C++登録シンボル `PLGetModRegistration` を探す。
- C++ライフサイクル登録がなければ、旧式の `PLMod_Load` / `LeviMod_Load` も確認する。
- `load` / `enable` / `disable` / `unload` の各段階を呼び出す。
- MODごとのコンテキスト、ログ、Mod Menu所有者情報を管理する。
- 例外を捕捉し、失敗をログに残す。

## 3. SDK公開API

`include/pl/Mod.hpp` を確認。

公開概念：
- `ModInfo`：ID、表示名、作者、バージョン、ファイルパス等
- `ModContext`：JavaVM、ログ、MODデータ・設定・リソースディレクトリ
- `NativeMod`：ロード状態、ID、名前、作者、バージョン、ファイル情報
- `ModRegistration`：インスタンスと各ライフサイクル関数
- `PL_REGISTER_MOD`：MOD登録用マクロ
- `PLGetModRegistration`：Preloaderが解決する登録シンボル

## 4. iOSへそのまま移せない理由

- Java / Android Runtime / JNI / JavaVM依存はiOSにはない。
- Android NDKの.soはiOSのMach-O形式の動的ライブラリではない。
- Androidの `System.load` とAndroid linkerの挙動をiOSで再利用できない。
- Preloaderの現行ソースはAndroid向け実装であり、Minecraft内部シンボルやAndroid実行環境に依存する。
- C++のライフサイクル設計やmanifestの概念は参考にできるが、ゲームへのロード経路は別途成立させる必要がある。

## 5. iOS側の設計判断（現段階）

Minecraftアプリの外にある通常のiOSランチャーが、別アプリであるMinecraftのプロセス内に任意のC++コードをロードする公開APIは確認できていない。Appleのアプリ拡張はホストアプリとは別プロセスで動作するため、それ自体はMinecraftプロセス内MODローダーにはならない。

したがって、今すぐiOS版 `dlopen` ローダーやMOD ABIを書き始めても、Minecraftにロードさせる手段がなければ動作する成果にならない。先に公式の拡張ポイント、Minecraft側の対応、Appleの署名・サンドボックス要件を検証する。

## 6. 次に必要な調査

1. Minecraft Bedrock iOS版の公式拡張ポイントの有無。
2. MicrosoftがiOS上でゲームプロセス内の第三者ネイティブコードをサポートしているか。
3. 公式に許可されたローダー／プラグイン契約がある場合、そのABIと署名条件。
4. 公式経路が見つからない場合、通常の非脱獄iOSでの実現性は「現状不可または未解決」と判定する。

## 参照した公開ソース

- LeviLauncher Android: https://github.com/LiteLDev/LeviLauncher-Android
- ModNativeLoader.java: https://github.com/LiteLDev/LeviLauncher-Android/blob/main/app/src/main/java/org/levimc/launcher/core/mods/ModNativeLoader.java
- Preloader Android: https://github.com/LiteLDev/preloader-android
- NativeModLifecycle.cpp: https://github.com/LiteLDev/preloader-android/blob/main/src/pl/internal/NativeModLifecycle.cpp
- Mod.hpp: https://github.com/LiteLDev/preloader-android/blob/main/include/pl/Mod.hpp
- Android native mod developer guide: https://docs.levimc.org/LeviLauncher/android/guide/developer
- Apple app extensions: https://developer.apple.com/documentation/extensionfoundation/adding-support-for-app-extensions-to-your-app
