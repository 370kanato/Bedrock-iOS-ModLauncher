# First on-device MOD runtime test checklist

最終更新: 2026-12-29

この手順の目的は、Minecraft本体を起動できたかではなく、Minecraftプロセス内でBootstrapが初期化され、HelloModの `load` / `enable` callbackまで到達したかを分離して確認すること。

## 現在の前提

- ユーザー実機では、過去の診断用IPA `Minecraft_BeMod_test4_diagnostic.ipa` のインストール後にMinecraftが起動し、内蔵Mod MenuでHello MODがactive表示になることを確認済み。別のtest5診断IPAでもHello MOD v0.2.0 ACTIVE表示を確認済み。
- これは当時の診断用IPAに対する実機ベースラインであり、現在のPRブランチの最新ソースが実機で動作する証明ではない。最新commit `56258dd` はGitHub Actions run [52479960806](https://github.com/370kanato/Bedrock-iOS-ModLauncher/actions/runs/52479960806) でSwift全テストと3種のarm64 Framework buildを含む全17工程が成功したが、最新IPAの署名・インストール・実機callback検証は別ゲートとして未実施。
- 最新ソースにはBootstrap Framework探索、MOD Frameworkのload/enable/disable/unload、ModMenu統合、Mach-Oのarm64 CPU subtype / `LC_UUID` 読み取りがある。CIで最新ソースのSwift testsとFramework buildは成功済み。IPA再生成・署名・実機検証は未実施。
- `BIModAPI.h` はDRAFT ONLY。`get_game_version` はNULLであり、host appのbundle versionをMinecraftのバージョンとして扱わない。
- HelloMod 0.2.0はログと診断ファイルを出すだけで、Minecraftのゲーム状態、描画、入力、ワールドデータを変更しない。
- FrameworkをMinecraftへ組み込む実機検証は、署名条件とTeam IDの整合を別途確認してから行う。署名用秘密鍵、P12、プロビジョニングプロファイル、パスワードはチャットやGitHubへ置かない。
- GitHub Actions run 52479960806 はユーザーの作業継続指示のもとで実行され、全工程成功済み。今後のIPA再パッケージ・署名・実機テストは、元IPAと端末上の署名条件を確認してから別途実施する。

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
