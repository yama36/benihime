# MacBook 向けの配布

## ビルド元の Mac で作成

1. `resources/Info.plist` の `CFBundleShortVersionString` を数字 3 組の新しいバージョンにし、`CFBundleVersion` を増やします。README、ローカルガイド、リリースノートも更新します。
2. `./scripts/build-update.sh` を実行します。テスト後、配布用の pkg を作り、製品 ID、バージョン、pkg 全体をまとめて署名し、アプリと同じ検証処理で確認します。
3. 作業ブランチの変更とテスト結果を確認してコミットし、公開リポジトリ `yama36/benihime` へ通常の push を行います。リリースの対象コミットがリモートと一致することを確認してください。

## 鍵と権限

更新署名にはビルド元の Mac のキーチェーンに保管した Ed25519 署名鍵を使います。公開鍵は `resources/UpdatePublicKey` にあります。秘密鍵は Git、アプリ、配布アーカイブに含めません。通常のソースビルド、テスト、インストール、更新ファイルの検証に秘密鍵は不要です。

署名は benihime 自身がファイルを検証するためのものです。Apple の Developer ID による配布署名や公証はありません。署名鍵を失った場合は既存アプリの鍵を自動交換できません。新しい公開鍵を載せた pkg の入手元を確認してから、手動で移行します。

## 公開リリース

タグは `benihime-vX.Y.Z` を使います。旧 Capsomnia のローカルタグは送信しません。配布先とコミットを確認し、[GitHub Releases](https://github.com/yama36/benihime/releases) の通常リリースに次の 2 ファイルを付け、最新リリースに指定します。

| ファイル名 | 用途 |
| --- | --- |
| `benihime-X.Y.Z-MacBook.pkg` | 初回導入、1.2.1 以前からの移行。macOS の標準インストーラで開きます。 |
| `benihime.benihimeupdate` | 1.3.0 以降のアプリ内更新。ファイル名を固定して最新リリースから取得します。 |

配布後に次の 2 つを実行し、ローカルとリモートの更新ファイルが同じ版であることを確認します。どちらもインストーラを起動せず、電源やキーボードの設定を変更しません。

```sh
dist/benihime.app/Contents/MacOS/benihime --verify-update dist/benihime.benihimeupdate
dist/benihime.app/Contents/MacOS/benihime --check-update
```

1.5.0 からはログイン不要の GitHub API を使います。[最新の正式版](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)と[更新ファイル](https://docs.github.com/en/rest/releases/assets#get-a-release-asset)の版番号が一致する必要があります。更新処理はキーチェーンや GitHub CLI の認証情報を使いません。配布物に秘密鍵やトークンを入れないでください。

通常の確認では同じ版や旧版をダウンロードしません。`--check-update` は同じ版でも取得して署名を検証します。旧版でも `--verify-update` を実行し、更新署名との互換性を確認します。リリースに添付した両ファイルを認証なしで取得し、ローカルの配布物と一致することを確認します。
