# iPhone上でのIPA加工・dylib注入の調査

最終更新: 2026-12-26

## 今回の重要な発見

Minecraft向けHynisLoaderのREADMEは、非脱獄環境でMinecraft IPAへライブラリを注入し、署名して導入する経路を説明している。BuildBoxもiPhone上でIPAを再署名・注入・インストールする機能を公開している。したがって「iPhoneだけではIPA加工手段がない」という前提は誤り。

ただし、IPA加工ツールが存在することと、Minecraftで任意のネイティブMODを動かせることは別問題。特にiOSではstandalone第三者dylibではなく、アプリ最上位のFramework bundleを使い、ホスト実行ファイルと同じTeam IDで署名する必要がある。

## 確認したプロジェクト

### HynisLoader

- RenderDragon rendererフォルダを対象にする。
- Minecraft内で `fopen()` をfishhookでフックし、対象ファイルの参照先を変更する。
- READMEは非脱獄環境でIPAへdylibを注入し、署名して導入する方法を説明する。
- ゲームプロセス内でコードを動かす実例だが、汎用C/C++ MODローダーではない。

参照: https://github.com/HynisDev/HynisLoader

### BuildBox

公開README / GitHub Releasesを確認した。BuildBoxはiPhone上でIPAを再署名・インストールするアプリで、SignタブからIPAを読み込み、端末内で署名する。

確認できた機能とバージョン差:
- v2.0.2（2026-10-23）で、Signタブから.deb / .zip tweak packを添付し、dylib / framework / bundleをIPAへ注入して署名する機能を公開。作者の説明ではrpathも自動修正する。
- v2.2.0（2026-12-18）のRelease Notesでは、Apple IDで署名するか、証明書ペア（certificate + provisioning profile）を追加するSigning Identity機能、署名identityのbackup/restore、modern .p12対応が記載されている。
- v2.2.1（2026-12-25）はinstall server domainの修正を記載するが、GitHub ReleaseにIPA assetは添付されていない。現時点でReleaseから直接取得できる直近のIPA assetはv2.2.0。
- READMEはiPhone上のIPA署名・インストール・dylib injectionを説明する。Compile機能だけはGitHub Actionsを使う。署名・.deb injectionは端末内処理と説明されている。

ただしBuildBoxの公開GitHub treeにはREADME・docs・画像・version metadata等しかなく、注入・署名の実装ソースは確認できない。v2.2.0でv2.0.2の.deb injection機能が維持されていること、Apple標準Framework bundleの配置・install name・CodeResources・Team ID署名順が正しいこと、Minecraftで動作することは未検証。作者の説明とコミュニティ報告は技術的な手掛かりであり、Apple標準方式への適合証明ではない。

参照:
- https://github.com/mikevillarroel/buildbox-ios
- https://github.com/mikevillarroel/buildbox-ios/releases/tag/v2.0.2
- https://github.com/mikevillarroel/buildbox-ios/releases/tag/v2.2.0
- https://github.com/mikevillarroel/buildbox-ios/releases/tag/v2.2.1
- https://www.reddit.com/r/sideloaded/comments/1xcz73d/buildbox_202_inject_deb_tweaks_ondevice_no/

### SideStoreの署名identity export

SideStore 0.7.0-alphaの公開ソースを確認。0.6.4ではDeveloper PortalからApp ID / Provisioning Profile / Certificate等を管理する機能が追加されたが、0.6.4自体は「DO NOT USE SIGN-IN IS BROKEN」と明記されている。0.7.0-alphaのRelease Notesは0.6.4以前のsign-in 503問題を修正したと説明する。

さらに0.7.0-alphaのProfilePortalDetailView.swiftには「Download Profile (.mobileprovision)」ボタンがあり、Developer Portalからprofileをダウンロードして共有シートへ渡す実装を確認した。SideStoreの証明書exportと組み合わせれば、端末内で.p12と.mobileprovisionを取得し、BuildBoxの証明書ペア方式へ渡せる可能性がある。Issue #1388は2026-09-14に「option now available」とmaintainerがコメントしている。

