# Mac Modem Control for Winlink

[![CI](https://github.com/w4kib/mac-modem-control/actions/workflows/ci.yml/badge.svg)](https://github.com/w4kib/mac-modem-control/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A macOS app and set of scripts to install, configure and run the software for sending Winlink email over amateur radio from a Mac:
[Pat](https://github.com/la5nta/pat) (the Winlink client), [Direwolf](https://github.com/wb2osz/direwolf) (1200/9600 baud packet TNC),
[VardeFM](https://github.com/notepid/vardeFM) (a VARA FM-compatible modem), and the open HF modems [Mercury](https://github.com/Rhizomatica/mercury) and [Data2G](https://github.com/arodland/Data2G), with Hamlib's `rigctld` for radio control.

Apple Silicon first. It is an independent project, not affiliated with or endorsed by the Winlink organization, Pat, Direwolf or any modem's authors.

> **You need an amateur radio license to transmit.** Several features key your transmitter (test tones, transmit tests, every connection). Use a dummy load or a quiet frequency when testing, and follow your country's rules. The software is provided as is, with no warranty (see [LICENSE](LICENSE)).

## What you need

- A Mac running macOS 14 or later (built and tested on Apple Silicon).
- A radio and a USB sound-card interface (tested: Masters DRA-50, Digirig Lite; for HF, a Xiegu-style FX-4CR over USB).
- [Homebrew](https://brew.sh) and the Xcode Command Line Tools (`xcode-select --install`). Pat is built from source on install (Homebrew installs Go if it is missing) and Mercury needs the Command Line Tools to compile.
- A Winlink account and password.

The sound card is shared: only one modem runs at a time.

## Install

**The app (recommended).** Download `MacModemControl-X.Y.Z.dmg` from the [Releases](https://github.com/w4kib/mac-modem-control/releases) page, check it against the `.sha256` file, and drag the app to Applications. Releases are signed and notarized; an unsigned pre-release needs right-click > Open the first time.
In the app, set your call sign and locator, pick your sound card, press **Install** on each program you want, then **Start**.

**From source.**

```
git clone https://github.com/w4kib/mac-modem-control && cd mac-modem-control
make app-install                    # builds build/MacModemControl.app and copies it to /Applications
```

## Shell quick start (no app)

```
cp config.env.example config.env    # set CALLSIGN, LOCATOR, AUDIO_DEVICE
make install                        # direwolf, pat, vardefm
make configure                      # writes direwolf.conf and Pat config.json
pat configure                       # set your Winlink password
```

Then pick one modem (they share the sound card):

```
make packet     # terminal 1: Direwolf (AGW on 8000)   -- or --
make vara       # terminal 1: VardeFM modem (port 8300)
make pat        # terminal 2: Pat web UI at http://localhost:8080
```

`make doctor` shows what is installed. `make devices` lists sound cards and PTT devices.

## Documentation

- [App guide](docs/app-guide.md): panels, modems, rig control, levels and test tones, updates.
- [Third-party software and licenses](docs/third-party.md): what the app installs and why MIT works.
- [Releasing](docs/releasing.md): how a maintainer cuts a signed release.
- [Changelog](CHANGELOG.md), [Contributing](CONTRIBUTING.md), [Security](SECURITY.md).

## Good to know

- `make configure` never overwrites. If a config exists, it writes `*.new` beside it.
- VardeFM only connects to other VardeFM stations. It cannot reach real VARA FM gateways.
- Calibration tones and transmit tests key the transmitter; the app keeps them off until you enable them and confirms each one.
- ARDOP is not supported: ardopcf has no macOS audio backend.
- Versions of the installed programs are pinned in `versions.env`. The app can check GitHub at launch for newer releases and offer an Update button. This is off by default; switch it on under Pat > Settings > Updates, or use "Check now". It is the only network call the app makes by itself.
- Settings live in `~/Library/Application Support/MacModemControl/`. Your Winlink password stays in Pat's own config and is never written anywhere else by this project.
- The app is distributed as a DMG, not through the App Store: the sandbox would forbid it from launching the modems and installers.

## Development

```
make test       # swift test (the UI tests need Xcode's XCTest)
make lint       # shellcheck on the scripts
make app        # build the app bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). The programs this app installs (Pat, Direwolf, VardeFM, Mercury, Data2G, Hamlib) are not part of this repository or the DMG; each is fetched from its own project and keeps its own license. See [third-party software](docs/third-party.md).
