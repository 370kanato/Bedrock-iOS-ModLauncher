# SideStoreの役割とMinecraft IPA方式の成立条件

最終更新: 2026-12-25

## 結論

SideStoreはIPAを端末へ導入し、Apple IDの開発用証明書で再署名するサイドロード手段。SideStore自体がMinecraftへMODローダーを注入したり、ゲーム本体を改造したりする機能を提供するわけではない。

従って「SideStoreが使える」ことは、完成した改変済みIPAを導入する選択肢には関係するが、改変済みIPAを作成できることや、Minecraft内でMODをロードできることの証明にはならない。

## SideStore公式資料から確認できる範囲

SideStore FAQは、SideStoreがアプリを個人のdevelopment certificateで再署名し、iOSへインストールすると説明している。またIPAをSideStoreへ取り込んで再インストールする運用も記載している。

- https://docs.sidestore.io/docs/faq
- https://docs.sidestore.io/docs/installation/install

この資料から言えるのはサイドロードと再署名。次の作業はSideStoreの役割として確認できない。

- Minecraft実行ファイルへのローダー注入
- 任意Frameworkの追加・リンク設定
- ゲームの暗号化や保護の解除
- ゲーム内関数や内部ABIの解析
- MODの実行時ロード経路の生成

## IPA同梱Framework方式（B1）の必要条件

1. ユーザーが正当に利用できるMinecraftアプリの入力パッケージを用意できる。
2. ローダーがMinecraftプロセス内で起動するように、ホスト実行ファイルまたは起動時ロード構成を変更できる。
3. ローダーと各MOD Frameworkがアプリバンドル内の正しい場所に配置される。
4. ネストされた実行コードが正しい順序で署名され、最終アプリの署名・provisioningと整合する。
5. SideStoreで最終IPAを再署名・インストールできる。
6. 実機でMinecraftが起動し、ローダーと最小MODのロードが確認できる。

AppleのiOSコード署名モデルでは、ロード対象のFrameworkはアプリに埋め込まれ、メイン実行ファイルとTeam IDが一致する必要がある。iOSではlibrary validationが常時有効とAppleの資料に記載されている。

参照:
- https://support.apple.com/guide/security/sec7c917bf14/web
- https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Procedures/Procedures.html

## 重大な未解決点

- App Storeから入手したMinecraftのIPAを、正当な方法で改変可能な状態にできるか。
- Minecraftの実行ファイルへローダー起動点を追加する現実的な方法があるか。
- iOS 27.2.1で再署名済みのMinecraftが正常起動するか。
- SideStoreが当該の複雑なネストFramework構成を再署名できるか。
- Minecraftの利用条件と配布条件に適合する開発・利用方法を確保できるか。

これらは未確認。暗号化・DRM・購入アプリ保護の回避手順を前提にしない。正規の開発・検証経路が確立しない限り、B1を実装可能と扱わない。

## 今回の判断

- SideStore: IPA導入・再署名の手段として利用候補。
- IPA改変: SideStoreとは別工程であり、現在その安全・適法・再現可能な工程を確認できていない。
- Minecraft内ローダー: 未実装。
- ネイティブMOD実行: 未達成。


## JITについて

SideStore FAQは一部のiOSバージョンでJIT有効化の方法を説明しているが、JIT有効化は別アプリのMinecraftプロセスへコードを注入したり、署名検証を回避したりする権限を与えるものではない。本プロジェクトではJIT対応をネイティブMODロード経路として数えない。
