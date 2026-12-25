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
