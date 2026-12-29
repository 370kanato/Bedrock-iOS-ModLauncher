# BeMod Platform Foundation — 汎用MOD基盤設計（Draft 0.1）

更新日: 2026-12-28  
状態: **設計方針の固定案。ABI v1 / API v1 の凍結ではない。**

Capability ID / Permission IDの候補一覧: [API Capability Registry](API_CAPABILITY_REGISTRY.md)

## 1. 目的と非目標

BeModは、単一のMODやチート機能のためのローダーではなく、第三者の開発者が多様なMinecraft Bedrock向け拡張を開発・検証・配布・管理できるiOS向けMODプラットフォームを目指す。

対象には、F3相当のデバッグ表示、HUD、操作拡張、ゲーム情報表示、エンティティ・ブロック・ワールド拡張、リソース追加、描画最適化、エンティティカリング、パフォーマンス計測、ゲームプレイ変更、開発者ツールなどを含める。

ただし「APIを定義した」ことと「Minecraft上で実際に実行できる」ことは別である。未検証のMinecraft内部機能を利用可能と約束しない。iOSのコード署名、アプリサンドボックス、Frameworkロード条件、Minecraftのバージョン差を回避する設計にはしない。

## 2. 固定する設計原則

1. **汎用性:** 特定のMOD（Fly、F3等）にローダーやABIを従属させない。
2. **層の分離:** パッケージ、依存解決、ローダー、共通API、ゲーム固有Adapter、UIを分離する。
3. **機能検出:** MODは利用可能なAPI / capabilityを実行時に問い合わせ、未対応機能を安全に無効化できる。
4. **バージョン管理:** ABI、各API領域、MOD manifest、Minecraft Adapterを独立してバージョン管理する。
5. **安全側の失敗:** 不正なmanifest、依存関係、署名、バイナリ、API要求はfail closed。失敗したMODを有効扱いにしない。
6. **明示的な権限:** ファイル、ネットワーク、ゲーム状態変更、描画フック等の能力はmanifestで宣言し、ホストが許可・拒否できる。
7. **安定した境界:** Swift/C++/Minecraft内部の非公開構造体をMODの安定ABIに露出させない。公開境界はC ABIとバージョン付き関数テーブルを基本候補とする。
8. **スレッド規約:** ゲーム状態や描画へのアクセスは、ホストが指定する安全なスレッド・scheduler経由に限定する。任意スレッドからの直接アクセスを許可しない。
9. **互換性を偽らない:** Minecraft buildごとのAdapter検証と対応表を持ち、未検証buildではゲーム依存APIを無効化する。
10. **データMODとネイティブMODを区別:** リソース・設定・データだけの拡張と、実行コードを含むFramework MODを別の導入・署名経路で扱う。

## 3. 全体アーキテクチャ

```
Developer SDK / CLI / Templates / Documentation
                    |
          .bemod Package + Manifest
                    |
       Package Preflight / Signature / Hash
                    |
       Dependency + Conflict Resolver
                    |
          Mod Manager / Activation Plan
                    |
     Bootstrap / Registry / Lifecycle / Logs
                    |
       Versioned Core ABI + Capability APIs
                    |
       Minecraft Build-specific Game Adapter
                    |
      Bedrock runtime (only verified surfaces)
```

### レイヤーの責務

- **Package:** ID、version、依存、競合、対応Minecraft build、必要API、権限、リソース、実行ファイル、チェックサムを宣言。
- **Installer:** アーカイブ検査、staging、パス検査、ハッシュ検証、原子的な配置、rollback。
- **Resolver:** 依存・バージョン範囲・競合・ロード順・循環参照を検査。
- **Bootstrap:** 登録、ロード、enable、disable、unload、状態スナップショット、診断。
- **Core API:** ログ、設定、MOD専用ストレージ、イベント、scheduler、API問い合わせ等のゲーム非依存サービス。
- **Game Adapter:** Minecraft buildごとのゲーム状態・イベント・操作・描画アクセス。対応実証がある機能だけを公開。
- **ModMenu / Launcher:** インストール、選択、権限表示、互換性、エラー、更新、バックアップ。

## 4. API領域カタログ

以下は実装を検討する全領域のカタログであり、現時点で使用可能なAPI一覧ではない。