ただし、ユーザーが現在使っているSideStoreのバージョンは不明。0.6.2等の古い版に同じ機能があるとは扱わない。0.7.0-alphaのDeveloper Portal機能はApple IDログインが必要で、無料team / paid teamごとのprofile制限は別途確認が必要。ユーザーの.p12・private key・passwordをこちらへ送らせない。

参照:
- https://github.com/SideStore/SideStore/releases/tag/0.6.4
- https://github.com/SideStore/SideStore/releases/tag/0.7.0-alpha
- https://github.com/SideStore/SideStore/issues/1388
- https://github.com/SideStore/SideStore/blob/0.7.0-alpha/SideStore/Views/Settings/Advanced/DeveloperServices/Profiles/ProfilePortalDetailView.swift

### Decryptonite: iPhone単体での購入済みIPA取得候補

Decryptonite 0.8.44（2026-12-24公開）のGitHub Releaseを確認。Release本文は、購入済みApp StoreアプリをiPhone上でダウンロード・復号し、クリーンなIPAとして保存するアプリと説明している。READMEが明記する条件は、対象アプリを購入したApple ID、pairing file、decrypt時にONにする内蔵tunnel、iOS 17以降。0.8.44の更新内容には内蔵tunnelの実機検証、アプリ名検索・直接download、Downloads / Decrypted管理、pairing fileのexport/importが含まれる。

これはFairPlayedの標準Mac/Xcode手順とは異なり、ユーザーのiPhone単体条件に近い候補。ただしDecryptoniteのGitHub main treeはREADMEとversion metadataのみで、アプリ実装ソースは公開されていない。READMEはpublic betaと明記。Apple IDでログインし、pairing fileを扱うため、資格情報・pairing dataの取り扱いを独立検証できない。開発者はデータをuploadしないと説明しているが、closed-source binaryのためこちらで確認できない。

2026-12-24のReddit threadには動作したという報告が複数ある一方、アプリ一覧が読み込めないという報告や、closed-sourceアプリにメインApple IDを入力することへの懸念もある。iOS 27.2.1 / Minecraftでの成功報告は確認できていない。

したがってDecryptoniteは、iPhone単体で編集可能なMinecraft IPAを得る最有力候補だが、未監査・未実機検証として扱う。現段階ではユーザーのApple IDパスワードやpairing fileを共有させず、インストール・ログインを促す前に、配布物・権限・通信・出力IPAの検査計画を整える。

参照:
- https://github.com/mikevillarroel/decryptonite
- https://github.com/mikevillarroel/decryptonite/releases/tag/v0.8.44
- https://www.reddit.com/r/sideloaded/comments/1yss0tx/decryptonite_0844_decrypt_your_own_purchased_apps/

### SideSign

SideStoreのSideSignは、IPAの展開・再署名・再パッケージに加え、埋め込みFrameworkやExtension等のネストされた実行コードを署名するSwiftライブラリとして公開されている。将来のランチャー内IPA処理候補だが、これを使うだけでMinecraft内のロード経路が解決するわけではない。

参照: https://github.com/SideStore/SideSign

## Appleの制約

Appleの資料によると:
- iOSは第三者のstandalone dynamic library（Framework bundle外の.dylib）をサポートしない。
- 第三者Frameworkはアプリ最上位のFrameworksディレクトリに置く。
- 実行時にリンクされるFrameworkは署名検証され、ホスト実行ファイルと同じTeam IDである必要がある。
- Provisioning profileは許可するアプリID・端末・entitlementを制約する。

従ってBuildBoxが「dylibを注入できる」ことだけでは、Apple標準のiOS実行方式に適合するとは言えない。一方、DEB package injectionが正規Framework bundleを最上位Frameworksへ配置し、正しい署名順で再署名できるなら、検証候補になる。ここは実際のIPA出力を静的検査して確かめる必要がある。

参照:
- https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- https://support.apple.com/guide/security/sec7c917bf14/web
- https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles

## Minecraft再署名とXboxサインイン

HyniSignは、Minecraftの再署名後にKeychain access groupの不整合でXbox/Microsoftサインインが失敗するケースを記録している。公開READMEの検証環境はMinecraft 1.26.13 / iPadOS 26.4.2。これはiOS 27.2.1や現在のMinecraftでの互換性を保証しない。

