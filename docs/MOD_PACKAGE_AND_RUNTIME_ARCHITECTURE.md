# BeMod MOD Package & Runtime Architecture — Draft 0.1

状態: 設計ドラフト。実装・実機検証前。既存のネイティブFrameworkローダー実証と混同しない。
基準ブランチ: audit/fix-loader-diagnostics-20261228
目的: Minecraft IPAを毎回作り直さず、後からMODを導入できる共通プラットフォームを設計する。

## 1. 結論

目標の配布形態は「MODごとのIPA」ではなく、次の二層構成とする。

- **BeMod対応Minecraft IPA**: Bootstrap、標準Mod Menu、共通Host API、MODランタイムを一度組み込む。
- **後付けMODパッケージ（.bemod）**: MODごとのmanifest、WASMモジュール、画像・音声・データ・設定schema等を含む。ユーザーはMod Menu/Managerから追加・削除・有効化する。

通常のMOD追加・更新・削除は、Minecraft IPAの再構築・再署名・再インストールを必要としないことを目標にする。ゲーム内で反映できる時点（即時または次回起動）はMOD APIごとに宣言する。

## 2. iOS実行コード制約とハイブリッド方式

iOSは実行コードの署名とロードを制限する。アプリ起動後に別Team IDの任意ネイティブFrameworkを自由にダウンロードしてロードする設計は採用しない。

### A. 通常の後付けMOD（第一選択）
- .bemod内のWASM bytecodeを、IPAに事前組み込みしたWASM interpreter/runtimeで実行する。
- RuntimeはWASIや任意ファイル/ネットワークアクセスをデフォルトで提供しない。ホストが明示的に公開したimport/capabilityのみを使う。
- 初期SDKはC/C++/Rust等からWASM targetへビルド可能なものを想定する。採用runtime、WASM feature set、メモリ上限、fuel/instruction budget、割当制限はPoCで比較して決める。
- ホスト側APIはバージョン交渉・権限照会・thread dispatchを必須とする。
- WASMは任意ネイティブコードより隔離しやすいが、ホストAPIの実装ミスや無制限処理を防ぐ保証にはならない。検証・制限・クラッシュ対策が必要。

### B. ネイティブ拡張（上級・例外経路）
- ネイティブFrameworkは信頼できるビルド成果物としてIPAへ事前組み込みし、ホストと互換の署名で再署名する。
- 新しいネイティブMODを追加する場合は、原則としてIPA再構築・再署名・再インストールが必要。
- .bemod内の任意Mach-Oを実行時に展開・ロードしない。
- ネイティブ拡張はクラッシュ・メモリ破壊がホストMinecraft全体へ波及し得るため、SDKの標準経路にしない。

## 3. .bemod package format draft

`.bemod`はZIPコンテナ。パス traversal、symlink、重複パス、過大展開、圧縮爆弾、未知の実行形式を拒否する。

概念構成:

~~~text
example.bemod
├── manifest.json
├── module/
│   └── main.wasm
├── assets/
│   ├── textures/
│   └── fonts/
├── config/
│   └── settings.schema.json
└── LICENSE
~~~

manifest v1候補:

~~~json
{
  "formatVersion": 1,
  "id": "org.example.examplemod",
  "name": "Example MOD",
  "version": "1.0.0",
  "authors": ["Author"],
  "description": "Example MOD",
  "runtime": {
    "type": "wasm",
    "entry": "module/main.wasm",
    "abi": { "min": "1.0", "max": "1.x" }
  },
  "game": {
    "edition": "bedrock",
    "versions": ["1.26.71"]
  },
  "apiRequirements": [
    { "id": "core.lifecycle", "minVersion": "1.0", "optional": false }
  ],
  "permissions": [
    { "id": "permission.player.modify", "reason": "Example gameplay feature" }
  ],
  "dependencies": [],
  "settingsSchema": "config/settings.schema.json"
}
~~~

これは説明用の案であり、schema確定・互換性保証済みではない。実際のschemaではsemver範囲、optional dependency、conflict、hash、署名者、minimum loader build、target game build、resource budgetを定義する。

## 4. Package manager / storage

