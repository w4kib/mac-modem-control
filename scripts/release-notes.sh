#!/usr/bin/env bash
# release-notes.sh X.Y.Z: print that version's section of CHANGELOG.md (used as the GitHub release notes).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
v="${1:?usage: release-notes.sh X.Y.Z}"
v_re="${v//./\\.}"
notes="$(awk -v re="^## \\\\[?${v_re}\\\\]?( |\$)" '$0 ~ re { on = 1; next } /^## / && on { exit } on { print }' "$ROOT/CHANGELOG.md" | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')"
[ -n "$notes" ] || { echo "no CHANGELOG.md section for $v (run scripts/prepare-release.sh $v)" >&2; exit 1; }
printf '%s\n' "$notes"
