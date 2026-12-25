# 検証ログ

最終更新: 2026-12-25

このファイルは実行した検証と未実施の検証を分けて記録する。

## 実施済み

| 対象 | 検証 | 結果 | 範囲 |
|---|---|---|---|
| Swift MOD Core + package inspector + archive preflight | swift test | 24 tests passed / 0 failed | Linux上のSwift Package |
| C ABIヘッダー案 | Clang C11 syntax check | PASS | ホスト環境での構文確認 |
| C ABIヘッダー案 | Clang C++17 syntax check | PASS | ホスト環境での構文確認 |
| manifest schema/sample | JSON parseと主要patternの簡易確認 | PASS | JSON全体のJSON Schema validator実行ではない |

archive preflightの6テストは、通常エントリ、symlink拒否、重複・大小文字衝突、traversal・ファイル/ディレクトリ衝突、圧縮爆弾メタデータ、エントリ数上限を確認。ZIPファイル自体を読み込むテストではない。

## 未実施

- ZIP archive自体の読み取り・安全な展開
- ZIPFoundation依存追加とiOSターゲットでのビルド
- ZIP内symlink / duplicate entry / decompression bombの実ZIPによる拒否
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

現時点で動作確認できたのは、OS非依存のMODメタデータ・依存関係処理、展開済みパッケージの構造検査、ZIP中央ディレクトリ情報に対する事前検査ポリシー、およびC ABIドラフトの基本構文だけ。実際のZIP処理、iOSアプリ本体、ゲーム内ローダーはまだビルド・実機検証されていない。
