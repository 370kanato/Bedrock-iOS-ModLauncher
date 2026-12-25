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

Mach-O確認済み項目: arm64 dylibヘッダー、install name、依存Framework名の抽出、非dylib拒否、arm64欠落拒否、不正load command拒否。合成thin Mach-Oデータによる単体試験であり、実バイナリ検証ではない。

## 追加実装・テストソース（未実行）

- Mach-O fat32 / fat64のslice読み取りテストを追加。
- fat architecture tableと実slice CPU typeの不一致を拒否する検査を追加。
- fat sliceがheader/table領域と重なるケース、alignment exponentとslice境界を検査。
- Framework bundle inspectorに.framework拡張子検査、ASCII Bundle ID検査、実行ファイル名の. / ..拒否、bundle内全階層のsymlink拒否を追加。
- Framework bundle inspectorにparent traversal executable name、nested symbolic link拒否テストを追加。
- ZIPFoundation 0.9.21を使う実ZIPアーカイブ読込・事前検査・staging展開・manifest検査・配置アダプター。
- ZIPFoundation依存の解決と追加後のコンパイル。

## 未実施

- ZIPFoundation依存解決後のプロジェクト全体swift test
- 新規fat32 / fat64 / architecture mismatch / malformed offset Mach-Oテストの実行
- FrameworkBundleInspectorの全テスト実行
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

過去に実行したテストは上表の範囲に限る。今回追加したMach-O universal-binary検査とFramework bundle強化は、ソースとテストを追加した段階であり、実行済みとは扱わない。ZIPFoundationを含むフルパッケージ、iOSアプリ本体、ゲーム内ローダーは未ビルドまたは未実機検証。