### A. Core / Developer Services
- MOD lifecycle、登録、状態照会、依存関係、競合情報
- API / capability discovery、バージョン問い合わせ
- Event bus、イベント購読解除、優先順位
- Main-thread / game-thread scheduler、遅延実行、キャンセル
- ログ、診断イベント、クラッシュ前後の情報
- MODごとの設定、永続ストレージ、キャッシュ、バックアップ
- Localization、文字列テーブル、日時・数値フォーマット
- 権限宣言、ユーザー承認、権限状態照会
- 他MODとの公開サービス連携、任意依存、互換性宣言

### B. Game / World
- Minecraft build、ゲームモード、ワールド、dimension情報
- ワールド時刻、天候、難易度、ゲームルール
- バイオーム、チャンク、ブロック座標、ロード状態
- ワールド参加・退出・読み込み・保存イベント
- 構造物、地形、マップ、スコアボード等の読み取り
- ワールド状態の変更API（安全性・マルチプレイ制約を別途定義）

### C. Player / Camera / Input
- プレイヤー識別、位置、向き、視点、状態、効果
- 移動・ジャンプ・飛行等の操作拡張
- カメラ制御、視点モード、カメライベント
- タッチ・コントローラー・キーボード入力の抽象化
- キーバインド、ジェスチャ、ショートカット
- プレイヤー属性や能力の変更（権限・サーバー権限を考慮）

### D. Entity / AI / Physics
- エンティティ列挙、検索、型、位置、状態
- spawn / despawn / damage / interactionイベント
- エンティティ属性、効果、装備、ターゲット
- AI・行動・経路探索の観測・拡張
- 衝突、当たり判定、物理、移動イベント
- エンティティ表示・距離・可視性・カリング制御

### E. Block / Item / Inventory / Crafting
- ブロック・アイテムの定義情報、状態、タグ
- ブロック設置・破壊・更新イベント
- インベントリ、装備、アイテム使用・取得イベント
- レシピ、クラフト、ルート・ドロップ
- 独自ブロック・アイテム・コンポーネントのデータ登録
- ワールド内データの安全な読み書き

### F. Render / HUD / UI / Assets
- HUD、オーバーレイ、独自画面、設定UI
- テキスト、画像、アイコン、フォント、翻訳
- パーティクル、アニメーション、エフェクト
- 描画イベント、描画レイヤー、可視性制御
- モデル・テクスチャ・リソース参照
- シェーダー・ポストエフェクト等（対応可能性を個別検証）
- UI入力・画面遷移・メニュー統合

### G. Performance / Diagnostics
- FPS、frame time、frame pacing
- CPU/GPU/メモリ使用量（取得可能な範囲）
- チャンク・エンティティ・描画負荷の計測
- Profiler、trace、統計、ログ出力
- エンティティカリング、描画距離、不要処理削減
- MODごとの処理時間・負荷の計測
- F3相当の統合デバッグ画面

### H. Audio / Communication / Multiplayer
- サウンド・音量・再生イベント
- チャット・コマンド・通知・メッセージイベント
- サーバー接続状態、ping等の取得可能な通信情報
- マルチプレイ参加・退出・権限・同期状態
- ネットワーク要求（ホスト管理・権限・プライバシー制限付き）
- サーバー側機能とクライアント側機能の区別

## 5. APIの公開レベル

機能を次の段階で分類し、実装状況を必ず表示する。

- **Level 0 — Host API:** Minecraft内部に触れないログ、設定、ストレージ、MOD状態など。
- **Level 1 — Resource/Data API:** リソース・データパック等、実行コードを必要としない機能。
- **Level 2 — Observational Game API:** ゲーム状態やイベントの読み取り。
- **Level 3 — Controlled Game API:** プレイヤー・ワールド・エンティティ等の変更。
- **Level 4 — Render / Engine Extension:** 描画パイプライン、フック、最適化等の深い統合。

各APIには「設計中 / ソース実装 / 自動テスト済み / CIビルド済み / 実機ロード済み / ゲーム内動作確認済み」の証拠状態を付ける。Level 4を最初から保証しない。

## 6. ABI / APIの互換性ルール

