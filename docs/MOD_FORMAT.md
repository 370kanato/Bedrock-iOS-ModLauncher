# Native MOD Package Format（ドラフト）

この仕様は、将来iOS向けネイティブMODローダーの実現性が確認された場合に使う候補です。現時点でMinecraft iOS版がこの形式をロードできるわけではありません。

## 目的
- ネイティブMODの識別情報を統一する
- 対象MinecraftビルドとOS / ABIを明記する
- 依存関係と競合を表現する
- ファイル整合性と配布元を検証する

## 仮の manifest.json

```json
{
  "formatVersion": 1,
  "id": "org.example.samplemod",
  "name": "Sample Native Mod",
  "version": "0.1.0",
  "kind": "native-mod",
  "target": { "game": "minecraft-bedrock", "platform": "ios", "architecture": "arm64", "gameBuilds": [] },
  "entry": "SampleMod.dylib",
  "dependencies": [],
  "files": [{ "path": "SampleMod.dylib", "sha256": "REPLACE_WITH_REAL_SHA256" }]
}
```

## 制約
- SampleMod.dylibは設計例であり、現在Minecraft iOS版がロードできるという意味ではない。
- iOSではコード署名・ロード制約がある。ファイルを配置するだけで別アプリのMinecraftがロードすることはない。
- 実際のエントリ形式、署名、ロード方法は、公式かつ実証可能なローダー経路が見つかった後に確定する。
- Android向け.so / .levipackとiOS向けバイナリは別ターゲットとして扱う。

## 未決事項
- MODの署名と信頼モデル
- 依存関係・競合解決
- ゲームビルドとの互換性判定
- ライフサイクルとクラッシュ隔離
- ローダーAPIが提供する機能範囲
