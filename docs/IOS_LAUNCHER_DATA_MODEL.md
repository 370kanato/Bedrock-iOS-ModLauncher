# iOSランチャーのデータモデル案

最終更新: 2026-12-25

この文書はネイティブMODを扱うランチャー側のデータ設計案。実装・ビルド・実機検証はまだ行っていない。Behavior Pack / Resource PackをネイティブMODとして扱わない。

## 設計原則

- ランチャーが管理する情報と、Minecraftゲームプロセスが実際にロードした情報を分離する。
- 「インストール済み」「有効化指定」「ゲーム内ロード成功」は別の状態にする。
- MODファイルを保管できても、Minecraftへロードできるとは表示しない。
- すべてのMODは対象Minecraftバージョン、CPUアーキテクチャ、ABIバージョンを持つ。
- iOSの実行経路が確立するまでは、ネイティブMODの「有効化」は設定上の希望状態に留める。

## エンティティ

### GameProfile

| フィールド | 型 | 説明 |
|---|---|---|
| id | UUID文字列 | プロファイル識別子 |
| name | String | 表示名 |
| minecraftVersion | String? | 確認済みのゲームバージョン |
| installIdentifier | String? | iOS側で取得できる場合の識別子。未確認ならnull |
| enabledModIDs | [String] | このプロファイルで有効化を希望するMOD ID |
| createdAt / updatedAt | ISO-8601 | 作成・更新日時 |

iOSではAndroidのようなMinecraft APK複製や独立したdataDirを前提にしない。複数プロファイルはまずランチャー内の設定プロファイルとして扱う。

### ModPackage

| フィールド | 型 | 説明 |
|---|---|---|
| id | String | 一意な逆ドメイン形式IDを推奨 |
| version | String | MODバージョン |
| displayName | String | 表示名 |
| author | String? | 作者 |
| packageFile | String | ランチャー管理領域内の相対パス |
| sha256 | String | パッケージ全体のSHA-256 |
| targetMinecraft | [String] | 対応Minecraftバージョン範囲 |
| targetPlatform | String | 初期値はios |
| cpuArchitectures | [String] | 実際に同梱するMach-Oアーキテクチャ |
| requiredLoaderABI | String | 必須ローダーABI |
| dependencies | [Dependency] | 必須MOD依存 |
| conflicts | [String] | 競合MOD ID |
| binaryFrameworkPath | String? | パッケージ内Framework相対パス |
| signaturePolicy | String | 署名・Team ID検証ポリシー |

### ModState

状態を一つのbooleanにまとめない。

- imported: パッケージをランチャー領域へ取り込んだ
- validated: manifest、ハッシュ、パス等の静的検証を通過した
- requestedEnabled: プロファイルで有効化を希望している
- compatible: 対象ゲーム・ABI・CPUとの静的互換性を確認できた
- staged: 実行ホストの署名済みバンドルへ組み込み済み（この方式が成立した場合のみ）
- loaded: ゲームプロセス内ローダーから成功応答を受け取った
- failed: 検証またはロードに失敗した。失敗理由を保持する

requestedEnabled=true を loaded=true と表示してはいけない。

## 依存関係の検証順

1. manifestの構文と必須フィールド
2. ID重複
3. SHA-256一致
4. Minecraftバージョン互換性
5. CPUアーキテクチャとABI互換性
6. 必須依存の存在・バージョン範囲
7. 依存グラフの循環検出
8. conflictsの相互確認
9. 実行ホストへの組み込み可否（署名・バンドル条件）
10. ゲーム内ローダーからのロード結果

依存グラフに循環がある場合はロードせず、循環を構成するIDをエラーに含める。依存のロード順はトポロジカルソートで決める。

## iOSの保存領域

- パッケージ原本: アプリのApplication Support配下を想定
- 一時展開: Application Support内の専用一時ディレクトリ
- 設定: Codableで保存できるJSONまたはSwiftData等を候補とする
- ログ: ローテーション可能なテキストログ
- セキュリティ: ZIP展開時のパストラバーサル、シンボリックリンク、展開サイズ超過を拒否する

実際の保存先・バックアップ方針はiOSアプリの実装時に確定する。

## 起動連携

独立ランチャーからMinecraftへ渡せると確認できたURLだけを扱う。現時点の検証候補 minecraft://openServersTab は画面遷移用で、MODロードや一般的な「ホーム画面を開く」APIではない。

起動処理の状態は requested → handedOff → gameObserved のように分ける。URLを開くAPIが成功しただけでMinecraftの起動完了と判定しない。
