# Android Preloader MOD Runtime API — ソース詳細解析

調査対象: LiteLDev/preloader-android の公開ソース（取得時点の main）。この解析はAndroid実装の理解であり、iOS上で同じ方式が動く証明ではない。

## 1. MODディレクトリとmanifest

確認ファイル: `src/pl/internal/ModManifest.cpp`

Preloaderが読むファイル名は `manifest.json`。解析対象はJSON objectで、少なくとも次を要求する。

- `type` が `preload-native`
- `entry` が空でない相対パス
- entry先が存在する通常ファイル
- entryファイル名が `.so` で終わる

entryパスは区切り文字を正規化し、絶対パス、空パス、`.`、`..` を含むパスを拒否する。iconは任意で、同様に相対パスと実ファイルを確認する。

表示名はmanifestの `name` が空ならMODフォルダ名を使う。作者とversionは任意文字列。MOD IDはmanifest内のidではなく、MODディレクトリ名を採用している。

重要: このPreloaderのmanifest parserで確認した項目に、依存MOD配列・競合宣言・ゲームバージョン範囲・署名情報はない。従ってiOS向け仕様でこれらを追加する場合は、LeviLauncherの現行Android形式そのものではなく、本プロジェクト独自の拡張仕様と明記する。

## 2. ロードと重複防止

確認ファイル: `src/pl/internal/ModManager.cpp`、`LoadedModRegistry.cpp`

- library pathを正規化し、既にUnloaded以外の状態で登録されていれば二重ロードを避ける。
- `dlopen` でロードし、失敗時は `dlerror()` をログに記録。
- ロード済みエントリをregistryへ登録。
- registryはmutexで保護され、登録順のpath配列も保持する。
- snapshotを取得してからライフサイクル処理を行う。

この重複キーはMOD IDではなく正規化されたライブラリパス。フォルダ名が同じでも異なるpathなら同一性の扱いは異なる。

## 3. 登録方式とABI

確認ファイル: `src/pl/internal/NativeModLifecycle.cpp`、`include/pl/Mod.hpp`

Preloaderは次の順で登録方式を探す。

1. C++ registration symbol: `PLGetModRegistration`
2. C lifecycle: `PLMod_Load` 等
3. legacy entry: `LeviMod_Load`

C++ registrationは `pl::mod::ModRegistration` を返し、instanceとload/enable/disable/unload関数ポインタを持つ。関数は `bool` を返す。C++ライフサイクル関数の呼び出しは例外捕捉され、例外時は失敗ログとなる。loadが失敗すると登録エントリ作成も失敗する。

`ModContext` はJavaVM、MOD情報、logger、MOD root pathを持ち、data/config/resourcesディレクトリをMOD root配下に提供する。現在実行中のMODは `NativeMod::current()` から取得できる。

### iOS向け設計への反映

AndroidのC++クラス、std::string、std::filesystem、JavaVM、例外、C++コンパイラABIをそのままiOS SDKの安定境界にしない。iOS向け案では、Cシンボルと固定幅整数、struct_size、opaque pointer、関数ポインタを使うC ABIを検討する。ただし、これはABI境界の設計案にすぎず、Minecraftにロードさせる手段は別問題。

## 4. Lifecycle順序と失敗の扱い

- `EnableLoadedMods()` は登録順のsnapshotを走査し、Loaded状態のLifecycle/C++Lifecycleのみenableする。
- `DisableAndUnloadLoadedMods()` はキー配列をreverseして後ろから処理する。
- Enabledならdisableし、その後unloadを試みる。
- 成功時のみregistry状態を更新する。
- unload後にMod Menu登録とfloating menu button visibilityを解除する。
- C++ lifecycle callbackで例外が起きた場合はcatchしてfalse扱い。通常のC lifecycle関数はC++例外捕捉ラッパーと同じ保証があるとは読み取れない。

## 5. 依存関係についての結論

確認したAndroid Preloaderのmanifest parserとModManagerには、依存関係を解決する処理は見当たらない。登録順を使ったenable、逆順unloadはあるが、それだけで依存グラフを理解しているとはいえない。

iOSランチャーでは独自に以下を持たせる価値がある。

- required dependency ID + semver range
- optional dependency
- conflict ID
- 依存循環検出
- topological load order
- 逆順 unload
- missing / incompatible / cycle / conflict を個別エラー化

これはAndroid Preloaderの既存機能の移植ではなく、iOS側で追加する設計要件。

## 6. 参照した公開ソース

- https://github.com/LiteLDev/preloader-android/blob/main/src/pl/internal/ModManifest.cpp
- https://github.com/LiteLDev/preloader-android/blob/main/src/pl/internal/ModManager.cpp
- https://github.com/LiteLDev/preloader-android/blob/main/src/pl/internal/LoadedModRegistry.cpp
- https://github.com/LiteLDev/preloader-android/blob/main/src/pl/internal/NativeModLifecycle.cpp
- https://github.com/LiteLDev/preloader-android/blob/main/include/pl/Mod.hpp
- https://docs.levimc.org/LeviLauncher/android/guide/developer

## 7. 未検証

- このAndroidコードをiOS用にビルドできるか（そのままではAndroid固有依存があるため対象外）
- iOSでMinecraftプロセスにローダーを導入できるか
- iOS向けC ABIを実際のMinecraft内部APIに接続できるか
- 実機でのロード、クラッシュ隔離、アンロード安全性
