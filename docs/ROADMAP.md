# 開発ロードマップ（ネイティブMOD優先）

## Phase 0 — 技術成立条件の確認（最優先）
- [x] Private GitHubリポジトリへの接続確認
- [x] プロジェクトの主目的をネイティブMODに修正
- [x] LeviLauncher Androidの公開仕様を確認
- [ ] Minecraft iOS版に公式ネイティブ拡張 / ローダーAPIがあるか調査
- [ ] 通常のiOS環境でゲームプロセス内コードを実行できる公式経路があるか確認
- [ ] Appleの署名・サンドボックス条件と照合

**判定基準：** 通常のiOS環境でMinecraftプロセス内にネイティブMODをロードできる公式かつ実証可能な経路が確認できること。確認できなければローダー実装に進まず、阻害要因を記録する。

## Phase 1 — Android実装解析
- [ ] LeviLauncher Androidの起動・インスタンス管理を解析
- [x] Preloader Androidのロード処理をソースコードで解析
- [x] MOD ABI、manifest、ライフサイクルの公開構造を整理
- [ ] MOD依存関係の実装を詳細解析
- [x] pl:: APIの公開面を確認（Minecraft内部依存部分は追加調査）
- [x] Android固有コードと移植可能な設計を初期分類

## Phase 2 — iOSローダー・SDK設計（Phase 0成立後）
- [ ] iOSの実行モデルとローダー境界を設計
- [ ] iOS向けMOD ABI、manifest、署名、互換性を定義
- [ ] C/C++ SDKと最小サンプルを設計

## Phase 3 — ランチャー本体
- [ ] iOSネイティブUI
- [ ] MOD導入・削除・有効化・無効化
- [ ] 依存関係・競合・ゲームバージョン管理
- [ ] 公式に可能なMinecraft起動連携

## Phase 4 — 実機検証
- [ ] iPhone実機でMinecraft起動を確認
- [ ] テスト用ネイティブMODのロードを確認
- [ ] ログ・クラッシュ診断
- [ ] Minecraft更新後の互換性検証

## ルール
- アドオン（.mcpack / .mcaddon）をネイティブMODと混同しない。
- Web試作はUI検証であり、ゲーム内MOD実行の証拠ではない。
- SideStore署名は他アプリのプロセスアクセス権を与えない。
- 脱獄や非公開APIを前提にしない。
- 未検証機能を実装済みと表現しない。
- GitHub Actionsは当面使わない。
