# First on-device MOD runtime test checklist

最終更新: 2026-12-27

この手順の目的は、Minecraft本体を起動できたかではなく、Minecraftプロセス内でBootstrapが初期化され、HelloModの `load` / `enable` callbackまで到達したかを分離して確認すること。

## 現在の前提

- Minecraftの作業用コピーにはBootstrap Frameworkへのload commandが追加済み。
- 作業用IPAはLiveContainerへ取り込めて、Minecraftのタイトル画面まで起動する。
- タイトル画面表示だけでは、Bootstrapのdyldロード・constructor実行・MOD callback実行は証明されない。
- HelloMod 0.2.0のソースは `Examples/HelloMod/HelloMod.c`。ログに加え、MOD専用データフォルダへcallback記録を残す設計。Framework ZIPは次回の手動Actions実行で再生成が必要。
- HelloModはGitHub Actions上でad-hoc署名されたもの。Minecraftと同じTeam IDで再署名されるまでは、Minecraftへ組み込んで実機テストしてはいけない。
- BIModAPIはDRAFT ONLY。HelloMod 0.2.0はログと診断ファイルを出すだけで、Minecraftのゲーム状態や描画・入力・ワールドデータを変更しない。

## 受け入れゲート

| Gate | 合格条件 | 合格が証明すること |
|---|---|---|
| A. Source compile | iOS SDKでBootstrap.cのsyntax-only compile成功 | Apple branchのC構文とABI関数ポインタ型が整合 |
| B. Package tests | `swift test` 全件成功 | Swift側の静的検査・ZIP/Mach-O処理テスト |
| C. Bundle layout | Frameworkが `Payload/<app>.app/Frameworks/HelloMod.framework`、ロード順が `Payload/<app>.app/BedrockIOSMods/load-order.txt` | Bootstrapが探索する配置とIDが一致 |
| D. Signing | Bootstrap / HelloMod / host appの署名とTeam IDが整合し、CodeResourcesが生成済み | 署名構造が候補として整っている。端末受理は別判定 |
| E. Bootstrap load | 起動ログに `Bedrock native MOD Bootstrap constructor reached` | Bootstrap constructorまで到達 |
| F. MOD callbacks | `[HelloMod] load callback reached` と `[HelloMod] enable callback reached`。可能なら `Documents/BedrockIOSMods/org.bedrockios.hellomod/diagnostics.log` に両記録が存在 | MOD Framework解決・entry symbol・登録検査・2 callbackまで到達。ログファイルはプロセス外からの確認用補助証拠 |
| G. In-game API | 安定したMinecraft APIを使う実MODで、再現可能なゲーム内変化を確認 | ゲーム機能に作用するMOD runtimeが成立 |

Gate E/Fのログが取れない場合、タイトル画面が表示されてもMOD成功とは判定しない。

## 想定ログと切り分け

- `Bedrock native MOD Bootstrap constructor reached` がない: main executableのload command、Frameworkの配置・署名・dyldロードを再確認。
- constructorはあるが `No embedded MOD load-order file`: load-orderファイルの配置、ファイル名、署名後のIPA内容を確認。
- `Enabled MOD has no matching embedded Framework`: load-order IDとHelloModのCFBundleIdentifier、Frameworks直下の配置を照合。
- `Native MOD startup configuration rejected` または `Native MOD startup sequence failed and was rolled back`: MOD descriptor、ABI、callback、Team ID、bundleロードエラーを確認。
- `[HelloMod] load callback reached` のみ: load成功後のenable callbackを確認。enableが失敗していないかBootstrap側ログを調べる。
- loadとenableの両方がある: Gate F合格。ただしゲームAPI hookやゲーム内効果の成立はまだ証明しない。
- `diagnostics.log` が作成される: MOD専用データディレクトリAPIとファイル書き込みも動作。ファイルが見えない場合でも、ログのcallback記録は別に評価する。

## 安全上のルール

1. 元のMinecraft IPAと元アプリは変更しない。作業コピーから別名の成果物を作る。
2. 署名用秘密鍵、p12、パスワードをチャットやGitHubへアップロードしない。
3. 署名工程が未検証の状態で、現行Minecraft IPAへHelloModを組み込まない。
4. 署名・インストール成功、Minecraft起動成功、Bootstrap constructor、MOD callback、ゲーム内効果を別々に記録する。
5. Gate FまではHelloModをログ専用診断MODとして扱い、実ゲーム機能を変更するMODと称さない。

## 次に必要な未解決作業

- HelloMod 0.2.0のソースを使ったFramework artifactを手動Actionsで再生成する（Actions実行はユーザーとタイミングを合わせて一度だけ）。

- 実際のMinecraft作業コピーから、署名済みアプリbundleのTeam ID / entitlement / provisioning条件を読み取り、手元のSideStore環境で同一Team ID署名が可能か確認する。
- 無害な診断用アプリで、Framework bundleの追加・再署名・インストール・実行を先に通す。
- その後にのみMinecraft作業コピーへHelloModを追加し、Gate E/Fのログを確認する。
- Gate GにはMinecraftの実際の内部API / hook方式の調査と、互換性・クラッシュ防止設計が別途必要。
