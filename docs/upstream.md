# Capsomnia からの変更点

基点は [fuji-mak/Capsomnia の b662135](https://github.com/fuji-mak/Capsomnia/tree/b662135c68794aa40bb3f6d4d5e86fac7104a986) です。上流のコミット履歴と MIT の著作権表示を保持しています。

| 領域 | 上流の構成 | benihime での変更 |
| --- | --- | --- |
| アプリ | Capsomnia、Caps Lock の物理状態と設定ウィンドウ | [専用キーとランプ](../Sources/benihime/CapsLockLink.swift)と画面右上の[「紅」メニュー](../Sources/benihime/AppDelegate.swift)の両方で同じ状態を変更。初回 ON、以後は保存した選択を優先。 |
| 電源 | Caps Lock とタイマーに合わせた切り替え | [PowerSession](../Sources/BenihimeCore/PowerSession.swift)で読み直しと復旧を管理。既存の外部設定は引き継ぎません。 |
| コマンド実行 | CommandRunner、MacStateCore | コマンド実行、画面の消灯防止、蓋の読み取り、電源状態の解析を [BenihimeCore](../Sources/BenihimeCore) に移動。ベンダー依存を外し、必要な処理のみ残しました。蓋の読み取りと電源状態の解析の元は [MacReady](https://github.com/fuji-mak/MacReady) 0.1.1 の MIT コードです。 |
| 画面 | 消灯防止オプションと内蔵画面の輝度制御 | [非公開 API の呼び出し](../Sources/BenihimeDisplay/BenihimeDisplay.m)と[画面の状態管理](../Sources/BenihimeCore/DisplaySession.swift)を追加。仮想画面を保持し、内蔵画面のみならミラーリングを試みます。蓋を閉じると[内蔵画面だけを無効化](../Sources/BenihimeCore/MacPanelDriver.swift)します。無効化できない場合は[輝度の保存・消灯・復旧](../Sources/BenihimeCore/PanelSession.swift)を行います。 |
| 特権 | Swift ヘルパーで電源、強制消灯、Caps Lock インジケータなど6操作 | [C ヘルパー](../Sources/BenihimeHelper/main.c)で on / off のみ許可。固定環境の execve、UID とダイジェスト付き sudoers、既存ファイルの所有権確認と構文検査を追加。 |
| 配布 | 公式パッケージ、自動更新、CLI とスキルのダウンロード、Web サイトと公開 CI | [個人用パッケージ](../scripts/build-pkg.sh)と[ソース](../scripts/install.sh)から導入可能。「紅」の[更新機能](../Sources/benihime/AppUpdater.swift)で非公開リリースの[署名を検証](../Sources/BenihimeCore/Update.swift)してからインストーラを開く。 |
| 入力と接続 | キーボード監視、入力フィルター、ホットスポット維持、蓋を開けた際のロックなど | [内蔵 Caps Lock の押下検知](../Sources/benihime/CapsLockInput.swift)と[大文字化を抑えるフィルタ](../Sources/benihime/CapsLockFilter.swift)、[内蔵 LED の出力](../Sources/benihime/CapsLockLamp.swift)を使用。入力文字の収集、接続維持、画面のロックや解除は行いません。 |
| 実機確認 | 上流の CLI・設定・Web 向けテスト | [ローカル HTML](index.html)と[LidCheck](../Sources/BenihimeCore/LidCheck.swift)で蓋・画面・ブラウザ操作の時刻を照合。電源・画面・導入の回帰テストを追加。 |

## 仮想画面の選択

調査した本家の「Computer Use」設定は画面のアイドル消灯を抑えます。独立した表示先を追加するため、[Chromium の例](https://chromium.googlesource.com/chromium/src/+/HEAD/ui/display/mac/test/virtual_display_util_mac.mm)で使用されている CGVirtualDisplay を採用しました。BetterDisplay などの追加インストールは不要です。一般のウィンドウだけでは内蔵パネルが切断された後の表示先になりません。

仮想画面の生成部分だけを Objective-C に分離し、クラスとメソッドの型を実行時に確認します。画面の状態判定とミラーリングには [Quartz Display Services](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/QuartzDisplayServicesConceptual/Articles/Overview.html) を使います。仮想画面のオブジェクトを保持し、OFF で解放します。macOS による画面の再配置や、操作ツール側でのディスプレイ選択の変更はあり得ます。

## 内蔵画面の扱い

[Apple の画面判定](https://developer.apple.com/documentation/coregraphics/cgdisplayisbuiltin%28_%3A%29)を使い、蓋を閉じて内蔵画面が一覧から消えた場合は仮想画面の動作だけを確認します。内蔵画面が表示中なら、[SkyLight を利用する実装例](https://github.com/yutianqi/ClamOpen)と同様に画面単位の無効化を試します。表示構成の変更はアプリの実行中に限定します。[ミラー元の判定](https://developer.apple.com/documentation/coregraphics/cgdisplaymirrorsdisplay%28_%3A%29)で仮想画面が元だと確認できたときだけ、[内蔵画面をミラーから外して](https://developer.apple.com/documentation/coregraphics/cgconfiguredisplaymirrorofdisplay%28_%3A_%3A_%3A%29)同じ処理内で無効にします。外部画面があるときは画面構成を変えません。

輝度調整には上流の ClosedLidDisplayDimming と同じ DisplayServices を使い、変更前の値の保存、変更後の読み直し、異常終了後の再試行を追加しました。操作対象のディスプレイ ID はプロセスをまたいで保存しません。特権ヘルパーと sudoers には画面操作を追加していません。

## 省電力と自動 OFF

- 仮想画面は 1280 × 800 の等倍で作成し、30 Hz、次に 60 Hz を試します。macOS が報告するモードはメニューで確認できます。
- [PowerMonitor](../Sources/BenihimeCore/PowerMonitor.swift) で蓋と電源の通知を受け、[EnergyPolicy](../Sources/BenihimeCore/EnergyPolicy.swift) で macOS の熱状態とバッテリー残量を判定します。通常の確認にはレジストリと低頻度の pmset を併用します。
- [設定画面](../Sources/benihime/AutoOffView.swift)から有効・無効としきい値を保存できます。自動停止時には OFF と理由を先に保存します。手動の持ち運び操作と閉じた状態での自動停止時は、設定の解除を確認し、ログイン中のユーザー権限でスリープを要求します。特権ヘルパーと sudoers の範囲は従来どおりです。

## 専用キーと更新

- Capsomnia の CapsLockControl と DedicatedCapsLockMode を基に、ロック状態の読み書きと Caps Lock 修飾フラグの除去を実装しました。アクセシビリティの許可後に有効になります。入力内容を取得せず、キーコードの参照は修飾キーが変化したイベントに限定します。
- 既に HID へのアクセスが許可され、内蔵キーボードに Caps Lock の LED 出力が見つかる場合は [IOHIDDeviceSetValue](https://developer.apple.com/documentation/iokit/1588651-iohiddevicesetvalue) でランプを制御します。使えない場合は [IOHIDSetModifierLockState](https://developer.apple.com/documentation/iokit/1555420-iohidsetmodifierlockstate) でランプを連動させます。macOS の入力ソース、キー割り当て、カーソルの表示設定は変更しません。
- [配布手順](releases/README.md)にはビルド、署名、非公開の更新ファイルの確認方法を記載しています。

## 本家の変更を取り込むとき

```sh
git diff --stat b662135c68794aa40bb3f6d4d5e86fac7104a986 HEAD
git fetch https://github.com/fuji-mak/Capsomnia.git main
git log --oneline b662135c68794aa40bb3f6d4d5e86fac7104a986..FETCH_HEAD
```

上流の自動アップデートと配布ワークフローは無効です。取り込む変更を選び、電源の復旧、画面構成、許可するコマンドの数、バンドル ID とインストール先を確認します。最後に `./scripts/test.sh` と MacBook 実機のテストを行います。
