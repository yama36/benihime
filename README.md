# benihime

MacBook Air の蓋を閉じている間も、AI エージェントやブラウザを使うための macOS メニューバーアプリです。[Capsomnia](https://github.com/fuji-mak/Capsomnia) をベースにしています。

初回の起動で **スリープ防止と仮想画面が ON** になります。蓋を閉じると内蔵画面だけを消灯し、ブラウザを表示する仮想画面を維持します。蓋を開けると内蔵画面を戻します。Caps Lock には連動しません。次回からはメニューで選んだ状態を引き継ぎます。

**リュックやケースに入れる前に必ず OFF にし、スリープできることを確認してください。** 蓋を閉じていても発熱し、バッテリーを消費します。通気のよい硬い机の上で使い、熱くなったら停止してください。長時間使う場合は安定した電源を用意してください。[Apple の温度管理ガイド](https://support.apple.com/ja-jp/102336) も参照してください。

## MacBook にインストール

想定環境は Apple シリコンの MacBook Air、macOS 14 以降、Swift 6 以降を含む Xcode または Command Line Tools です。管理者認証が必要です。Git で取得する場合は非公開リポジトリを読める GitHub アカウントを使います。内蔵バッテリーが見つからない Mac には導入しません。

作業を保存し、蓋を開けて Capsomnia などのスリープ制御アプリを終了します。MacBook のターミナルで実行してください。

```sh
mkdir -p ~/dev && cd ~/dev &&
git clone https://github.com/yama36/benihime.git &&
cd benihime &&
./scripts/install.sh
```

GitHub CLI で認証済みなら、取得には `gh repo clone yama36/benihime` も使えます。開発ツールがない場合は先に `xcode-select --install` を実行してください。

ソース ZIP を MacBook に移した場合は、展開した `benihime` フォルダで `./scripts/install.sh` を実行します。ZIP からの導入には GitHub への接続は不要です。更新時は新しい ZIP を展開して再実行します。

インストーラは一般ユーザーで実行します。ビルドと署名の検証後に、導入先と実際の sudoers ルールを表示します。内容を確認してターミナルで管理者認証を行います。アプリは自動的に起動します。署名はローカルのアドホック署名です。Apple による公証は受けていません。

### メニューバーでの操作

| 表示・項目 | 動作 |
| --- | --- |
| 太陽 | スリープ防止が ON。蓋を閉じる前に「仮想画面　ミラーリング中」も確認します。 |
| 月 | OFF。仮想画面を解放し、benihime が無効にしたスリープ設定を戻します。 |
| 三点 | 電源設定や仮想画面を確認中です。 |
| 警告 | メニューを開いて電源と画面のどちらに問題があるか確認し、「状態を再確認」を選びます。 |
| 仮想画面を維持し、閉じたら内蔵画面を消す | 初回 ON。ターミナルの処理だけを続ける場合はチェックを外せます。 |
| スリープを戻して終了 | 現在のスリープ防止を解除して終了します。次回起動後も OFF にしたい場合は先にメニューで OFF にしてください。 |

設定変更のたびに `pmset -g` を読み直し、通常は10秒ごとに再確認します。初回など [SleepDisabled の行がない場合](https://slack.green/en/blog/pmset-disablesleep) は I/O Registry の同名の値も確認します。ON の間に設定が変わると再適用します。**強制終了すると macOS 全体のスリープ無効設定が残る場合があります。** [手動復旧](#手動復旧) の手順を使ってください。

## 蓋を閉じたときの内蔵画面

スリープ防止と仮想画面が ON の間は、約1秒ごとに蓋と画面の状態を確認します。内蔵画面の操作は一般ユーザーの権限で行い、外部モニターや仮想画面の輝度には触れません。全画面の一括消灯も行いません。

| メニューの表示 | 閉じている間の動作 |
| --- | --- |
| macOS が休止中 | [オンラインの内蔵画面がない場合](https://developer.apple.com/documentation/coregraphics/cgdisplayisbuiltin%28_%3A%29)や、すでに休止しているときは macOS に任せます。 |
| 無効 | 仮想画面が描画中で内蔵画面だけがそのミラーなら、内蔵画面をアプリの実行中だけ無効にします。 |
| 輝度 0 | 無効化できない場合や外部モニターがある場合は、内蔵画面の元の輝度を保存し、0 に設定して読み直します。輝度 0 でも液晶パネルの電源断までは保証できません。 |
| 消灯を確認できません | macOS が操作を受け付けない場合などに表示します。仮想画面は維持し、消灯の確認を再試行します。 |

蓋を開けたとき、仮想画面の停止時、OFF、終了時には内蔵画面を復旧します。蓋センサーや仮想画面の描画を確認できない場合も復旧を優先します。輝度を変更した場合は元の値を読み戻せるまで復旧用の記録を残し、異常終了した場合は次回起動時にも使います。元の輝度を取得できない場合は輝度を変更しません。

## Air 実機での動作確認

閉じた状態の動作は MacBook、OS、操作ツールの組み合わせに依存します。Mac mini でのビルドや模擬テストだけでは確認できません。重要な作業を任せる前に、実際に使う MacBook と通信回線で次の手順を試してください。

1. 外部モニターを外し、MacBook にログインします。電源と仮想画面が ON で、ミラーリングが確認できるまで待ちます。遠隔操作ツールが開いた状態で動くことを確かめます。
2. Codex などに、途中経過や時刻が残る短い作業を依頼します。benihime のメニューから **「蓋を閉じるテストを開始…」** を選び、開いたブラウザのテスト画面を手前に置きます。
3. 机の上で蓋を閉じて10秒待ち、別の端末から Computer Use などに「benihime の『操作を記録』を押して、表示された時刻を教えて」と依頼します。描画と入力を確かめるため、ブラウザ画面を使って操作します。
4. 閉じてから45秒以上、5分以内に蓋を開けます。元の明るさとミラーリングに戻ることを確認します。最大10秒ほどで Finder に表示される `lid-check.json` を先ほどのタブの照合欄にドロップします。**ページの再読み込みはしないでください。** 消灯方法と開いた後の復旧結果が表示されます。 エージェント側にも、閉じていた時間帯の進捗があるか確認します。
5. メニューから OFF にして、仮想画面が消えることと `pmset -g | grep SleepDisabled` が `0` になることを確認します。ほかのアプリのスリープ防止を解除した状態で、通常どおり蓋を閉じてスリープするか確認します。

テストは蓋の状態、確認済みの電源設定、仮想画面と内蔵画面の状態を約1秒ごとに記録します。閉じた区間が30秒以上あり、記録やブラウザの描画に3秒以上の空白がなく、切り替え直後の3秒を除いて電源・仮想画面・内蔵画面の消灯を確認でき、区間内にボタン操作があり、開いた後に復旧を確認できた場合に合格と表示します。画面の状態は macOS からの読み取りで、光量や消費電力の実測は行いません。電源設定はテスト中は約2秒ごとに読み直します。判定はその試行に限られ、操作した人や AI の識別は行いません。

ブラウザ側の記録はタブのメモリにだけ保持します。アプリ側は最後の1回の記録をローカルに保存します。画面の内容やキー入力は記録しません。

## 仮想画面の仕組みと制約

- [Chromium の仮想ディスプレイ実装](https://chromium.googlesource.com/chromium/src/+/HEAD/ui/display/mac/test/virtual_display_util_mac.mm)を参考に、CoreGraphics の非公開 API `CGVirtualDisplay` を実行時に検出します。外部アプリやドライバの追加は不要です。OS 更新後に利用できなくなる可能性があります。
- スリープ防止の確認後、IOKit の [PreventUserIdleDisplaySleep](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes) を取得し、蓋を閉じる前から仮想画面を1枚保持します。内蔵画面の論理解像度に合わせた HiDPI・60 Hz を要求します。内蔵画面が取れないときの既定値は 1440 × 900 です。
- 内蔵画面と仮想画面の2枚なら、仮想画面を元に内蔵画面へ[一時的にミラーリング](https://developer.apple.com/documentation/coregraphics/cgconfigureoption)します。切り替え時に一瞬暗くなる、解像度やウィンドウ配置が変わることがあります。外部画面がある場合は既存の配置を変更せず「拡張中」と表示します。外部画面を外して再確認してください。
- 内蔵画面の切り替えには SkyLight の非公開 API `CGSConfigureDisplayEnabled` と [アプリ限定の画面設定](https://developer.apple.com/documentation/coregraphics/cgconfigureoption)を使います。輝度の読み書きには DisplayServices の非公開 API を使います。どちらも実行時に検出します。
- API の有無と画面が実際に描画可能かは別に確認します。画面の作成が失敗してもスリープ防止が継続する場合があります。警告がある間はブラウザ操作の継続を前提にしないでください。
- 通信の維持、テザリングの再接続、画面のロック解除は行いません。画面がロックされると UI 操作が止まる場合があります。逆に、蓋を閉じただけではロックされず、開けば内容が見える場合があります。遠隔操作ツールに必要な権限はそのツール側で設定します。
- バッテリー不足や高温などによる [OS の保護動作](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes) が優先されます。通常のスリープ動作をすべての条件で阻止する保証はありません。

## 導入先と権限

| パス | 用途 |
| --- | --- |
| `~/Applications/benihime.app` | ユーザー権限で動くアプリ。ローカルガイド、ライセンス、削除スクリプトを含みます。 |
| `~/Library/LaunchAgents/com.github.yama36.benihime.plist` | GUI へのログイン時に起動し、異常終了時に再起動します。通常終了時には再起動しません。 |
| `/Library/PrivilegedHelperTools/benihime-pmset` | ネイティブヘルパー。所有者は `root:wheel`、モードは `0755` です。 |
| `/etc/sudoers.d/benihime` | 導入したユーザーだけのルール。所有者は `root:wheel`、モードは `0440` です。 |
| `~/Library/Application Support/benihime/session.lock` | 二重起動を防ぐロックファイルです。 |
| `~/Library/Logs/benihime/` | `stderr.log` と手動テストの `lid-check.json` を置きます。 |
| `com.github.yama36.benihime` | ユーザー設定のドメイン。ON/OFF、仮想画面の選択、復旧用の印と変更前の輝度を保存します。 |

テスト時は一時ディレクトリに試行ごとの HTML を1枚作成し、終了時に削除します。アプリはネットワーク通信、キーボード監視、画面収録を行いません。

導入時だけ [管理用スクリプト](scripts/privileged.zsh) を管理者認証で実行し、所有者、パーミッション、署名、ファイルの一致を確認して導入します。更新や削除の際に既存ルールが別ユーザーのものだったり、ヘルパーが変更されていたりすると停止します。既存の sudoers 本体やディレクトリの権限は変更しません。

通常動作中に許可するのは次の2コマンドです。

```sh
sudo -n -- /Library/PrivilegedHelperTools/benihime-pmset on
sudo -n -- /Library/PrivilegedHelperTools/benihime-pmset off
```

[sudoers のコマンド指定](https://man7.org/linux/man-pages/man5/sudoers.5.html) はインストールした UID、ヘルパーの絶対パスと SHA-256、引数を固定し、`NOSETENV` を指定します。同じ UID で動くほかのプロセスも、この2コマンドを実行できる点に注意してください。[ヘルパー本体](Sources/BenihimeHelper/main.c) はシェルを使わず、固定環境で `/usr/bin/pmset -a disablesleep 1` または `0` を実行します。`pmset` 全体や任意のシェルの実行権限は付与しません。変更は Mac 全体に及び、AC 電源とバッテリーの両方に適用されます。

## 復旧とアンインストール

### 手動復旧

最初にメニューで OFF にします。反応しない場合は蓋を開け、作業を保存し、次を実行してください。別のアプリがこの設定を使っている場合は先にそのアプリの状態も確認してください。

```sh
launchctl bootout "gui/$(id -u)/com.github.yama36.benihime"
defaults write com.github.yama36.benihime Awake -bool false
sudo pmset -a disablesleep 0
pmset -g | grep SleepDisabled
```

サービスが停止済みなら1行目で「見つからない」と表示される場合があります。手動起動した benihime が残っていたら、メニューまたはアクティビティモニタから終了してから復旧してください。`SleepDisabled 0` でもスリープしない場合は `pmset -g assertions` で他の要因を調べます。

内蔵画面が暗いままなら、蓋を開けて数秒待ち、キーボードで輝度を上げてください。アプリの停止後は次のコマンドで、保存されている輝度を復旧できます。アプリの起動中や蓋が閉じているときは実行できません。

```sh
~/Applications/benihime.app/Contents/MacOS/benihime --restore-brightness
```

仮想画面の作成に問題がある場合は、上記で停止してから次の2行で仮想画面だけを無効にして再起動できます。

```sh
defaults write com.github.yama36.benihime VirtualDisplay -bool false
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.github.yama36.benihime.plist"
```

### 削除

次のどちらか一方を実行します。

```sh
~/Applications/benihime.app/Contents/Resources/uninstall.sh
```

```sh
cd ~/dev/benihime && ./scripts/uninstall.sh
```

蓋を開けた状態で実行します。LaunchAgent とアプリを停止し、スリープと内蔵画面の輝度を復旧します。保存した輝度を復旧できない場合は削除を中止します。管理者認証でルールとヘルパーを削除し、アプリ、ユーザーの起動設定、設定値、既知のログとロックファイルを削除します。リポジトリは残ります。確認できない既存ファイルは自動で上書き・削除しません。

## 更新と開発

導入済みの MacBook で、蓋を開けて実行します。

```sh
cd ~/dev/benihime && git pull --ff-only && ./scripts/install.sh
```

ビルド、読み取り専用の診断、テストはインストールなしで実行できます。

```sh
./scripts/build-app.sh
./dist/benihime.app/Contents/MacOS/benihime --status
./scripts/test.sh
open docs/index.html
```

テストでは Swift Testing、JavaScriptCore、C のヘルパー検査、`visudo`、`plutil`、`codesign`、Python 3 を使います。OS への設定変更は模擬処理に置き換えます。`--status` での API 検出だけでは、仮想画面の作成や閉じた状態でのブラウザ操作は証明できません。

[本家との差分と更新方針](docs/upstream.md) · [ローカルガイド](docs/index.html) · [MIT ライセンス](LICENSE)
