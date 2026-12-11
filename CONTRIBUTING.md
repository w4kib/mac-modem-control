# Contributing

Thanks for helping. This is a small project for amateur radio operators who use Macs; bug reports from real stations are especially valuable.

## Reporting a problem

Open an issue and include: macOS version and chip, app version (`VERSION`, shown in the app), your radio and sound-card interface, which modem, and the relevant log lines (the app has Copy buttons on each log). Please remove your Winlink password. Your call sign is fine to include.

If the radio did or did not key, say how it is keyed (CM108 GPIO, VOX, CAT through rigctld). Most of the hard bugs are there.

## Setting up

```
git clone https://github.com/w4kib/mac-modem-control && cd mac-modem-control
make test       # swift test
make lint       # shellcheck on scripts/*.sh
make app        # build/MacModemControl.app
```

Requirements: macOS 14+, Swift 6 toolchain, `shellcheck` (`brew install shellcheck`). The Command Line Tools are enough to build; the XCTest-based tests need full Xcode and also run in CI. Without Xcode, avoid `@State`/`@Test`-style macros (use `ObservableObject`).

Layout: `Sources/ModemControlCore` (logic, no UI), `Sources/ModemControlUI` (SwiftUI views), `Sources/MacModemControl` (app entry), `scripts/` (shell used by the Makefile and the app), `templates/` (config templates), `Tests/`.

## Making a change

1. Branch from `main` (`feature/...`, `fix/...`, `chore/...`). Do not push to `main`; it is protected and needs CI to pass.
2. Keep the change focused. Add or update tests; logic belongs in `ModemControlCore` where it can be tested without the UI.
3. Add a line under `Unreleased` in `CHANGELOG.md` for anything a user would notice.
4. Keep the README a description of what works today. Details go in `docs/`.
5. Run `make test` and `make lint`. Shell scripts must pass `shellcheck`.
6. Open a pull request describing what changed and how you tested it, including the hardware if it touches PTT, audio or CAT.

Commit as you like while working; you do not need to squash or rebase your own history. The maintainer squash-merges every pull request, so `main` gets one commit per PR. The PR title becomes that commit's subject and the description its body, so make the title a clear one-line summary and keep the description accurate.

## Rules of thumb

- Anything that transmits must be explicit, user-triggered and confirmed. Never key a radio as a side effect.
- Never log or store the Winlink password outside Pat's own config.
- Versions of installed programs are pinned in `versions.env`; `Installer.patVersion` and `vardefmVersion` must match it (a test checks).
- Report what you actually verified on hardware, and say so when something is untested.

## Releases

Maintainers only: see [docs/releasing.md](docs/releasing.md).

By contributing you agree your work is released under the [MIT license](LICENSE).
