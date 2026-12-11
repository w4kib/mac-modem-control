# shellcheck shell=bash
# Shared helpers. Source this file; do not run it.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
set -euo pipefail
# shellcheck disable=SC1091
. "$ROOT/versions.env"
if [ -f "$ROOT/config.env" ]; then
  # shellcheck disable=SC1091
  . "$ROOT/config.env"
else
  echo "config.env not found. Run: cp config.env.example config.env  (then edit it)" >&2
  exit 1
fi
