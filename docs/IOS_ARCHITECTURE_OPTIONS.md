# iOS版ランチャー・MOD実行アーキテクチャ調査

最終更新: 2026-12-26

## 目的

LeviLauncherの体験（Minecraft起動、プロファイル、MOD一覧、導入・有効化、互換性表示）をiOSに移す。ただし最重要条件は、アドオンではなくMinecraftゲームプロセス内でネイティブMODが実行されること。

## 並行トラックA: 独立ランチャー

独立したiOSアプリとして比較的設計しやすい機能:

- ネイティブMODパッケージの保管・一覧・メタデータ表示
- MODの有効/無効設定、依存関係、Minecraftバージョン互換性の事前チェック
- MODの更新確認、ハッシュ検証、ログ表示
- MinecraftへのURLディープリンクによる画面遷移（対応コマンドの範囲内）

Microsoft公式資料は `minecraft://` URIのハンドラーを公開しており、例として `minecraft://openServersTab` やサーバー接続等を説明している。ただし、これらは内部機能向けで将来変更される可能性があり、汎用ランチャーAPIではない。MODのロードも行わない。

参照: https://learn.microsoft.com/en-us/minecraft/creator/reference/content/deep-links

### Android LeviLauncherとの構造差

LeviLauncher Androidは単にMinecraftアプリを開いているわけではない。ソース上、MinecraftのActivityをランチャー内に組み込んだ独自起動フロー、APK/ABIライブラリの準備、プロファイルごとのデータパス、起動Intentの組み立てを行う。

iOSの別アプリはMinecraftのActivityやコンテナを共有できない。従ってiOS版は、まず独立ランチャーからMinecraftへURLで引き渡す設計になる。Android版の複数インストール済み/カスタムバージョンの扱いをそのまま移植できるとは限らない。

## 並行トラックB: Minecraft内ネイティブMOD実行

### iOSの署名・ロード制約

Appleの資料に基づく重要な条件:

- iOSは実行コードの署名検証を行う。
- iOSのアプリは、任意の開発者が署名した未知のライブラリを自由にロードできる仕組みではない。ライブラリはAppleのプラットフォームライブラリか、ロード元アプリと同じTeam IDの署名である必要がある。
- AppleのBundle資料では、iOSは第三者Frameworkをサポートする一方、アプリバンドル外の単独dylibを通常の同梱形式としてサポートしないと説明されている。
- したがって、Androidのようにユーザーが後から任意の `.so` をMODフォルダへ置き、ゲーム実行時にロードするモデルはそのまま成立しない。

参照:
- https://support.apple.com/guide/security/security-of-runtime-process-sec15bfe098e/web
- https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Procedures/Procedures.html

### 検討する方式

#### B1: Minecraftアプリの署名済みバンドルにローダーとMOD Frameworkを組み込む

概念:
1. Minecraft実行ファイルが起動する前に、同じアプリバンドルに含まれるローダーコードをロードする。
2. ローダーが同梱Frameworkを検証し、MOD登録情報を読み取る。
3. ABI/ゲームバージョン/依存関係を確認して、対応MODの初期化を行う。

利点:
- iOSの署名モデルに沿った構成を検討できる。
- Minecraftプロセス内でのMOD APIとライフサイクルを設計できる可能性がある。

課題:
- Minecraftアプリ本体の改変と再署名が必要になる可能性が高い。
- 追加MODごとにFrameworkを組み込み、アプリ全体を再パッケージ・再署名する必要が生じる可能性がある。
- App Store版Minecraftのバイナリ、暗号化、利用条件、アップデート、署名、配布方法の問題がある。
- SideStoreがユーザー端末上でこの工程を安全かつ再現可能に行えるか未検証。
- 現行iOS 27.2.1で利用できる具体的なIPA改変・導入手順は未検証。

#### B2: Minecraft起動後に外部MOD dylibをダウンロードしてdlopen

**標準iOSの一般的な配布方式としては採用しない。** 実行コード署名とライブラリ検証の制約により、後から取得した任意のdylibをロードする方式は成立しない可能性が高い。Appleの資料に適合する署名条件を満たす具体的な仕組みが証明されるまで、実装対象にしない。

#### B3: HynisLoader型のtweakを拡張

HynisLoaderはfishhookでMinecraft内の `fopen()` をフックし、rendererファイルの参照先を変更する。これはゲームプロセス内コードを使う先例だが、任意C++ MODのローダーではない。

READMEは脱獄tweakまたはMinecraft IPAへのdylib注入を説明している。TrollFoolsの公開READMEが示す対応範囲はTrollStore対応iOS 14.0〜17.0であり、iOS 27.2.1で使えるとは判断できない。

