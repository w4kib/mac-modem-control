import Foundation

/// Installs the upstream binaries. Versions are pinned and must match versions.env.
public enum Installer {
    public static let patVersion = "v1.0.1"
    public static let vardefmVersion = "0.3.3"
    public static let mercuryVersion = "1.9.27"
    public static let mercuryCommit = "2433fa0d2141af4671b5b0d0391566667720c1c5"
    public static let data2gVersion = "1.0.0-beta1"
    static let data2gSHA = (arm64: "9de66105a69cab962bbfef4a16eec696fb1beac53b07a6621c874850aa05b3ba",
                            x86_64: "199b769531d1f6fd48d321e8f25bb492e1a545432688598df10a6fe066b9dd1a")
    /// SHA-256 of the pinned VardeFM archives. Upstream's checksums.txt comes from the same release as the archive,
    /// so it cannot catch a replaced asset; these pins can. Checked against the binary installed on 2026-12-08.
    public static let vardefmSHA = (arm64: "4f2dd72f5b592bd826ac381858452cb06f9611bce78b1ae80d9c6d0699397c72",
                                    amd64: "faca337cf137f319a310d6c6cb9449550757b2581a3ced4329ca989382d261c8")

    static let binDir = """
    BIN="$(brew --prefix 2>/dev/null)/bin"
    [ -w "$BIN" ] || { BIN="$HOME/bin"; mkdir -p "$BIN"; }
    """

