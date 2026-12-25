#!/bin/zsh -f
# Release builds are performed on the Mac holding the update-signing key.
set -euo pipefail
cd "${0:A:h:h}"
(( EUID != 0 && $# == 0 )) || { print -ru2 "Usage: ./scripts/build-update.sh"; exit 64; }
./scripts/test.sh
/usr/bin/swift -warnings-as-errors scripts/sign-update.swift --sign
version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - resources/Info.plist)"
update="dist/benihime.benihimeupdate"
check="$(dist/benihime.app/Contents/MacOS/benihime --verify-update "$update")"
[[ "$check" == "Verified benihime $version ("* ]]
print -r -- "$check"
(
    cd dist
    package="benihime-$version-MacBook.pkg"
    /usr/bin/shasum -a 256 "$package" > "$package.sha256"
    /usr/bin/shasum -a 256 -c "$package.sha256"
)
print -r -- "dist/benihime-$version-MacBook.pkg" "$update"