サインインが必須機能であることを踏まえ、IPA再署名の合格条件にはMinecraft起動とMicrosoft/Xboxログインを別々に含める。認証回避を前提にせず、正規のentitlement・provisioningで問題が解消するかを先に調べる。

参照: https://github.com/vanhoof/HyniSign

## このプロジェクトでの判断

1. BuildBoxのIPA注入機能は調査候補にするが、実装監査・実機互換性が未確認のため、秘密鍵を渡す運用は保留。
2. .deb注入でFramework bundleを扱える可能性はあるが、正規Frameworks配置・署名・load commandの全てを出力IPAで確認する。
3. iOS向けMODはstandalone dylibではなくFramework bundleを基本形とする。
4. BootstrapとMOD FrameworkをMinecraft IPAへ同梱し、同じTeam IDで署名できるかが重要な検証ゲート。
5. HynisLoaderはfishhookの参考実装として扱い、RenderDragon固有機能を汎用ローダーと誤認しない。
6. IPA加工が成功しても、Minecraft内部ABI、MOD lifecycle、バージョン互換性、Xboxログインの問題は残る。

## 次の検証順

1. BuildBoxの実アプリが出力するIPAを安全なテストアプリで解析し、Framework bundleの配置・load command・署名状態を調べる。
2. DEB内のFramework bundleがどこへ配置されるか、署名がどの順番で行われるかを確認する。
3. Apple標準Framework bundleの最小テストアプリを用意し、同一Team IDでのロードを検証する。
4. Minecraftの再署名・起動・Xboxサインインは、上記テストが通った後に別ゲートとして検証する。
5. 最後にMinecraftプロセス内でHello MODの実行ログを確認する。

## 検証状態

公開README・Apple資料・コミュニティの動作報告の調査記録。BuildBoxのインストール、IPA加工、Minecraftへの注入、再署名、実機起動、Xboxサインイン、MOD実行は未実施。


## SideStoreの証明書をBuildBoxで再利用できる可能性

SideStore公式リリースノート（0.6.2）にはApple IDの署名証明書をexport/importする機能が記載されている。これにより、SideStoreが管理する署名identityの .p12 を端末内で取り出し、対応する署名ツールへ渡す経路は存在する。コミュニティの手順報告では Settings → Certificate Management から証明書を長押ししてExport Certificateを選ぶ方法が示されている。

ただし、BuildBoxで必要な .mobileprovision までSideStoreから同じように取り出せるかは、公式の現行手順で確証を得られていない。証明書とprofileは別物であり、p12だけでは署名できないケースがある。SideStoreの0.6.4にはDeveloper Portal / profile管理機能が記載されている一方、該当リリースはサインイン不具合により「DO NOT USE」と表示される配布情報もあるため、バージョンを決め打ちしない。

したがって、ユーザーが今使っているSideStoreのバージョン、証明書管理UI、profile export可否を確認せずに「BuildBoxへそのまま渡せる」とは言えない。秘密鍵を含む.p12とパスワードは本人の端末外へ送らず、第三者アプリへ渡す前にアプリのソース・配布元・データ取扱いを監査する。

参照:
- https://docs.sidestore.io/docs/release-notes
- https://git.sidestore.io/SideStore/SideStore/issues/1388
- https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates


## 2026-12-25追記: BuildBox 2.2.0の最新Release確認

GitHub Releases APIでlatest releaseを直接確認し、v2.2.0（2026-12-18公開）が現時点の最新であることを確認した。Release本文の追加機能:
- SignページのSigning IdentityカードからApple IDで署名、または証明書ペアを追加する導線。
- 証明書・profile・passwordを含むSigning Identity comboのバックアップと復元。
- modern .p12の誤ったpassword判定を修正。
- 署名時にmobileprovisionを削除するオプション。

これは、SideStoreの証明書を手動で抜き出して別アプリへ渡す以外に、BuildBox自身のApple ID署名導線を検討できることを意味する。ただしApple Developerのprofile発行権限、無料チームの制限、Minecraft bundle IDとentitlements、対象端末登録、Microsoft/Xbox認証の互換性は依然として別問題。mobileprovisionを削除するオプションも、必要なprovisioning authorizationを回避できるという意味ではない。

