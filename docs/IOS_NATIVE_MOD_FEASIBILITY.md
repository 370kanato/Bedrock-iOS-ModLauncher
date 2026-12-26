# iOS Native MOD 実現性の検証結果

最終確認日: 2026-12-26

## 結論（現時点）

**通常の非脱獄iOSで、SideStoreから導入した独立ランチャーが、別アプリであるMinecraft Bedrockのプロセス内へ任意のC/C++ネイティブMODをロードする、公開・公式・再現可能な方法は確認できていない。**

したがって現段階では、Android版LeviLauncher/Preloaderの完全移植は「未成立・高リスク」。Minecraft内でMODを実行できることを確認する前に、ランチャーUIやMOD管理機能だけを完成品として作らない。

これは「iOSで絶対に不可能」と数学的に証明したという意味ではない。公開資料と確認できた実装から、通常のiOSアプリとして成立する公式経路が見つかっていない、という判定である。

## 根拠1: Minecraft BedrockのネイティブMOD方式

LeviLauncher公式の「How Mods Are Loaded」は、Bedrockに組み込みのネイティブMOD機能はなく、MODはローダーがゲームプロセス起動時に注入するネイティブコードだと説明している。

- Windows: ゲーム実行ファイルのimport tableにローダーDLLを組み込む方式。
- Android: ゲームプロセス内で動く共有ライブラリ（.so）をロードする方式。
- AndroidのMODは単なるパックではなく、ゲームプロセス内で実行されるネイティブライブラリ。

参照: https://levimc.org/LeviLauncher/concepts/mod-loading

## 根拠2: iOSのプロセス境界と署名

AppleのApp Extensionは、ホストアプリと連携する場合でも別プロセスで実行される。Minecraft側が独自のExtension Point/APIを提供していない限り、ランチャーのExtensionをMinecraftのプロセス内MODとして使うことはできない。

AppleはiOS系プラットフォームでコード署名を必須とし、任意の未承認コードや自己改変コードの実行を制限している。SideStoreでランチャー自身を署名・導入できることは、Minecraftのプロセスへアクセスする権限や、Minecraftが外部MODをロードする権限を付与しない。

参照:
- https://developer.apple.com/documentation/extensionfoundation/adding-support-for-app-extensions-to-your-app
- https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web
- https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox

## 根拠3: iOS向けの既存プロジェクト HynisLoader

公開プロジェクト HynisLoader はiOS版Minecraft向けの実例だが、LeviLauncher型の汎用ネイティブMODローダーではない。

READMEの説明では、主な機能はMinecraftのfopen()をフックして、Global Resource Packs内のRenderDragon rendererフォルダを読み込ませるシェーダー関連の調整である。脱獄環境ではtweakとして導入し、非脱獄環境向けの説明ではMinecraft IPAへdylibを注入してから署名・導入する手順を示している。

この例から分かること:
- iOS上でMinecraftの挙動を変更する研究・実装例は存在する。
- ただし、それはMinecraft IPA自体への改変・注入を伴う方式であり、独立ランチャーが別アプリのMinecraftへ自由にMODをロードする方式ではない。
- HynisLoaderの目的はRenderDragonリソース読み込みの変更であり、任意のBedrock C++ MOD用ABI、MODライフサイクル、依存関係管理を提供するものではない。
- したがって、このプロジェクトをそのまま「iOS版Preloader」として扱うことはできない。

参照:
- https://github.com/HynisDev/HynisLoader
- https://github.com/HynisDev/HynisLoader/blob/main/README.md

## 根拠4: 公式のBedrock Creator APIとの区別

MicrosoftのBedrock Creator向け資料にはAdd-On、Resource Pack、Behavior Pack、Script API等の仕組みがある。しかし、これらはAndroid版Preloaderのように任意のC/C++ライブラリをMinecraftプロセスへロードする仕組みとは異なる。

このプロジェクトではユーザー要件に従い、Add-OnやScript APIをネイティブMODの代替として扱わない。

参照: https://learn.microsoft.com/en-us/minecraft/creator/

## 現時点の判定

| 項目 | 判定 |
|---|---|
| Android Preloaderのロード方式を理解する | 確認済み |
| iOSにおけるApp Extensionの別プロセス制約 | Apple資料で確認 |
| iOSのコード署名制約 | Apple資料で確認 |
| Minecraft iOS公式の汎用ネイティブMOD API | 公開資料で未確認 |
| SideStoreランチャーから別アプリMinecraftへ任意MODをロード | 成立する公式経路を未確認 |
| HynisLoaderを汎用Preloaderとして再利用 | 不適合 |
| 通常の非脱獄iOSでの完全移植 | 現状は実現性未確認・高リスク |

