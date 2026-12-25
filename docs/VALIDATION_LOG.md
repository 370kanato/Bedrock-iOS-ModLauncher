# 検証ログ

最終更新: 2026-12-25

このファイルは実行した検証と未実施の検証を分けて記録する。

## 実施済み

| 対象 | 検証 | 結果 | 範囲 |
|---|---|---|---|
| Swift MOD Core + package inspector + archive preflight | swift test | 24 tests passed / 0 failed | Linux上のSwift Package（ZIPFoundation追加前） |
| C ABIヘッダー案 | Clang C11 syntax check | PASS | ホスト環境での構文確認 |
| C ABIヘッダー案 | Clang C++17 syntax check | PASS | ホスト環境での構文確認 |
| manifest schema/sample | JSON parseと主要patternの簡易確認 | PASS | JSON Schema validator全体ではない |
| MachOFrameworkInspector | swift test | 4 tests passed / 0 failed | Linux Swift 6.2.1の依存なし隔離テストパッケージ |

Mach-O確認項目: arm64 dylibヘッダー、install name、依存Framework名の抽出、非dylib拒否、arm64欠落拒否、不正load command拒否。合成Mach-Oデータによる単体試験であり、fat binaryや実バイナリの検証ではない。

## 追加したが未検証

- ZIPFoundation 0.9.21を使う実ZIPアーカイブ読込・事前検査・ステージング展開・manifest検査・配置アダプター
- ZIPFoundation依存の解決と追加後のコンパイル
- FrameworkBundleInspectorとその4件のテスト
- Framework bundleのInfo.plist / Mach-O / install name / dependency検査の実バイナリ試験

## 未実施

- ZIPFoundation依存解決後のプロジェクト全体swift test
- ZIP内symlink / duplicate entry / decompression bombの実ZIP拒否テスト
- SHA-256チェックサム検証
- コード署名、Team ID、provisioning、entry symbol検証
- Xcode / iOS SDKを使ったiOSターゲットビルド
- iPhone 16e / iOS 27.2.1でのインストール
- SideStoreでのIPA再署名・インストール検証
- Minecraft URLディープリンクの実機検証
- Minecraft IPAへのローダー組み込み
- Minecraftゲームプロセス内でのFrameworkロード
- ネイティブMODの実行、ON/OFF、アンロード
- クラッシュ復旧とMinecraft更新後の互換性

## 判定

Swift Core、展開済みパッケージ検査、ZIP中央ディレクトリ相当の事前検査、C ABIドラフトの基本構文、Mach-O parserの隔離単体試験は確認済み。ZIPFoundationを含むフルパッケージ、Framework bundle inspector、iOSアプリ本体、ゲーム内ローダーは未ビルドまたは未実機検証。