参照:
- https://github.com/HynisDev/HynisLoader
- https://github.com/Lessica/TrollFools

## 推奨する開発順序

1. 独立ランチャーのデータモデル・UI・MODパッケージ管理を先に設計する。ただしネイティブMOD専用として設計し、Add-Onを代替扱いしない。
2. Minecraft URLディープリンクをiOS実機で開けるか確認する。最初はMicrosoftが文書化した `minecraft://openServersTab` を検証用に使う。これはゲーム起動連携の検証でありMOD実行の証明ではない。
3. 同時に、署名済みFrameworkをMinecraftプロセス内へ組み込むB1の実現条件を調査する。
4. Minecraft内で最小のネイティブコードが実行できる見通しが立つまで、MODローダーの実動コードを「完成」と扱わない。
5. 署名済みFramework方式が成立しない場合、通常の非脱獄iOSでは任意ネイティブMODを追加する構想そのものを再評価する。

## 重要な未確認事項

- Minecraft iOS版がサードパーティ製ローダーやFrameworkの組み込みを公式に許可しているか。
- ユーザーが正当に入手したMinecraftアプリを改変・再署名して使用する方法が、iOS 27.2.1とSideStoreで実用になるか。
- Minecraftの更新ごとにローダーを再構築する必要があるか。
- ネイティブMOD作者の署名と配布をどう管理するか。
- 実機でMinecraft起動、MODロード、無効化、クラッシュ復旧が確認できるか。

## まだ実装していないもの

この文書は設計調査。iOSアプリ、Minecraft注入コード、ネイティブMODローダーをビルド・実機検証したものではない。


## SideStoreとIPA改変の切り分け

SideStoreはIPAのサイドロードと個人開発証明書による再署名の手段であり、Minecraft本体へのローダー注入ツールではない。B1方式は、SideStoreへ渡す前に別工程でホストアプリへローダーを組み込む必要がある。その工程の正規・再現可能な方法、iOS 27での署名結果、Minecraftの起動互換性は未確認。詳細は [SIDESTORE_ROLE_AND_IPA_PIPELINE.md](SIDESTORE_ROLE_AND_IPA_PIPELINE.md)。


## 2026-12-25追記: iPhone上でのIPA加工・注入の実例

今回、HynisLoader READMEが非脱獄環境でMinecraft IPAへdylibを注入して署名・導入する手順を明記していることを再確認した。またBuildBox 2.0.0の公開READMEは、iOS 17以降のiPhone上でIPAにdylibを注入し、`LC_LOAD_DYLIB`を追加して端末内で署名・インストールする機能を説明している。従って、IPA改変・注入の作業自体をMac必須とする以前の想定は修正する。

ただし、BuildBoxの実機導入・ソース監査・Minecraft互換性検証は未実施。証明書とprovisioning profileが必要であり、第三者アプリへの秘密鍵提供は行わない。詳細は [ON_DEVICE_IPA_INJECTION_RESEARCH.md](ON_DEVICE_IPA_INJECTION_RESEARCH.md)。

### B1の検証順を具体化

1. IPAを端末内で加工する手段のソース・署名実装・データ保護を監査する。
2. HynisLoaderを汎用MODローダーと混同せず、fishhookによるプロセス内フックの起動例として解析する。
3. 再署名後のMinecraftでXboxサインインが壊れる可能性を必須検証に加える。HyniSign READMEはkeychain-access-groupsとXal.frameworkに関する具体例を報告しているが、ユーザー環境での互換性は未確認。
4. 最小のテストdylibがMinecraftプロセス内で起動したことをログで証明する。
5. その後に初めて汎用MOD ABI・MOD登録・ロード順序を実装する。

IPA加工ツールの存在は「任意ネイティブMOD実行が完成する」証明ではない。Minecraftの実行ファイル・内部ABI・署名・認証・バージョン互換性は別途検証する。


## 2026-12-25追記: Framework同梱 + dlopenによるMOD選択モデル

Appleの現行Bundle資料とDeveloper Technical Supportの説明から、重要な区別を確認した。

- iOSはアプリバンドル内の第三者Frameworkをサポートする。
- iOSはFramework外に置く単独の第三者 `.dylib` を標準のバンドル構成としてサポートしない。
- iOSではFrameworkをアプリ直下の `Frameworks/` に置く。
- 埋め込みFrameworkは、アプリ本体と同じTeam IDで署名する必要がある。
- AppleのDeveloper Technical Supportは、iOSで `dlopen` する場合もFramework bundle内の実行ファイルを指定するよう説明している。単独dylibをiOSで使う案内ではない。

