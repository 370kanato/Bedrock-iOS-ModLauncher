# 検証ログ

最終更新: 2026-12-27

このファイルは実行した検証と未実施の検証を分けて記録する。

## 2026-12-27 追加（未実行）

- SwiftPMにBedrockModMenuモジュールとテストターゲットを追加。read-only snapshot modelとSwiftUIのMOD一覧画面（active / inactive / failed / unavailable、概要カウント）をソース追加。UI表示・Bootstrap bridge・iOS Framework化・実機統合は未検証。
- HelloMod手動workflowの重複コンパイルを削除し、存在しない `$RUNNER_TEMP/HelloMod.c` 参照を除去。Info.plist versionをHelloMod source descriptorの0.2.0 / build 2へ一致させた。workflow未実行。
- Package.swift / workflow / Bootstrap registry header・C実装の整合を静的に再取得確認。Swift compilation / XCTestは未実行。\n- BedrockModMenuにBootstrap C registry bridgeを追加し、main-thread上で登録済みMODのmetadataをSwift snapshotへコピーするsourceとempty-registry testを追加。\n- ModMenuActivationControllerを追加。Minecraft app containerのApplication Support/BedrockIOSMods/activation.jsonへ次回起動用の選択を保存し、IPA内に存在しないMOD IDの選択を拒否する。永続化・未同梱拒否のXCTest sourceを追加。C/Swift module importを含むビルドは未実行。

- 手動workflow `.github/workflows/build-hello-mod.yml` に `swift test` とiOS SDK / arm64 / C11 / `-Werror=incompatible-function-pointer-types` を使うBootstrap構文検査を集約。Bootstrap compile stepの重複を除去。
- このworkflowは `workflow_dispatch` 専用。今回の編集ではActionsを起動していない。次回の一度の実行でSwiftテスト、Bootstrap compile、HelloMod build/export/signature検査をまとめて確認する。
- [初回実機MOD runtime検証チェックリスト](FIRST_RUNTIME_TEST_CHECKLIST.md) を追加。constructor / load-order / Framework解決 / MOD callbacks / ゲーム内APIの合格条件を分離。
- 未確認のままの項目: iOS SDKでのBootstrap compile、今回のSwift package tests、Minecraftと同じTeam IDでの署名、Minecraft上でのBootstrap constructor、HelloMod callback、ゲーム内API hook。

## 2026-12-27: ModMenu catalog / presentation / Bootstrap diagnostics (一部実施)

- PR #4のsource変更を追加。catalog reader、framework bundle内catalog resource、composition factory、明示的なhost UIViewControllerからのpresentation API、Bootstrap startup breadcrumbを実装。
- .github/workflows/build-hello-mod.yml にcatalog resourceをBedrockModMenu.frameworkへコピーし、署名後に存在を確認する処理を追加。workflowは未実行。
- EmbeddedModCatalogのdecode test sourceを追加。空catalog、invalid JSON / schema、duplicate ID、上限超過を含む。
- Bootstrap diagnostic writerを隔離したPOSIX C harnessで -Wall -Wextra -Werror compile / execute。期待event、16 KiB超過時のtruncate、regular file、mode 0600を確認。
- EmbeddedModCatalogのFoundation / Bundle / JSON部分をSwift 6.2.1隔離harnessでtypecheck。
- これらは部分的なisolated smoke checks。フルSwiftPM swift test、Apple SDK / Xcode build、実Frameworkのcodesign検証、Minecraft IPA組み込み、iPhone実機テストは未実施。
- Actions run #6 (commit 6673562fbd1cd2a15d523a37dc51883cb042b9bb) は成功済みだが、今回の追加変更を含まない。Actionsを再実行していない。
- GitHub PR #4はDraftのまま。現在のGitHub接続ではworkflow_dispatchを開始する操作が提供されていないため、mainへマージしてpush workflowを強制起動する方法は取っていない。

## 実施済み

| 対象 | 検証 | 結果 | 範囲 |
|---|---|---|---|
| Swift MOD Core + package inspector + archive preflight | swift test | 24 tests passed / 0 failed | Linux上のSwift Package（ZIPFoundation追加前） |
| C ABIヘッダー案 | Clang C11 syntax check | PASS | ホスト環境での構文確認 |
| C ABIヘッダー案 | Clang C++17 syntax check | PASS | ホスト環境での構文確認 |
| manifest schema/sample | JSON parseと主要patternの簡易確認 | PASS | JSON Schema validator全体ではない |
| MachOFrameworkInspector | swift test | 4 tests passed / 0 failed | Linux Swift 6.2.1の依存なし隔離テストパッケージ |

Mach-O確認済み項目: arm64 dylibヘッダー、install name、依存Framework名の抽出、非dylib拒否、arm64欠落拒否、不正load command拒否。合成thin Mach-Oデータによる単体試験であり、実バイナリ検証ではない。

## 追加実装・テストソース（未実行）

