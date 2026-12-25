# Swift MOD Core

このSwift PackageはiOSランチャーで使うMODメタデータと依存関係解決の基礎コード。Minecraftプロセスへコードを注入したり、Frameworkをロードしたりする機能は含まない。

## 含まれる機能

- MOD manifestのCodableモデル
- manifestのschemaVersion / ID / SemVer / 依存・競合宣言の基本検証
- 必須・任意依存の展開
- SemVerの3要素バージョンと `=` / `>` / `>=` / `<` / `<=` / `^` / `~` の範囲判定
- 依存関係を先に並べる決定的なロード順
- 依存循環、必須依存不足、バージョン不一致、競合の検出

## テスト

Swift 5.9以降で:

```sh
swift test
```

初期テスト7件をLinux上のSwiftツールチェーンで実行し、10件成功・0件失敗を確認した。これはSwift Packageのユニットテストであり、iOSアプリのビルド、iPhone実機、Minecraft連携、ネイティブMODロードのテストではない。

## 現在の制限

- SemVer prerelease/build metadataは未対応。
- 依存範囲は3桁の数値バージョンのみ。
- optional dependencyは存在しなければスキップする。存在するが範囲不一致の場合はエラーにする。
- manifestのJSON Schema検証、ZIP展開安全性、ファイルhash、Mach-O署名、Team ID検証は別コンポーネント。
- ロード順の出力は設計上の順番であり、実際のゲーム内ロード成功を意味しない。


## MinecraftへのURL引き渡し

`Sources/BedrockModCore/MinecraftDeepLink.swift` にUIKitが利用可能な場合だけコンパイルされる `MinecraftDeepLink.openServersTab` を追加した。Microsoftが文書化した `minecraft://openServersTab` をOSへ渡すだけで、Minecraftの起動完了やMODロード成功は保証しない。Linuxテスト環境ではUIKit分岐はコンパイル対象外であり、iPhone実機検証は未実施。