参照:
- https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- https://developer.apple.com/library/archive/technotes/tn2435/
- https://developer.apple.com/forums/thread/820251
- https://support.apple.com/guide/security/sec7c917bf14/web

### 新しい設計候補 B1-C: IPAにMOD Framework群を同梱し、ゲーム内ローダーが選択ロード

概念:
1. Minecraftのアプリバンドルに、Bootstrap Frameworkと複数のMOD Frameworkを同梱する。
2. 全FrameworkをMinecraftメイン実行ファイルと同じTeam IDで署名する。
3. BootstrapがMinecraftプロセス内で起動する。
4. BootstrapはMinecraftのDocuments等に保存された有効MOD一覧を読む。
5. 有効なMODだけを、アプリバンドル内の `Frameworks/<Mod>.framework/<Mod>` から `dlopen` する。
6. MOD追加・削除時は、ランチャーがMOD Frameworkを含む新しいIPAを生成・再署名して入れ替える。ON/OFFは、同梱済みFrameworkのうちどれを起動時にロードするかを設定で切り替える。

### このモデルの利点と制限

利点:
- iOSでサポートされるFramework bundleの構造に合わせられる。
- ゲームプロセス内のBootstrapからMODごとのロード順序やABIを制御する設計が可能。
- ON/OFFをDocuments内の設定で切り替えれば、毎回IPAを作り直さずに済む可能性がある。

制限:
- まだMinecraftで実証していない。MinecraftプロセスにBootstrapをロードする最初の段階が未解決。
- 新しいMODを追加するには、原則としてFrameworkをアプリバンドルに組み込んで再署名・再インストールする必要がある。
- MOD Frameworkは全て同じTeam IDで署名する必要があり、他者の任意署名済みFrameworkをそのまま混在させられるわけではない。
- Frameworkはアプリバンドルの読み取り専用領域に置く。実行中にそこへMODをダウンロード・展開する設計にはしない。
- MODがMinecraft内部の非公開ABIに依存する場合、Minecraft更新で壊れる可能性がある。

### 判断

現時点で最も具体性のある通常iOS向け候補は、**IPA注入でBootstrapをゲームプロセスへ組み込み、MODを同一Team IDのFrameworkとしてIPAに同梱し、ゲーム内から選択ロードする方式**。ただし、Bootstrap起動、Minecraft内部API、Xboxサインイン、実MODのロードは全て未検証。これを実証するまでは実現済み扱いにしない。


## 2026-12-25追記: iOS Framework実行時ロード仕様をApple DTSに合わせて修正

Apple DTS EngineerのDeveloper Forums回答（2026年）を確認し、Frameworkロードの手順を明確化した。iOSでは単独standalone `.dylib` をアプリbundleに置く方式はサポートされず、第三者コードはFramework bundleとして最上位 `Frameworks/` に置く。実行時ロードでは `Bundle.main.privateFrameworksURL` からFramework bundleを解決し、`Bundle(url:).executableURL` を得てロードする。Framework bundleにはInfo.plistが必要で、全実行コードはホストアプリと同じTeam IDで署名する。

したがって、MODは `.iosmod` 内で正規Framework bundleとして配布し、Minecraft IPAの最上位Frameworksへ組み込む。DocumentsへFrameworkを展開して実行する案は採用しない。追加・削除はIPA再構築・再署名が必要、ON/OFFは同梱済みMODの有効リストで切り替える案とする。

### HynisLoaderソースの読み直し

HynisLoaderの `Tweak.x` は `%ctor` でfishhookを初期化し、`fopen` を再バインドする。Documents配下のGlobal Resource Packsを解析し、Minecraftが `data/renderer` を開く要求を検出してRendererファイルの参照先をResource Packへ変える。ゲーム内でコードが動く参考例ではあるが、任意C++ MODをロードするAPIやABIは実装していない。

また、HynisLoaderのTheos tweakビルド成果物（standalone dylib）と、Appleが通常iOSアプリでサポートするFramework bundleを同一視しない。IPA注入のREADME説明だけで、iOS 27の署名・ロード互換性を証明したことにはならない。

実装仕様: [BOOTSTRAP_AND_MOD_LOADER_SPEC.md](BOOTSTRAP_AND_MOD_LOADER_SPEC.md)
調査: [ON_DEVICE_IPA_INJECTION_RESEARCH.md](ON_DEVICE_IPA_INJECTION_RESEARCH.md)
