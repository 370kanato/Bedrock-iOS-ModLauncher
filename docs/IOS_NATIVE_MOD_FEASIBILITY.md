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
## IPA取得・復号の追加ブロッカー（2026-12-26）

iPhone単体でMinecraft IPAを編集するには、Minecraftの実行ファイルを含む編集可能なIPAが必要になる。App Storeからインストールしたアプリの実行ファイルはFairPlay保護される場合があり、OWASP MASTGの非脱獄iOS動的解析手順では、App Store取得アプリをパッチして再パッケージする前に復号が必要で、その復号には一時的な脱獄環境が必要と説明されている。通常の非脱獄端末からインストール済みアプリの実行ファイルをそのまま取り出せるとは見なさない。

BuildBoxはiPhone上でIPA署名・インストール・dylib / tweak package injectionを行う機能を公開しており、近年のリリースではApple Accountを使った署名も案内されている。ただし、BuildBoxの公開説明はApp Store FairPlay暗号化済みMinecraft実行ファイルの復号を保証していない。一般的なIPA injection toolにもApp Store IPAには使えないと明記するものがある。

したがって、現時点の最大ブロッカーはBootstrapやMOD Frameworkのコードを書くことではなく、**合法かつ編集可能なMinecraft実行ファイルをiPhoneだけで入手できるか**である。非脱獄・iPhone単体・App Store版Minecraftという条件のままでは、ここを解決できる公開・再現可能な方法を確認できていない。暗号化済み実行ファイルへload commandを足すだけの処理は成功しないため、IPA作成や署名工程へ進める前にこの前提を解決する必要がある。

BuildBoxは候補となるon-device packaging/signing toolとして調査を継続するが、現状ではMinecraft向けFramework bundle injection、FairPlay保護の扱い、Minecraft起動後のnative hook互換性を検証できていない。ユーザーの証明書秘密鍵やパスワードを外部サービスへ送る方法は採用しない。

参照:
- OWASP MASTG — Dynamic Analysis on Non-Jailbroken Devices: https://mas.owasp.org/MASTG/techniques/ios/MASTG-TECH-0146/
- Example IPA injection project explicitly excluding App Store IPAs: https://github.com/gnithin/ios-dylib-inject
- BuildBox release information (on-device signing / injection claims): https://github.com/mikevillarroel/buildbox-ios/releases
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
## 2026-12-26: iPhone単体IPA取得・署名候補の再評価

FairPlayed（https://github.com/morzelowski/FairPlayed）はiOS 27.0.1 stock iPhoneでFairPlay保護済みIPAを処理した研究実装だが、標準手順では対象IPAをhelper app bundleへ事前埋め込みし、macOS / Xcode / xcodebuild / xcrun devicectlでhelperをビルド・署名・インストールする。iOS 27.2.1での確認もなく、iPhone単体条件に適合しない。README内のinstalled-app probeは実験用であり、標準的な成功経路としては扱わない。

BuildBox（https://github.com/mikevillarroel/buildbox-ios）はiPhone上でGitHub Actionsを使ったSwift compile、端末内IPA signing、Dylib injectionをうたう。しかし公開GitHub treeにはREADMEや画像等しかなく、注入実装は監査できない。READMEの署名要件は.p12とmatching .mobileprovisionであり、SideStore公式Release Notes 0.6.2が明記するのはcertificateのimport/exportで、mobileprovision exportは明記されていない（SideStore issue #1190はmobileprovision exportの要望）。

さらにAppleはiOSでthird-party standalone dynamic libraryをサポートせず、dynamic libraryはFramework bundleに格納するよう要求する。BuildBox READMEの「.dylib injection」だけではFramework bundleに正しく変換するか確認できないため、Minecraft IPAの改変経路として採用しない。

結論: iPhone単体でFairPlay復号からIPA再署名まで完結する検証済み経路はまだ確立していない。FairPlayedはMac/Xcodeが必要、BuildBoxはprovisioning profileと未監査の注入形式がブロッカー。Actions quotaを消費する実験は実施しない。