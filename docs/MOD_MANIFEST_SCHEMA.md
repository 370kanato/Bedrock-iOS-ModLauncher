# iOS Native MOD manifest schema（Draft 0.1）

このJSON Schemaは `docs/MOD_MANIFEST_DRAFT.md` の案を機械検証しやすくするための初期版。実際のローダーやMinecraft互換性を保証しない。

- Schema: `schemas/ios-mod-manifest.schema.json`
- Example: `examples/sample-mod.json`
- Schema dialect: JSON Schema 2020-12
- バイナリ形式案: Framework
- 登録シンボル案: `BIModGetRegistration`

## 検証で確認するもの

- 必須フィールドと型
- IDとSemVerの基本形式
- iOS / Bedrock / arm64というターゲット宣言
- loader IDとABI version
- Framework相対パスの形式
- 依存配列の基本構造
- capability名の形式
- 署名ポリシー宣言とSHA-256チェックサムファイルの指定

## Schemaだけでは検証できないもの

- 実ファイルがZIP内に存在するか
- SHA-256値が実ファイルと一致するか
- ZIP展開時のパストラバーサルやシンボリックリンク
- SemVer範囲の意味と依存グラフ循環
- Mach-OのCPUアーキテクチャ・署名・Team ID
- Minecraftビルドとの実際のABI互換性
- Minecraftプロセス内でのロード成功

これらは別の検証器と実機テストが必要。現状はSchema自体の実装テストも未実施。
