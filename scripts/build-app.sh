#!/bin/zsh -f
set -euo pipefail
umask 022
cd "${0:A:h:h}"
(( $# == 0 )) || { print -ru2 "Usage: ./scripts/build-app.sh"; exit 64; }
./scripts/swift.sh build -c release >&2

/bin/mkdir -p dist
stage="$(/usr/bin/mktemp -d "$PWD/dist/.build.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
app="$stage/benihime.app"
contents="$app/Contents"
/bin/mkdir -p "$contents/MacOS" "$contents/Resources"
/usr/bin/install -m 0755 .build/release/benihime "$contents/MacOS/benihime"
/usr/bin/install -m 0755 .build/release/benihime-pmset "$stage/benihime-pmset"
# The linker leaves local object paths in the debug map. Strip only the
# distribution copies, before signing and calculating the helper digest.
/usr/bin/strip -S "$contents/MacOS/benihime" "$stage/benihime-pmset"
/usr/bin/install -m 0644 resources/Info.plist "$contents/Info.plist"
/usr/bin/install -m 0644 resources/AppIcon.icns resources/UpdatePublicKey LICENSE docs/index.html "$contents/Resources/"
/usr/bin/install -m 0755 scripts/uninstall.sh scripts/session.zsh scripts/privileged.zsh "$contents/Resources/"
/usr/bin/plutil -lint "$contents/Info.plist" >&2
/usr/bin/codesign --force --sign - --timestamp=none --identifier com.github.yama36.benihime.pmset "$stage/benihime-pmset"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict --deep "$app"
/usr/bin/codesign --verify --strict "$stage/benihime-pmset"
if [[ -e dist/benihime.app ]]; then
    [[ ! -L dist/benihime.app &&
        "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - dist/benihime.app/Contents/Info.plist)" == com.github.yama36.benihime ]] ||
        { print -ru2 "dist/benihime.app を確認してください。"; exit 1; }
    /bin/mv dist/benihime.app "$stage/previous.app"
fi
/bin/mv "$app" dist/benihime.app
/bin/mv -f "$stage/benihime-pmset" dist/benihime-pmset
print -r -- "$PWD/dist/benihime.app"
