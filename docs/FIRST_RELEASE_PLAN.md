# v0.1.0 最初の配布版計画

## 目的

最初の版は「MinecraftでMODが動いた」と誤認させない。iPhone上で再現できる最小のBootstrap検証版を先に完成させ、その後にMinecraft内統合版へ進む。

## v0.1.0-alpha の配布条件

- [x] 2026-12-27 GitHub Actions run #59（PR head `d74895f`）でApple toolchainの `swift test` が成功。
- [ ] iOS arm64の `BedrockBootstrap.framework` / `BedrockModMenu.framework` を同一ソースrevisionからbuildできる（run #59はBootstrapのみ）。
- [ ] framework内の `BedrockIOSMods/catalog.json` が署名後も読み取れる。
- [x] HelloModを同梱した診断用Host IPAを生成（run #59）。ただし実機callback確認は未完了。
- [ ] IPAのZIP構造・arm64・Framework load command / RPATH・load-orderを検査できる（run #59のIPAは生成・一覧確認済み。専用Inspectorによる全項目検査と実機ロードは未完了）。
- [ ] ユーザー署名を行う前の成果物で、秘密鍵・証明書・provisioning profileをartifactへ含めない。
- [ ] 実機でBootstrap constructor / main-queue callback / status fileの到達を確認する。
- [ ] 失敗時に元Minecraftアプリとワールドを変更・削除せず復旧できる手順を添付する。

## v0.1.0-alpha に含めるもの

- Bootstrap C ABIのドラフト実装
- HelloMod診断Framework（診断Host IPAに同梱し、Bootstrap経由で登録を検証）
- ModMenu SwiftUIコンポーネント（ホストから呼び出すためのAPI）
- IPA / Frameworkの読み取り専用検査コード
- 診断ログと実機検証手順

## v0.1.0-alpha に含めないもの

- Minecraftのゲーム画面からModMenuを開くボタンやジェスチャー
- Minecraft内部関数へのhook、RenderDragon / input / UI統合
- Minecraft本体のIPAへの自動注入・自動再署名
- Xbox / Microsoftサインイン互換性の保証
- 任意のMinecraftバージョンでの互換性保証

## v0.2.0 以降の必須ゲート

1. 対象Minecraft実行ファイルのバージョン・SHA-256・arm64 LC_UUIDを固定する。
2. 実行ファイルの公開symbol / class metadata / 再現可能なcall siteを調べ、Minecraft UIから呼べる安全な入口を証明する。根拠のないoffsetやprivate selectorを仮定しない。
3. BootstrapをMinecraftと同じ署名Team IDで埋め込み、Mach-O load commandとRPATHを整えたIPAを生成する。
4. 署名後のIPAを構造検査し、ユーザーの明示確認後にのみインストールする。
5. 元Minecraftを削除する前にワールドのバックアップと復元を実機で確認する。
6. 実機でBootstrap constructor、HelloMod callback、ModMenu表示、クラッシュ復旧を順に検証する。

## Actions運用

ActionsはPR headのソースをApple toolchainで検証するために一度だけ実行する。ソース修正が揃うまでは再実行しない。成功済みの過去runは別revisionの結果として扱う。

## 現在のブロッカー

- PR #4 headの `swift test` とBootstrap iOS framework buildはrun #59で成功。ModMenu.frameworkの同一revision buildは未実施。
- 現在のModMenu presentation APIにはMinecraft側の呼び出し元がない。
- 現在のリポジトリにはMinecraft IPAを再構築・再署名する完成したwriter/signing backendがない。
- 診断IPAはad-hoc署名で、端末インストール用のユーザー署名ではない。実機上のBootstrap status file / HelloMod callbackは未確認。

この文書のチェック項目が満たされるまでは、v0.1.0-alphaを「Minecraft用MODローダー完成版」として公開しない。
