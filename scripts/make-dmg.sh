#!/usr/bin/env bash
# make-dmg.sh: build/MacModemControl-<version>.dmg (the app plus an Applications shortcut) and its .sha256.
# Run scripts/bundle-app.sh first. With SIGN_IDENTITY set the DMG is signed too; notarize it with scripts/notarize.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
app="$ROOT/build/MacModemControl.app"
[ -d "$app" ] || { echo "$app not found: run scripts/bundle-app.sh first" >&2; exit 1; }
dmg="$ROOT/build/MacModemControl-$VERSION.dmg"
stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/MacModemControl.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname "Mac Modem Control $VERSION" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg" >/dev/null
if [ "${SIGN_IDENTITY:--}" != "-" ]; then codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"; fi
( cd "$ROOT/build" && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256" )
echo "built $dmg"
