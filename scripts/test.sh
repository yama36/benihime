#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h:h}"
(( EUID != 0 )) || { print -ru2 "Run as a non-root user."; exit 1; }
for f in scripts/*.sh scripts/*.zsh Tests/*.zsh(N) resources/installer/postinstall; do /bin/zsh -n "$f"; done
./scripts/swift.sh test -Xswiftc -warnings-as-errors
package="$(./scripts/build-pkg.sh)"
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
if LC_ALL=C /usr/bin/grep -aFq "$PWD/.build/" "$tmp/benihime.app/Contents/MacOS/benihime" dist/benihime-pmset; then
    print -ru2 "Local build paths in distribution binaries"; exit 1
fi
/usr/bin/cmp docs/index.html "$tmp/benihime.app/Contents/Resources/index.html"
/usr/bin/cmp LICENSE "$tmp/benihime.app/Contents/Resources/LICENSE"
/usr/bin/cmp resources/UpdatePublicKey "$tmp/benihime.app/Contents/Resources/UpdatePublicKey"
for f in uninstall.sh session.zsh privileged.zsh; do
    /usr/bin/cmp scripts/$f "$tmp/benihime.app/Contents/Resources/$f"
done
/usr/bin/plutil -lint "$tmp/benihime.app/Contents/Info.plist"
[[ "$(/usr/bin/plutil -extract LSUIElement raw -o - "$tmp/benihime.app/Contents/Info.plist")" == true ]]
[[ "$(/usr/bin/plutil -extract UTExportedTypeDeclarations.0.UTTypeIdentifier raw -o - "$tmp/benihime.app/Contents/Info.plist")" == com.github.yama36.benihime.update ]]
"$tmp/benihime.app/Contents/MacOS/benihime" --status
"$tmp/benihime.app/Contents/MacOS/benihime" --help >/dev/null
bad_argument=0
"$tmp/benihime.app/Contents/MacOS/benihime" --invalid >/dev/null || bad_argument=$?
[[ $bad_argument == 64 ]]
echo 'unsigned' > "$tmp/invalid.benihimeupdate"
if "$tmp/benihime.app/Contents/MacOS/benihime" --verify-update "$tmp/invalid.benihimeupdate" >/dev/null 2>&1; then
    print -ru2 "An unsigned update was accepted"; exit 1
fi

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
print "OK  menu-bar app, signatures, LaunchAgent and sudoers"

# Read the choices only, without installing anything on the build machine.
/usr/sbin/installer -showChoicesXML -pkg "$package" -target / > "$tmp/choices.plist"
[[ "$(/usr/bin/plutil -extract 0.childItems.0.choiceIdentifier raw -o - "$tmp/choices.plist")" == benihime ]]
[[ "$(/usr/bin/plutil -extract 0.childItems.0.choiceIsSelected raw -o - "$tmp/choices.plist")" == 1 ]]
/usr/sbin/pkgutil --expand-full "$package" "$tmp/package"
for file in Welcome.html Conclusion.html; do
    /usr/bin/cmp "resources/installer/$file" "$tmp/package/Resources/$file"
done
packed="$tmp/package/benihime.pkg/Scripts"
/usr/bin/diff -qr dist/benihime.app "$packed/bundle/dist/benihime.app"
version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - resources/Info.plist)"
[[ "$(/usr/bin/xmllint --xpath 'string(/pkg-info/@version)' "$tmp/package/benihime.pkg/PackageInfo")" == "$version" ]]
/usr/bin/grep -Fq "benihime-$version-MacBook.pkg" docs/index.html
print "OK  Installer selection, app contents, installer pages and package version $version"
/usr/bin/python3 Tests/installation.py "$packed"
