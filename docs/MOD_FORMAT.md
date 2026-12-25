# MODパッケージ仕様案（初期ドラフト）

この仕様はランチャーがMODを識別・表示・検証するためのメタデータ案です。Minecraftが読み込める実際のパッケージ形式を置き換えるものではありません。

## 目的

- MODの名前、作者、説明、バージョンを統一的に管理する
- 対応Minecraftバージョンを記録する
- パッケージ種別を明確にする
- 将来のSDK・検証ツールで共通利用する

## 初期メタデータ例

```json
{
  "formatVersion": 1,
  "id": "example.author.sample-addon",
  "name": "Sample Add-on",
  "version": "1.0.0",
  "author": "Author",
  "description": "Example add-on metadata.",
  "type": "bedrock-addon",
  "minecraft": {
    "edition": "bedrock",
    "minVersion": "未指定",
    "maxVersion": "未指定"
  },
  "files": []
}
```

## type の候補

- `bedrock-addon`: 公式アドオン形式を使うパッケージ
- `resource-pack`: リソースパック
- `behavior-pack`: ビヘイビアーパック
- `launcher-tool`: ランチャー用補助データ

## 今後決めること

- UUIDの扱い
- 依存関係と競合検出
- ファイルのハッシュ検証
- 署名・配布元の信頼モデル
- Minecraftバージョン表記と互換性ルール
- ネイティブコードを許可するかどうか（現時点では許可・実行を想定しない）