- Core ABI majorは破壊的変更時のみ上げる。minorは後方互換の追加に限定する。
- 各API領域は独立したversionとcapability IDを持たせる。
- MODは「最低・最大対応ABI」と必須・任意capabilityを宣言する。
- API関数テーブルはstruct_sizeで拡張し、未知の末尾フィールドを無視できる形にする。
- ゲーム内部オブジェクトへの生ポインタを長期間保持させず、generation付きhandle / snapshot / copyを基本とする。
- ゲーム固有AdapterはMinecraft build単位で適合性を検査する。
- private symbol / offset / vtable / memory layoutを共通ABIに固定しない。
- ABI v1は、HelloModの実機load-enable-disable-unload、API問い合わせ、失敗・rollback、互換性試験が通るまで凍結しない。

## 7. MOD package / Manifest方針

将来の `.bemod` は少なくとも次を表現できるようにする。

- manifest schema version、MOD ID、name、version、作者、説明、ライセンス
- platform / architecture / Minecraft build range / BeMod ABI range
- 必須・任意依存、version range、conflicts、load order hints
- required / optional capabilities、permission requests
- resource-only payload、native payload、entrypoint、asset / localization
- checksums、署名メタデータ、ファイルサイズ制限
- changelog、ドキュメント、設定schema、更新元

ネイティブ実行コードは署名済みホストアプリに含める必要がある現行方式を前提にし、一般ファイルを置くだけで任意Frameworkを実行できるとは説明しない。リソース専用MODは可能な限りIPA再構築なしで追加・削除できる独立経路を設計する。

## 7A. Update / Distribution contract

更新設計は [Update Architecture](UPDATE_ARCHITECTURE.md) を正とする。Host IPA、Bootstrap ABI、ModMenu、Minecraft Adapter、SDK、各MODは別々のversionと互換性条件を持ち、可能なものは独立して更新する。resource/data packageはホスト側runtimeが対応した後はIPA再構築なしで更新できる構造を目指す。一方、iOSの署名制約によりhost executable・embedded Framework・新しいnative Frameworkの更新は新しい署名済みIPAが必要であり、Documentsへのコピーだけで任意native codeを実行できるとはしない。

更新は署名付きrelease metadata、SHA-256、互換性検査、staging、原子的な切替、起動health check、rollbackを必須要件とする。オフライン利用を妨げず、iOSのバックグラウンド実行に依存した自動更新を約束しない。実装・検証が完了するまでは更新機能を「設計済み」とのみ表記する。

## 8. 開発者体験（SDK / CLI / Test Harness）

最低限の開発体験として以下を用意する。

1. `bemod create`: テンプレートからMODプロジェクト生成
2. `bemod build`: 対象アーキテクチャ向けビルド
3. `bemod validate`: manifest、依存、API範囲、ファイル、署名、サイズ検査
4. `bemod package`: 再現可能な `.bemod` 作成とchecksum生成
5. `bemod test`: mock hostでのunit / lifecycle / API contract test
6. `bemod inspect`: package・compatibility・capability・permission表示
7. `bemod docs`: API reference、サンプル、移行ガイド
8. sample MOD: Hello / F3 Debug / HUD / Resource / Entity observer / Performance diagnostic

開発者がMinecraft実機を持たない場合でも、manifest、依存、ロジック、UIモデル、package検査をテストできるmock hostを用意する。ただしmock成功は実機動作の証明にしない。

## 9. 現在の実装監査（2026-12-28）

### 実装・確認できているもの
- Bootstrap / ModMenu / HelloModのFramework build成果物がCIで生成される。
- arm64 Framework構造とModMenu→Bootstrap依存関係を検査している。
- 実機でMinecraft内のModsボタンとModMenu表示を確認済み。
- Swift側にmanifest、依存解決、package検査、activation store / order codecがある。
- C Bootstrapにembedded FrameworkのCFBundle解決、registration取得、load / enable / disable / unload callback経路、registry snapshotが実装されている。

