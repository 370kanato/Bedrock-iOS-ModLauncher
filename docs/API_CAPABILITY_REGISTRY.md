# BeMod API Capability Registry — Draft 0.1

状態: planned namespaceと実装済みABI capabilityを区別する設計台帳。公開API全体は未確定。  
関連: [Platform Foundation](PLATFORM_FOUNDATION.md)

## 1. CapabilityとPermissionを分離する

- **Capability** は、ホストが提供するAPI機能の識別子。例: `game.player.read`。
- **Permission** は、そのMODに機能を使わせてよいかを決める認可。例: ワールド変更、ネットワーク通信。
- manifestで必要機能を宣言しても、APIが存在することや許可されることを保証しない。
- APIの有無はruntime discoveryで確認し、許可状態は別に照会する。
- 依存APIがない・許可されない場合、MODは安全に起動拒否または機能縮退できること。

## 2. Namespace候補

以下の表は将来候補を含む。表に名前があるだけでは実装済みを意味しない。現在の実装済みABI capabilityは次節で明示する。

| Namespace | Capability ID候補 | 内容 |
|---|---|---|
| Core | `core.lifecycle` | load / enable / disable / unload、状態照会 |
| Core | `core.logging` | レベル付きログ、診断カテゴリ |
| Core | `core.storage` | MOD専用永続領域、atomic file、cache |
| Core | `core.settings` | 型付き設定、schema、migration |
| Core | `core.events` | subscribe / unsubscribe、イベント優先順位 |
| Core | `core.scheduler` | main/game/render thread dispatch、遅延処理 |
| Core | `core.localization` | 言語、翻訳、format |
| Core | `core.permissions` | 権限照会、許可・拒否結果 |
| Core | `core.compatibility` | ABI / API / game adapter / MOD互換性照会 |
| Core | `core.intermod` | 他MODの公開サービス・任意連携 |
| Game | `game.info.read` | Minecraft build、game mode、session metadata |
| World | `game.world.read` | dimension、time、weather、difficulty、rules |
| World | `game.world.write` | world state / game rule変更 |
| World | `game.chunk.read` | chunk、biome、load state、位置情報 |
| Player | `game.player.read` | player position、rotation、status、effects |
| Player | `game.player.modify` | movement、flight、attributes等の変更 |
| Player | `game.camera.control` | camera / view mode制御 |
| Input | `game.input.read` | touch、controller、keyboard input |
| Input | `game.input.bindings` | shortcut、gesture、binding登録 |
| Entity | `game.entity.read` | entity enumeration、type、state、position |
| Entity | `game.entity.modify` | spawn、despawn、attribute、target変更 |
| Entity | `game.entity.ai.observe` | AI state、target、path観測 |
| Entity | `game.entity.ai.modify` | AI / behavior拡張 |
| Block | `game.block.read` | block state、tag、position |
| Block | `game.block.modify` | place、break、state変更 |
| Item | `game.item.read` | item definition、metadata、tags |
| Inventory | `game.inventory.read` | inventory / equipment snapshot |
| Inventory | `game.inventory.modify` | item移動、追加、削除 |
| Crafting | `game.crafting` | recipe、crafting、loot関連 |
| UI | `ui.hud` | HUD element、text、icon、overlay |
| UI | `ui.screen` | custom screen、menu、settings panel |
| UI | `ui.input` | UI event、focus、navigation |
| Render | `render.observe` | render event、frame metadata |
| Render | `render.modify` | draw layer、visibility、render state変更 |
| Render | `render.assets` | texture、model、font、resource参照 |
| Render | `render.effects` | particle、animation、post effect |
| Render | `render.culling` | entity / object culling |
| Performance | `performance.metrics` | FPS、frame time、memory、load metrics |
| Performance | `performance.profiler` | trace、per-MOD cost、profiling |
| Audio | `audio.play` | sound playback、custom audio |
| Audio | `audio.control` | volume、sound event control |
| Communication | `network.client` | host-managed outbound network request |
| Communication | `network.chat.read` | chat message observation |
| Communication | `network.chat.write` | chat message submission |
| Multiplayer | `multiplayer.session.read` | session、server、latency、permission metadata |
| Multiplayer | `multiplayer.sync` | synchronized MOD data (protocol to be designed) |

## 2.1 Implemented ABI capabilities (2026-12-30)

| ABI ID | Version | Permission | Source status |
|---|---:|---|---|
| `bemod.logging` | 1.0.0 | none | Rust host import + Swift negotiation + bounded log queue |
| `bemod.game.snapshot` | 1.0.0 | `permission.game.snapshot.read` | Rust bounded read-only snapshot import + Swift consent check + exact-build adapter snapshot dispatcher |
| `bemod.game.events` | 1.0.0 | none | host-invoked `bemod_on_tick` / `bemod_on_render` exports, opt-in through manifest; callbacks run on a bounded/coalescing serial worker |

