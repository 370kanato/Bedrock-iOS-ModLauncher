# 開発ロードマップ（ネイティブMOD優先）

## Phase 0 — 技術成立条件の確認（最優先）
- [x] Private GitHubリポジトリへの接続確認
- [x] プロジェクトの主目的をネイティブMODに修正
- [x] LeviLauncher Androidの公開仕様を確認
- [x] Android Preloaderのロード処理をソースコードで解析
- [x] iOSのApp Extensionが別プロセスであることをApple資料で確認
- [x] iOSのコード署名制約をApple資料で確認
- [x] iOS向け既存例 HynisLoader のREADMEとソース（Tweak.x / ZipHandler.m / Makefile）を解析（汎用MODローダーではない）
- [x] Minecraftの公式URLディープリンク仕様を調査（画面遷移の連携候補。MODロードAPIではない）
- [x] Microsoft Creator公式資料で公開拡張モデルを確認（Script API / Add-On。C/C++ネイティブローダー契約は確認できず）
- [ ] Minecraft iOS版に公式ネイティブ拡張 / ローダーAPIがあるか、Microsoftの一次資料で最終確認
- [ ] 通常のiOS環境でゲームプロセス内コードを実行できる公式経路があるか最終確認

**現時点の判定：** 公開資料からは、通常の非脱獄iOSで独立ランチャーがMinecraftプロセス内に任意のネイティブMODをロードする公式・再現可能な経路を確認できていない。実装は保留。詳細は [IOS_NATIVE_MOD_FEASIBILITY.md](IOS_NATIVE_MOD_FEASIBILITY.md)。

## Phase 1 — Android実装解析
- [x] LeviLauncher AndroidのMODロード処理を解析
- [x] Preloader Androidのロード処理をソースコードで解析
- [x] MOD ABI、manifest、ライフサイクルの公開構造を整理
- [x] Android Preloaderのmanifest検証・登録ABI・ライフサイクル・registryを詳細解析
- [x] Android Preloaderの依存関係対応有無を詳細解析（manifest parser / ModManagerには解決機能なしと確認）
- [x] pl:: APIの公開面を確認（Minecraft内部依存部分は追加調査）
- [x] Android固有コードと移植可能な設計を初期分類

## Phase 2 — iOSローダー・SDK設計（実行経路の成立確認後）
- [x] 独立ランチャーとゲーム内ローダーを分離する方式案を作成
- [x] URLディープリンクを起動連携候補として記録
- [x] Framework同梱・署名条件と外部dylibロードの制約を整理
- [x] ネイティブMOD manifest / パッケージ構造のドラフトを作成（実装前の仮仕様）
- [x] iOSランチャーのプロファイル／MOD状態データモデル案を作成（実装前ドラフト）
- [x] 公式Minecraft URLディープリンクの手動実機テスト計画を作成（テスト未実施）
- [x] C互換ネイティブMOD ABIヘッダー案を作成（未検証ドラフト。ローダーではない）
- [x] ABIヘッダー案をClang C11 / C++17で構文確認（iOS SDK検証ではない）
- [x] Swift MOD Core（manifestモデル・基本検証・依存関係解決）を実装
- [x] Minecraft公式deep linkを渡すiOS専用Swift helperを追加（UIKit条件付き。iOS実機未検証）
- [x] SideStoreの公式仕様を確認し、IPA導入・再署名とローダー注入を別工程として整理
- [x] 展開済み .iosmod のmanifest / Framework構造検査器を実装（ZIP展開・署名検証・コードロードは未実装）
- [x] ZIP中央ディレクトリ用の安全性事前検査ポリシーを実装（symlink / traversal / 重複 / サイズ・圧縮率制限）
- [x] ZIPFoundation 0.9.21の現行API・セキュリティ修正・互換性を調査（依存追加・実際のZIP読込は未実施）
- [ ] iOSの実行モデルとローダー境界を確定
- [ ] iOS向けMOD ABI、manifest、署名、互換性を実証後に確定
- [ ] ZIPFoundationアダプターと実ZIPテストを実装
- [ ] C/C++ SDKと最小サンプルを設計・実行経路成立後に検証

実装詳細: [MOD_PACKAGE_INSPECTION.md](MOD_PACKAGE_INSPECTION.md)、[ZIP_ARCHIVE_RESEARCH.md](ZIP_ARCHIVE_RESEARCH.md)
ドラフト: [IOS_LAUNCHER_DATA_MODEL.md](IOS_LAUNCHER_DATA_MODEL.md)、[IOS_DEEPLINK_TEST_PLAN.md](IOS_DEEPLINK_TEST_PLAN.md)、[BIModAPI.h](../include/BIModAPI.h)

## Phase 3 — ランチャー本体（MOD実行経路の検証と並行）
- [ ] iOSネイティブUI
- [ ] MOD導入・削除・有効化・無効化
- [ ] 依存関係・競合・ゲームバージョン管理
- [ ] minecraft:// URLによる画面遷移をiPhone実機で検証
- [ ] 公式に可能なMinecraft起動連携

## Phase 4 — 実機検証
- [ ] iPhone実機でMinecraft起動を確認
- [ ] テスト用ネイティブMODのロードを確認
- [ ] ログ・クラッシュ診断
- [ ] Minecraft更新後の互換性検証

詳細設計: [IOS_ARCHITECTURE_OPTIONS.md](IOS_ARCHITECTURE_OPTIONS.md)、[MOD_MANIFEST_DRAFT.md](MOD_MANIFEST_DRAFT.md)

## ルール
- アドオン（.mcpack / .mcaddon）をネイティブMODと混同しない。
- Web試作はUI検証であり、ゲーム内MOD実行の証拠ではない。
- SideStore署名は他アプリのプロセスアクセス権を与えない。
- 脱獄や非公開APIを前提にしない。方式変更にはユーザーの明示的な選択が必要。
- 未検証機能を実装済みと表現しない。
- GitHub Actionsは当面使わない。
