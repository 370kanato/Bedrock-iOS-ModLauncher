# Microsoft公式Minecraft Bedrock拡張モデルの調査

最終更新: 2026-12-25

## 調査結果

Microsoft Creator公式ドキュメントで公開されているBedrockのクリエイター向け拡張モデルとして、Behavior Pack / Resource PackとJavaScriptベースのScripting APIが説明されている。Script APIはゲーム内イベント、エンティティ、ブロック、アイテム等を操作するための公開拡張モデル。

参照:
- Scripting introduction: https://learn.microsoft.com/ja-jp/minecraft/creator/documents/scripting/introduction?view=minecraft-bedrock-stable
- Add-On workflow: https://learn.microsoft.com/minecraft/creator/documents/addondevelopmentworkflow?view=minecraft-bedrock-stable
- Deep Link handlers: https://learn.microsoft.com/ja-jp/minecraft/creator/reference/content/deep-links?view=minecraft-bedrock-stable

## ネイティブMODとの違い

このプロジェクトでいうネイティブMODは、C/C++等のネイティブコードがMinecraftのゲームプロセス内で実行されるもの。公式Script APIやBehavior Pack / Resource Packはこの意味でのネイティブMODではない。

従って、公式CreatorドキュメントのScript APIを使うことは本プロジェクトの最終目標を満たさない。ここでは「Microsoftが公開している公式拡張APIの範囲」を確認するために記録している。

## 現時点の結論

確認したMicrosoft Creator公式資料では、iOS版Minecraftへ第三者C/C++ Frameworkをロードする公式ローダー契約やネイティブMOD ABIは確認できていない。これは全ての非公開実装の不存在を証明するものではないが、公開・サポートされた実装ルートとして扱える資料は見つかっていない。

Minecraft deep linkはアプリ内画面や機能へのURI遷移であり、ネイティブコードをロードする機能ではない。Microsoft自身が内部機能向けで変更され得ると注意している。

## 開発判断

- Add-On / Script APIをネイティブMODの代用品として実装しない。
- 公式にサポートされたネイティブローダー契約が将来見つかった場合は、一次資料に基づいて再評価する。
- それまでは署名済みホストFramework方式の成立条件を別トラックで調査する。
