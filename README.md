# Bedrock-iOS-ModLauncher

iPhone上でMinecraft Bedrock Edition向けのMODを管理・導入することを目指す、iOS専用ランチャープロジェクトです。

> **開発状況：企画・設計段階**
> iOSではアプリ間のサンドボックス分離があり、通常のアプリがMinecraft本体のプロセスへコードを注入したり、任意の内部ファイルを書き換えたりすることはできません。ネイティブMODの実行可否は未検証であり、実現を保証しません。

## 目標

- iPhoneだけでも設計・ソース編集を始められる開発体制
- MODパッケージの管理、一覧表示、導入補助
- 将来的な独自MOD API / SDKの設計
- iOSで許可される範囲を守ったMinecraft連携方法の調査
- GitHub Actionsに依存しないソース管理

## 現在の方針

1. まず仕様と画面構成を決める
2. iPhoneのSafariで編集できるWebベースの試作を作る
3. Minecraft公式のアドオン機能など、サポートされた連携方法を調査する
4. ネイティブiOSアプリ化が必要になった段階で、ビルド手段を検討する

## ドキュメント

- [開発ロードマップ](docs/ROADMAP.md)
- [iOSの技術的制約](docs/IOS_LIMITATIONS.md)
- [MODパッケージ仕様案](docs/MOD_FORMAT.md)

## 開発環境

現在はiPhoneのみで開始し、GitHubをソース保管場所として利用します。GitHub Actionsは当面使用しません。

## ライセンス

未設定。ライセンスを決めるまでは、第三者による再利用・再配布条件を明示しません。
