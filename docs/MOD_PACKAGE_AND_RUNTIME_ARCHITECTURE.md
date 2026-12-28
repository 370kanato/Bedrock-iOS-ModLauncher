# BeMod MOD Package & Runtime Architecture — Draft 0.2

状態: 実装と設計を区別したドラフト。実機検証前の機能を利用可能と表現しない。
基準: `audit/installable-mod-packages-20261228`

## 1. 最終目標

Minecraft IPAにBootstrap・標準Mod Menu・共通Host API・WASM runtimeを一度組み込み、以後は `.bemod` パッケージを追加・更新・削除できる汎用MOD環境を作る。通常のMOD追加でIPAの再構築・再署名・再インストールを不要にすることが目標。

## 2. 実行方式

- 通常の後付けMODはWASMまたはデータ専用resource package。
- WASM runtimeはIPAに事前同梱し、WASI・任意ファイル・ネットワークを初期状態で公開しない。allowlist形式のHost APIだけを公開する。
- 任意Mach-O / Framework / dylibをダウンロードして実行しない。上級ネイティブMODはIPA事前同梱・再署名の別経路。
- WASM runtimeはまだ採用・統合されていない。iOS arm64での実測、メモリ上限、fuel/命令予算、interrupt、threading、ライセンスを比較してから決める。

## 3. Installable package v2 (実装済みの静的契約)

ZIPコンテナ `.bemod` のルートに `mod.json` を置く。v2 manifestの必須項目は `schemaVersion: 2`、`id`、`name`、`version`、`target`、`runtime`。runtimeは `kind: "wasm"` と `Modules/*.wasm`、または `kind: "resources"` と `Resources`。API要求は `apiRequirements`、権限要求は `permissions`。

静的検査はmanifest・ID・semver・target・相対パス・symlink・payload・WASM magic/version headerを検査し、native payloadを拒否する。これはWASMを実行・検証するものではない。未知フィールドは拒否する。

## 4. Storage / package management

標準保存先候補はApplication Support/BedrockIOSMods/Packages。package pathは `<id>/<version>`。installは一時領域へ展開・検査してから確定先へmoveし、既存versionを上書きしない。一覧表示時にもmanifestとpayloadを再検査する。削除はIDとversionを指定し、対象packageを再検査してから行う。

実装済み: ZIP archive preflight、v2 static inspector、caller-supplied directoryへのatomic archive installer、Application Support配下のstore facade、およびMod Menuからのインストール済みpackage一覧表示。未実装/未検証: Mod Menuからのファイル選択import・削除UI、WASM runtimeとの接続、package enable/disable状態の統合、実機import/remove検証。

## 5. Runtime / API

Host API capabilityはplanned/unverifiedとして管理する。core lifecycle/logging/storage/settings/events/schedulerから始め、player/world/entity/block/inventory、HUD/input、render/culling、performance、schematicの順に代表PoCで実現可能性を検証する。game-dependent APIはMinecraft build-specific adapter経由でのみ公開し、未検証buildではadvertiseしない。

## 6. 目標機能と検証ゲート

- F3: player/world snapshot + performance metrics + HUD。
- Entity Culling: safe render observation hook + frame-time / draw-call comparison。
- Fly等: game-thread dispatch + player mutation + permission + server-authority gate。
- Litematica系: `.litematic` parser、rotate/mirror/translate、材料一覧、world diff、ghost preview。parser/transformはゲームAPIから分離して先行実装。
- SDK: package template、CLI packager、manifest/schema、API docs、sample MOD、compatibility matrix。

どの機能も設計目標であり、現時点で実装済みとは限らない。

## 7. 検証済み / 未検証

実機で確認済み: Bootstrap / Mod Menu表示、およびnative HelloModのload/enable callbackログ。
未検証: v2 package storeの実機動作、WASM execution、Minecraft app-private integration、player/world/render hooks、F3、Culling、Fly、Litematica。