### 未検証・不足しているもの
- HelloModのMinecraft実機でのregistration / load / enable / disable / unload実行。
- Minecraft内部の安定したGame API、player/entity/world/render hook。
- `get_game_version` は現在NULLを返す。
- 現在のHost APIはlog、game version、MOD data directoryが中心で、上記ゲームAPI領域は未提供。
- ネイティブMODは現状、ホストアプリのprivate Frameworksに同梱されたFrameworkを前提とし、Documents等からの任意Frameworkロードは行わない。
- C Bootstrapの実行時上限は32 MOD。Swiftのroot-selection store上限256とは役割が異なり、runtime orderは32以下に制限される。
- draft failure snapshotは最大32件を保持し、現在は起動時のactivation設定拒否、Framework解決失敗、native load失敗を記録する。activation fileのopen failureなど全ての早期return経路は今後の診断拡張対象。
- 依存解決はSwift側のactivation planで行い、C Bootstrap単体がmanifest依存グラフを再検証する仕組みはまだない。
- ゲーム機能MODのためのgame-thread scheduler、イベント購読、権限、capability discovery、API version negotiationは未実装。
- BootstrapにMOD ID・failure stage・result codeを返すdraft failure snapshot APIを追加し、Swift bridge / ModMenuのFailed表示へ接続した。CI検証待ちであり、実機での診断表示は未確認。
- manifest schemaにはcapabilities欄があるが、現行runtime ABIはcapability discoveryやpermission enforcementを提供しない。現状のcapability文字列を実行時に利用可能なAPIの保証として扱ってはいけない。
- ModMenuの簡易ModManifestモデルはID/name/version/dependencies/conflicts中心であり、manifest全体のAPI要求・権限モデルとは分離している。
- CI build成功は、Minecraft内でネイティブMODが動いた証拠ではない。

## 10. 実装順序とゲート

### Gate A — Loader contract
- ABI headerとmanifestの責務を明確化
- lifecycleの状態遷移・threading・callback所有権・失敗時rollbackをテスト
- Swift/C間のactivation formatとruntime上限を一元管理
- structured status / diagnosticsを整備

### Gate B — HelloMod実機適合
- registration → load → enable → observable host API call
- disable → unload → re-enable
- 不正MOD・依存欠落・callback失敗のrollback
- UIはホストから取得した状態のみ表示

### Gate C — Core Developer API
- API discovery、version negotiation、event/scheduler、settings、storage、logging
- SDK headers、sample project、CLI validation
- mock host / contract tests

### Gate D — First Game Adapter
- Minecraft build fingerprint / version detection
- 読み取り専用のゲーム状態APIを一つずつ実証
- F3 Debug MODを統合テストの第一候補にする

### Gate E — Mutating / Render APIs
- Player / Entity / World変更API
- Render / HUD / culling / performance APIs
- 各機能をbuild-specific adapterと実機テストで検証

### Gate F — Ecosystem
- resource-only MODの外部インポート
- `.bemod` installer、update、rollback
- permission UI、互換性診断、開発者ドキュメント、配布手段

## 11. 代表的な統合テストMOD

- [F3-style Debug MOD仕様](F3_DEBUG_MOD_SPEC.md): Java F3に着想を得た情報表示。Bedrockで実際に取得できる値だけを表示し、未対応値は明示する。
- [Entity Culling / Performance MOD仕様](PERFORMANCE_CULLING_MOD_SPEC.md): FPS計測、フレーム時間、エンティティ描画最適化の検証基準。実際に描画負荷を減らせるまで機能ONを装わない。
- [Litematica風設計図・建築支援MOD仕様](LITEMATICA_STYLE_SCHEMATICS_SPEC.md): .litematicの安全な取り込み、素材一覧、変換、ゴースト表示、配置支援を段階実装する。Java版MOD本体の直接実行ではなく、Bedrock用の互換実装を目指す。

## 12. 直近の基盤作業

1. 既存C BootstrapとSwift Coreの契約を監査し、実装とドキュメントの食い違いを解消する。
2. Activation orderの上限・順序・依存解決を単一仕様にまとめる。
3. Runtime state machine / diagnosticsの明確なテストを追加する。
4. ABI headerを「実装済みhost loader」と「未検証game API」に分けて正確に記述する。
5. HelloModの実機ライフサイクルを最初の実行ゲートにする。
6. その後にCore APIとSDKを実装し、Game Adapterは実証された機能から増やす。

**この文書はプラットフォーム全体の設計境界を固定するものであり、現行ABIを完成・凍結した宣言ではない。**
