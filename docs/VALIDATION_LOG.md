# 検証ログ

最終更新: 2026-12-25

このファイルは実行した検証と未実施の検証を分けて記録する。

## 実施済み

| 対象 | 検証 | 結果 | 範囲 |
|---|---|---|---|
| Swift MOD Core + package inspector | swift test | 18 tests passed / 0 failed | Linux上のSwift Package |
| C ABIヘッダー案 | Clang C11 syntax check | PASS | ホスト環境での構文確認 |
| C ABIヘッダー案 | Clang C++17 syntax check | PASS | ホスト環境での構文確認 |
| manifest schema/sample | JSON parseと主要patternの簡易確認 | PASS | JSON全体のJSON Schema validator実行ではない |

package inspectorの6テストは、相対パス検査、展開先配下への解決、正しいFramework構造、不正な ../ パス、シンボリックリンク拒否を確認。

## 未実施

- ZIP archive自体の読み取り・安全な展開
- ZIP内symlink / duplicate entry / decompression bombの拒否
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

現時点で動作確認できたのは、OS非依存のMODメタデータ・依存関係処理と、展開済みパッケージの構造検査を行うSwiftコード、およびC ABIドラフトの基本構文だけ。ZIP処理、iOSアプリ本体、ゲーム内ローダーはまだビルド・実機検証されていない。
