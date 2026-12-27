# iPhone単体 IPA取得・Framework注入候補

Status: 技術候補を確認した段階。実機検証前。成功済みの手順として扱わない。

## 最新の検証状況（2026-12-27）

- GitHub Actions run #59（branch `feature/embedded-mod-inventory`, commit `d74895f`）で `swift test`、iOS Bootstrap.framework build、HelloMod arm64 Frameworkの生成、診断用IPAのZIP作成・artifact uploadが成功。
- Artifact: `BedrockBootstrap-diagnostic-ipa`。run ID `52111088332`、artifact ID `17976942068`、有効期限は2026-12-30 12:53 UTC。
- IPAは診断Hostアプリであり、Minecraftを含まない。FrameworkとHostはad-hoc署名で、一般のiPhoneへそのままインストールできるユーザー署名済みIPAではない。
- run #59は構造ビルド成功を示すだけで、Bootstrap constructor / HelloMod callbackの実機到達、Minecraftへの注入、ModMenu表示を証明しない。

## 次の安全なゲート

1. run #59の診断IPAを取得する。
2. ユーザー自身の端末上で、ユーザーが管理する署名ツールを使って診断IPAを別アプリIDで署名・インストールできるか確認する。元Minecraftの削除・上書きは禁止。
3. 診断アプリの `bootstrap-status.txt` とHelloModの `diagnostics.log` を確認し、constructor / load / enableの到達を別々に記録する。
4. ここが通るまでMinecraft IPAへの注入は行わない。

## 候補となる流れ

1. Decryptonite 0.8.44で、ユーザー自身がApp Storeで購入済みのMinecraftをiPhone上で取得し、clean IPAとして保存する。
2. 本プロジェクトで生成するBootstrap.framework / MOD Framework群 / load-order情報を、BuildBoxの.deb / .zip package injection機能でMinecraft IPAへ組み込む。
3. BuildBox 2.2.xのSigning Identity（Apple IDまたはcertificate pair）で再署名する。
4. 出力IPAを再度読み取り専用Inspectorへ通し、Framework placement、LC_LOAD_DYLIB、LC_RPATH、Team ID、CodeResources、signature orderを確認する。
5. テスト用アプリでロード成功を確認してからMinecraftで起動・MOD callback・ゲーム内効果・Xboxログインを別々に検証する。

## 候補ツールの公開情報

### Decryptonite

- Release: v0.8.44（2026-12-24）
- 購入済みApp StoreアプリをiPhone上で取得・復号し、IPAとして保存すると説明。
- 条件: 対象アプリを購入したApple ID、pairing file、decrypt時のbuilt-in tunnel、iOS 17以降。
- public beta。GitHub main treeにはREADME / version metadataのみで、実装ソースは公開されていない。
- Apple IDとpairing dataを扱うため、資格情報・pairing fileの共有は禁止。開発者の「データをuploadしない」という説明は独立検証できていない。
- iOS 27.2.1 / Minecraftでの成功は未確認。

### BuildBox

- v2.0.2 Release Notes（2026-10-23）は.deb / .zip tweak packからdylib / framework / bundleを注入し、rpathを修正して署名する機能を説明。
- v2.2.0（2026-12-18）はApple ID署名またはcertificate pairのSigning Identity、backup/restoreを説明。
- v2.2.1（2026-12-25）はinstall server domain修正を説明するが、GitHub ReleaseにIPA assetは添付されていない。直近で取得できるIPA assetはv2.2.0。
- 注入・署名実装のソースは公開GitHub treeから確認できない。
- v2.2.0で.deb injectionが維持されるか、Framework bundleを正しいtop-level Frameworksへ配置するか、署名順・Team ID・CodeResourcesがAppleの要件を満たすかは未検証。

### SideStore

- 0.7.0-alphaの公開ソースにはcertificate exportとDeveloper Portal profileの「Download Profile (.mobileprovision)」共有実装がある。
- 0.6.4はsign-in brokenのため使用しない。0.7.0-alphaのRelease Notesは503 sign-in問題の修正を説明。
- ユーザーの現在のSideStoreバージョンは不明。BuildBoxのcertificate pair方式を使う場合の補助候補。

## AppleのFramework要件

本プロジェクトはstandalone .dylibではなく、正規の.framework bundleをMinecraft.app/Frameworksへ配置する。Bootstrap / MOD FrameworkはMinecraft本体と同じTeam IDで署名する。BuildBoxの一般的なdylib injectionがこの要件を満たすかは、実際の出力IPAを検査するまで未確認。

## 最初に通すテスト

Minecraftではなく、こちらで作る小さなテストHostアプリを使う。