## 次の技術判断

1. Minecraft iOSの公式アプリを変更せず、別アプリのランチャーからネイティブMODをロードできる公開API/entitlementが存在するか、Microsoft/Appleの一次資料で追加確認する。
2. 公式経路が見つからない場合、通常の非脱獄iOS向け「独立ランチャー＋任意ネイティブMOD」の実装は停止し、未解決として明記する。
3. IPA改変・dylib注入・脱獄を採用する場合は、通常のSideStoreランチャーとは別の方式・別のリスクとして、ユーザーの明示的な選択が必要。
4. いずれの場合も、アドオン管理アプリを完成品として提示しない。

## 制約

- GitHub ActionsはIPA作成の実行段階まで保留し、必要になった時だけユーザーへ通知して明示的に許可された一度だけ実行する。
- Privateリポジトリのまま維持する。
- 実機でのMinecraft起動・MOD実行は未検証。
- この文書は公開資料に基づく技術調査であり、Apple/Microsoftから個別に許可を得たことを意味しない。


## HynisLoaderのソースコード確認（2026-12-25）

READMEだけでなく公開ソースの `Tweak.x`、`ZipHandler.m`、`Makefile`、`control` を確認した。

### 実装していること
- Theosのtweakとしてビルドされ、arm64 / iOS 14.0 deployment targetを指定している。
- MobileSubstrateに依存するtweakとしてパッケージされている。
- `fishhook` を使ってMinecraftプロセス内の `fopen()` 呼び出しを再バインドする。
- `Documents/games/com.mojang/resource_packs` と `development_resource_packs` を探索する。
- `global_resource_packs.json` を読み、選択中パックのrendererファイルを探す。
- 通常のファイルに加えてZIP / MCPACK内のrendererファイルも処理する。
- 対象ファイルが見つかれば元のファイルの代わりにカスタムファイルを開く。

### この調査からの判断
HynisLoaderは「Minecraftプロセス内にロードされたtweakが、既存のファイルAPIをフックしてリソース読込先を変更する」実装である。任意のMODライブラリを列挙・ロードし、MODごとのABIやload/enable/disable/unloadを提供する汎用ローダーではない。

ただし、iOS上でMinecraftの挙動を変更する既存の技術的先例として、次の設計要素は参考になる。
- Minecraftプロセス内に入ったコードからのAPIフック
- Minecraftのアプリ専用Documents領域の利用
- パック情報とファイルパスのキャッシュ
- 圧縮パッケージからのファイル読み込み

### 重要な制限
HynisLoaderの非脱獄手順は、Minecraft IPAにdylibを注入し、注入後のIPAを再署名してインストールする方式を説明している。これはSideStoreで独立ランチャーを署名するだけの方法とは異なる。またREADME記載のTrollFoolsはTrollStore対応iOS 14〜17を対象としており、ユーザーのiOS 27環境で使えると推定してはならない。

この調査はソース構造の確認であり、ユーザー端末での動作確認ではない。

参照:
- https://github.com/HynisDev/HynisLoader/blob/main/Tweak.x
- https://github.com/HynisDev/HynisLoader/blob/main/ZipHandler.m
- https://github.com/HynisDev/HynisLoader/blob/main/Makefile
- https://github.com/Lessica/TrollFools
## Apple一次資料による署名・Framework条件の再確認（2026-12-26）

Apple Platform SecurityのiOS/iPadOS/tvOS/watchOS/visionOS向け説明では、実行可能コードはApple発行証明書で署名される必要があり、アプリに埋め込まれたFrameworkのコード署名はTeam IDで検証される。プロセスがリンクする動的ライブラリは、Appleのplatform libraryか、ホスト実行ファイルと同じTeam IDを持つ必要がある。

Apple Technical Note TN2435は、iOSアプリで標準Framework bundleを埋め込む手順を説明し、iOSではFramework bundle外の単独 `.dylib` はサポート対象外としている。AppleのBundle配置資料も、iOSではthird-party Frameworkをサポートする一方、standalone dynamic libraryはサポートしないと明記する。

このため、実装方針を次のように限定する。