v2.2.0 Releaseの配布assetはunsigned IPA 1件であり、Release本文にアプリ実装ソースは添付されていない。GitHub mainの公開ファイルもREADME、docs、画像、version metadata等に限られ、署名・DEB注入の実装コードを監査できない状態は変わらない。BuildBoxを試す場合も、まず通常のテストアプリとテスト用Frameworkで出力IPAを検査し、Minecraftの本体IPAや秘密鍵を使った実験は後段に分離する。

参照:
- https://github.com/mikevillarroel/buildbox-ios/releases/tag/v2.2.0
- https://api.github.com/repos/mikevillarroel/buildbox-ios/releases/latest
- https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles


## 2026-12-26追記: BuildBoxの公開READMEとFramework要件の照合

BuildBoxの公開GitHub READMEを再確認したところ、現行の説明はSign画面で `.dylib` を添付し、メイン実行ファイルへ `LC_LOAD_DYLIB` を追加して署名する機能を明記している。一方、READMEからはApple標準の `.framework` bundleを `Payload/<App>.app/Frameworks/` へ配置し、Frameworkのinstall name・Team ID・ネスト署名を正しく処理する機能までは確認できなかった。

Appleの現行資料は、iOSでは第三者standalone dylibをサポートせず、Framework bundleをアプリ最上位の `Frameworks/` に置く方式を示している。したがってBuildBoxの一般的なdylib注入機能を、そのまま本プロジェクトのBootstrap/Mod Framework導入手段として採用しない。Framework対応を示す実際の出力IPAが得られるまでは「未確認」と扱う。

BuildBoxのApple ID署名機能が利用できるバージョンが公開されていても、署名可能であることと、必要なFrameworkを正しく注入できることは別判定とする。Apple IDの認証情報や証明書秘密鍵をこちらへ送らせない。検証する場合は、まずテスト用アプリとテスト用Frameworkだけを対象にする。

参照:
- https://github.com/mikevillarroel/buildbox-ios
- https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- https://support.apple.com/guide/security/sec7c917bf14/web
## 2026-12-26追記: FairPlay保護されたApp Store IPAの取得

IPA注入ツールとオンデバイス署名が存在しても、App Store版Minecraftの実行ファイルを編集できるとは限らない。OWASP MASTGの非脱獄iOS動的解析手順は、App Storeから取得したアプリをパッチして再パッケージするには、まず実行ファイルの復号が必要であり、その復号には一時的な脱獄端末へのアクセスが必要と説明する。App Storeから取得したままのFairPlay暗号化バイナリへMach-O load commandを追加しても、通常のIPA patcherが編集可能な実行ファイルとして扱えるとは考えない。

BuildBoxはiPhone上でIPAのimport・署名・インストールとdylib / tweak package injectionを行う機能を公開しており、Apple Accountを使った端末内署名も案内している。しかし公開説明からFairPlay暗号化済みApp Store実行ファイルの復号機能は確認できない。BuildBoxを使えばこの問題も解決する、とは判断しない。

現時点の結論:
- iPhone単体でIPAを注入・再署名する道具は存在する。
- しかし、通常の非脱獄iPhoneからApp Store版Minecraftの編集可能な実行ファイルを入手・復号する道は未確認。
- 開発IPA / 自作アプリ / 適法に入手した非暗号化IPAを使ったテストアプリでのFramework注入検証は可能性があるが、それはMinecraft本体を改変できることの証明にはならない。
- IPA作成工程へ進む前に、このFairPlay取得条件を解決する必要がある。Actions利用枠はまだ使わない。

参照:
- OWASP MASTG — Dynamic Analysis on Non-Jailbroken Devices: https://mas.owasp.org/MASTG/techniques/ios/MASTG-TECH-0146/
- BuildBox public repository and releases: https://github.com/mikevillarroel/buildbox-ios
- Example IPA injection project that explicitly excludes App Store IPAs: https://github.com/gnithin/ios-dylib-inject
## 2026-12-26追記: FairPlayedとBuildBoxの再調査

