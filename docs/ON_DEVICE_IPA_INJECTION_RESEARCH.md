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

公開READMEが説明する機能:
- iPhone上でIPAを再署名し、インストールする。
- dylibを追加し、メイン実行ファイルへ `LC_LOAD_DYLIB` を追加する。
- .p12証明書と.mobileprovisionを扱う。
- Compile機能はGitHub Actionsを使うが、IPA署名・インストール機能は端末内で行うと説明されている。

2026年10月のBuildBox 2.0.2公開告知では、Sign画面から.deb tweak packageを添付し、複数のdylib・framework・bundle・resourceをIPAへ取り込んで署名する機能が報告されている。これは単独dylib注入だけでなくFramework群を含むパッケージを扱う手掛かりになる。ただし、コミュニティの動作報告であり、Minecraftでの互換性やApple標準Framework bundleとしてのロード成功を証明するものではない。

BuildBox 2.2.0のREADMEと配布情報も確認済み。ただしGitHub main treeにアプリ実装ソースが含まれておらず、公開Release assetもunsigned IPAのみだったため、注入処理・署名処理・秘密鍵保護のコード監査は未完了。アプリを導入しても、検証前にApple Developer証明書を渡さない。

参照:
- https://github.com/mikevillarroel/buildbox-ios
- https://www.reddit.com/r/sideloaded/comments/1xcz73d/buildbox_202_inject_deb_tweaks_ondevice_no/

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