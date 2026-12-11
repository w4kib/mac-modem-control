#!/usr/bin/env bash
# notarize.sh <dmg>: submit to Apple's notary service, wait, and staple the ticket. Needs an App Store Connect API key:
# APPLE_API_KEY_PATH (the .p8 file), APPLE_API_KEY_ID and APPLE_API_ISSUER_ID.
set -euo pipefail
file="${1:?usage: notarize.sh <dmg>}"
: "${APPLE_API_KEY_PATH:?set APPLE_API_KEY_PATH}" "${APPLE_API_KEY_ID:?set APPLE_API_KEY_ID}" "${APPLE_API_ISSUER_ID:?set APPLE_API_ISSUER_ID}"
auth=(--key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID")
out="$(xcrun notarytool submit "$file" "${auth[@]}" --wait --timeout 30m --output-format json)"
echo "$out"
id="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' <<<"$out")"
status="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))' <<<"$out")"
if [ "$status" != "Accepted" ]; then
  echo "notarization status: $status" >&2
  [ -n "$id" ] && xcrun notarytool log "$id" "${auth[@]}" >&2 || true
  exit 1
fi
xcrun stapler staple "$file"
xcrun stapler validate "$file"