- .bemodのインポート時にmanifest、全entry path、サイズ、hash、runtime type、API requirement、dependency graphを検査する。
- install先はMinecraftアプリのApplication Support内のBeMod専用データ領域とする。アプリbundle内Frameworksへ展開しない。
- パッケージはID/version/hashで管理し、atomic install（staging -> validate -> commit）を行う。
- 有効化状態・依存解決結果・MOD設定はatomic writeで保存する。
- MODごとに専用storage quotaとファイル領域を割り当てる。shared storageは明示permissionが必要。
- 削除時はMODの専用データをどう扱うかユーザーへ選択肢を提示する。依存元がある場合は削除を拒否または一括処理する。
- MODを追加・更新した後、必要に応じてMinecraftを再起動する。ゲーム実行中にWASM moduleを安全に差し替えられるとは仮定しない。

## 5. Runtime / Host API contract

共通APIは既存のCapability Registryを拡張する。namespace候補:

- core.lifecycle / logging / storage / settings / events / scheduler / permissions / compatibility
- game.info / world / chunk / player / entity / block / item / inventory
- ui.hud / screen / input
- render.observe / render.modify / render.culling / render.assets
- performance.metrics / profiler
- schematic.read / schematic.transform / schematic.preview

すべてplanned/unverified。名前が存在してもMinecraft内部で実装可能とは限らない。

APIの各関数に必ず定義するもの:
- API version / capability ID / permission ID
- 引数・戻り値・所有権・寿命
- 呼び出し可能threadとdispatch方法
- error semantics / timeout / budget
- game build adapterと互換性
- multiplayer / server authority上の制限

ゲーム依存機能はversion-specific adapterの内部に閉じ込める。内部symbol/offset/layoutを公開MOD APIの契約にしない。adapterが未検証のbuildでは、そのcapabilityを公開しない。

## 6. Target feature mapping

| Feature | Required capabilities (planned) | Initial feasibility gate |
|---|---|---|
| F3 Debug | game/player/world read, performance metrics, ui.hud | player/world snapshotとHUD描画 |
| Entity Culling | entity visibility/read, render.observe, render.culling | 安全なrender hookと計測 |
| Fly / Speed / gameplay mods | player read/modify, scheduler, permissions | game-thread上のplayer mutation |
| X-Ray | block/world read, render.modify | block state取得とrender path |
| Litematica-like | schematic.read/transform, block/world read, ui.screen, render preview | .litematic parser、ghost preview、materials diff |
| Auto Clicker / input tools | input.bindings, input events | iOS touch/controller inputとの共存 |

MODカテゴリを先に固定実装するのではなく、複数カテゴリで再利用するAPIを優先する。

## 7. Security / compatibility

- 未知のmanifest fieldは原則拒否または明示したforward-compatibility policyに従う。
- WASM importはallowlist。WASI filesystem/networkは無効が初期値。
- memory / table / stack / instruction budget / callback timeを制限する。
- MODが要求したpermissionを自動許可しない。ゲーム/サーバーが許可しない操作は提供しない。
- multiplayerでの改変はserver authority・fair play・利用規約に従い、ローカルのMOD APIがサーバー権限を迂回できる設計にしない。
- API capabilityはgame build adapterが実際に検証したものだけadvertiseする。
- 署名・ハッシュ・出所表示を追加し、ネイティブ拡張は別の信頼モデルに置く。

## 8. Implementation phases / acceptance gates

1. **Spec + package validator**: manifest schema、ZIP安全検査、依存関係、hash検査を実装し、unit testsを通す。
2. **WASM runtime spike**: 候補runtimeをiOS arm64で組み込み、最小WASM MODがlog/settings/storage importだけを呼ぶPoCを作る。
3. **Mod Manager integration**: .bemod install/remove/enable/disableと次回起動適用を実装。IPA再構築なしでpackageを認識することを実機確認。
4. **First game API**: version-specific adapter経由で読み取り専用のplayer/world snapshotを実装し、F3の最小表示を実機検証。
5. **Render/game mutation APIs**: Entity Culling、Fly等は別々のfeasibility gateとrollback/performance testsを通す。
6. **Schematic subsystem**: Litematica parserとplacement previewをゲームAPIから分離して先行実装し、後からworld/block APIsへ接続する。
7. **SDK / ecosystem**: template、CLI packager、API docs、sample mods、compatibility matrix、trusted publisher metadataを整備する。

## 9. Current truth / non-goals

- 実機で確認済み: 現在のテスト構成におけるBootstrap/ModMenu表示、およびHelloModのnative load/enable callbackログ。
- 未実装: WASM runtime、.bemod package manager、dynamic script module install、player/world/render APIs、F3、Culling、Fly、Litematica。
- 現行native Framework loaderはIPAに事前同梱したFrameworkをロードする経路であり、後から任意native codeを追加できる仕組みではない。
- この文書は設計案であり、実装・ビルド・実機動作の証明ではない。
