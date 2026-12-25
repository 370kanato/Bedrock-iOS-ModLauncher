# iPhone上でのIPA加工・dylib注入の調査

最終更新: 2026-12-25

## 今回の重要な発見

Minecraft Bedrock向けHynisLoaderのREADMEは、非脱獄環境での利用方法として、Minecraft IPAへdylibを注入し、その後に署名して導入する経路を明記している。さらに、iPhone上でIPAへdylibを注入・再署名・インストールするBuildBox 2.2.0の公開READMEも確認できた。

これは「iPhoneだけでMinecraftのIPAを加工する手段が公開されていない」という以前の前提を更新する。ただし、IPA加工ができることと、任意のネイティブMODを安全にロードできることは別問題。

## 確認したプロジェクト

### HynisLoader

- Minecraft BedrockのRenderDragon rendererフォルダを対象にする。
- Minecraft内で `fopen()` をfishhookでフックし、対象ファイルの参照先を変更する。
- READMEは非脱獄環境でIPAにdylibを注入し、署名して導入する方法を説明している。
- これはゲームプロセス内でコードを動かす実例だが、汎用C/C++ MODローダーではない。MOD ABI、MODごとのロード・アンロード、依存関係管理を提供しない。

参照:
- https://github.com/HynisDev/HynisLoader
- https://github.com/HynisDev/HynisLoader/blob/main/Tweak.x
- https://github.com/HynisDev/HynisLoader/blob/main/Makefile

### BuildBox 2.2.0

公開READMEが説明する機能:
- iOS 17以降を対象とするiPhoneアプリ。2026-12-18公開の最新リリースは2.2.0。
- 端末内でIPAを再署名する。
- Sign画面でdylibを追加し、IPA内のメイン実行ファイルへ `LC_LOAD_DYLIB` を追加して署名する。
- 署名済みIPAを端末内でインストールする。
- 証明書(.p12)とprovisioning profile(.mobileprovision)を必要とする。
- Compile機能はGitHub Actionsを利用するが、今回注目するIPA注入・署名機能は端末内で行うと説明されている。

参照:
- https://github.com/mikevillarroel/buildbox-ios
- https://github.com/mikevillarroel/buildbox-ios/releases/tag/v2.2.0

重要な注意:
- 本プロジェクトではBuildBoxをインストール・実行していない。GitHub公開リポジトリのmain treeにはREADME・配布ページ・画像等のみがあり、アプリのSwift実装ソースは含まれていないため、現時点でコード監査できない。最新Release APIで確認できた配布assetはunsigned IPAのみ。
- 公開READMEは機能の説明であり、Minecraftとの互換性やiOS 27.2.1での成功を証明しない。
- 署名証明書とprovisioning profileの取り扱いが必要。秘密鍵を第三者へ渡す運用は採用しない。
- 注入するdylibは通常のiOSプロセス内でロード可能な構成・署名である必要がある。脱獄tweak依存のコードを単に注入しても動くとは限らない。

### SideSign

SideStoreのSideSignは、IPAの展開・再署名・再パッケージに加え、埋め込みFrameworkやExtension等のネストされた実行コードを署名するSwiftライブラリとして公開されている。

これは将来、ランチャー側に安全なIPA処理機能を実装する際の候補。ただしSideSignをアプリへ組み込めばMinecraftのロード方式が解決するわけではない。現行の依存関係、iOS端末上でのAPI使用、SideStoreとの実装差分、署名対象の完全性を検証する必要がある。

参照:
- https://github.com/SideStore/SideSign

## Minecraft再署名で特に注意する点: Xboxサインイン

HyniSignという別プロジェクトは、再署名されたMinecraftでXbox/Microsoftサインインが失敗するケースを記録している。

説明されている原因は、再署名時にkeychain-access-groupsが新しいTeam IDに再構成され、Minecraft内のXal.frameworkが元のMojang Keychain access groupを使えなくなること。HyniSignはfishhookでSecurity.frameworkの呼び出しを調整する補助dylibを提供している。

