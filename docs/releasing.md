# Releasing

Maintainers only.

Versions are semantic (`X.Y.Z`, or `X.Y.Z-rc.1` for a pre-release). `VERSION` is the single source: the app's version, the DMG's name and the release tag all come from it.

1. `make release-prep VERSION=X.Y.Z` sets `VERSION` and cuts the Unreleased entries of `CHANGELOG.md` into a dated `X.Y.Z` section.
2. Commit that on a branch, open a PR, merge it.
3. Tag the merge: `git tag vX.Y.Z && git push origin vX.Y.Z`.

The **Release** workflow then tests, checks the tag is exactly `v<VERSION>`, builds the app, signs it with a Developer ID certificate (hardened runtime), builds the DMG, notarizes and staples it, and publishes `MacModemControl-X.Y.Z.dmg` and its `.sha256` as a GitHub release whose notes are that version's CHANGELOG section. A tag with a suffix is marked a pre-release. A version's assets are written once and never replaced: to fix a release, ship a new version.

Repository secrets it needs (Settings > Secrets and variables > Actions):

| Secret | What |
|---|---|
| `MACOS_CERTIFICATE` | the "Developer ID Application" certificate exported as a .p12, base64-encoded |
| `MACOS_CERTIFICATE_PASSWORD` | the .p12's password |
| `APPLE_API_KEY` | an App Store Connect API key (.p8), base64-encoded |
| `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID` | that key's ID and its issuer ID |

Without the certificate and key the workflow still builds, but the DMG is unsigned and the release is a pre-release with a note saying so (macOS blocks it until opened with right-click > Open). Pull requests that touch the release files run the same build unsigned as a dry run and never see the secrets.

`make dmg` builds `build/MacModemControl-X.Y.Z.dmg` locally (ad-hoc signed, for trying the packaging).
