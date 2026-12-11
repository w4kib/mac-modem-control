#!/usr/bin/env bash
# run.sh packet | vara | pat | tone-packet | tone-vara
# The USB sound card is shared: run packet OR vara, never both.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
case "${1:-}" in
  packet) exec direwolf -c "$DIREWOLF_DIR/direwolf.conf" ;;
  vara)   exec vardefm modem --mode "${VARDEFM_MODE:-wide}" --audio-in "USB" --audio-out "USB" --ptt cm108 ;;
  pat)    exec pat --config "$PAT_CONFIG_DIR/config.json" http ;;
  tone-packet) echo "KEYS THE TRANSMITTER. Use a dummy load or a quiet frequency. Ctrl-C to stop."
              exec direwolf -c "$DIREWOLF_DIR/direwolf.conf" -x a ;;
  tone-vara)   echo "KEYS THE TRANSMITTER. Use a dummy load or a quiet frequency."
              exec vardefm tone --audio-out "USB" --ptt cm108 --seconds 10 ;;
  *) echo "usage: $0 packet|vara|pat|tone-packet|tone-vara" >&2; exit 2 ;;
esac