- Mach-O fat32 / fat64のslice読み取り、CPU type整合、slice境界・alignment検査。
- Framework bundleの拡張子、ASCII Bundle ID、実行ファイル名、全階層symlink拒否。
- ZIPFoundation 0.9.21による実ZIP読込・staging展開・manifest検査・配置アダプター。
- ZIPFoundationが暗号化エントリーをEntry sequenceから除外する挙動への対策として、raw central directoryを別途走査するZIPCentralDirectoryPreflightを追加。
- raw ZIP検査で暗号化フラグ、圧縮方式（store/deflateのみ）、multi-disk、entry count、central-directory構造の整合性を確認。ZIP64は現時点で明示的に拒否。
- ZIP central directoryと各local file headerの圧縮方式・暗号化フラグ・ファイル名・CRC・圧縮/非圧縮サイズを照合し、不一致を拒否。bit 3 data descriptorもCRC/sizeを検証。
- ZIPファイル自体を最大640 MiBに制限し、Data mapping前にファイル属性で確認。IPA検査では別途最大2 GiB / 50,000 entriesを設定。
- 大文字小文字を無視した暗黙の親ディレクトリ衝突、およびファイル/ディレクトリ衝突の検査を強化。
- ModPackageInspectorがsymlinkであるpackage rootを解決前に拒否するよう修正。
- ModPackageInspectorからFrameworkBundleInspectorを呼び、実際のarm64 Mach-O / install name / Framework Info.plistをパッケージ検査時に確認するよう統合。
- Mach-O LC_SYMTABの64-bit nlist_64を走査し、定義済み・外部公開・非private symbolのみを候補として取得。
- LC_DYLD_EXPORTS_TRIE / LC_DYLD_INFO_ONLYのexport trieも走査し、symbol tableがstripされたFrameworkでもexported symbolを確認できるようにした。
- BIModGetRegistration（Mach-O symbol名 _BIModGetRegistration）がarm64 sliceで実際にexportされていないFrameworkを拒否するようにした。
- symbol table / export trieの範囲、ULEB128、再export除外、private external除外の検査を追加。
- symbol tableあり・なし（dyld export trie）の正常系、およびentry symbol欠落のテストソースを追加。
- Framework / .iosmod / ZIP installerの合成Framework fixtureに、entry symbolのsymbol tableを追加。
- 依存なしのstreaming SHA-256実装と、空データ / abc / 分割更新 / ファイルストリームの既知ベクトルテストソースを追加。
- mod.jsonにSHA-256 checksums宣言を必須化し、SHA256SUMSに記載された全package regular fileのハッシュを検証する処理を追加。
- SHA256SUMS自身を除く全ファイルの完全coverage、重複/欠落/余分なpath、symlink、総容量、ファイル数を検査。
- checksum tamperingを拒否するMOD package testソースを追加。
- IPA read-only inspectorを追加。ZIP全体の安全なpath / duplicate / case-collision / symlink確認、top-level Payload/*.appの一意性、Info.plist、CFBundleIdentifier / CFBundleExecutable、arm64 MH_EXECUTEを検査する。Info.plistは2 MiB以内にメモリ展開し、main executableは1.5 GiBの実出力上限付きで一時ファイルへstream展開。元IPAは変更しない。
- IPA main executable用のMach-O MH_EXECUTE / arm64ヘッダーとload-command bounds検査を追加。
- Mach-O load command追加前のread-only preflightを追加。arm64 thin/fat slice、LC_SEGMENT_64 section table、header padding、LC_ENCRYPTION_INFO_64のcryptidを検査し、全sliceに必要な空きがある場合のみ候補とする。
- MachOLoadCommandEditorを追加。thin / FAT 64-bit MH_EXECUTE各sliceへLC_LOAD_DYLIBを既存のzero header padding内に追加し、file offsetsを動かさずncmds/sizeofcmdsを更新。既存load commandとの重複・slice間不整合・非zero padding・不足容量を拒否。
- load command追加後は必ず再署名が必要であることをresultに明示し、既存LC_CODE_SIGNATUREがあればinvalidatedと報告。署名blob生成・再署名は未実装。
- IPAArchiveInspectionでBootstrap load command存在、Framework search RPATH、Bootstrap Framework埋め込み、Team ID metadata / CodeResources plist / load-order fileの構造的なまとまりを表示するcomputed propertyを追加。暗号学的検証ではない。
- Mach-O patch preflightのheader room / insufficient room / encrypted imageテストソースを追加。
- IPA内のapp-level Framework bundleを走査し、Info.plist、arm64 MH_DYLIB、install name、CodeDirectory identifier / Team ID metadata、CodeResources plist構造を読む検査器を追加。
- 各Frameworkのinstall nameがmain executableのLC_LOAD_DYLIB系依存に存在するかを報告。MOD FrameworkはBootstrapから動的ロードする設計なので、直接依存がないこと自体は不合格条件にしない。
- standalone .dylibは検出・報告するが、iOS向けFramework bundle方式を維持するためsigning planには含めない。
- MOD activation configをDocuments内にatomic writeするModActivationStoreを追加。ID / duplicate / schema / 64 KiB / 256 MOD上限を検査し、enabled root MOD IDのみ保存。
- ModActivationStore.resolveEnabledModsでinstalled manifest catalogを検証し、required dependenciesを含むdependency-first load orderを生成。
- ModRuntimeLoadPlanBuilderを追加。保存済みroot selectionsとinstalled manifestsを解決し、選択された全MODがapp bundleのtop-level Frameworks直下に既に埋め込まれていることを確認。さらにFrameworkBundleInspectorでCFBundleIdentifier == manifest ID、arm64 MH_DYLIB、install name、BIModGetRegistration exportを再検証してからload planを生成。Documents配下の未署名package Frameworkはロード対象にしない。
- app extension配下のFrameworksと不正なFramework配置を区別し、loose dylibパスを報告。
- IPA inspectorへFramework inspectionを統合し、nested codeの署名順序plan（Framework/dylib deepest-first → app extensions → main app）を添付。
- IPA main executableに対して、想定Bootstrap FrameworkのLC_LOAD_DYLIB command size・全sliceのheader padding・暗号化状態をread-only preflightし、結果またはエラーをIPA reportへ添付。
- SideSign / CodeSignKitの最新公開実装を再監査。SideSignはGPL-3.0、CodeSignKitはAGPL-3.0。CodeResourcesBuilderの全ファイル並列Data読み込みとread failure時の空Data hash、MachOSignerのload command空き容量不足時に失敗を返さない経路などを確認し、依存追加を保留。
- Embedded signature SuperBlob / CodeDirectoryのmetadata parserを追加。identifier / Team Identifier文字列 / flags / hash type / slot counts / code limit / entitlements・requirements・CMS blob presenceを読み取る。alternate CodeDirectory slotも扱う。hashes / CMS / certificate chain / entitlements authorizationの暗号学的検証は行わない。
- Thin / Universal arm64 Mach-OからLC_CODE_SIGNATURE blobを抽出するread-only locatorを追加。
- IPAArchiveInspectorにCodeDirectory metadataを統合し、主CodeDirectory identifierとInfo.plistのCFBundleIdentifierが一致するかを報告する。unsigned IPA fixtureでsignature metadataがnilになることを確認するテストソースを追加。
- CodeDirectory正常系・CodeDirectory欠落・slot範囲異常のテストソースを追加。
- main executableのLC_LOAD_DYLIB系依存、LC_RPATH、LC_CODE_SIGNATURE blobの存在と範囲を読み取る処理を追加。署名検証ではない。
- 依存dylib / runpath / signature blobの検査テストソースを追加。
- SideSign / CodeSignKitの公開Swift実装を監査。AppBundleSignerがprofile・entitlementsを準備し、CodeSignerがnested Framework / dylib→app extension→main appの順で署名、bundleのCodeResourcesも生成することを確認。実装は有力候補だが、SideSign READMEはGPL-3.0、CodeSignKitはAGPL-3.0 LICENSEを含むためライセンス確認前の依存追加は保留。
- CFBundleGetFunctionPointerForNameでホストappのprivate Frameworks直下からMOD FrameworkのBIModGetRegistrationを解決し、ABI / callbackを確認するC Bootstrap初期ソースを追加。
- Bootstrapで同一Frameworkのdisable後の再enableを可能にするため、Framework URL / CFBundleを保持し、inactive MODのload/enable callbackを再実行する処理を追加。
- Bootstrap batch-load APIを追加。依存順のURL列を受け取り、途中失敗時は今回新たにactiveにしたMODのみを逆順rollbackする。
- Bootstrap constructorがapp bundle内BedrockIOSMods/load-order.txt（regular file / symlink拒否 / 8 KiB上限）を読み、CFBundleIdentifierとMOD IDが一致する唯一の最上位Frameworkを探してbatch-loadする初期処理を追加。
- MOD package inspectionでFramework CFBundleIdentifierがmod.jsonのidと一致することを必須化。load-order IDとFrameworkの対応を一意にする。
- IPABootstrapLoadOrderInspectorを追加。UTF-8 / ID syntax / duplicate / 32件上限 / exactly-one matching embedded Framework / `_BIModGetRegistration` exportを検査。
- IPAEmbeddedFrameworkInspectorがMOD registration exportの有無を報告し、Framework executableを一時ファイルへstreamしてmapped Dataで検査するよう変更。
- IPAArchiveInspectionのBootstrap layout summaryに、Bootstrap LC_LOAD_DYLIB、`@executable_path/Frameworks`または`@loader_path/Frameworks` LC_RPATH、embedded Bootstrap Framework、署名metadata / CodeResources、load-order fileを含める。構造チェックのみ。
- ModRuntimeLoadPlanにdependency-first ID列をload-order.txtとしてexportする機能を追加。選択変更はIPA再構築・再署名・再インストールが必要で、launcherとMinecraft間のlive sandbox共有ではない。
- Bootstrapにロード済みMODのload / enable / reverse-order disable / unload callback管理、inactive Framework再enable、transactional batch load/rollback、署名済みload-order.txtからのconstructor自動起動sourceを追加。iOS compile / Minecraft runtimeは未検証。ゲームバージョン取得・Minecraft内部hook・in-game toggle UIは未実装。
- BedrockBootstrap C target / public headers / non-Apple stubとlink-level test sourceを追加。SwiftPM productはstatic libraryであり、iOS IPAへ埋め込むdynamic Frameworkは別のXcode Framework targetから生成する。

## 追加で実行したローカル検証

| 対象 | 検証 | 結果 | 範囲 |
|---|---|---|---|
| MachOPatchReadinessInspector + IPASigningPlanBuilder | swiftc -typecheck | PASS | Swift 6.2.1 / Linux / Foundationのみ。隔離ソースのtypecheck |
| MachO patch readiness algorithm | 合成Mach-O harnessの実行時assert 3ケース | PASS | header余白あり / 不足 / 暗号化。プロジェクト全体のXCTestではない |
| MachOLoadCommandEditor algorithm | Swift 6.2.1 / Linuxの隔離typecheck + 合成thin/FAT harness | PASS | load command追加・依存名・idempotence・有効RPATH fixture・nonzero padding拒否・不足padding拒否・FAT sliceサイズ不変。実プロジェクトXCTestは未実行 |
| IPASigningPlanBuilder | 合成パスを使った実行時assert | PASS | Framework深い順・extension後・main app最後 |
| 2つの上記テストソース | swiftc -typecheck | PASS | XCTest型の構文・型チェックのみ。XCTest実行ではない |
| ModActivationStore | swiftc -typecheck + 合成設定の実行時assert | PASS | Swift 6.2.1 / Linux / Foundation。初期値・保存・ON/OFF・不正ID拒否 |
| ModRuntimeLoadPlanBuilder | swiftc -typecheck（Foundation + Framework inspector stubs） | PASS | Source/test XCTest未実行。ZIPFoundation/実Framework fixtureを含むpackage testは未実行 |
| IPABootstrapLoadOrderInspector / IPAEmbeddedFrameworkInspector | swiftc -typecheck（ZIPFoundation/署名parser stubs） | PASS | 実ZIP / actual package integrationは未実行 |

| Bootstrap C auto-start / batch load | source review | 未実行 | Apple CoreFoundation branchのcompile/runtime未確認 |

## 未実施

- ZIPFoundation依存解決後のプロジェクト全体swift test
- 今回追加したraw ZIP / path collisionテストの実行
- 新規fat32 / fat64 / architecture mismatch / malformed offset Mach-Oテストの実行
- symbol table / export trieの追加テスト実行
- FrameworkBundleInspectorとModPackageInspectorの全テスト実行
- IPAArchiveInspectorとMach-O executable metadataのZIP / load-command fixtureテスト実行
- 実際のMinecraft IPAを使った検査
- ZIP内symlink / duplicate entry / decompression bombの実ZIP拒否テスト
- SHA-256 known-vector / file-stream / package tamperingテストの実行
- コード署名、Team ID、provisioning検証
- SideSign/CodeSignKitのライセンス適合性・実機組み込み判断（GPL-3.0 / AGPL-3.0のため依存追加保留）
- exported symbolの関数型・ABI構造体・callbackの実行検証
- BedrockBootstrap C targetのLinux / iOS compileおよびlink-level test実行
- Apple CoreFoundation branchの構文・API availability・CFBundle resource lookupを確認
- Xcode / iOS SDKを使ったiOSターゲットビルド
- iPhone 16e / iOS 27.2.1でのインストール
- SideStoreでのIPA再署名・インストール検証
- Minecraft URLディープリンクの実機検証
- Minecraft IPAへのローダー組み込み
- Minecraftゲームプロセス内でのFrameworkロード
- ネイティブMODの実行、ON/OFF、アンロード
- クラッシュ復旧とMinecraft更新後の互換性

## 判定

追加実装・テストはGitHubにソースを追加した段階であり、実行済みとは扱わない。ZIPFoundationを含むフルパッケージ、iOSアプリ本体、ゲーム内ローダーは未ビルドまたは未実機検証。Mach-O exported symbol検査は静的な名前の存在確認のみで、関数のABI適合や実行可能性を証明しない。IPA inspectorも構造とmain executable headerを読むだけで、コード署名・entitlements・Team IDの検証はしない。Mach-O patch preflightは必要なheader paddingの推定だけで、実際のload command編集・再署名可能性を保証しない。IPAEmbeddedFrameworkInspectorはFramework配置とCodeResources plistの構造を読むだけで、CodeDirectory hash / CMS / certificate chain / entitlement authorizationの検証はしない。MachOLoadCommandEditorはMach-O headerのみ変更し、IPA zip更新・Frameworkコピー・署名・provisioningはしない。IPASigningPlanBuilderは署名順序を示すだけで、実際の署名処理は行わない。IPABootstrapLoadOrderInspectorは埋め込み順序ファイルの構造検査のみで、Bootstrapの実行を保証しない。C Bootstrapのconstructor自動ロード・batch rollback・再enable処理はソース追加段階で、Apple CoreFoundation branchのコンパイルも未確認。CodeSignatureBlobInspectorは署名blobのmetadata parserであり、署名の真正性・hash一致・Team IDの信頼性・entitlement許可は検証しない。SideSign/CodeSignKitの実装監査はソース読解のみで、iPhone上でのbuild・実署名・Minecraft起動を検証したものではない。MachOCodeSignatureBlobLocatorはLC_CODE_SIGNATUREを位置特定するだけで、署名検証を行わない。ZIP64は現行の初期仕様では非対応。


## 2026-12-26 全ファイル再点検・修正記録（ソース検査のみ）

- リポジトリのrecursive treeを取得し、Package.swift、Sources、Tests、schemas、examples、docs、prototype、公開ヘッダーのファイル一覧を確認した。
- IPAArchiveInspectorの統合経路、Framework配置検査、署名順序計画、Mach-O patch readiness、CodeDirectory metadata parser、ZIP中央ディレクトリ検査、MOD package抽出・checksum・manifest検証、依存解決、activation store、runtime load plan、Bootstrap C loaderをソースレビューした。
- IPAArchiveInspectorTestsのload-order fixtureが改行ではなく文字列\nを含んでいたため、実際の改行を使うよう修正した。
- IPABootstrapLoadOrderInspectorTestsに正常順序、無効ID、重複ID、未同梱Framework、32件上限超過、UTF-8不正、サイズ超過のケースを追加した。
- JSON SchemaがMOD versionのprerelease/build metadataを許していた一方、Swift validatorは数値3要素のみを許可していたため、Schemaを実装に合わせ、version/id/name/dependencyの文字数上限も一致させた。
- ModPackageInspectorがtarget/loader/capabilities/signatureなどSchema必須項目を十分に検査していなかったため、必須項目・許可キー・値の制約を検証する処理を追加し、テストfixtureとAndroid target拒否テストを更新した。
- IPABootstrapLoadOrderInspectorTestsに正常順序と6種類の異常系を追加。IPAArchiveInspectorTestsのload-order改行fixtureとModPackageInspectorTestsの失敗診断interpolationを修正した。
- Bootstrap仕様書・ロードマップのGitHub Actions方針を「通常は使わず、実際のIPA作成時に必要なら事前通知して一度だけ使用」に統一した。READMEの実装索引と現状日付も更新した。
- 変更はGitHub上で保存後に再取得し、内容反映を確認した。
- **この監査ではswift test、Xcode build、Apple CoreFoundation branch compile、iPhone実機テストを実行していない。** 新規テストも未実行であり、PASSとは扱わない。

## 監査で残った要注意点

- Swift Packageのdynamic C productがiOSで正規Framework bundleになるか未確認。専用Xcode Framework target / IPA packaging工程が必要になる可能性が高い。
- Manifest targetのMinecraft version文字列は形式・範囲の検証までは行わず、現状は非空宣言を確認するのみ。実際のMinecraftバージョン互換性判定は未実装。
- CodeSignatureBlobInspectorとIPAEmbeddedFrameworkInspectorは署名blob・CodeResources plistの構造を読むだけで、CodeDirectory hash、CMS、証明書チェーン、entitlement/provisioningの暗号学的検証をしない。
- IPAEmbeddedFrameworkInspectorはアプリ最上位Frameworkを詳細検査するが、App Extension内Frameworkは配置・署名計画の対象として列挙するだけで詳細検査していない。
- ZIP中央ディレクトリ検査はlocal recordのCRC/size/data descriptorとentry間overlapを検査するよう強化したが、ZIPFoundation抽出との統合テスト・data descriptor異常系・多重entry overlap fixtureの実行は未確認。
- Bootstrapの依存順はランチャー側が事前計算したload-orderに依存し、ゲーム内Bootstrap自身はMOD manifestや依存関係を再解決しない。
- C Bootstrapはconstructorでload-orderを読むが、Minecraft実行ファイルからBootstrapへ到達するload command編集・署名再生成・実機起動は未実装。


## 2026-12-26 Mach-O editor source audit follow-up

- Recursive tree audit found a MachOLoadCommandEditor source/test/doc set that was not included in the previous summary. All three files were fetched and reviewed.
- The editor now requires a matching Framework search LC_RPATH in every slice, validates install names as exactly two safe path components below @rpath, distinguishes encrypted slices, and preserves malformed-image error categories from patch preflight.
- The editor checks MachOPatchReadinessInspector.canInsertIntoAllSlices before writing and only replaces zero-filled header padding. It never moves segment data.
- Tests were updated with an explicit @executable_path/Frameworks LC_RPATH fixture, and now cover missing run path.
- These changes and tests are source-only and remain unexecuted.


## 2026-12-26 最終棚卸し

- GitHub recursive treeでtracked file 91件を確認。Sources、Tests、docs、README、Package.swift、公開ヘッダー、schema、example、prototypeを一巡した。
- Markdown 33件の相対リンクをtracked treeと照合し、欠落リンク0件。README内ローカルリンク75件も欠落0件。
- XCTestソース内の `func test...` はtracked test file 20件に合計145件。これはテストケース数であり、実行結果ではない。
- ModActivationStore / ModPackageInspectorのファイルサイズ判定で `NSNumber.intValue` を使っていた箇所を `uint64Value` に変更し、大きな値の符号付き変換による誤判定を避けた。
- GitHub repository visibilityはprivate、default branchはmainであることを確認。GitHub Actionsは現時点で未使用。IPA作成時に必要なら事前通知して一度だけ使用する。
- 変更したファイルはGitHubから再取得し、更新内容の反映を確認した。

**残る実行ゲート:** ZIPFoundationを含むSwift package全体の `swift test`、Mach-O editorとC Bootstrapのコンパイル、iOS SDK/Xcodeビルド、iPhone実機、IPA編集・再署名・Minecraft起動・MOD実行は未実施。


## 2026-12-26 manifest ID境界チェック追記

- NSRegularExpressionの `$` は末尾改行の直前にも一致し得るため、MOD ID / version / activation ID / load-order IDの検査を、match rangeが入力全体と完全一致することまで確認するよう変更した。
- 末尾改行を含むmanifest ID/versionとactivation IDを拒否するテストを追加した。これによりXCTestソース上のテストメソッド数は145件（現在のtracked test file 20件の再集計）。
- 追加テストは未実行。ソースレビューとGitHub再取得のみ。

- IPAEmbeddedFrameworkInspectorがFrameworks直下の空Framework directory entryを見落とすケースを修正し、空Frameworkの検出テストを追加した（未実行）。

## 2026-12-26 Universal Mach-O table hardening

- MachOPatchReadinessInspectorのFAT32/FAT64 slice table検査で、同一CPU type / subtypeペアの重複エントリーとslice領域の重複を拒否するよう変更。
- MachOLoadCommandEditor側にも同一CPU type / subtypeペアの重複拒否を追加。従来のslice境界・alignment・重複領域チェックと合わせ、editorとread-only preflightの判定差を縮小。
- 重複architecture / overlapping sliceを拒否し、同一CPU typeで異なるsubtypeを持つ正当なsliceを許可するXCTestソースを追加。Mach-O editor側にも重複architecture拒否テストを追加。
- テストfixtureは合成Universal Mach-Oであり、XCTest未実行。FAT32/FAT64実データ、Apple toolchain、Minecraft実バイナリでの検証は未実施。

## 2026-12-26 ZIP local record hardening

- ZIP central directoryの値とlocal headerのCRC、圧縮サイズ、非圧縮サイズを照合し、bit 3が有効な場合はdata descriptor（signature有無の両形式）も照合するよう変更。
- local headerからcompressed payload / data descriptor末尾までのrecord範囲を追跡し、entry同士の重複領域を拒否するよう変更。
- local CRC不一致・local size不一致を拒否するXCTestソースを追加。
- XCTest未実行。ZIPFoundation 0.9.21が生成する通常ZIP・data descriptor付きZIP、異常な多重entry overlapを含む実ZIP検証は未実施。
 
## 2026-12-26 MOD Framework署名メタデータ検査の強化

- IPABootstrapLoadOrderInspectorが、load-orderに含まれる各MOD Frameworkについて、host appと同じTeam ID metadataであることを必須化。Team ID不一致または不明を拒否する。
- 各MOD Frameworkの_CodeSignature/CodeResourcesが存在し、Property Listとして妥当であることも必須化。
- IPAArchiveInspection.bootstrapBundleLayoutLooksCompleteに、埋め込みFramework全体のTeam ID一致を追加。
- Team ID不一致・CodeResources欠落・CodeResources plist不正を拒否するXCTestソースを追加。
- これらはCodeDirectory / CodeResourcesの構造metadata検査であり、署名hash・CMS・証明書チェーンの暗号学的検証ではない。テスト未実行。

## 2026-12-26 CodeDirectory Team ID形式検査

- CodeDirectoryのTeam ID metadataをAppleの10文字英数字形式に限定し、不正な文字・長さを拒否。
- Team ID形式不正を拒否するXCTestソースを追加。
- この検査は署名metadata内の文字列形式確認のみであり、CMS署名・証明書チェーン・署名hashの真正性検証ではない。テスト未実行。

## 2026-12-26 FairPlayed / BuildBox / Bootstrap追加調査

- FairPlayedの公開READMEと主要ソースを確認。stock iPhone iOS 27.0.1での研究実績はあるが、標準手順はmacOS / Xcode / xcodebuild / xcrun devicectlと、対象IPAをhelper app bundleへビルド前に埋め込むことを要求。対象端末iOS 27.2.1での検証はなく、iPhone単体では利用できない。
- FairPlayedのinstalled-app probeは実験コードとして存在するが、READMEはiOS 27でLaunchServices列挙が制限され、標準exportはembedded payload方式と説明。インストール済みMinecraftのpath指定だけで復号可能とは扱わない。
- BuildBoxのREADMEはiPhone上でGitHub Actions compile / on-device signing / dylib injectionをうたうが、公開GitHub treeに注入実装ソースはなく、.p12とmatching .mobileprovisionが必要。SideStore公式Release Notes 0.6.2はcertificate import/exportを記載するが、mobileprovision exportは明記せず、SideStore issue #1190はmobileprovision export requestとしてopen。AppleのiOS bundle規則ではstandalone dylibはサポートされずFramework bundleが必要なため、BuildBoxを採用保留とした。
- C Bootstrapに、BIModRegistration.descriptor.mod_idとCFBundleIdentifierの完全一致、および既存manifestと同じMOD ID形式の検査を追加。これによりload-order側のFramework IDと登録descriptorのIDの不一致を実行時に拒否する。
- Cソースは未コンパイル、XCTestも未実行。Apple Frameworkの署名・ロードやMinecraft実機での動作は未検証。
- GitHub Actionsは未使用。IPA作成段階の一度だけの許可まで温存。
 
## 2026-12-26 ZIP data descriptor fixture追加

- ZIP preflightの新しいdata descriptor処理について、署名付き16-byte descriptor、署名なし12-byte descriptorを含む最小ZIPを手組みするXCTestソースを追加。
- 同一local recordを2つのcentral entryから参照する重複fixtureを追加し、local record overlap検査を直接通すケースを追加。
- CRC32 fixture値は既知のCRC-32("hello")を使用。テストは未実行であり、ZIPFoundationとの統合やApple/Linux環境での実行結果は未確認。

## 2026-12-26 XCTest source inventory再集計

- tracked XCTest Swift file 20件をGitHub上の現行mainから再取得し、func test... 宣言を数え直した結果は145件。
- 145件はテストメソッド宣言数であり、実行・成功したテスト数ではない。全XCTestは引き続き未実行。

## 2026-12-26 Bootstrap data directory安全性

- BIModHostAPI.get_mod_data_directoryがDocuments/BedrockIOSModsを初回アクセス時に0700で作成し、lstatで実ディレクトリであることを検査。既存の同名symlinkや非directoryは拒否するよう変更。
- C source only。Apple SDKで未コンパイル・未実行のため、実機sandbox上のmkdir動作は未検証。

## 2026-12-26 正規Bootstrap Framework build targetの追加

- BedrockBootstrap.xcodeprojを新規作成し、productType=com.apple.product-type.framework、MACH_O_TYPE=mh_dylib、@rpath/BedrockBootstrap.framework/BedrockBootstrap install name、CoreFoundation / OSLog link、iOS device / simulator SDK設定、公開headerとumbrella headerを定義。
- shared Xcode schemeを追加。SwiftPMのBedrockBootstrap productはstandalone dynamic libraryを誤って利用しないようstatic productへ変更。実際のMinecraft同梱物はXcode Framework targetから作る方針に分離。
- project object ID長とscheme参照を静的に確認したが、pbxprojをXcodeで開く検証・xcodebuild・codesign・Framework生成は未実施。project syntaxやbuild settingsが正しいとはまだ断定しない。

## 2026-12-26 Framework project static review

- Xcode projectの括弧バランス（brace/parenthesis）、24-character object ID長、rootObjectと全object参照先の存在を静的に確認。target IDの重複出現はPBXProject TargetAttributes keyとPBXNativeTarget定義の2箇所であり、意図した参照。
- Xcode schemeのBlueprintIdentifierがFramework target IDと一致することを確認。
- .gitignoreを追加し、build / DerivedData / Xcode user stateを除外。
- pbxproj parserやXcodeでの実際のopen/buildは未実行。静的な括弧・ID確認だけでXcode projectの妥当性やビルド成功を保証しない。

## 2026-12-26 MachOFrameworkInspector FAT再監査

- Framework / IPA executable inspectorもFAT architecture tableのCPU typeとsubtypeをthin headerと照合するよう強化。
- FAT32/FAT64で重複CPU type/subtypeペア、slice領域overlap、FAT64 reserved field非zeroを拒否。
- 同一CPU typeの異なるsubtypeは許可するが、Frameworkのarm64 slices間でinstall name / dependency listが異なる場合は拒否し、必須MOD registration exportは全arm64 subtypeに存在することを必須化。
- IPA executableのarm64 slices間でもdependencies / rpaths / CodeSignature blob presenceの整合を必須化し、どれか一つのarm64 subtypeだけがBootstrap load commandを持つような誤判定を防止。
- FAT subtype mismatch、duplicate pair、overlap、FAT64 reserved、distinct subtype valid、MOD export absent in one slice、dependency mismatchを検査するXCTestソースを追加。XCTest未実行。

## 2026-12-26 Mach-O Framework inspector XCTest再集計

- 直近のFAT Mach-O inspectorテストを9件追加。前回のtracked 20 XCTest files / 132 methodsに加算し、現行宣言数は145件。全件未実行。

## 2026-12-26 ZIPFoundation direct extraction CRC audit

- ZIPFoundation 0.9.21のFileManager.unzipItemは各entryの展開後CRC32をEntry.checksumと比較するが、Archive.extractはCRC32を返すだけで呼び出し側が比較する必要があることをソースで確認。
- IPAArchiveInspectorのInfo.plist / main executable、IPAEmbeddedFrameworkInspectorのFramework Info.plist / executable / CodeResources、IPABootstrapLoadOrderInspectorのload-order.txtで、extract戻り値とEntry.checksumを比較し、不一致を拒否するよう変更。
- Info.plist / main executable / Framework executable / load-order payloadのCRC不一致を検出するXCTestソースを追加。XCTest未実行。

## 2026-12-26 ZIP payload CRC XCTest再集計

- Info.plist / main executable / embedded Framework executable / Bootstrap load-order payload CRC検査のXCTestを4件追加。前回141件からtracked XCTest method宣言数は145件。すべて未実行。

## 2026-12-26 iPhone単体IPA取得・注入経路の再調査

- Decryptonite v0.8.44（2026-12-24）の公開Release / READMEを確認。購入済みApp StoreアプリをiPhone上で取得・復号しclean IPAを保存すると説明。iOS17+、購入Apple ID、pairing file、built-in tunnelが必要。public betaで、GitHub treeに実装ソースはなく、Apple ID / pairing data取扱いを独立監査できない。iOS27.2.1 / Minecraftで未検証。
- BuildBox v2.0.2 Release Notesは.deb / .zip tweak packからdylib / framework / bundleを注入し署名する機能を説明。v2.2.0はApple ID署名またはcertificate pair Signing Identityを追加。v2.2.1はinstall server修正だがIPA assetなし。注入・署名の実装ソースは公開treeで確認できないため、Framework bundle配置と署名結果は未検証。
- SideStore 0.7.0-alphaのProfilePortalDetailView.swiftで「Download Profile (.mobileprovision)」ボタンと共有シートを確認。0.6.4はsign-in broken、0.7.0-alphaのrelease notesは503問題修正を記載。ユーザーの現在のSideStore版は不明。
- iPhone単体の候補pipeline（Decryptonite → BuildBox .deb injection / re-sign → output IPA static inspection）をdocs/ON_DEVICE_IPA_PIPELINE.mdに整理。Minecraftへ進む前に小さなtest Host app + Frameworkで検証する。
- Decryptonite / BuildBoxはclosed-sourceのため安全性・出力形式は未検証。Apple ID password / pairing file / private keyをチャットへ共有させない。
- Actions未使用。ユーザー許可の一度だけのActions実行枠は温存。

## 2026-12-26 App ID prefix / Xbox sign-in gate

- Apple TN2319のinstallation troubleshootingを確認。更新IPAのapplication-identifier entitlementがインストール済みアプリと一致しない場合、iOSはupgradeを拒否する。App Store版MinecraftをユーザーTeam IDで再署名した場合、元アプリへの上書きは期待せず、削除・再インストールが必要となる可能性を計画に追加。
- HyniSign v1.0.0 source / README / releaseを確認。MIT、prebuilt arm64 dylibあり。Minecraft 1.26.13 / iPadOS 26.4.2でKeychain access group mismatchを修正すると説明。iOS 27.2.1 / 現行Minecraftでは未検証、App Attest / DeviceCheckは対象外。
- Minecraftのローカルワールドexport / restoreを実証するまで、App Store版Minecraftの削除を案内しない。

## 2026-12-26 Minecraftワールドデータ保全の調査

- Microsoft公式HelpはiPhone/iPadのMinecraftワールドバックアップとしてFinder経由でgamesフォルダをMacへコピー、またはiCloud backupを案内。
- Mojira MCPE-222327はApplication storage modeではワールドがファイルマネージャーから隠れ、モバイルでexport / backupできない問題を報告。FilesにminecraftWorldsが見える場合の手動コピー方法はcommunity guideにも記載されるが、全ユーザー環境で可能とは扱わない。
- App Store版Minecraftのapplication-identifier prefix不一致で上書き更新が拒否される可能性があるため、ワールド退避・復元の実証を再署名版導入の必須ゲートにした。バックアップできない場合は元アプリ削除を案内しない。

## 2026-12-26 Bootstrap / packaging consistency review

- 最新mainのPackage.swiftとBedrockBootstrap.xcodeprojを照合。SwiftPMのBedrockBootstrap productはstatic libraryであり、iOS IPAへ埋め込むdynamic Frameworkは別のXcode Framework targetで生成する構成であることを再確認。仕様書と本ログの誤解を招く表現を修正。
- C Bootstrapのconstructorが読む `BedrockIOSMods/load-order.txt` と、SwiftのIPABootstrapLoadOrderInspector / ModRuntimeLoadPlanBuilderが生成・検査する相対パスが一致することを確認。
- CFBundleCopyPrivateFrameworksURLによるapp-level Frameworks参照、load-order IDとCFBundleIdentifierの照合、32件上限、batch rollbackをソースレビュー。
- このレビューはソース読解のみ。Apple CoreFoundation branchのcompile、Xcode build、Framework load、Minecraft起動・MOD実行は未実施。

## 2026-12-26 Parallel source audit — Framework filesystem fail-closed fix

- FrameworkBundleInspectorのnested symlink走査でFileManager.enumerator生成失敗時に以前は検査を継続していたため、安全側に倒して専用エラーでfail closedするよう修正。
- 既存のnested symlink拒否テストを再確認。新しいenumerator失敗分岐のテストはFileManagerの列挙失敗を決定的に発生させるfixtureがなく、Apple環境での実行確認が必要。
- ソース更新後にGitHubから再取得し、修正内容を検証。
- SwiftPM全体のbuild/testは未実行。GitHub Actionsはユーザー許可条件に従い未使用。


## 2026-12-26 Parallel source audit — ZIP overlap validation complexity fix

- ZIPCentralDirectoryPreflightで各local record rangeを追加するたびに既存全件と比較していたため、最大50,000 entriesで二次時間になることを確認。
- overlap判定をrange収集後のsort + 隣接range比較へ変更し、O(n²)からO(n log n)へ改善。重複・部分重複の拒否条件は維持。
- 既存の重複local record拒否テストソースは確認したが、今回の更新後にSwiftテストは実行していない。GitHubから更新ファイルを再取得して差分内容を検証。
- ZIP64は引き続き未対応として明示的に拒否。Apple SDK / iOS実機検証は未実施。


## 2026-12-26 Apple DTS — iOS bundled Framework loading guidance

- Apple Developer ForumsのApple DTS回答（2026年3月・5月）を確認。Apple platformsでは一般にload-time importを推奨する一方、実行時にパスが分かる同梱コードではbundle APIが選択肢となり、C関数・データの取得にはCFBundleを使うと説明。
- iOSではstandalone .dylib ではなくFrameworkを使い、Framework bundleから内部実行ファイルを解決する必要があると明示。現行設計の「host app内Framework + CFBundle API」はこの指針と整合する。
- ただし、これはAPI選択の根拠であって、現在のBootstrap.cがiOS 27 SDKでcompileできることやMinecraft上でロードできることの証明ではない。Apple toolchain / 実機検証は引き続き未実施。
- Source: https://developer.apple.com/forums/thread/820251 （Apple DTS engineer、lines 60–90, 151–163, 256–269）


## 2026-12-26 Parallel source audit — defer Bootstrap loading out of dyld constructors

- Apple DTSはApple platformsでload-time importを一般に推奨し、実行時ロードが必要な場合も初期化処理をロード時constructorへ詰め込まずlazy initializationにする方針を説明している（上記Apple DTS source）。
- 旧Bootstrap constructorはconstructor内でload-orderを読み、CFBundleを走査してMOD Frameworkをロードしていた。dyldのimage-constructor実行中に追加のbundle executableをロードする再入性リスクを避けるため、constructorではログとmain queueへのdispatch_async_f登録だけを行い、MODロード本体をmain queue上へ延期。
- dispatch_async_fを使いBlocks依存を追加せずに延期する実装。iOS SDKでのcompile、main queue実行タイミング、Minecraft起動時のゲーム初期化との順序、MOD load callbackは未検証。ゲーム内API hookは依然未実装。
- 更新後にGitHubからBootstrap.cを再取得して変更を検証。GitHub Actions未使用。


## 2026-12-26 Parallel audit — bound Framework inspection inputs and native API feasibility

- FrameworkBundleInspectorがInfo.plistと実行ファイルをサイズ上限なしで読み込むことを確認。2 MiBのInfo.plist上限、512 MiBのFramework実行ファイル上限を追加し、属性上のサイズと読み込み後のData.count一致も検証。
- oversized plist / executableをパース・mmap前に拒否するテストを2件追加。テストソースはGitHubから再取得して確認したが、Swift XCTestは未実行。
- LeviLauncher Android docsを調査。Android native modsはPreloader SDK経由の.so、PL_REGISTER_MOD、C++ lifecycle、JavaVM等を使う。Lifecycle/dependency/event ownershipなど設計概念は参考にできるが、ELF/.so/JNI/Android ABI/game offsetsはiOSへ直接移植不可。
- iOS専用runtime設計の調査結果とgame-adapterの安全ゲートをdocs/IOS_NATIVE_MOD_RUNTIME_DESIGN.mdに記録。
- Apple DTSはbundled C codeのruntime importにCFBundleを推奨する場合があると説明。現在のCFBundle案は妥当な候補だが、iOS SDK build / test host / Minecraft runtimeは未検証。
- Sources: https://levimc.org/LeviLamina/developer_guides/android/api/mod/ ; https://levimc.org/LeviLamina/concepts/events_and_hooks/ ; https://levimc.org/LeviLamina/developer_guides/how_to_guides/hook_guide/ ; https://developer.apple.com/forums/thread/820251


## 2026-12-26 Parallel audit — serialize Bootstrap registry on main thread

- Bootstrapの公開registry関数が任意threadから呼び出せ、g_records / g_record_count / callback stateにmutexなしでアクセスしていたためdata raceの可能性を確認。
- Load / DisableAll / LoadedCountにprocess main-thread gate（pthread_main_np）を追加し、ヘッダーにmain-thread-only contractを明記。起動時loadはmain queueへdispatchするため現行startup経路と整合。
- iOS SDKでpthread_main_npのavailability・C compile・実機thread behaviorは未検証。非main threadのLoadedCountは0を返し、DisableAllはno-op、Loadはinvalid argumentを返す。


## 2026-12-26 Parallel research — Minecraft build fingerprint baseline

- Japanese App Store listing currently reports Minecraft 26.71 (2026-12-15). This is only the store-facing version label; target iPhone's installed app build and executable UUID/hash remain unknown.
- Reviewed the public BedrockOnMacOS iOS-backend report: it documents a Minecraft iOS 1.26.62 binary hosted on macOS via Mac Catalyst, not a native iPhone loader. Treat as reverse-engineering context only, not an iOS runtime proof or reusable implementation.
- Updated IOS_NATIVE_MOD_RUNTIME_DESIGN.md to require per-installed-IPA executable UUID/hash and build fingerprint before version-specific hooks.
- Sources: https://apps.apple.com/jp/app/minecraft-%E3%82%AF%E3%83%A9%E3%83%95%E3%83%88-%E5%BB%BA%E7%AF%89-%E3%82%B5%E3%83%90%E3%82%A4%E3%83%90%E3%83%AB/id479516143 ; https://github.com/multision/BedrockOnMacOS/blob/main/docs/ios-backend-phase1.md


## 2026-12-26 Parallel research — iPhone-only IPA tooling safety gate

- Decryptonite latest release metadata: v0.8.44 published 2026-12-24, asset SHA-256 74d037f5e83799083473fe8fe19abb2e18d9c5ca73600258c1b47154cbaaa0f5. Public repo contains only README.md and version.json; app implementation is closed-source. README requires purchased-app Apple ID, pairing file, and tunnel. No credential entry or install recommended pending binary/privacy review.
- BuildBox latest release v2.2.1 (2026-12-25) has no IPA asset; latest IPA asset is v2.2.0 (2026-12-18), SHA-256 8568902e63dd66f2a5fd905c31f7f1df0c605b4545829a76ebd9aeea956c68c8. Public repo tree contains README/docs/assets/version metadata, not implementation source. Release notes claim IPA injection/signing but not independently verified.
- BuildBox v2.2.0 release notes state Backup & Restore includes certificate, provisioning profile, and password. Treat exported backup as private signing material; do not upload/share it.
- Updated IOS_NATIVE_MOD_RUNTIME_DESIGN.md with current versions, hashes, audit limits, and safety gates. No IPA modified/signed/installed; no credentials requested; GitHub Actions unused.


## 2026-12-26 API availability check — pthread_main_np

- Apple open-source libpthread header declares pthread_main_np with availability macOS 10.4 / iOS 2.0, so the chosen main-thread guard is available on the project's iOS deployment target 15.0.
- This confirms API declaration/availability only; it does not replace compiling Bootstrap.c against the actual iOS 27 SDK.
- Source: https://github.com/apple-oss-distributions/libpthread/blob/main/include/pthread/pthread.h


## 2026-12-26 Parallel source audit — Bootstrap reentrancy and Mach-O build UUID

- `pthread_main_np()`の戻り値を`== 1`で厳密判定し、`-1`など不確かな状態を拒否。複数MOD batch APIも共有registry snapshotを読む前にmain-thread gateを通す。
- MOD lifecycle callbackからregistry mutation APIを再入呼び出しすると、main thread上でもrecord slot / rollback stateを壊し得るため、registry mutation guardを追加。単体load / batch load / disableの各transaction中は再入mutationを拒否し、batchは内部load関数を直接呼ぶ。
- Mach-O Framework / main executable inspectorがarm64 sliceごとの`LC_UUID`を抽出するよう追加。欠落はnilとして保持し、UUID commandのサイズ不正・重複を拒否。UUIDはbuild identityであり、署名検証・hook互換性の証明ではない。
- 合成Mach-O fixtureへ`LC_UUID`を追加し、Framework / executable UUID読み取りと不正command拒否のXCTest sourceを追加。全テスト未実行。Swift 6.2.1 Linuxは利用可能だが、GitHub上の実プロジェクトを取得・依存解決してビルドしたわけではない。
- C Bootstrapは引き続きApple SDK未コンパイル。ゲームスレッドがprocess main threadと同一かも未確認。GitHub Actions未使用。

Sources: https://developer.apple.com/documentation/technotes/tn3178-checking-for-and-resolving-build-uuid-problems ; https://github.com/apple/darwin-xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h


## 2026-12-26 XCTest source inventory after UUID coverage

- Current tracked tree contains 20 XCTest Swift source files. Based on the previously audited 145 test-method declarations plus the four new Mach-O UUID / slice-identity tests, the source inventory was 149 test-method declarations before the ZIP symlink test was added.
- This is a source inventory only. None of the 149 tests has been executed at that point; no pass/fail result is implied.


## 2026-12-26 Parallel source audit — thread-safe MOD data directory API

- `get_mod_data_directory`は呼び出しごとにstatic path bufferへsnprintfしており、MODがworker threadから同時呼び出しするとC data raceになり得るため、`pthread_once`による一回限りの初期化へ変更。
- directory作成・lstat検査は一度だけ行い、成功時のhost-owned path bufferはprocess lifetime中不変。初期化に失敗した場合はNULLを返し、以後もfail closed。
- C source only。Apple SDK compile / ThreadSanitizer / iOS runtime testは未実施。


## 2026-12-26 Parallel source audit — per-MOD data directory isolation

- `BIModHostAPI.get_mod_data_directory`をMOD instance引数付きに変更し、`Documents/BedrockIOSMods/<mod_id>`の個別ディレクトリを0700で作成・検査する方式へ変更。異なるMOD間で同じデータディレクトリを共有しない。
- root初期化は`pthread_once`、MOD ID / path cacheは`pthread_mutex`で保護。返却pathはhost-ownedでfree禁止とheaderに記載。
- callback signature変更は既存0.1 draftと非互換のためABI majorを1へ更新し、1.0 draftとして明示。公開・配布済みMODは存在せず、ABIは依然ドラフト。
- C source only。Apple SDK compile、ThreadSanitizer、iOS runtime testは未実施。

- 追加監査: per-MOD data directoryはroot / childの両方でsymlinkでないdirectoryかつgroup/other permission bitsが0であることを検査。既存ディレクトリの権限が広い場合はfail closed。

- Mach-O slice identity now includes raw CPU subtype alongside UUID for both main executable and Frameworks; thin and FAT fixture tests cover extraction and subtype ordering. These tests remain unexecuted.


## 2026-12-26 Follow-up audit — ZIP input and bounded MOD path cache

- `ZIPCentralDirectoryPreflight` rejects symbolic-link archive URLs and compares mapped `Data.count` against the pre-read file size to detect size changes during the read. Added an XCTest source case for symlink rejection.
- `ModArchiveInstaller` now copies the selected archive into a uniquely named app-private temporary snapshot, enforces the compressed-size limit before copying, preflights the snapshot, marks it read-only, and uses that same snapshot for ZIPFoundation enumeration and extraction. This closes the previous preflight/open/unzip replacement window; it does not authenticate the publisher or prove the identity of the original picker URL during the copy.
- Added an XCTest source case confirming an invalid archive is rejected, the private snapshot is cleaned up, and no installation destination is created.
- Per-MOD data path cache is now indexed directly by the loader's stable MOD slot rather than linearly searching 32 entries. This makes lookup O(1) and prevents failed MOD load attempts with unique IDs from consuming all cache slots. Root directory still uses `pthread_once`; slot cache still uses `pthread_mutex`.
- Current test-source inventory: 151 test method declarations across 20 XCTest files (150 previous declarations plus the archive snapshot cleanup test). No XCTest has been executed; this is not a passing test count.
- C Bootstrap remains uncompiled against Apple SDK. No IPA injection/signing, no device runtime test, no GitHub Actions.


## 2026-12-27 ModMenu activation-order integration (source-only)

- ModMenu selection now validates the full manifest catalog and resolves root selections through `ModDependencyResolver` before writing the runtime order.
- Required dependencies are automatically included dependency-first; every resolved ID must correspond to a Framework embedded in the current IPA, and the Bootstrap 32-MOD limit is enforced before persistence.
- `activation.json` retains the user's root selections. A separate `Library/Application Support/BedrockIOSMods/activation-order.txt` is atomically written for the native C Bootstrap.
- The controller rejects attempts to disable a MOD that remains required by another selected MOD. `loadEffectiveSelection()` exposes root MODs plus required dependencies for initial switch state.
- The C Bootstrap now prefers the user activation-order file, opens it with `O_NOFOLLOW`, checks it is a regular file and at most 8 KiB, then applies existing ID / duplicate / 32-entry / unique embedded Framework checks. A missing user file falls back to the signed IPA load-order; an empty user file intentionally disables all MODs; a present invalid file fails closed without falling back.
- Added XCTest source for dependency-first output, required dependency protection, empty selection semantics, non-embedded dependencies and controller handler persistence.
- GitHub source files were re-fetched after updates. **No Swift test, iOS SDK compile, Xcode build, signing, IPA packaging or device runtime test has been run for this change.**

- Added `ModActivationOrderCodec` as the shared bounded Swift format implementation with round-trip, empty selection, CRLF, duplicate, NUL, invalid UTF-8, 32-entry and 8 KiB tests. Bootstrap's C parser was changed from `fgets/strlen` to a bounded `fread` buffer so embedded NUL bytes cannot truncate a valid-looking MOD ID line.


## 2026-12-27 Local isolated activation-flow checks

- Swift 6.2.1 / Linuxで ModActivationOrderCodec のisolated compile + runtime harnessを実施。dependency-first round-trip、empty selection、CRLF、embedded NUL、invalid UTF-8、duplicate ID、33件、8 KiB超過の各ケースを確認。
- Foundationベースのactivation workflow logicをisolated compile + runtime harnessで確認。dependency-first resolution、必須依存OFF拒否、未同梱dependency拒否、empty order、0600 config file、activation-order / JSON symlink rejectionを確認。
- CRLF fixtureでSwiftのCharacter splitがCRLFを1 grapheme clusterとして扱い、LF分割が成立しない不具合を検出。"\r\n" を "\n" に正規化してから分割する修正をGitHubへ反映し、再実行でPASS。
- **これはisolated harnessであり、SwiftPM全体のXCTest、Apple SDK / SwiftUI build、Xcode framework build、C Bootstrap compile、IPA signing、iPhone runtimeを通したものではない。**
