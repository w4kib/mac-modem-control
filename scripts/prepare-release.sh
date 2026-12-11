#!/usr/bin/env bash
# prepare-release.sh X.Y.Z: set VERSION and cut the Unreleased entries of CHANGELOG.md into a dated X.Y.Z section.
# Then: commit on a branch, open a PR, merge it, and tag the merge: git tag vX.Y.Z && git push origin vX.Y.Z
# (the Release workflow builds, signs, notarizes and publishes the DMG).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
new="${1:?usage: prepare-release.sh X.Y.Z}"
[[ $new =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z][0-9A-Za-z.-]*)?$ ]] || { echo "'$new' is not semantic (X.Y.Z or X.Y.Z-prerelease)" >&2; exit 1; }
python3 - "$ROOT" "$new" <<'PY'
import datetime, re, sys
root, new = sys.argv[1], sys.argv[2]
core = lambda v: tuple(int(x) for x in v.split("-")[0].split("."))
cur = open(f"{root}/VERSION").read().strip()
if core(new) < core(cur):
    sys.exit(f"version would go backwards: VERSION is {cur}, asked for {new}")
text = open(f"{root}/CHANGELOG.md").read()
if re.search(rf"^## \[?{re.escape(new)}\]?( |$)", text, re.M):
    sys.exit(f"CHANGELOG.md already has a section for {new}")
m = re.search(r"^## Unreleased[ \t]*\n(.*?)(?=^## |\Z)", text, re.M | re.S)
if not m or not m.group(1).strip():
    sys.exit("CHANGELOG.md has no Unreleased entries to release")
body = m.group(1).strip("\n")
cut = f"## Unreleased\n\n## {new} - {datetime.date.today().isoformat()}\n{body}\n\n"
open(f"{root}/CHANGELOG.md", "w").write(text[:m.start()] + cut + text[m.end():])
open(f"{root}/VERSION", "w").write(new + "\n")
print(f"VERSION {cur} -> {new}; Unreleased cut into {new}")
PY
echo "next: commit on a branch, open a PR, merge, then: git tag v$new && git push origin v$new"
