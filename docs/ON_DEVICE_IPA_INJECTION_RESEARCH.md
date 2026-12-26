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


## SideStoreの証明書・profile export

SideStore 0.7.0-alphaの公開ソースでは、Certificates画面に証明書export機能があり、Developer PortalのProfile detailには「Download Profile (.mobileprovision)」ボタンと共有シートが実装されている。Issue #1388は2026-09-14にmaintainerが「option now available」とコメントして閉じている。

0.6.4ではDeveloper Portal機能が導入されたが、同リリースはサインインが壊れているため「DO NOT USE」と明記。0.7.0-alphaは0.6.4以前のsign-in 503を修正したリリース。したがって、BuildBoxのcertificate pair要件（.p12 + .mobileprovision）はSideStore 0.7.0-alpha以降で端末内取得できる可能性がある。ユーザーの現在のSideStore版は不明なので、実際に同じ画面が使えるとはまだ断定しない。

なお、BuildBox 2.2.0にはApple IDで署名する導線もあるため、p12/profileを手動exportする以外の経路も存在する。Apple ID資格情報やprivate keyをこちらへ送らせない。

## 2026-12-26追記: BuildBox Release再確認

GitHub Releases APIで最新releaseを再確認。v2.2.1（2026-12-25公開）はinstall server domainの修正とUI更新を記載するが、IPA assetは添付されていない。直近で直接download可能なIPA assetはv2.2.0（2026-12-18公開）。v2.2.0のRelease NotesはApple ID署名またはcertificate pairのSigning Identity、certificate + profile + passwordのbackup/restoreを記載する。v2.0.2（2026-10-23）で.deb / .zip tweak packを使ったdylib / framework / bundle注入機能が追加されたとRelease Notesが説明している。

従ってBuildBoxは、iPhone単体でIPAを署名・注入する候補としてかなり有力。ただし、v2.2.0でv2.0.2の.deb injection機能が維持されているか、Bootstrapの正規Framework bundleとload-order resourceを期待どおり配置するか、Appleの署名要件に合うかは未検証。公開実装ソースも確認できないため、最初の検証対象はテストアプリとテストFrameworkに限定する。

## 2026-12-26追記: BuildBoxの公開READMEとFramework要件の照合

BuildBoxの公開GitHub READMEを再確認したところ、現行の説明はSign画面で `.dylib` を添付し、メイン実行ファイルへ `LC_LOAD_DYLIB` を追加して署名する機能を明記している。一方、READMEからはApple標準の `.framework` bundleを `Payload/<App>.app/Frameworks/` へ配置し、Frameworkのinstall name・Team ID・ネスト署名を正しく処理する機能までは確認できなかった。

Appleの現行資料は、iOSでは第三者standalone dylibをサポートせず、Framework bundleをアプリ最上位の `Frameworks/` に置く方式を示している。したがってBuildBoxの一般的なdylib注入機能を、そのまま本プロジェクトのBootstrap/Mod Framework導入手段として採用しない。Framework対応を示す実際の出力IPAが得られるまでは「未確認」と扱う。

BuildBoxのApple ID署名機能が利用できるバージョンが公開されていても、署名可能であることと、必要なFrameworkを正しく注入できることは別判定とする。Apple IDの認証情報や証明書秘密鍵をこちらへ送らせない。検証する場合は、まずテスト用アプリとテスト用Frameworkだけを対象にする。

参照:
- https://github.com/mikevillarroel/buildbox-ios
- https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- https://support.apple.com/guide/security/sec7c917bf14/web
## 2026-12-26追記: DecryptoniteによるiPhone単体IPA取得候補

従来は「通常の非脱獄iPhoneでApp Store版アプリを編集可能なIPAとして取得する方法を確認できない」としていたが、Decryptonite 0.8.44の公開Releaseを発見したため、結論を更新する。

Decryptonite README / Releaseは、購入済みApp StoreアプリをiPhone上で取得・復号し、clean IPAとして保存すると説明する。条件は対象アプリを購入したApple ID、pairing file、decrypt時にONにする内蔵tunnel、iOS 17以降。2026-12-24のv0.8.44ではbuilt-in tunnel、app search/download、Downloads / Decrypted管理、pairing file export/importを追加したと説明する。

ただしGitHub main treeはREADMEとversion metadataのみで、アプリ実装ソースは公開されていない。READMEはpublic betaと明記。Redditの同日threadには成功報告と失敗報告の両方があり、closed-source appへメインApple IDを入力することへの懸念もある。開発者の「データをuploadしない」という説明は独立検証できていない。iOS 27.2.1 / Minecraftでの動作も未確認。

このため、DecryptoniteはiPhone単体でMinecraftの編集可能IPAを取得する最有力候補だが、ユーザーへインストールやApple IDログインを促す前に、アプリの配布元・権限・通信・pairing dataの扱いを確認し、出力IPAを静的検査する計画を立てる。Apple IDパスワードやpairing fileは共有させない。

## 2026-12-26追記: FairPlayed / Decryptonite / BuildBoxの統合判断

- FairPlayedはstock iPhone iOS 27.0.1での研究実績があるが、標準pipelineはmacOS / Xcode / xcodebuild / xcrun devicectlと対象IPAのビルド時埋め込みを必要とする。iPhone単体条件には適合しない。ユーザー端末iOS 27.2.1での確認もない。
- Decryptonite 0.8.44は購入済みアプリのon-device IPA取得・復号をうたうため、iPhone単体条件に最も近い。ただしclosed-source public betaで、Apple ID / pairing fileを扱い、iOS 27.2.1 / Minecraftで未検証。
- BuildBox v2.0.2は.deb / .zipからdylib / framework / bundleを注入して署名する機能を公開。v2.2.0はApple ID署名またはcertificate pair、v2.2.1はinstall server修正を公開。ただしBuildBoxも注入ソースが非公開で、正規Framework bundleの配置・署名をMinecraftで検証していない。
- SideStore 0.7.0-alphaには.p12 certificate exportと.mobileprovision profile download/shareの実装がある。0.6.4はsign-in brokenのため使わない。BuildBoxへ署名identityを渡す場合も、ユーザーの秘密鍵とpasswordは端末外へ出さない。
- これらを組み合わせれば「Decryptoniteで購入済みMinecraft IPA取得 → BuildBoxでBootstrap/MOD Framework packageを注入・再署名 → SideStore/BuildBoxで導入」というiPhone単体pipelineは技術的に候補となる。ただし、まだ一度も実機検証していない。
- 次のゲートは、まずMinecraft以外のテストアプリで、BuildBoxが正規Framework bundle・LC_LOAD_DYLIB・同一Team ID署名・CodeResourcesを正しく生成するかを検証すること。その後にMinecraftを対象とする。
- GitHub Actionsは未使用。実際のIPA生成用に一度だけ使う許可を温存する。