    /// `update` installs that newer release instead of the pinned one. The pins stay as they are: they say what a
    /// fresh Install gets, and `versions.env` is bumped by hand once a newer release is trusted.
    ///
    /// The tag comes from GitHub and is pasted into a bash script, so a tag that is not a plain version
    /// (`UpdateCheck.isSafeTag`) is refused here as well as in the update check.
    public static func script(for service: Service, update: UpdateInfo? = nil) -> String {
        let tag = update?.tag
        let head = "set -euo pipefail\nexport PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"\n"
        if let tag, !UpdateCheck.isSafeTag(tag) {
            return head + "echo 'Refusing to install: the release tag is not a plain version number.'; exit 1\n"
        }
        // An update is not pinned: it trusts whatever upstream publishes under that tag now.
        let unpinned = tag.map { "echo \"Not pinned: installing upstream's current release \($0)\"\n" } ?? ""
        switch service {
        case .direwolf:
            return head + """
            command -v brew >/dev/null || { echo "Homebrew is required: https://brew.sh"; exit 1; }
            \(update == nil ? "brew list direwolf >/dev/null 2>&1 || brew install direwolf" : "brew update --quiet; brew upgrade direwolf")
            """
        case .pat:
            return head + unpinned + binDir + """

            if ! command -v go >/dev/null; then
              command -v brew >/dev/null || { echo "Go or Homebrew is required"; exit 1; }
              brew install go
            fi
            echo "Building Pat \(tag ?? patVersion) (no official macOS arm64 release)"
            GOBIN="$BIN" go install "github.com/la5nta/pat@\(tag ?? patVersion)"
            """
        case .mercury:
            // Upstream's macOS release is a GUI .dmg only, so build the command-line modem from the pinned commit.
            // The pin is checked; an update's tag can be moved upstream, so log the commit it pointed to.
            let commitCheck = tag.map { "echo \"tag \($0) is commit $(git -C \"$tmp/src\" rev-parse HEAD)\"" }
                ?? "[ \"$(git -C \"$tmp/src\" rev-parse HEAD)\" = \"\(mercuryCommit)\" ] || { echo \"fetched commit does not match the pin\"; exit 1; }"
            return head + unpinned + binDir + """

            command -v git >/dev/null && command -v make >/dev/null && command -v cc >/dev/null \
              || { echo "Xcode Command Line Tools are required: xcode-select --install"; exit 1; }
            tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
            echo "Building Mercury \(tag ?? mercuryVersion + " from commit " + mercuryCommit.prefix(8))"
            git init -q "$tmp/src"
            git -C "$tmp/src" fetch -q --depth 1 https://github.com/Rhizomatica/mercury.git \(tag.map { "refs/tags/" + $0 } ?? mercuryCommit)
            git -C "$tmp/src" checkout -q FETCH_HEAD
            \(commitCheck)
            if [ ! -d "$tmp/src/radio_io/hamlib-macos/lib" ]; then
              command -v brew >/dev/null || { echo "Homebrew is required for hamlib: https://brew.sh"; exit 1; }
              brew list hamlib >/dev/null 2>&1 || brew install hamlib
              brew list pkg-config >/dev/null 2>&1 || brew install pkg-config
            fi
            make -C "$tmp/src" -j"$(sysctl -n hw.ncpu)" >"$tmp/build.log" 2>&1 || { tail -n 30 "$tmp/build.log"; echo "Mercury build failed"; exit 1; }
            [ -x "$tmp/src/mercury" ] || { echo "build produced no mercury binary"; exit 1; }
            install -m 0755 "$tmp/src/mercury" "$BIN/mercury"
            echo "installed $BIN/mercury"
            """
        case .data2g:
            // A newer release has no pinned checksum: take the SHA-256 GitHub records for that asset, over TLS.
            let ver = tag.map { String($0.drop { $0 == "v" }) } ?? data2gVersion
            let shaLookup = update == nil ? "" : """
            sha="$(curl -fsSL "https://api.github.com/repos/arodland/Data2G/releases/tags/\(tag ?? "")" | /usr/bin/python3 -c 'import json,sys; n=sys.argv[1]; print(next((a["digest"][7:] for a in json.load(sys.stdin)["assets"] if a["name"]==n and a.get("digest","").startswith("sha256:")), ""))' "$name")"
            [ -n "$sha" ] || { echo "GitHub lists no checksum for $name"; exit 1; }
            """
            return head + unpinned + binDir + """

            case "$(uname -m)" in
              arm64) arch=arm64\(update == nil ? "; sha=\"" + data2gSHA.arm64 + "\"" : "") ;;
              x86_64) arch=x86_64\(update == nil ? "; sha=\"" + data2gSHA.x86_64 + "\"" : "") ;;
              *) echo "unsupported arch"; exit 1 ;;
            esac
            tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
            name="data2g-\(ver)-macos-${arch}.tar.gz"
            \(shaLookup)
            echo "Downloading Data2G \(ver) (about 40 MB)"
            curl -fsSL -o "$tmp/$name" "https://github.com/arodland/Data2G/releases/download/v\(ver)/$name"
            echo "$sha  $tmp/$name" | shasum -a 256 -c -
            dest="$HOME/Library/Application Support/MacModemControl/data2g/\(ver)"
            rm -rf "$dest"; mkdir -p "$dest"
            tar -xzf "$tmp/$name" -C "$dest"
            host="$dest/Data2G.app/Contents/MacOS/data2g-host"
            [ -x "$host" ] || { echo "data2g-host not found in archive"; exit 1; }
            # The host must run from inside its app bundle, so link to it with a wrapper.
            printf '#!/bin/sh\nexec "%s" "$@"\n' "$host" > "$BIN/data2g-host"
            chmod 755 "$BIN/data2g-host"
            echo "installed $BIN/data2g-host"
            """
        case .rigctld:
            return head + """
            command -v brew >/dev/null || { echo "Homebrew is required: https://brew.sh"; exit 1; }
            \(update == nil ? "brew list hamlib >/dev/null 2>&1 || brew install hamlib" : "brew update --quiet; brew upgrade hamlib")
            """
        case .vardefm:
            // A pinned install checks the archive against vardefmSHA; an update has only upstream's checksums.txt.
            let shaLookup = update == nil ? "" : """
            curl -fsSL -o "$tmp/checksums.txt" "$base/checksums.txt"
            sha="$(awk -v n="$name" '$2 == n { print $1 }' "$tmp/checksums.txt")"
            [ -n "$sha" ] || { echo "checksums.txt lists no checksum for $name"; exit 1; }
            """
            return head + unpinned + binDir + """

            case "$(uname -m)" in
              arm64) arch=arm64\(update == nil ? "; sha=\"" + vardefmSHA.arm64 + "\"" : "") ;;
              x86_64) arch=amd64\(update == nil ? "; sha=\"" + vardefmSHA.amd64 + "\"" : "") ;;
              *) echo "unsupported arch"; exit 1 ;;
            esac
            tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
            base="https://github.com/notepid/vardeFM/releases/download/\(tag ?? "v" + vardefmVersion)"
            name="vardefm_\(tag.map { String($0.drop { $0 == "v" }) } ?? vardefmVersion)_darwin_${arch}.tar.gz"
            curl -fsSL -o "$tmp/$name" "$base/$name"
            \(shaLookup)
            echo "$sha  $tmp/$name" | shasum -a 256 -c -
            mkdir "$tmp/x" && tar -xzf "$tmp/$name" -C "$tmp/x"
            bin="$(find "$tmp/x" -type f -name vardefm | head -1)"
            [ -n "$bin" ] || { echo "vardefm binary not found in archive"; exit 1; }
            install -m 0755 "$bin" "$BIN/vardefm"
            echo "installed $BIN/vardefm"
            """
        }
    }

    public static func spec(for service: Service, update: UpdateInfo? = nil) -> LaunchSpec {
        LaunchSpec(executable: "/bin/bash", arguments: ["-c", script(for: service, update: update)])
    }
}