公開READMEの実機テスト記載:
- iPadOS 26.4.2
- Minecraft Bedrock 1.26.13
- Sideloadly / free Apple Developer certificate
- arm64

これはiOS 27.2.1や現行Minecraftでの互換性を保証しない。また、HyniSign自体もMinecraftの汎用MODローダーではない。サインインが必須機能であることを踏まえ、IPA再署名の検証ではゲーム起動だけでなくMicrosoft/Xboxログインも独立した合格条件にする。

参照:
- https://github.com/vanhoof/HyniSign

## Appleの署名条件との整合

AppleのPlatform Security資料によると、iOSでは実行コードの署名が必須で、アプリに埋め込むFrameworkはメイン実行ファイルと同じTeam IDで署名される必要がある。AppleのProvisioning Profile技術資料では、profileが許可するentitlementとアプリが実際に署名で要求するentitlementの整合が必要と説明される。

従って、注入ツールがIPAを書き換えられることだけでは不十分。少なくとも次を検証する必要がある:
1. Mach-Oのarm64 sliceとload commandが正しい。
2. 注入したコードが正しいTeam IDで署名されている。
3. nested Framework等が適切な順序で署名されている。
4. provisioning profileが署名済みアプリのentitlementを許可している。
5. Minecraftが起動する。
6. Microsoft/Xboxサインインが成功する。
7. ローダーが起動し、最小MODが実際にMinecraftプロセス内で実行される。

参照:
- https://support.apple.com/guide/security/sec7c917bf14/web
- https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles

## このプロジェクトでの判断

- IPAへのdylib注入・再署名は、iPhone上でも実現例があるため、調査対象として復活させる。
- BuildBoxを無条件に導入・推奨しない。ソース監査、署名要件、端末内での実行確認が未完了。
- HynisLoaderのコードはfishhookによるフックの参考にするが、RenderDragon専用処理を汎用MODローダーと誤認しない。
- HyniSignが示すXboxサインイン問題を必須の検証項目に加える。
- IPA加工方式が成立しても、ローダーのエントリポイント、Minecraft内部ABI、ゲームバージョン差分、MOD安全性の課題は残る。
- DRM、購入アプリ保護、認証の回避を前提にした手順は採用しない。

## 次の検証順

1. BuildBoxの公開ソース・リリース成果物・注入処理の実装範囲を監査する。ソースが十分に確認できない場合は署名証明書を預けず、検証保留とする。
2. HynisLoaderの実装から、ロード時の初期化、fishhookの対象、Minecraftバージョン依存点をさらに抽出する。
3. HyniSignのKeychain問題を、再署名後Minecraftの互換性チェックリストに追加する。
4. 汎用ローダーを設計する前に、最小の「Minecraftプロセス内で起動したことをログで証明できるテストコード」を定義する。
5. iOS 27.2.1と対象Minecraftバージョンで、起動・サインイン・ローダー初期化・最小MOD実行を個別に検証する。

## 検証状態

この文書は公開READMEとApple資料の調査記録。BuildBoxのインストール、IPA加工、Minecraftへの注入、再署名、実機起動、Xboxサインイン、MOD実行は未実施。


## 2026-12-25追記: ソースコード監査とApple DTSの明確化

### HynisLoaderの実装で実際に行っていること

公開ソース `Tweak.x` を確認した。主要な実装は以下:
- `%ctor` で初期化し、fishhookの `rebind_symbols` を使って `fopen` を差し替える。
- MinecraftのDocuments配下にある `games/com.mojang/resource_packs`、`development_resource_packs`、`global_resource_packs.json` を読む。
- Resource Packのmanifest UUIDとパックの場所を対応づけるキャッシュを作る。
- `data/renderer` のファイル要求だけを検出し、有効なGlobal Resource Pack内のrendererファイルへ参照先を変更する。
- 必要に応じてZIP内のファイルを一時領域へ展開して返す。

