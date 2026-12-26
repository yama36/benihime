# Shared by the source installer and the bundled uninstaller.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
label=com.github.yama36.benihime
app="$HOME/Applications/benihime.app"
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$UID"
helper=/Library/PrivilegedHelperTools/benihime-pmset
state_dir="$HOME/Library/Application Support/benihime"
log_dir="$HOME/Library/Logs/benihime"

fail() { print -ru2 -- "[benihime] $1"; exit 1; }

check_user() {
    [[ $EUID != 0 && $EUID == $UID && "$HOME" == /* && "$HOME" != / ]] ||
        fail "sudo を付けず、ログイン中のユーザーで実行してください。"
    [[ ! -L "$app" && ! -L "$agent" && ! -L "$log_dir" && ! -L "$state_dir" ]] ||
        fail "導入先がシンボリックリンクのため中止しました。"
    if [[ -e "$app" ]]; then
        [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$label" ]] ||
            fail "同じ名前の別のアプリがあるため中止しました。"
    fi
    if [[ -e "$agent" ]]; then
        [[ "$(/usr/bin/plutil -extract Label raw -o - "$agent")" == "$label" ]] ||
            fail "既存の LaunchAgent が一致しないため中止しました。"
    fi
}

check_macbook() {
    local battery
    battery="$(/usr/bin/pmset -g batt)"
    [[ "$battery" == *InternalBattery* ]] ||
        fail "内蔵バッテリーが見つかりません。MacBook 専用のため、変更せずに終了します。"
    [[ "$(/usr/bin/stat -f %u /dev/console)" == "$UID" ]] ||
        fail "MacBook にログイン中のユーザーで実行してください。"
    /bin/launchctl print "$domain" >/dev/null || fail "GUI セッションが見つかりません。"
}

sleep_disabled() {
    local result
    result="$(/usr/bin/pmset -g | /usr/bin/awk '
        tolower($1) == "sleepdisabled" {
            if (NF != 2 || $2 !~ /^[01]$/) exit 1
            n++; value=$2
        }
        END { if (n > 1) exit 1; print (n == 1 ? value : "missing") }
    ')" || return 1
    if [[ "$result" != missing ]]; then
        print -r -- "$result"
        return
    fi
    /usr/sbin/ioreg -r -c IOPMrootDomain -d 1 | /usr/bin/awk '
        $1 == "\"SleepDisabled\"" && $2 == "=" && $3 ~ /^(Yes|No)$/ { n++; value=($3 == "Yes" ? 1 : 0) }
        END { if (n != 1) exit 1; print value }
    '
}

make_agent() {
    local plist="$1"
    /usr/bin/plutil -create xml1 "$plist"
    /usr/bin/plutil -insert Label -string "$label" "$plist"
    /usr/bin/plutil -insert AssociatedBundleIdentifiers -array "$plist"
    /usr/bin/plutil -insert AssociatedBundleIdentifiers.0 -string "$label" "$plist"
    /usr/bin/plutil -insert ProgramArguments -array "$plist"
    /usr/bin/plutil -insert ProgramArguments.0 -string "$app/Contents/MacOS/benihime" "$plist"
    /usr/bin/plutil -insert RunAtLoad -bool true "$plist"
    /usr/bin/plutil -insert KeepAlive -dictionary "$plist"
    /usr/bin/plutil -insert KeepAlive.SuccessfulExit -bool false "$plist"
    /usr/bin/plutil -insert ThrottleInterval -integer 10 "$plist"
    /usr/bin/plutil -insert StandardErrorPath -string "$log_dir/stderr.log" "$plist"
    /usr/bin/plutil -lint "$plist"
}

stop_and_restore() {
    if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
        # Installer may already have closed the agent between the two calls.
        if ! /bin/launchctl bootout "$domain/$label" &&
           /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
            fail "ログイン起動を停止できません。「紅」から終了して再試行してください。"
        fi
    fi
    # A copy opened manually isn't managed by launchd. During an update the
    # verified, staged binary can request a normal exit from that copy only.
    # Never send a signal by process name, or replace a still-running app.
    local tries=0 quit_tool="${1:-}"
    local lookup
    while true; do
        lookup=0
        /usr/bin/pgrep -U "$UID" -x benihime >/dev/null || lookup=$?
        if (( lookup == 1 )); then break; fi
        (( lookup == 0 )) || fail "紅姫の終了を確認できないため中止しました。"
        if (( tries == 5 )) && [[ -n "$quit_tool" && -x "$quit_tool" && -x "$app/Contents/MacOS/benihime" ]]; then
            "$quit_tool" --request-update-quit ||
                print -ru2 -- "benihime: 旧版の終了を依頼できません。「紅」→「スリープを戻して終了」を選んでください。"
        fi
        (( tries < 75 )) || fail "benihime が起動中です。「紅」→「スリープを戻して終了」を選んでから再試行してください。"
        /bin/sleep 0.2
        (( tries += 1 ))
    done
    if [[ "$(/usr/bin/defaults read "$label" ManagedSleepDisabled 2>/dev/null || true)" == 1 ]]; then
        if [[ "${packaged:-0}" == 1 ]]; then
            /usr/bin/sudo -n -- "$helper" off
        else
            /usr/bin/sudo /usr/bin/pmset -a disablesleep 0
        fi
        [[ "$(sleep_disabled)" == 0 ]] || fail "スリープを復旧できないため中止しました。"
        /usr/bin/defaults write "$label" ManagedSleepDisabled -bool false
    fi
    # Do not replace the app or erase its preferences until the display
    # has recovered. This command runs as the logged-in user.
    if /usr/bin/defaults read "$label" SavedPanelBrightness >/dev/null 2>&1; then
        "$app/Contents/MacOS/benihime" --restore-brightness ||
            fail "内蔵画面の輝度を復旧できません。蓋を開けた状態で再実行してください。"
        if /usr/bin/defaults read "$label" SavedPanelBrightness >/dev/null 2>&1; then
            fail "内蔵画面の輝度が復旧していないため中止しました。"
        fi
    fi
}
