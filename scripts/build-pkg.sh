#!/bin/zsh -f
# Build a self-contained offline installer without modifying the host.
set -euo pipefail
umask 022
cd "${0:A:h:h}"
(( EUID != 0 && $# == 0 )) || { print -ru2 "Usage: ./scripts/build-pkg.sh"; exit 64; }
./scripts/build-app.sh >&2
version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - resources/Info.plist)"
[[ "$version" == <->.<->.<-> ]] || { print -ru2 "Invalid version"; exit 1; }
stage="$(/usr/bin/mktemp -d "$PWD/.build/installer.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
bundle="$stage/scripts/bundle"
/bin/mkdir -p "$bundle/scripts" "$bundle/dist" "$stage/resources"
/usr/bin/install -m 0755 resources/installer/postinstall "$stage/scripts/"
/usr/bin/install -m 0755 scripts/install.sh scripts/session.zsh scripts/privileged.zsh "$bundle/scripts/"
/usr/bin/ditto dist/benihime.app "$bundle/dist/benihime.app"
/usr/bin/install -m 0755 dist/benihime-pmset "$bundle/dist/"
/usr/bin/install -m 0644 resources/installer/{Welcome,Conclusion}.html "$stage/resources/"
/usr/bin/sed "s/__VERSION__/$version/g" resources/installer/Distribution.xml > "$stage/Distribution.xml"
/usr/bin/xmllint --nonet --noout "$stage/Distribution.xml"
/usr/bin/pkgbuild --identifier com.github.yama36.benihime.installer --version "$version" \
    --scripts "$stage/scripts" --nopayload "$stage/benihime.pkg" >&2
/usr/bin/productbuild --distribution "$stage/Distribution.xml" --package-path "$stage" \
    --resources "$stage/resources" "$stage/product.pkg" >&2

# A script-only package keeps user files in the console user's own home.
# Verify the actual archive before publishing it, not just the source files.
/usr/sbin/pkgutil --expand-full "$stage/product.pkg" "$stage/expanded"
component="$stage/expanded/benihime.pkg"
packed="$component/Scripts"
[[ "$(/usr/bin/xmllint --xpath 'string(/pkg-info/@auth)' "$component/PackageInfo")" == root ]]
identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$packed/bundle/dist/benihime.app/Contents/Info.plist")"
[[ "$(/usr/bin/xmllint --xpath 'count(/installer-gui-script/pkg-ref/must-close/app)' "$stage/expanded/Distribution")" == 1 ]]
[[ "$(/usr/bin/xmllint --xpath 'string(/installer-gui-script/pkg-ref[@id="com.github.yama36.benihime.installer"]/must-close/app/@id)' "$stage/expanded/Distribution")" == "$identifier" ]]
[[ -x "$packed/postinstall" && -x "$packed/bundle/dist/benihime-pmset" ]]
/usr/bin/cmp resources/installer/postinstall "$packed/postinstall"
for file in install.sh session.zsh privileged.zsh; do
    /usr/bin/cmp "scripts/$file" "$packed/bundle/scripts/$file"
done
/usr/bin/cmp dist/benihime-pmset "$packed/bundle/dist/benihime-pmset"
/usr/bin/codesign --verify --strict --deep "$packed/bundle/dist/benihime.app"
/usr/bin/codesign --verify --strict "$packed/bundle/dist/benihime-pmset"
output="$PWD/dist/benihime-$version-MacBook.pkg"
/bin/mv -f "$stage/product.pkg" "$output"
print -r -- "$output"
