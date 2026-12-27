# クリーン再構築計画（公式Minecraft IPAを入力にする）

更新日: 2026-12-28

## 目的

既存の診断用Host IPAや過去の加工済み出力を入力にせず、ユーザーが保持する正規のMinecraft IPAを読み取り専用で検査し、成立条件を満たす場合に限って新しい作業領域へ出力を作る。入力IPA、既存のMinecraftアプリ、ワールドデータ、既存ブランチは上書き・削除しない。

## 現在の資産をどう扱うか

- 既存のIPAArchiveInspector、MachOPatchReadinessInspector、MachOLoadCommandEditor、IPASigningPlanBuilder、IPABootstrapLoadOrderInspectorを再利用候補とする。
- 既存のBootstrap / MOD ABI / ModMenu実装は再利用候補だが、実機でconstructorやMOD callbackが動いた証拠とは扱わない。
- PR #4 と過去の診断Artifactは履歴・参考として保持する。新しい工程の合格証明には流用しない。
- 新しい作業はこのブランチで行い、main / 既存PRを直接書き換えない。

## パイプラインの段階

### 0. 入力の確認（読み取り専用）

1. IPAのSHA-256、ファイルサイズ、ZIP central directoryを記録する。
2. Payload内の.appが一つだけであること、Info.plist、Bundle ID、実行ファイル名を検査する。
3. 実行ファイルのMach-O形式、arm64 slice、暗号化状態、LC_RPATH、既存dylib依存、load-command領域を検査する。
4. 結果をJSON/Markdownレポートへ出す。ここでは入力を変更しない。

### 1. 明示的な成立判定

次の条件のいずれかを満たさない場合、IPA加工へ進まず理由を表示する。

- 対象実行ファイルがサポート対象のMach-Oである。
- 対象sliceが暗号化されていない、または正規の開発・配布元から改変可能な入力が提供されている。
- 必要なload command領域が全sliceに存在する。
- Frameworkの配置、署名、Team ID、provisioningの整合を正規の方法で満たせる。
- 対象MinecraftバージョンでBootstrapの起動とMOD ABIが検証できる。

暗号化、DRM、署名検証、購入アプリ保護を回避・解除する処理は実装しない。暗号化済みバイナリを検出した場合は停止し、正規の未暗号化開発入力または別の正当な拡張経路が必要であることを報告する。

### 2. 新規stagingへの加工（条件成立後のみ）

- 元IPAとは別の一時ディレクトリへ展開する。
- ZIP path traversal、symlink、重複path、case collision、過大展開を拒否する。
- Bootstrap Frameworkと選択されたMOD Frameworkをapp bundleのFrameworksへ配置する。
- Bootstrap load-order manifestを生成する。
- 対象実行ファイルに必要なload commandを追加する。
- Info.plist、Framework metadata、arm64、install name、RPATH、依存関係を再検査する。
- いずれかの処理が失敗したらstagingを破棄し、元IPAは保持する。

### 3. 署名と出力

- ネストFramework / dylib / extension / main appの順で署名する。
- 証明書、Team ID、entitlements、provisioning profileの一致を確認する。
- 署名資格情報や秘密鍵をGitHubへ保存しない。
- SideStoreの再署名がネストFramework構成を正しく扱えるかは、別途実機検証が必要。SideStoreが必ず署名可能と仮定しない。
- 署名が完了していない成果物は必ず「未署名・インストール不可」と表示する。

### 4. 実機検証ゲート

合格条件を分けて記録する。

1. IPA構造・ZIP整合性
2. 署名・インストール
3. Minecraftがタイトル画面まで起動
4. Bootstrap constructorの実行記録
5. load-order manifestの読込結果
6. 最小HelloModの登録・load/enable callback
7. Minecraft内部APIとの接続
8. ゲーム内ModMenu表示・操作

タイトル画面まで起動しただけでは、4以降を合格にしない。Minecraft内部API hookとゲーム内ModMenuは、別途実装・実機証明が必要。

## 現時点で確認できていること

- 既存コードにIPAの読み取り専用検査器とMach-O load-command編集器がある。
- load-command編集器は全sliceのheader paddingと暗号化状態を検査し、編集後は再署名が必須であることを返す。
- 署名順序を計画するコードはあるが、証明書による最終署名を実行するものではない。
- 過去にLiveContainerでMinecraftがタイトル画面まで起動した報告はある。ただし、その結果だけではBootstrap constructor、MOD callback、ゲーム内hookの実行は証明されない。
- GitHub Actionsの既存診断IPAはMinecraft本体ではない。

## このブランチでの次の実装

1. 上記段階を機械可読な検査レポートとして出力するCLI entry pointを追加する。
2. 既存Inspectorを呼び出し、入力IPAを変更しない inspect コマンドを作る。
3. 合成fixtureで正常系・暗号化・header padding不足・複数app・unsafe ZIP entryをテストする。
4. 加工・署名コマンドは、検査とfixture testsが通るまで追加しない。
5. 実際の公式IPAの詳細検査は、端末にある入力をユーザーが手元で実行するか、必要な段階で安全なファイル受け渡しを行ってから実施する。

## Actions利用方針

このブランチの検査CLIとテストが完成し、実行する意味のある単一の検証セットになってから、一度だけ実行を検討する。診断用Host IPAを作るだけのActionsは再実行しない。