- BootstrapとMODは、Minecraft本体の `App.app/Frameworks/` にFramework bundleとして事前に配置する。
- Bootstrap / MOD FrameworkはMinecraft本体と同じTeam IDで署名する。
- インストール後にDocuments等へネイティブ実行ファイルをコピーしてロードする設計は採用しない。
- MOD追加・削除はIPA再構築・再署名・再インストールが必要。アプリ内のON/OFFは、インストール時に埋め込まれたFramework群からロード対象を選ぶ設定に限定する。
- SideStoreで独立ランチャーを署名しただけでは、Minecraft本体のTeam ID・entitlements・プロセス境界は変わらない。Bootstrapを実行するには、Minecraft IPA自体を変更して同じ署名identityで再署名する別工程が必要。

参照:
- Apple Platform Security — App code signing process: https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web
- Apple Developer Technical Note TN2435 — Embedding Frameworks In An App: https://developer.apple.com/library/archive/technotes/tn2435/
- Apple Developer Documentation — Placing content in a bundle: https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- Apple Core Foundation — CFBundleLoadExecutable: https://developer.apple.com/documentation/corefoundation/cfbundleloadexecutable

これらは署名とbundle構造の一般条件を示す一次資料であり、Minecraft iOSの内部関数hook、任意C++ MOD ABI、iOS 27.2.1でのMinecraft起動・実行成功を保証するものではない。
## iPhone単体でのIPA取得・復号候補（2026-12-26再評価）

OWASP MASTGの従来の非脱獄iOS動的解析手順では、App Storeアプリを改変する前に実行ファイルの復号が必要であり、一般的な復号手順は一時的な脱獄環境を前提としている。ただし、2026-12-24公開のDecryptonite 0.8.44は、購入済みApp StoreアプリをiPhone上でdownload / decryptし、clean IPAとして保存することをうたう。READMEの条件は対象アプリを購入したApple ID、pairing file、decrypt時にONにする内蔵tunnel、iOS 17以降。

DecryptoniteのGitHub main treeにはREADMEとversion metadataしかなく、実装ソースは公開されていない。public betaであり、Apple IDとpairing fileを扱う。Redditの利用報告には成功例と失敗例、closed-sourceアプリへメインApple IDを入力することへの懸念が混在する。開発者の「データをuploadしない」という説明は独立検証できない。iOS 27.2.1 / Minecraftでの成功は未確認。

FairPlayedはiOS 27.0.1 stock iPhoneでの研究実績があるが、標準pipelineはmacOS / Xcode / xcodebuild / xcrun devicectlと、対象IPAのビルド時埋め込みを必要とするため、iPhone単体条件には適合しない。

BuildBoxはiPhone上でIPA署名と.deb / .zip package injectionを行う候補。v2.0.2 Release Notesはdylib / framework / bundleを注入し署名する機能を説明し、v2.2.0はApple ID署名またはcertificate pairを扱う。v2.2.1はinstall server修正を公開。ただし実装ソースは非公開で、Minecraftに対する正規Framework bundleの配置・署名・ロードは未検証。

したがって、IPA取得の技術的候補は見つかったが、Decryptoniteの安全性・iOS 27.2.1適合性・Minecraft取得成功、BuildBoxのFramework injection/署名結果が未確認。ユーザーへApple ID passwordやpairing fileを共有させず、まず配布物と出力IPAを検査する。

## iOS実行中プロセスへの注入ツールの再確認（2026-12-26）

opainjectはiOS 14〜27での動作を謳う公開リポジトリだが、README本文ではiOS 14〜17でのテストと記載が食い違っている。また、同梱entitlements.plistには `task_for_pid-allow`、`platform-application`、`com.apple.system-task-ports`、`com.apple.private.thread-set-state` など通常の第三者アプリが取得できないprivate entitlementが含まれる。arm64e端末ではTrust Cacheに入っていないdylibが注入後にクラッシュするという注意書きもある。

したがって、opainjectは通常のSideStore署名アプリに組み込める汎用解決策とは判定しない。iOS 27対応という短い説明だけを根拠に、iPhone 16eの非脱獄環境で利用可能とは扱わない。

参照: https://github.com/opa334/opainject
## Bootstrapロードとゲーム機能MODは別の成立条件

現在のBIModHostAPIが提供するのはlog / get_game_version / get_mod_data_directoryのみであり、C Bootstrapのget_game_versionは現状NULLを返す。Minecraftの関数・クラス・イベント・registryへ接続するAPI、関数hook API、バージョン別offset resolverはまだ存在しない。BIModGetRegistrationとMOD lifecycle callbackが呼ばれるだけでは、Minecraftのゲーム状態を変更するMODが動作したことにはならない。