### FairPlayed

morzelowski/FairPlayedは、stock iPhone / Developer Mode上の開発署名helper appでFairPlay暗号化済みIPAを扱う研究実装を公開し、iOS 27.0.1実機での動作を報告している。READMEはAppleへの報告後、Appleがsecurity issueではないと回答したと記載する。READMEの標準pipelineは対象IPAをFairPlayed.app/EmbeddedPayloadへビルド前に埋め込み、macOS上のXcode / xcodebuild / xcrun devicectl / otoolでhelperをビルド・署名・インストールし、iPhone上で処理してIPAを回収する構成。

READMEが明示する条件はmacOS + Xcode CLI、Apple Developer account、Developer Mode、対象アプリを購入したApple IDでiPhoneにログインしていること、暗号化済みIPAまたはipatool。対象アプリをFairPlayedのbundle内にビルド時点で埋め込む必要があり、インストール後にIPAをDocumentsへコピーするだけの方法は標準pipelineの代替にならない。

FairPlayedにはインストール済みアプリを列挙・検査する実験コードもあるが、READMEはiOS 27でLaunchServices列挙が制限されること、fairplaydがapp data containerを読めないことを記載し、標準exportはembedded payload方式を採用する。したがって、インストール済みMinecraftのパスを指定すれば必ず復号できるとは扱わない。

本プロジェクトの対象端末はiOS 27.2.1。FairPlayedの公開検証は27.0.1のみであり、27.2.1での動作は未確認。さらにMac/Xcodeが必須のため、ユーザーのiPhone単体条件にはそのまま適合しない。FairPlayedの研究内容を本プロジェクトへ移植する作業や、FairPlay保護を回避する具体的手順は現時点の実装計画に含めず、利用条件・法令・Appleの規約に適合する取得経路の確認を先に行う。

### BuildBox

BuildBoxの公開READMEは、iPhone上でGitHub Actionsを使ってSwiftアプリをコンパイルし、端末内でIPAを署名・インストールし、Dylib injectionを行うと説明する。ただしSign機能の必要条件はApple Developer certificate (.p12) と matching provisioning profile (.mobileprovision)。BuildBoxのGitHub treeにはREADME・画像・version metadata等のみがあり、注入実装のソースコードは公開treeから確認できないため、Framework bundleへの正しい配置、Mach-O load command編集の安全性、iOS 27実機での動作は監査不能。

AppleのiOS bundle規則では、third-party standalone `.dylib` はサポートされず、Framework bundle内のdynamic libraryが必要。READMEの「.dylib injection」説明だけではAppleが要求するFramework bundle形式を満たすか判断できない。したがってBuildBoxは現時点でMinecraft向け注入経路として採用しない。

SideStore公式Release Notes 0.6.2はApple ID certificateのimport/exportを記載する一方、mobileprovision exportは同等に明記していない。SideStore issue #1190はmobileprovision exportをfeature requestとして公開している。よってSideStoreから出力できる証明書だけでBuildBoxの署名要件が満たせるとは見なさない。

### 現時点の判断

- FairPlayedは「非脱獄iPhoneでもFairPlay暗号化済みIPAを処理できる」という重要な研究だが、標準手順はMac/Xcodeとビルド時埋め込みを必要とする。iPhone単体で完結しない。
- BuildBoxはiPhone上のIPA加工候補だが、署名用mobileprovisionが不足し、注入コードも監査できず、standalone dylibかFramework bundleか不明。採用保留。
- GitHub ActionsはFairPlayed/BuildBoxの検証用に使用しない。ユーザー許可どおり、実際に本プロジェクトのIPAを作る必要が出た段階まで温存する。

参照:
- FairPlayed README: https://github.com/morzelowski/FairPlayed
- BuildBox README: https://github.com/mikevillarroel/buildbox-ios
- Apple: Placing content in a bundle: https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- SideStore Release Notes: https://docs.sidestore.io/docs/release-notes.html
- SideStore mobileprovision export request: https://git.sidestore.io/SideStore/SideStore/issues/1190