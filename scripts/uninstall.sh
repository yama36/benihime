#!/bin/zsh -f
set -euo pipefail
directory="${0:A:h}"
source "$directory/session.zsh"
(( $# == 0 )) || fail "Usage: ./scripts/uninstall.sh"
check_user
if [[ ! -e "$agent" && ! -e "$app" && ! -e "$helper" && ! -e /private/etc/sudoers.d/benihime ]]; then
    print "benihime はインストールされていません。"
    exit 0
fi
/usr/bin/sudo -v
stop_and_restore
/usr/bin/sudo /bin/zsh -f "$directory/privileged.zsh" remove
# Only versions that can save a token implement this option. Never delete
# the user's gh login or the independent release-signing key.
if [[ -x "$app/Contents/MacOS/benihime" ]] &&
   [[ "$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist" 2>/dev/null || true)" == <7-> ]]; then
    "$app/Contents/MacOS/benihime" --forget-update-access ||
        print -ru2 -- "更新用トークンを削除できませんでした。キーチェーンアクセスで「benihime 更新用 GitHub 読み取りトークン」を確認してください。"
fi
/bin/rm -f "$agent" "$state_dir/session.lock" "$log_dir/lid-check.json" "$log_dir/stderr.log"
/bin/rmdir "$state_dir" "$log_dir" 2>/dev/null || true
/usr/bin/defaults delete "$label" 2>/dev/null || true
/bin/rm -rf "$app"
print -r -- "benihime を削除しました。"
if [[ "$(sleep_disabled)" != 0 ]]; then
    print -ru2 -- "SleepDisabled=0 を確認できません。ほかのアプリの設定を確認してください。"
    exit 1
fi
print -r -- "SleepDisabled=0 を確認しました。"