したがって、将来の実証は次の段階を分ける。
1. Frameworkがdyld/CFBundleでロードされ、登録関数が呼ばれる。
2. MOD callbackがMinecraftプロセス内で実行される。
3. Minecraft内部の既知API / 関数へ安全に接続し、ゲーム内で観測可能な変更が起きる。
4. Minecraft versionごとの互換性・クラッシュ復旧を確認する。

Android PreloaderのJNI / ELF / Android linker前提のoffsetやhook方式を、iOS arm64 Mach-Oへそのまま移植できるとは扱わない。Minecraftの編集可能な実行ファイルを確保した後、arm64 slice・symbol/export・version metadataを別途解析する必要がある。
## 2026-12-26: iPhone単体IPA取得・署名pipelineの再評価

### 現時点の候補

- **Decryptonite 0.8.44**: 購入済みアプリをiPhone上で取得・復号し、IPAとして保存すると説明。iOS 17+、Apple ID、pairing file、built-in tunnelが必要。closed-source public betaであり、iOS 27.2.1 / Minecraftで未検証。
- **BuildBox**: v2.0.2で.deb / .zip tweak packからdylib / framework / bundleを注入・署名する機能を公開。v2.2.0はApple ID署名またはcertificate pairを扱い、v2.2.1はinstall serverを修正。v2.2.0 IPAはRelease assetから取得可能だが、v2.2.1 IPA assetは未添付。注入実装ソースは公開されていない。
- **SideStore 0.7.0-alpha**: 公開ソースにcertificate exportとDeveloper Portal profileの「Download Profile (.mobileprovision)」share sheet実装を確認。0.6.4はsign-in brokenのため使用しない。ユーザーの現在のSideStore版は不明。

### 仮のiPhone単体pipeline

1. Decryptoniteでユーザー自身が購入済みのMinecraft IPAを取得する（アプリの安全性とApple ID / pairing dataの取り扱いを確認してから）。
2. Bootstrap.frameworkとMOD Framework群、load-order情報を含む.deb packageを作成する。
3. BuildBoxでMinecraft IPAへFramework bundleを配置し、main executableのload commandを追加して再署名する。
4. 出力IPAを再検査し、Frameworkのtop-level placement、LC_LOAD_DYLIB、LC_RPATH、Team ID、CodeResources、署名順を確認する。
5. テスト用アプリでFrameworkロードを先に検証し、その後Minecraft起動、MOD callback、ゲーム内効果、Microsoft/Xboxログインを別々に検証する。

このpipelineは現時点では候補であり、BuildBoxがFramework bundleとload-order resourceを期待どおり扱うか未検証。Minecraftへの実注入・署名・起動を成功扱いしない。

GitHub Actionsは未使用。ユーザー許可どおり、実際に本プロジェクトのIPAを作る必要が出た段階まで一度だけの実行枠を温存する。

## 再署名後のApp ID prefix・インストール・Xbox login（2026-12-26）

BuildBoxでMinecraft IPAをユーザーのTeam IDで再署名すると、application-identifier prefixがMojangのApp Store signing identityから変わる。Apple TN2319は、更新IPAのapplication-identifier entitlementがインストール済みアプリと一致しない場合、iOSがupgradeを拒否すると説明している。よってApp Store版Minecraftにそのまま上書きできるとは扱わない。元のMinecraftを削除してから再署名版をインストールする必要が生じる可能性が高い。削除するとローカルアプリデータが消えるため、ワールドexport / backup / restoreを事前に実機確認するまで削除しない。

Bundle IDはcom.mojang.minecraftpeを維持する方針。HyniSign READMEも、bundle IDを変更するとMicrosoft OAuth redirect URL schemeが壊れると説明する。

HyniSign（https://github.com/vanhoof/HyniSign）はMITのKeychain互換パッチ。再署名後、Minecraft / Xal.frameworkがMojangの元Keychain access groupを指定してKeychain操作を行うとerrSecMissingEntitlementになる問題に対し、fishhookでSecurity.framework関数をrebindし、kSecAttrAccessGroupを取り除いて再署名アプリ自身の許可されたgroupへフォールバックさせる。READMEの実機条件はiPadOS 26.4.2 / Minecraft 1.26.13 / arm64。App Attest / DeviceCheckは回避しない。iOS 27.2.1と現在のMinecraftでの互換性は未確認。

HyniSignはBootstrap Frameworkに統合するか、別のsupport patchとして注入する候補。ただしKeychain呼び出し全体へ影響するため、まずIPAのentitlementsとXal.frameworkのimportsを検査し、必要性を確認する。Microsoft login成功は別ゲートとして実証する。