これは「Minecraftプロセス内でfishhookを使う初期化コード」の具体例として参考になる。一方、ゲームのC++内部関数を公開したり、任意のMODを登録・ロードする仕組みではない。RendererのファイルI/Oを差し替える特定用途である。

またMakefileはTheos tweak targetで、Foundation/UIKit、fishhook、HyniSignソースを同じtweak targetに含めている。READMEの非脱獄IPA注入説明とMakefileのビルド構成は別々に検証する必要がある。Theosビルド成果物をそのまま「通常iOSでサポートされるFramework」とみなさない。

### Apple DTSが説明するiOSの実行時Frameworkロード

Apple DTS EngineerのDeveloper Forums回答（2026年）で、iOSでバンドル済みFrameworkを実行時にロードする手順が具体的に説明されている。

- iOSでは単独のstandalone `.dylib` はサポートされず、第三者コードはFramework bundleにする。
- `Bundle.main.privateFrameworksURL` でアプリのFrameworksディレクトリを取得する。
- Frameworkの場合は `Bundle(url: frameworkURL)` を作り、その `executableURL` を得る。
- そのFramework実行ファイルを `dlopen` する。
- 非バンドルコード向けの一般的な `dlopen` と、バンドル済みFrameworkのロードを区別する。バンドル済みFrameworkはCFBundle/NSBundle APIも選択肢。

参照:
- https://developer.apple.com/forums/thread/820251
- https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- https://developer.apple.com/library/archive/technotes/tn2435/

### アーキテクチャ案の修正

以前の案をより厳密にする:
- MODはstandalone `.dylib` ではなく、正規の `.framework` bundleとしてパッケージする。
- FrameworkはMinecraftアプリの最上位 `Frameworks/` に同梱する。App Extension等のnested bundle内へ置かない。
- 全てのFramework実行コードはMinecraftメイン実行ファイルと同じTeam IDで署名する。
- Minecraftプロセス内のBootstrapは `Bundle.main.privateFrameworksURL` を起点にMOD Frameworkのbundle/executableを解決し、`dlopen` またはCFBundle APIでロードする。
- MODを新規追加する場合は、アプリbundleがread-onlyであるため、MinecraftのDocumentsへ実行コードを展開するのではなく、IPAを再構築・再署名する必要がある。
- ON/OFFはDocumentsに保存した有効MODリストで切り替える設計候補とする。

この案もMinecraftでの実証はまだない。特に、Minecraft実行ファイルへBootstrapのロード依存を追加し、AppleがサポートするFramework bundle形式で実際に起動させる工程が未検証。

### BuildBoxについて確認できたこと・できないこと

BuildBox公開READMEは、iOS 17以降、端末内でIPAを署名し、dylibを追加して `LC_LOAD_DYLIB` を書き込む機能を説明する。GitHub main treeにはアプリのSwift実装が含まれず、READMEは「source ZIP」を案内するが、今回確認できたGitHub Release APIの公開assetはunsigned IPAだった。実装ソースを監査できていないため、署名処理・注入先・Framework bundleとしての扱い・秘密情報保護は未確認。

2026-12-18公開のv2.2.0が最新Releaseとして確認できたが、iOS 27.2.1、Minecraft、Standalone dylib/Framework bundleの互換性を示す一次テスト結果は確認できていない。

参照:
- https://github.com/mikevillarroel/buildbox-ios
- https://github.com/mikevillarroel/buildbox-ios/releases/tag/v2.2.0

### Xboxサインインについて

HyniSign READMEはMinecraft 1.26.13 / iPadOS 26.4.2での検証を記載し、再署名に伴うkeychain access groupの不整合がXal.frameworkのデバイスIDキー生成・取得を失敗させると説明する。fishhookでSecurity.frameworkの呼び出しを再バインドする実装を公開している。

これは互換性リスクの重要な実例だが、ユーザー環境（iOS 27.2.1、現在のMinecraft）で同じ問題が起きるか、対策が有効かは未検証。認証機構を回避する用途に転用せず、正規の署名・entitlementで問題が解消するかを先に調べる。

参照:
- https://github.com/vanhoof/HyniSign
