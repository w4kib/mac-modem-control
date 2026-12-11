#!/usr/bin/env bash
# Build MacModemControl.app into build/ (SwiftPM, no Xcode needed). --install copies it to /Applications.
# Signing: ad-hoc by default. With SIGN_IDENTITY="Developer ID Application: ..." it is signed for distribution
# (hardened runtime, secure timestamp, entitlements), as notarization requires.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
# CFBundleVersion must be dotted numbers; a prerelease suffix (0.2.0-rc.1) stays in the short version string only.
BUILD="${VERSION%%-*}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
cd "$ROOT"
swift build -c release
app="$ROOT/build/MacModemControl.app"
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$ROOT/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$(swift build -c release --show-bin-path)/MacModemControl" "$app/Contents/MacOS/MacModemControl"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MacModemControl</string>
<key>CFBundleDisplayName</key><string>Mac Modem Control</string>
<key>CFBundleIdentifier</key><string>com.w4kib.macmodemcontrol</string>
<key>CFBundleExecutable</key><string>MacModemControl</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Mac Modem Control runs modems that listen to the USB radio interface.</string>
</dict></plist>
P
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - "$app" >/dev/null
else
  codesign --force --options runtime --timestamp --entitlements "$ROOT/Resources/MacModemControl.entitlements" \
    --sign "$SIGN_IDENTITY" "$app"
fi
echo "built $app"
if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/MacModemControl.app; cp -R "$app" /Applications/
  echo "installed /Applications/MacModemControl.app"
fi