Important limits:
- `bemod.game.events` is a host-dispatched event subscription capability, not a guest import. The WASM module cannot import arbitrary event functions.
- `bemod_on_render` is a render-frame observer notification delivered on the worker queue. It is not a render-thread drawing API and cannot draw into Minecraft.
- The dispatcher only accepts events from an activated, evidence-verified adapter. No adapter is registered for the target Minecraft 1.26.71.01 build yet, so no real Tick/Render callbacks currently reach MODs.
- The built-in F3/HUD telemetry sink receives copied adapter snapshots only after adapter activation. It remains waiting/unavailable without that adapter.

## 3. Permission候補

Permission IDはcapability IDと同一にしない。APIが利用可能でも、操作ごとに認可が必要な場合がある。

- `permission.files.mod-data.read`: 自MOD専用領域の読み取り
- `permission.files.mod-data.write`: 自MOD専用領域への書き込み
- `permission.files.shared-data`: 明示的に共有されたMOD間データへのアクセス
- `permission.network.outbound`: 外部通信
- `permission.world.modify`: ワールド状態変更
- `permission.player.modify`: プレイヤー状態変更
- `permission.entity.modify`: エンティティ変更
- `permission.inventory.modify`: インベントリ変更
- `permission.render.modify`: 描画状態変更・フック
- `permission.input.capture`: 入力監視・capture
- `permission.chat.write`: チャット送信
- `permission.multiplayer.sync`: マルチプレイ同期データ送受信

この一覧のIDは `ModPermissionID` の実装と一致する。

MODの要求をすべて自動許可しない。ゲームやサーバーの権限、プライバシー、チート防止、iOS制約も考慮する。

## 4. API version contract

将来のmanifestでは、単なるcapability文字列配列から、各APIの要求versionを表せる形式へ拡張する。

概念例（現行schemaでは未対応）:

```json
{
  "apiRequirements": [
    { "id": "core.logging", "minVersion": "1.0", "optional": false },
    { "id": "game.player.read", "minVersion": "1.0", "optional": true }
  ],
  "permissions": [
    { "id": "permission.player.modify", "reason": "Flight mode control" }
  ]
}
```

- API versionは各namespace単位で管理する。
- capability IDが存在することと、そのversionが互換であることを別に判定する。
- optional APIがない場合は機能縮退できるようにする。
- private Minecraft symbol / offset / object layoutはcapability contractに含めず、build-specific adapterの内部実装に閉じ込める。
- 互換性を保証できないgame buildではgame-dependent capabilityをadvertiseしない。

## 5. First-party sample MODへの割当候補

| Sample | Capability候補 | 実証目的 |
|---|---|---|
| HelloMod | `core.lifecycle`, `core.logging`, `core.storage` | registration、callback、状態、診断 |
| F3 Debug | `game.info.read`, `game.player.read`, `game.world.read`, `performance.metrics`, `ui.hud` | ゲーム情報の読み取りとHUD |
| Entity Observer | `game.entity.read`, `ui.screen` | entity snapshot / list |
| Culling Lab | `render.observe`, `render.culling`, `performance.metrics` | 描画フックと計測の成立性 |
| Fly Test | `game.player.modify`, `core.scheduler` | 安全なgame-thread操作 |
| Resource Pack Demo | resource/data package capability | ネイティブコードなしの導入経路 |

## 6. Freeze criteria

Capability namespaceをstableにする前に、少なくとも以下を満たす。

1. APIの入力・出力・ownership・threading・error semanticsを文書化。
2. API discoveryとversion negotiationの実装・自動テスト。
3. 権限要求と拒否時の動作をテスト。
4. mock host contract testsを用意。
5. 実機で少なくとも一つの代表APIを検証。
6. Minecraft buildごとのadapter compatibilityを明記。

本表は開発の抜け漏れを防ぐための設計候補であり、すべての機能がiOS版Minecraftで実現可能だという主張ではない。


## Permission foundation implementation checkpoint (2026-12-29)

The first deny-by-default permission foundation is now source-integrated:

- Native v1 manifests accept an optional `requestedPermissions` array. Existing manifests decode with an empty list.
- Known permission IDs are validated; unknown and duplicate declarations are rejected.
- `ModPermissionStore` persists per-MOD grants separately from declarations, uses atomic writes, caps the state file at 256 KiB, rejects symlinked store files/directories, and defaults to no grants.
- Native MOD activation persistence and `ModRuntimeLoadPlanBuilder` reject missing grants. This is a coarse activation gate, not per-call sandbox enforcement.
- Regression test source covers deny-by-default, grant/revoke persistence, unknown permission rejection, symlinked store rejection, manifest declaration validation, and load-plan gating. Tests are unexecuted.
- Not complete: user-facing consent/revocation UI, runtime API call interception, WASM host imports enforcement, installable-package permission flow, and real-device validation. No game API is exposed merely because a permission ID exists.
