#!/usr/bin/env bash
# Render Direwolf and Pat configs from templates. Never overwrites an existing
# file: if one exists, the new one is written beside it as *.new.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

render() { # template dest
  local t="$1" d="$2" out="$2"
  mkdir -p "$(dirname "$d")"
  [ -e "$d" ] && out="$d.new"
  sed -e "s|@CALLSIGN@|$CALLSIGN|g" -e "s|@LOCATOR@|$LOCATOR|g" \
      -e "s|@AUDIO_DEVICE@|$AUDIO_DEVICE|g" -e "s|@AGW_PORT@|$AGW_PORT|g" \
      -e "s|@KISS_PORT@|$KISS_PORT|g" -e "s|@PAT_HTTP@|$PAT_HTTP|g" "$t" > "$out"
  [ "$out" = "$d" ] && echo "wrote $d" || echo "$d exists; wrote $out (diff and merge by hand)"
}
render "$ROOT/templates/direwolf.conf.tmpl" "$DIREWOLF_DIR/direwolf.conf"
render "$ROOT/templates/pat-config.json.tmpl" "$PAT_CONFIG_DIR/config.json"
echo "Set your Winlink password: pat configure   (field secure_login_password)"
