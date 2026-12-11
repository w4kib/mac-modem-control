#!/usr/bin/env bash
# Regenerate Resources/AppIcon.icns (and the 1024 px preview) from scripts/make-icon.swift.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swift "$ROOT/scripts/make-icon.swift" "$tmp/AppIcon.iconset"
iconutil -c icns "$tmp/AppIcon.iconset" -o "$ROOT/Resources/AppIcon.icns"
cp "$tmp/AppIcon.iconset/icon_512x512@2x.png" "$ROOT/Resources/AppIcon.png"
echo "wrote Resources/AppIcon.icns and Resources/AppIcon.png"
