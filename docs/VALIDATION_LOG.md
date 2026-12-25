# 検証ログ

最終更新: 2026-12-25

このファイルは実行した検証と未実施の検証を分けて記録する。

## 実施済み

| 対象 | 検証 | 結果 | 範囲 |
|---|---|---|---|
| Swift MOD Core + package inspector + archive preflight | swift test | 24 tests passed / 0 failed | Linux上のSwift Package（ZIPFoundation追加前） |
| C ABIヘッダー案 | Clang C11 syntax check | PASS | ホスト環境での構文確認 |
| C ABIヘッダー案 | Clang C++17 syntax check | PASS | ホスト環境での構文確認 |
| manifest schema/sample | JSON parseと主要patternの簡易確認 | PASS | JSON全体のJSON Schema validator実行ではない |

archive preflightの6テストはZIP中央ディレクトリ相当のメタデータを検査したもの。ZIPファイル自体を読み込むテストではない。

## 追加したが未検証

- ZIPFoundation 0.9.21を使う実ZIPアーカイブ読込・事前検査・ステージング展開・manifest検査・配置アダプター
- 実ZIPを生成してインストールする統合テストコード
- ZIPFoundation依存の解決と追加後のコンパイル
- 依存解決の実行環境確認: `git ls-remote` は `github.com` のDNS解決失敗で停止。依存コードのコンパイル可否は未判定。

## 未実施

- ZIPFoundation依存解決後のswift test
- ZIP内symlink / duplicate entry / decompression bombの実ZIPによる拒否テスト
- SHA-256チェックサム検証
- Mach-Oアーキテクチャ、コード署名、Team ID、entry symbol検証
- Xcode / iOS SDKを使ったiOSターゲットビルド
- iPhone 16e / iOS 27.2.1でのインストール
- SideStoreでのIPA再署名・インストール検証
- Minecraft URLディープリンクの実機検証
- Minecraft IPAへのローダー組み込み
- Minecraftゲームプロセス内でのFrameworkロード
- ネイティブMODの実行、ON/OFF、アンロード
- クラッシュ復旧とMinecraft更新後の互換性

## 判定

実行確認済みなのは、ZIPFoundation追加前のSwift MOD Core、展開済みパッケージ検査、ZIP中央ディレクトリ相当の事前検査、およびC ABIドラフトの基本構文。ZIPFoundationアダプター、iOSアプリ本体、ゲーム内ローダーはまだビルド・実機検証されていない。


## 2026-12-25追加検証: Mach-O Framework inspector

| 対象 | 検証 | 結果 | 範囲 |
|---|---|---|---|
| MachOFrameworkInspector | swift test | 4 tests passed / 0 failed | Linux Swift 6.2.1の依存なし隔離テストパッケージ |

確認項目: arm64 dylibヘッダー、install name、依存Framework名の抽出、非dylib拒否、arm64欠落拒否、不正load command拒否。

このテストは合成Mach-Oデータを使ったパーサ単体試験。実Minecraft/実MODのMach-O、fat binary、コード署名、Team ID、exported symbol、iOS実機ロードは未検証。既存のZIPFoundation依存を含むプロジェクト全体の `swift test` を通した結果ではない。
