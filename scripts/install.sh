#!/usr/bin/env bash
# Install Direwolf (brew), Pat (built from source) and VardeFM (release binary).
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ "$(uname -s)" = Darwin ] || { echo "macOS only" >&2; exit 1; }
arch="$(uname -m)"
case "$arch" in arm64) vf_arch=arm64 ;; x86_64) vf_arch=amd64 ;; *) echo "unsupported: $arch" >&2; exit 1 ;; esac

echo "== Direwolf (Homebrew)"
brew list direwolf >/dev/null 2>&1 || brew install direwolf

echo "== Pat $PAT_VERSION (built from source: the official macOS package is Intel-only)"
command -v go >/dev/null || brew install go
GOBIN="${GOBIN:-$(go env GOPATH)/bin}" go install "github.com/la5nta/pat@$PAT_VERSION"
ln -sf "$(go env GOPATH)/bin/pat" "$BIN_DIR/pat"

echo "== VardeFM $VARDEFM_VERSION (release binary, checksum verified)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
base="https://github.com/notepid/vardeFM/releases/download/v$VARDEFM_VERSION"
name="vardefm_${VARDEFM_VERSION}_darwin_${vf_arch}.tar.gz"
curl -fsSL -o "$tmp/$name" "$base/$name"
curl -fsSL -o "$tmp/checksums.txt" "$base/checksums.txt"
( cd "$tmp" && grep " $name\$" checksums.txt | shasum -a 256 -c - )
mkdir "$tmp/x" && tar -xzf "$tmp/$name" -C "$tmp/x"
bin="$(find "$tmp/x" -type f -name vardefm | head -1)"
[ -n "$bin" ] || { echo "vardefm binary not found in archive" >&2; exit 1; }
install -m 0755 "$bin" "$BIN_DIR/vardefm"

echo; "$ROOT/scripts/doctor.sh" || true
