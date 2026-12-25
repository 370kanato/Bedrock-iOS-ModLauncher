# LeviLauncher Android / Preloader 解析メモ

## 公開仕様で確認できること
LeviLauncher AndroidはMinecraft Bedrock Androidのゲームプロセス内でネイティブMOD（.so）をロードします。Android向けの開発経路はLeviLaminaとは別で、Preloader Android SDKを使います。

- MODはAndroidネイティブ共有ライブラリ（.so）。
- SDKの公開APIはpl::名前空間を中心に提供される。
- MODはPL_REGISTER_MODで登録する。
- load()が必須のライフサイクル入口。enable() / disable() / unload()は任意。
- ll::mod::NativeMod::current()から現在のMODコンテキストを取得する。
- 設定API、Mod Menu連携、Android向けパッケージング例が公開されている。
- Androidテンプレートはarm64-v8aを対象にCMake / Android NDKでビルドする。

## iOS移植時にそのまま使えないもの
- Android APK / Java / Kotlin / JNI。
- Android NDKでビルドされた.soバイナリ。
- AndroidのActivity / Service / linker / loaderに依存する実装。
- Android固有のプロセス起動・ファイル配置・権限モデル。

## 移植の考え方
1. **MODメタデータ**：名前、作者、バージョン、対象ゲームビルド、依存関係。
2. **ライフサイクル**：ロード、初期化、有効化、無効化、終了。
3. **API面**：ログ、設定、イベント、UI連携。
4. **ローダー実装**：OS固有。Android PreloaderとiOS実装は別物。
5. **Minecraft内部アクセス**：ゲームビルドに強く依存し、iOSでのアクセス経路は未確認。

## 重要な注意
Androidの.soとiOSのネイティブライブラリは、同じarm64 CPU向けでもバイナリ形式・ABI・OS APIが異なります。名前変更や再パッケージだけでは移植できません。この資料は公開仕様の調査メモであり、iOSで同等ローダーを実装できる証拠ではありません。
