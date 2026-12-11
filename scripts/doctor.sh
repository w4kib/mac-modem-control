#!/usr/bin/env bash
# Report what is installed and what is missing.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/versions.env"
[ -f "$ROOT/config.env" ] && . "$ROOT/config.env"
rc=0
chk() { if command -v "$1" >/dev/null; then printf 'ok      %-9s %s\n' "$1" "$(command -v "$1")"; else printf 'MISSING %s\n' "$1"; rc=1; fi; }
chk direwolf; chk pat; chk vardefm
echo "pinned: pat $PAT_VERSION, vardefm $VARDEFM_VERSION"
[ -f "${DIREWOLF_DIR:-$HOME/direwolf}/direwolf.conf" ] && echo "ok      direwolf.conf" || { echo "MISSING direwolf.conf (make configure)"; rc=1; }
[ -f "${PAT_CONFIG_DIR:-$HOME/.config/pat}/config.json" ] && echo "ok      pat config.json" || { echo "MISSING pat config.json (make configure)"; rc=1; }
exit $rc