- BuildBoxへ未改変のtest IPAとtest .debを渡す。
- .deb内のBootstrap.frameworkがPayload/Test.app/Frameworks/BedrockBootstrap.frameworkへ配置されるか確認。
- main executableに @rpath/BedrockBootstrap.framework/BedrockBootstrap のLC_LOAD_DYLIBが追加されるか確認。
- @executable_path/Frameworks のLC_RPATHが各arm64 sliceに存在するか確認。
- Bootstrap / MOD FrameworkのTeam IDがhostと一致し、CodeResourcesが生成されるか確認。
- 起動後にFramework constructorとtest MOD callbackが動くか確認。
- テスト成功後にだけMinecraftへ進む。

## Actions policy

診断IPA生成のActions run #59は完了済み。追加Actionsは、署名済み診断Hostの次の検証物が揃うまで実行しない。ユーザーの秘密鍵・P12・パスワードは受け取らない。

## 失敗時の切り分け

- DecryptoniteがIPAを出せない: Apple ID / pairing / tunnel / app availabilityの問題。Bootstrap実装と分けて扱う。
- BuildBoxがFramework bundleを正しく配置できない: BuildBoxの注入形式の問題。独自IPA patcherを検討する。
- Frameworkは配置されるがdyldがロードしない: load command / RPATH / code signature / Team ID / iOS loader compatibilityを確認する。
- BootstrapはロードするがMOD callbackが動かない: registration ABI / Framework metadata / load-orderを確認する。
- callbackは動くがゲームが変わらない: Minecraft内部API / function hook / version-specific adapterの問題。
- Minecraftは起動するがXboxログインが失敗する: entitlement / Keychain access group / signing identityを別ゲートとして調査。

## App ID / installation identityとMinecraftデータの重要な注意

BuildBoxで再署名すると、署名のapplication-identifier prefixはMojangのApp Store Team IDからユーザー側のTeam IDへ変わる。Apple TN2319は、既存アプリのapplication-identifierと更新IPAのapplication-identifierが一致しない場合、iOSがupgradeを拒否すると説明している。従って、App Store版Minecraftへそのまま上書きインストールできるとは扱わない。元アプリを削除してから再署名版を入れる必要が出る可能性が高く、その場合ローカルワールド等のアプリデータを失う危険がある。

Microsoft OAuth redirectを保つため、bundle IDは原則com.mojang.minecraftpeのままにする。HyniSign READMEもbundle IDを変えるとOAuth redirect URL schemeが壊れると説明する。元アプリを削除する前に、Minecraft内のワールドを個別にexportし、再インストール後にimportできることを確認する。バックアップ手順を実機で確認できるまで、既存Minecraftを削除しない。

## Xbox / Microsoftサインイン互換性

HyniSign v1.0.0（MIT）は、再署名Minecraftで発生するKeychain access group entitlement mismatchに対する互換パッチを公開している。Minecraft 1.26.13 / iPadOS 26.4.2での動作をREADMEに記載し、Security.frameworkのKeychain呼び出しからアクセスグループ属性を取り除いて、再署名アプリ自身の許可されたKeychain groupへフォールバックさせる。App Attest / DeviceCheckを回避するものではない。

HyniSignは候補であり、iOS 27.2.1 / 現行Minecraftで未検証。必要ならBootstrap Frameworkへ統合するか、BuildBoxの別dylib/.deb注入で組み込むかをテストHostとMinecraftで検証する。Microsoftログインが成功する保証はない。

## Minecraftワールドのバックアップは必須ゲート

App Store版Minecraftを削除する前に、ワールドを失わずに退避・復元できることを実際に確認する。

- Microsoft公式ヘルプはiPhone/iPadのワールドバックアップとして、FinderでMacへgamesフォルダをコピーする方法、またはiCloud backupを案内している。
- Filesアプリで「このiPhone内 > Minecraft > games > com.mojang > minecraftWorlds」が見える場合、ワールドフォルダをiCloud Drive等へコピーして退避できる可能性がある。フォルダが見えない場合、MinecraftのFile Storage LocationがApplicationになっている可能性があり、iOSから直接アクセスできないケースが報告されている。
- モバイル版にはPC版と同じExport Worldボタンがないバージョンがある。Application storageに保存されたワールドをiPhoneだけで取り出せると仮定しない。
- 退避したワールドを別のMinecraft環境へ戻して開けることを確認するまで、元のApp Store版Minecraftを削除しない。バックアップが取れない場合は、アプリID変更・再署名のテストを中止する。

参考:
- Microsoft Help: https://help.minecraft.net/hc/en-us/articles/40399876673421-Save-a-Backup-of-Your-Minecraft-Bedrock-Edition-Worlds-on-Your-iPhone-or-iPad
- Minecraft issue: https://bugs.mojang.com/browse/MCPE-222327
- Community file-location guide: https://minecraft.wiki/w/Tutorial:Importing_and_exporting_worlds

