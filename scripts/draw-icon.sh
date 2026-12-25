#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build/AppIcon.iconset
/usr/bin/swift scripts/draw-icon.swift .build/AppIcon.iconset
/usr/bin/iconutil -c icns .build/AppIcon.iconset -o resources/AppIcon.icns
