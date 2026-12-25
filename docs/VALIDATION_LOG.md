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

- Mach-O fat32 / fat64のslice読み取り、CPU type整合、slice境界・alignment検査。
- Framework bundleの拡張子、ASCII Bundle ID、実行ファイル名、全階層symlink拒否。
- ZIPFoundation 0.9.21による実ZIP読込・staging展開・manifest検査・配置アダプター。
- ZIPFoundationが暗号化エントリーをEntry sequenceから除外する挙動への対策として、raw central directoryを別途走査するZIPCentralDirectoryPreflightを追加。
- raw ZIP検査で暗号化フラグ、圧縮方式（store/deflateのみ）、multi-disk、entry count、central-directory構造の整合性を確認。ZIP64は現時点で明示的に拒否。
- ZIP central directoryのentry数とZIPFoundationの列挙件数を照合し、不一致を拒否。
- ZIP central directoryと各local file headerの圧縮方式・暗号化フラグ・ファイル名を照合し、不一致を拒否。
- ZIPファイル自体を最大640 MiBに制限し、Data mapping前にファイル属性で確認。
- 大文字小文字を無視した暗黙の親ディレクトリ衝突、およびファイル/ディレクトリ衝突の検査を強化。
- raw ZIP検査の通常ZIP、暗号化フラグ、未対応圧縮方式、ZIP64 sentinelのテストソースを追加。
- case-folded parent collisionのテストソースを追加。
- manifestのentrySymbolがBIModGetRegistration以外の場合に拒否するテストソースを追加。
- ModPackageInspectorがsymlinkであるpackage rootを解決前に拒否するよう修正し、拒否テストソースを追加。
- ModPackageInspectorからFrameworkBundleInspectorを呼び、実際のarm64 Mach-O / install name / Framework Info.plistをパッケージ検査時に確認するよう統合。合成Mach-O fixtureを使うテストソースを追加。

## 未実施

- ZIPFoundation依存解決後のプロジェクト全体swift test
- 今回追加したraw ZIP / path collisionテストの実行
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

上記の追加実装・テストはGitHubにソースを追加した段階であり、実行済みとは扱わない。ZIPFoundationを含むフルパッケージ、iOSアプリ本体、ゲーム内ローダーは未ビルドまたは未実機検証。ZIP64は現行の初期仕様では非対応であり、将来対応する場合はraw parserとテストを拡張する。
