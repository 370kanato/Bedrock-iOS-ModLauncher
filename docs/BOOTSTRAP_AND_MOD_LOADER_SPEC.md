# Minecraft内Bootstrap / ネイティブMODローダー実装仕様（設計ドラフト）

最終更新: 2026-12-28
状態: C Bootstrap / ModMenuの初期実装あり。Minecraft実機でBootstrap経由のModsボタンとModMenu表示を確認済み。HelloModのネイティブMOD registration / load / enable / disable / unloadは未検証。

## 目的

Minecraft Bedrock iOSのプロセス内で起動するBootstrap Frameworkを用意し、同じMinecraftアプリbundleに署名・同梱されたMOD Frameworkだけをロードする。独立ランチャーはMODの管理とIPA構築を担い、ゲーム内BootstrapはMODの実行を担う。

アドオン（mcpack/mcaddon）の管理・実行とは別の仕組みである。

## 役割分担

### 独立ランチャー
- .iosmodパッケージを受け取る。
- ZIP構造、manifest、パス、容量、ハッシュ、Mach-Oのarm64を検査する。
- IPAを変更せずにZIP構造、Payload/*.app/Info.plist、CFBundleIdentifier、CFBundleExecutable、main executableのMH_EXECUTE / arm64を読み取って事前確認する。
- 有効MODの依存関係とロード順を決める。
- MOD FrameworkをMinecraftアプリbundleの最上位 Frameworks/ に組み込む。
- Bootstrap FrameworkとMOD Frameworkを同じTeam IDで署名する。
- Mach-Oの依存ロードコマンドを更新し、Minecraft IPAを再パッケージする。
- provisioning profile/entitlementsとの整合を検査し、署名済みIPAをインストール可能な形にする。
- IPA構築時は初期値としてdependency-first load orderを `BedrockIOSMods/load-order.txt` に配置し、署名する。
- Minecraft内に同梱されたModMenuは、Minecraft自身のApplication Support/BedrockIOSModsへroot選択を `activation.json`、Bootstrap用のdependency-first順序を `activation-order.txt` としてatomic保存する。これは次回起動時に反映する。
- 独立ランチャー側のDocumentsとMinecraftアプリのsandboxは別物であり、ファイルを直接共有できるとは扱わない。

### Minecraft内Bootstrap Framework
- Minecraftのプロセス内で起動する。
- Minecraft app container内の `Library/Application Support/BedrockIOSMods/activation-order.txt` を優先して読む。ファイルが存在しない場合のみ、app bundle内の署名済み `BedrockIOSMods/load-order.txt` を初期値として読む。不正・unsafeなユーザー設定はfallbackせずfail closedとする。
- CFBundleIdentifierがMOD IDと一致する最上位Framework bundleを見つける。ロード時にもBIModRegistration.descriptor.mod_idとCFBundleIdentifierの一致を再確認する。
- load-orderの順序でbatch loadし、失敗時はこのbatchで有効化したMODをreverse-order rollbackする。
- Minecraft bundle内のFrameworksディレクトリに存在するMOD Frameworkだけを候補にする。
- Framework bundleを開き、実行ファイルURLを取得する。
- iOS対応のFrameworkロード方法（CFBundle/NSBundle、またはApple DTSの説明に沿ったFramework executableのdlopen）を使う。
- BIModGetRegistration を解決し、ABI/version/game compatibilityを確認する。
- dependency orderに従いload/enableを呼ぶ。
- 失敗MODと依存先を隔離し、ログに残す。

## 現在のBootstrapソース

- Swift PackageにBedrockBootstrapのC target（static library product）を追加。IPAへ埋め込む正規dynamic Frameworkは、別途 `BedrockBootstrap.xcodeproj` のFramework targetから生成する。
- CFBundleCopyPrivateFrameworksURLで取得したホストアプリのFrameworks/直下にある.frameworkだけを候補にする。
- symlinkでないdirectoryであることを確認し、CFBundleGetFunctionPointerForNameでentry symbolを取得する（Appleは手動のCFBundleLoadExecutableよりこの方法を推奨）。
- BIModGetRegistrationを解決し、登録descriptor / callback struct size、ABI major/minor、必須callback、MOD ID重複を検査する。さらにregistration descriptorのMOD IDがFrameworkのCFBundleIdentifierと完全一致し、MOD ID形式もmanifestと同じlowercase reverse-DNS patternであることを検査する。
- load / enableを呼び、DisableAllでは逆順にdisable / unloadする。実行中Framework自体のunloadは行わない。
- game version APIは未確立のためNULLを返す。mod data pathはDocuments/BedrockIOSModsをrootに、MOD IDごとの0700 directoryを作成して返す。root / childの両方でsymlinkではない実directoryかつgroup/other permission bitsが0であることを検査し、root初期化はpthread_once、MOD別path cacheはpthread_mutexで保護してMOD間のデータ領域を分離する。ABIはper-instance path callbackへの変更に伴い1.0へ更新。
- constructorはログ出力後、main queueへ処理を延期する。`activation-order.txt` があれば優先し、なければ署名済み `BedrockIOSMods/load-order.txt` を読み、IDごとにtop-level Frameworksを走査し、CFBundleIdentifier一致のFrameworkをdependency-firstでbatch loadする初期ソースを追加。
- batch load失敗時は今回有効化したMODだけをreverse-orderでdisable/unloadする。
- 一度disableしたFrameworkはCFBundleを保持し、同一ゲームプロセス内で再enableできる設計。32個のdistinct MOD Frameworkを上限とする。
- ユーザー設定・埋め込み初期値の両方がない場合はMODなしで通常起動を続ける。ユーザー設定が存在するがunsafe / malformedの場合は不正な設定を無視して別ファイルへfallbackせず、MOD startupを拒否する。
- Bootstrap / ModMenuのFrameworkはCIでbuild済み。テストIPAをSideStore経由で実機へ導入し、Minecraft内のModsボタン・ModMenu表示を確認済み。HelloModの登録・lifecycle callbackとMinecraftゲーム機能APIは未検証。
- iOS branchはCoreFoundation / CFBundle / os_logを使う。Linux test用にnon-Apple stubを置いたが、どちらのbranchもまだコンパイル・実行確認していない。
- Swift Packageのdynamic productがiOS上で正規のFramework bundleとして出力されるか未確認。単なるstandalone dylibをMinecraftに配置する設計ではない。

## iOSの配置・ロード制約

- iOSでは第三者の単独standalone .dylibを通常のアプリbundle形式としてサポートしない。MODは正規のFramework bundleとする。
- FrameworkはMinecraft .app bundleの最上位 Frameworks/ に置く。
- Bootstrap sourceが存在してもMinecraft executableからBootstrapへLC_LOAD_DYLIB等で到達できなければconstructorは実行されない。現時点でそのIPA加工・署名・起動経路は未実証。
- app bundleは実行時にread-only。DocumentsへFrameworkを展開して実行する設計にはしない。
- 実行コードはApple-issued certificateで署名され、Minecraft本体と同じTeam IDを満たす必要がある。
- MOD追加・削除はIPAの再構築・再署名・再インストールを伴う。
- MOD ON/OFFの保存先はランチャー自身のDocuments。ランチャーとMinecraftは別sandboxのため、MinecraftのDocumentsへ直接共有できない。
- 現在の選択変更経路は、同梱ModMenuがMinecraft app container内の `activation.json` と `activation-order.txt` を更新し、次回起動時にBootstrapが読む方式。選択変更自体にIPA再構築は不要な設計。IPA内 `load-order.txt` はユーザー設定ファイルが存在しない場合の署名済み初期値。ModMenu画面が実機で表示されることは確認済みだが、HelloModを使った選択保存→次回起動→native callback実行の一連の実機検証は未完了。
- Bootstrap APIにはruntime disable/re-enable callbackがあるが、これを呼ぶゲーム内UIは未実装。
- iOSではApp Extensionやnested bundle内へ第三者Frameworkを置かず、アプリbundle最上位へ配置する。

Apple DTSはFrameworkの実行ファイルURLを Bundle.main.privateFrameworksURL と Bundle(url:).executableURL から解決し、Frameworkを実行時ロードする方法を説明している。参照は ON_DEVICE_IPA_INJECTION_RESEARCH.md を参照。

## 起動シーケンス

1. iOS dyldがMinecraft実行ファイルの依存Frameworkをロードする。
2. Bootstrap Frameworkの初期化関数が実行される。
3. Bootstrapは自身の二重初期化を防止する。
4. Bootstrap API / CPU sliceを検査する。Minecraft game version取得APIは未確立であり、現行Bootstrapはgame versionをNULLとして返す。
5. Application Support内のactivation-order.txtを優先して安全に読み込む。欠損時のみapp bundle内のload-order.txtへfallbackし、両方欠損なら全MOD無効で通常起動する。
6. IPA内のFrameworks一覧からCFBundleIdentifierがload-order IDと一致するFrameworkを照合する。
7. ランチャーが事前計算したdependency-first順序を使う。
8. Framework bundleの実行ファイルを取得し、署名/Team ID整合性を前提としてロードする。
9. BIModGetRegistration を取得し、struct_size、ABI major/minor、ID、callback必須性を検証する。
10. load を呼び、成功したものだけを enable する。
11. 起動結果をos_logへ記録する。MOD data directory callbackはDocuments/BedrockIOSModsを返すが、現時点でファイルログ出力は未実装。

## MOD Framework要件

- arm64 device sliceを含むMach-O dynamic libraryである。
- Example.framework/Info.plist と Example.framework/Example がある。
- framework executableのinstall nameと依存Frameworkが正しい。
- BIModGetRegistration はC ABIのexported symbolである。
- C++実装の場合もentrypointとABI境界は extern "C" を使う。
- Swift ABIをMOD公開面に出さない。
- Objective-C runtime class name衝突を避けるため、prefixを必須とする。
- MODごとに固有ID、version、game version range、loader API rangeを宣言する。
- 署名後のTeam IDはホストMinecraftと一致する。

## MOD ON/OFFとインストール状態

Minecraft内ModMenuが保存するroot選択の例（Minecraft app container内のApplication Support）:

```json
{
  "schemaVersion": 1,
  "enabledModIDs": [
    "org.example.samplemod"
  ]
}
```

- ON/OFF: 同梱ModMenuがroot選択を `activation.json` に保存し、依存解決後の順序を `activation-order.txt` にatomic保存する。Bootstrapは次回起動時にこの順序を読む。
- 実行中にFrameworkを安全に切り替えるhot reloadではない。選択変更は次回起動時に反映する。
- 追加: .iosmodを検査し、IPAへFrameworkを組み込み、署名し直して再インストールする。
- 削除: 次回IPAからFrameworkを除外し、プロファイル設定も更新する。
- IPA再構築前に元のMinecraft bundle ID、URL scheme、必要なentitlementsを保つ。認証に必要な情報を改変・回避しない。

## 失敗時の安全動作

- Bootstrapロード失敗: Minecraft本体の通常起動を妨げない構成を目指す。
- ユーザーactivation-order.txt欠損時はIPA内load-order.txtへfallbackし、両方欠損ならMODなしで通常起動する。
- activation-order.txtまたはload-order.txtが存在するが破損 / 不正ID / 重複ID / 未同梱Frameworkの場合は、MODのstartup batchを開始せず、通常起動を続ける。
- 不正manifest/ハッシュ不一致/署名不一致/ABI major不一致: 当該MODをロードしない。
- MODのload / enable失敗: 現在のbatchで有効化したMODをreverse orderでrollbackする。独立MODだけを続行する部分隔離は未実装。
- MOD callbackは例外・クラッシュを隔離できない可能性がある。ネイティブコードはホストプロセスをクラッシュさせ得るため、信頼できるMODのみ許可する。
- IPA内の署名済みload-order.txtは初期fallbackであり、通常の選択変更はMinecraft app container内のactivation-order.txtを次回起動時に読む。MOD Framework自体の追加・削除・バイナリ更新はIPA再構築・再署名・再インストールが必要。実行中のFrameworkを安全にunloadできると仮定しない。

## 最小実証の合格条件

### Gate A: BootstrapがMinecraft内で起動 <完了（テストした構成）>
- テストIPAをSideStore経由でiPhoneへインストールし、Minecraftが起動することを確認済み。
- Minecraft内のModsボタンとModMenu表示を確認済み。これはBootstrap経由のModMenu統合の実機証拠。
- この確認は、すべてのMinecraft/iOS buildやMicrosoft/Xboxログイン互換性を保証するものではない。

### Gate B1: ModMenu Frameworkの実行時ロード <完了（テストした構成）>
- BootstrapからModMenu Frameworkをロードし、ModsボタンとUIを表示できることを実機確認済み。

### Gate B2: ネイティブMOD Frameworkのregistration / lifecycle <未完了>
- HelloModのBIModGetRegistrationがMinecraft process内で解決される。
- load / enable / disable / unload callbackの実行と状態記録を確認する。
- 失敗時rollback、再enable、依存順序も検証する。

### Gate C: ネイティブMOD機能をゲーム内で確認 <未完了>
- HelloModが実際に実行したと分かる観測可能なゲーム内動作を確認する。
- ON/OFFの次回起動反映と、無効化時の挙動を確認する。
- MOD削除後のIPAから対象Frameworkが消え、Minecraftが正常起動する。

Gate A/B/Cは別々に確認し、前段階の成功から後段階を推定しない。

## 未解決・未検証

- テストしたMinecraft 1.26.71 / iOS 27.2.1構成以外のMinecraft build / iOS buildでの互換性。
- IPA署名・entitlements・Microsoft/Xboxログインの包括的な互換性。テスト構成での起動確認を全環境へ一般化しない。
- iOS 27.2.1 / 現行Minecraftのentitlements、Keychain、Microsoft/Xboxサインイン。
- BuildBox等の第三者injection機能の互換性は未検証。今回の実機確認は、別途検証したIPA加工スクリプトとSideStore署名経路によるものであり、第三者ツールの動作証明ではない。
- 他のiOS / Minecraft build向けの端末内ビルド・署名パイプラインの再現性。
- Minecraft内部API/ABI。ゲームバージョン間で安定した公開C++ APIがあるとは確認できていない。
- HelloMod FrameworkのMinecraft内ロードとregistration / lifecycle callback実行。Bootstrap・ModMenuの起動確認をHelloModの実行証明と混同しない。

## 開発順序

1. IPAの構造とMach-O/Framework署名の読み取り専用検査器を作る。
2. MOD FrameworkのInfo.plist / executable / architecture / install name / exported symbolを検査する。
3. Bootstrapの最小Framework targetを作り、HelloFrameworkをロードするテストアプリでApple標準のFrameworkロードを検証する。
4. IPA patcherでFrameworkを追加し、Mach-O load commandを更新する処理を実装・単体テストする。
5. iPhone上でMinecraftへ適用する前に、署名・entitlement・bundle integrity検査を通す。
6. Gate A / B1はテスト構成で確認済み。残るGate B2（HelloMod lifecycle）とGate C（実際のゲーム内機能）を実機で検証する。

GitHub Actionsは通常使用しない。ユーザー許可に従い、実際にIPAを作成する段階で必要な場合だけ事前通知し、一度だけ使用する。そこまでは利用枠を温存する。ローカルで実行できないiOS SDK / Xcode buildは未検証のまま明示し、コードを実際にビルドできる環境が確保できない限り、ビルド済み・動作済みとは報告しない。
