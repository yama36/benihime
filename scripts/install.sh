#!/bin/zsh -f
set -euo pipefail
umask 077
cd "${0:A:h:h}"
source scripts/session.zsh
(( $# == 0 )) || fail "Usage: ./scripts/install.sh"
check_user
check_macbook
if /usr/bin/pgrep -U "$UID" -x Capsomnia >/dev/null; then
    fail "先に Capsomnia を終了してください。"
fi
if [[ "$(sleep_disabled)" != 0 && "$(/usr/bin/defaults read "$label" ManagedSleepDisabled 2>/dev/null || true)" != 1 ]]; then
    fail "SleepDisabled が別のアプリで有効か、読み取れません。先に電源設定を確認してください。"
fi
./scripts/build-app.sh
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
        if (( ! previous )); then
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
print -r -- "初回はスリープ防止・省電力の仮想画面・自動 OFF が ON になります。"
print -r -- "通気のよい机の上で使い、カバンに入れる前に Air をスリープさせてください。"
/usr/bin/sudo -v
stop_and_restore
[[ "$(sleep_disabled)" == 0 ]] || fail "SleepDisabled を確認できません。"
/usr/bin/sudo /bin/zsh -f "$admin" install "$binary" "$sha"
installed=1
if [[ -e "$app" ]]; then /bin/mv "$app" "$stage/previous.app"; fi
app_replaced=1
/bin/mv "$stage/benihime.app" "$app"
if [[ -e "$agent" ]]; then /bin/mv "$agent" "$stage/previous.plist"; fi
agent_replaced=1
/bin/mv "$stage/agent.plist" "$agent"
/bin/launchctl enable "$domain/$label" || fail "ログイン起動を有効にできませんでした。"
/bin/launchctl bootstrap "$domain" "$agent" || fail "LaunchAgent を起動できませんでした。"
for attempt in {1..30}; do
    /bin/sleep 0.5
    # A thermal or battery stop during launch must not trigger a rollback.
    desired="$(/usr/bin/defaults read "$label" Awake 2>/dev/null || print 1)"
    if /bin/launchctl print "$domain/$label" | /usr/bin/grep -E '^[[:space:]]*state = running' >/dev/null &&
       [[ "$(sleep_disabled)" == "$desired" ]]; then
        success=1
        break
    fi
done
(( success )) || fail "起動後の SleepDisabled を確認できません。$log_dir/stderr.log を確認してください。"
print -r -- "benihime を導入しました。SleepDisabled=$desired"
print -r -- "画面の状態と自動 OFF の設定はメニューバーから確認してください。"
