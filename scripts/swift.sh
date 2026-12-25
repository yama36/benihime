#!/bin/zsh -f
# Use the selected Swift toolchain. A few upgraded CLT installations still ship
# a Swift 5 private PackageDescription interface next to the Swift 6 library.
# In that case only, let this manifest compiler see the matching public one.
set -euo pipefail
cd "${0:A:h:h}"
action="${1:?use build or test}"
shift
interface="$(/usr/bin/xcrun --find swiftc)"
interface="${interface:h:h}/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/$(/usr/bin/uname -m)-apple-macos"
flags=()
if [[ -f "$interface.private.swiftinterface" && -f "$interface.swiftinterface" ]] &&
   /usr/bin/grep -q 'public enum SwiftVersion ' "$interface.private.swiftinterface" &&
   /usr/bin/grep -q 'public enum SwiftLanguageMode ' "$interface.swiftinterface"; then
    /bin/mkdir -p .build
    overlay="$PWD/.build/manifest-vfs.json"
    /usr/bin/printf '{"version":0,"roots":[{"type":"file","name":"%s.private.swiftinterface","external-contents":"%s.swiftinterface"}]}\n' \
        "$interface" "$interface" > "$overlay"
    opt=-Xmanifest
    if /usr/bin/swift "$action" --help-hidden 2>/dev/null | /usr/bin/grep 'Xbuild-tools-swiftc' >/dev/null; then
        opt=-Xbuild-tools-swiftc
    fi
    flags=($opt -vfsoverlay $opt "$overlay" $opt -module-cache-path $opt "$PWD/.build/current-manifest")
fi
if [[ "$action" == test ]]; then
    flags+=(--disable-xctest --enable-swift-testing)
    developer="$(/usr/bin/xcode-select -p)"
    frameworks="$developer/Library/Developer/Frameworks"
    if [[ -d "$frameworks/Testing.framework" ]]; then
        flags+=(-Xswiftc "-F$frameworks" -Xlinker -rpath -Xlinker "$frameworks"
                -Xlinker -rpath -Xlinker "$developer/Library/Developer/usr/lib"
                -Xswiftc -plugin-path -Xswiftc "$developer/usr/lib/swift/host/plugins/testing")
    fi
fi
exec /usr/bin/swift "$action" "${flags[@]}" "$@"
