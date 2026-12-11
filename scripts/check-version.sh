#!/usr/bin/env bash
# check-version.sh [vX.Y.Z]: VERSION must be semantic (X.Y.Z or X.Y.Z-prerelease); with a tag argument the tag must
# be exactly v<VERSION>, so a release can never be cut from a stale VERSION file.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
re='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z][0-9A-Za-z.-]*)?$'
[[ $VERSION =~ $re ]] || { echo "VERSION '$VERSION' is not semantic (X.Y.Z or X.Y.Z-prerelease)" >&2; exit 1; }
if [ $# -ge 1 ]; then
  [ "$1" = "v$VERSION" ] || { echo "tag $1 does not match VERSION $VERSION (expected v$VERSION)" >&2; exit 1; }
fi
echo "version $VERSION ok"
