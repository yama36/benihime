#!/bin/zsh -f
set -euo pipefail
umask 077
cd "${0:A:h:h}"
source scripts/session.zsh
# The GUI installer runs the checks and user deployment as the logged-in
# user. Its root-owned postinstall handles the helper separately.
packaged=0
case "$#:${1:-}" in
    0:) ;;
    1:--pkg-preflight|1:--pkg-apply) packaged=1 ;;
    *) fail "Usage: ./scripts/install.sh" ;;
esac
check_user
check_macbook
if /usr/bin/pgrep -U "$UID" -x Capsomnia >/dev/null; then
    fail "先に Capsomnia を終了してください。"
fi
if [[ "$(sleep_disabled)" != 0 && "$(/usr/bin/defaults read "$label" ManagedSleepDisabled 2>/dev/null || true)" != 1 ]]; then
    fail "SleepDisabled が別のアプリで有効か、読み取れません。先に電源設定を確認してください。"
fi
if (( packaged )); then
    /usr/bin/codesign --verify --strict --deep dist/benihime.app
    /usr/bin/codesign --verify --strict dist/benihime-pmset
    if [[ "$1" == --pkg-preflight ]]; then exit 0; fi
    /usr/bin/cmp -s dist/benihime-pmset "$helper" || fail "ヘルパーを確認できません。"
else
    ./scripts/build-app.sh
fi
binary="$PWD/dist/benihime-pmset"
sha="$(/usr/bin/shasum -a 256 < "$binary")"
sha="${sha%% *}"
/bin/mkdir -p "${app:h}" "${agent:h}" "$log_dir"
stage="$(/usr/bin/mktemp -d "${app:h}/.benihime.XXXXXXXX")"
admin="$PWD/scripts/privileged.zsh"
previous=0
[[ -e "$helper" ]] && previous=1
installed=0
app_replaced=0
agent_replaced=0
success=0
cleanup() {
    set +e
    if (( ! success && installed )); then
        print -ru2 "起動を確認できず、インストールを中断しました。"
        if (( agent_replaced )); then
            ( set -e; stop_and_restore ) || {
                print -ru2 "復旧を確認できません。sudo pmset -a disablesleep 0 で確認してください。"
                return 1
            }
            /bin/rm -f "$agent"
            [[ ! -f "$stage/previous.plist" ]] || /bin/mv "$stage/previous.plist" "$agent"
        fi
        if (( app_replaced )); then
            /bin/rm -rf "$app"
            [[ ! -d "$stage/previous.app" ]] || /bin/mv "$stage/previous.app" "$app"
        fi
        if (( ! previous && ! packaged )); then
            /usr/bin/sudo /bin/zsh -f "$admin" remove || print -ru2 "scripts/uninstall.sh を実行してください。"
        fi
    fi
    /bin/rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

/usr/bin/ditto dist/benihime.app "$stage/benihime.app"
/usr/bin/codesign --verify --strict --deep "$stage/benihime.app"
make_agent "$stage/agent.plist"
/bin/zsh -f "$admin" --print-rule "$UID" "$sha" > "$stage/sudoers"
/usr/sbin/visudo -cf "$stage/sudoers"
print -r -- "導入先  $app" " / $agent"
print -r -- "許可する操作  /private/etc/sudoers.d/benihime"
/bin/cat "$stage/sudoers"
print -r -- "スリープ防止は毎回 OFF で起動します。使うときに「紅」または Caps Lock で ON にしてください。"
print -r -- "通気のよい机の上で使い、カバンに入れる前に Air をスリープさせてください。"
if (( ! packaged )); then /usr/bin/sudo -v; fi
stop_and_restore "$stage/benihime.app/Contents/MacOS/benihime"
[[ "$(sleep_disabled)" == 0 ]] || fail "SleepDisabled を確認できません。"
if (( ! packaged )); then
    /usr/bin/sudo /bin/zsh -f "$admin" install "$binary" "$sha"
fi
installed=1
if [[ -e "$app" ]]; then /bin/mv "$app" "$stage/previous.app"; fi
app_replaced=1
/bin/mv "$stage/benihime.app" "$app"
if [[ -e "$agent" ]]; then /bin/mv "$agent" "$stage/previous.plist"; fi
agent_replaced=1
/bin/mv "$stage/agent.plist" "$agent"
/bin/launchctl enable "$domain/$label" || fail "ログイン起動を有効にできませんでした。"
/bin/launchctl bootstrap "$domain" "$agent" || fail "LaunchAgent を起動できませんでした。"
# A new GUI process always starts OFF. Verify running and the real power
# setting twice. The preferences daemon can still report a previous request
# or no key at all while the new process starts.
stable=0
for attempt in {1..30}; do
    /bin/sleep 0.5
    if /bin/launchctl print "$domain/$label" | /usr/bin/grep -E '^[[:space:]]*state = running' >/dev/null &&
       [[ "$(sleep_disabled)" == 0 ]]; then
        (( stable += 1 ))
        if (( stable >= 2 )); then
            success=1
            break
        fi
    else
        stable=0
    fi
done
(( success )) || fail "起動後の SleepDisabled またはログイン起動を確認できません。$log_dir/stderr.log を確認してください。"
print -r -- "benihime を導入しました。SleepDisabled=0"
print -r -- "画面右上のメニューバーにある「紅」をクリックしてください。"
