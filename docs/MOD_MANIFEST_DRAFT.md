# iOS Native MOD Package Manifest — Draft 0.1

状態: 設計案のみ。実装・ローダー互換性・実機ロードは未確認。

## 目的

Minecraft Bedrock iOS向けネイティブMODのメタデータと互換性を共通形式で表す。Add-On（.mcpack / .mcaddon）ではなく、Minecraftプロセス内で実行されるネイティブコードを対象とする。

## パッケージ案

拡張子案: `.iosmod`（ZIPコンテナ）

```text
ExampleMod.iosmod
├── mod.json
├── Frameworks/
│   └── ExampleMod.framework/
│       ├── Info.plist
│       └── ExampleMod
├── Resources/
│   └── icon.png
└── Checksums/
    └── SHA256SUMS
```

このパッケージは配布・検証用の案であり、インストール済みMinecraftのDocumentsへFrameworkを展開すればロードできる、という意味ではない。現行iOSの署名条件では、Minecraftアプリの署名済みバンドルに組み込み、ホストアプリと整合する形で署名する方式が必要になる可能性がある。

## mod.json サンプル

```json
{
  "schemaVersion": 1,
  "id": "org.example.samplemod",
  "name": "Sample Native MOD",
  "version": "0.1.0",
  "description": "Native MOD package format test.",
  "authors": ["Example Author"],
  "target": {
    "platform": "ios",
    "game": "minecraft-bedrock",
    "architectures": ["arm64"],
    "minecraftVersions": [">=1.21.0"]
  },
  "loader": {
    "id": "bedrock-ios-native-loader",
    "apiVersion": "0.1"
  },
  "binary": {
    "kind": "framework",
    "path": "Frameworks/ExampleMod.framework",
    "entrySymbol": "BIModGetRegistration"
  },
  "dependencies": [],
  "capabilities": [],
  "signature": {
    "required": true,
    "teamIdPolicy": "must-match-host-app-after-packaging"
  },
  "checksums": {
    "algorithm": "sha256",
    "file": "Checksums/SHA256SUMS"
  }
}
```

## フィールド案

| フィールド | 意味 |
|---|---|
| schemaVersion | manifest形式のバージョン |
| id | 逆ドメイン形式の一意ID |
| version | MOD自身のSemVer |
| target.platform | iOS |
| target.architectures | 対応CPU ABI |
| target.minecraftVersions | 対応Minecraftバージョン |
| loader.id / apiVersion | 必須ローダーとAPI互換性 |
| binary.kind | iOSではFrameworkを想定（要検証） |
| binary.path | パッケージ内Frameworkの相対パス |
| binary.entrySymbol | ローダーが参照する登録関数 |
| dependencies | 必須MOD IDとバージョン範囲 |
| capabilities | MODが必要とする権限・機能の宣言 |
| signature.teamIdPolicy | 最終アプリ署名時のTeam ID条件 |

## ライフサイクルAPI案

Android Preloaderの概念を参考に、以下を候補とする。ただし、iOS実行方式が成立するまではABIを確定しない。

- `getRegistration()`: MOD情報と関数群を返す。
- `load(context)`: MODの初期化。
- `enable()`: 有効化。
- `disable()`: 停止。
- `unload()`: リソース解放。

MODは初期化失敗を返せること、ローダーは失敗したMODを他MODと分離して記録できることを要件候補とする。

## Checksums/SHA256SUMS形式

- 1行につき `64桁の小文字hex`、半角スペース2個、package rootからの相対パスを記載する。
- `mod.json`、FrameworkのInfo.plist / executable、Resourcesを含むすべてのregular fileを列挙する。
- `Checksums/SHA256SUMS` 自身は循環参照を避けるため列挙しない。
- 余分なpath、重複path、欠落path、hash mismatch、symlink、制御文字入りpathは拒否する。
- この同梱hash一覧はpublisher authenticityを保証しない。配布元の信頼性には別途署名検証または信頼できる配布経路が必要。

## セキュリティ要件案

- ZIP内のパストラバーサル（`../`）を拒否する。
- manifestのサイズ・文字数・配列数を制限する。
- すべてのバイナリとリソースのSHA-256を検証する。
- 未知のcapabilityは拒否または無効扱いにする。
- 署名検証とTeam ID整合性を、ロード前の必須条件とする。
- MODは任意コードであり、信頼できない配布元のものを実行しない。

## 未決定事項

1. iOSのホストMinecraftへFrameworkを組み込める実際の方法。
2. ローダーをMinecraftプロセス内へ配置する方法。
3. MODごとのFrameworkをロードする際のdyld / code signing制約。
4. MOD間依存関係と初期化順序。
5. Minecraftバージョンごとの内部ABIの検証方法。
6. 既存のAndroid `.levipack` との互換性をどの程度持たせるか。

## 完成条件

- 実際にMinecraftプロセス内でロードできる最小Frameworkがある。
- manifestの検証に成功する。
- 登録・load・enable・disable・unloadが実機ログで確認できる。
- 不正manifest、署名不一致、ABI不一致を安全に拒否できる。

この条件を満たすまでは「仕様案」であり、実装済みとは表現しない。

## Android Preloaderとの形式差

Android Preloaderの現行公開parserは `manifest.json` の `type` / `entry` / `name` / `author` / `version` を読み、entryの `.so` と安全な相対パスを確認する。MOD IDはmanifest内のidではなくフォルダ名由来。依存関係、ゲームバージョン範囲、署名情報を同parserが処理することは確認できていない。iOS案の `mod.json` は独自拡張であり、Android manifestと互換ではない。

詳細: [Android MOD Runtime API詳細解析](MOD_RUNTIME_API_ANALYSIS.md)。JSON Schema案: [MOD_MANIFEST_SCHEMA.md](MOD_MANIFEST_SCHEMA.md)。
