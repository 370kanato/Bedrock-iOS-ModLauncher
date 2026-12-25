# iOS Minecraft URLディープリンク検証計画

最終更新: 2026-12-25

## 目的

独立ランチャーアプリからMinecraftへURLを渡せるかを実機で確認する。これは起動・画面遷移の検証であり、ネイティブMODロードの検証ではない。

## 公式資料で確認できること

MicrosoftのMinecraft Creator公式資料は minecraft:// URIハンドラーを記載し、例として minecraft://openServersTab とサーバー接続用ハンドラーを説明している。資料自身が内部機能向けで、将来変更される可能性がある旨を示している。

参照: https://learn.microsoft.com/en-us/minecraft/creator/reference/content/deep-links

## 手動テスト

### 準備

- iPhone上に正規のMinecraft Bedrock iOSアプリがインストールされていること
- Minecraftを一度手動起動し、初期セットアップを済ませる
- ランチャーの最小テストアプリを用意する（まだ未作成）
- 端末のiOSバージョン、Minecraftバージョン、SideStoreバージョンを記録する

### テストA: URLを開く

テストURL:

minecraft://openServersTab

Swiftでの最小呼び出し例:

```swift
import UIKit

func openMinecraftServersTab() {
    guard let url = URL(string: "minecraft://openServersTab") else {
        return
    }

    UIApplication.shared.open(url, options: [:]) { accepted in
        print("URL accepted by system: \\(accepted)")
    }
}
```

このコードはURLをOSへ渡すだけ。Minecraft側の画面遷移やロード完了を保証しない。

### 記録する結果

| 項目 | 記録 |
|---|---|
| iOSバージョン | 実機の値 |
| Minecraftバージョン | アプリ内表示 |
| SideStore経由の導入 | Yes / No |
| UIApplication.open completion | true / false |
| Minecraftが前面に出た | Yes / No |
| サーバータブが開いた | Yes / No |
| エラー・確認ダイアログ | 文言を記録 |
| 再試行結果 | 同じ条件で再現するか |

### テストB: Minecraft未インストール時

Minecraftを削除する必要はない。別のテスト端末またはテスト用環境がある場合に限り確認する。未インストール時の挙動を推測で決めない。

### テストC: アプリがバックグラウンド／終了状態

- Minecraftをバックグラウンドにした状態
- Minecraftをアプリスイッチャーから終了した状態
- それぞれでURLを開いた結果を別々に記録する

## 合格条件

- URLを開く処理がクラッシュしない
- 実機でMinecraftへ遷移する
- サーバータブが開くか、少なくとも公式ハンドラーの挙動を再現可能に記録できる

合格しても「ネイティブMODをロードできる」とは判定しない。

## 現在の状態

未実施。ソースコード例と手順を記録した段階で、iPhone実機での成功は確認していない。
