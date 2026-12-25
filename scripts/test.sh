#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h:h}"
(( EUID != 0 )) || { print -ru2 "Run as a non-root user."; exit 1; }
for f in scripts/*.sh scripts/*.zsh Tests/*.zsh(N); do /bin/zsh -n "$f"; done
./scripts/swift.sh test -Xswiftc -warnings-as-errors
./scripts/build-app.sh
tmp="$(/usr/bin/mktemp -d "$PWD/.build/verify.XXXXXXXX")"
trap '/bin/rm -rf "$tmp"' EXIT
/usr/bin/clang -Wall -Wextra -Werror Tests/helper.c -o "$tmp/helper-test"
"$tmp/helper-test" 2>"$tmp/expected-errors"
/usr/bin/clang -fobjc-arc -Wall -Wextra -Werror -fsyntax-only \
    -ISources/BenihimeDisplay/include Sources/BenihimeDisplay/BenihimeDisplay.m
print "OK  helper command allowlist and Objective-C bridge"

# Duplicating the app exercises the same permissions and codesign checks as
# install. All files stay inside the scratch directory.
/usr/bin/ditto dist/benihime.app "$tmp/benihime.app"
/usr/bin/codesign --verify --strict --deep "$tmp/benihime.app"
/usr/bin/codesign --verify --strict dist/benihime-pmset
/usr/bin/cmp docs/index.html "$tmp/benihime.app/Contents/Resources/index.html"
/usr/bin/cmp LICENSE "$tmp/benihime.app/Contents/Resources/LICENSE"
for f in uninstall.sh session.zsh privileged.zsh; do
    /usr/bin/cmp scripts/$f "$tmp/benihime.app/Contents/Resources/$f"
done
/usr/bin/plutil -lint "$tmp/benihime.app/Contents/Info.plist"
"$tmp/benihime.app/Contents/MacOS/benihime" --status
"$tmp/benihime.app/Contents/MacOS/benihime" --help >/dev/null
bad_argument=0
"$tmp/benihime.app/Contents/MacOS/benihime" --invalid >/dev/null || bad_argument=$?
[[ $bad_argument == 64 ]]

source scripts/session.zsh
app="$tmp/h & m/benihime.app"
log_dir="$tmp/logs"
make_agent "$tmp/agent.plist"
[[ "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$tmp/agent.plist")" == "$app/Contents/MacOS/benihime" ]]
[[ "$(/usr/bin/plutil -extract KeepAlive.SuccessfulExit raw -o - "$tmp/agent.plist")" == false ]]
[[ "$(/usr/bin/plutil -extract RunAtLoad raw -o - "$tmp/agent.plist")" == true ]]
hash="$(/usr/bin/shasum -a 256 < dist/benihime-pmset)"
hash="${hash%% *}"
./scripts/privileged.zsh --print-rule "$UID" "$hash" > "$tmp/sudoers"
/usr/sbin/visudo -cf "$tmp/sudoers"
expected="#$UID ALL=(root) NOPASSWD: NOSETENV: sha256:$hash $helper on, sha256:$hash $helper off"
[[ "$(/usr/bin/tail -n +2 "$tmp/sudoers")" == "$expected" ]]
for invalid in 0 '-1' 'user' '501,502' '501 ALL' ''; do
    if ./scripts/privileged.zsh --print-rule "$invalid" "$hash" >/dev/null 2>&1; then
        fail "accepted invalid UID"
    fi
done
if ./scripts/privileged.zsh --print-rule "$UID" "$hash extra" >/dev/null 2>&1; then fail "invalid digest"; fi
print "OK  app, signatures, LaunchAgent and sudoers"

/usr/bin/python3 Tests/installation.py
