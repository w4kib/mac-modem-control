# Releasing

Maintainers only.

Versions are semantic (`X.Y.Z`, or `X.Y.Z-rc.1` for a pre-release). `VERSION` is the single source: the app's version, the DMG's name and the release tag all come from it.

1. `make release-prep VERSION=X.Y.Z` sets `VERSION` and cuts the Unreleased entries of `CHANGELOG.md` into a dated `X.Y.Z` section.
2. Commit that on a branch, open a PR, merge it.
3. Tag the merge: `git tag vX.Y.Z && git push origin vX.Y.Z`.
4. Approve the run in GitHub (Actions > the Release run > Review deployments). The signing secrets are not released until you do.

DMGs are built only from `v*` tags. No branch or pull request ever builds, signs or sees the signing secrets, and the workflow refuses a tag whose commit is not on `main`.

The **Release** workflow then tests, checks the tag is exactly `v<VERSION>`, builds the app, signs it with a Developer ID certificate (hardened runtime), builds the DMG, notarizes and staples it, and publishes `MacModemControl-X.Y.Z.dmg` and its `.sha256` as a GitHub release whose notes are that version's CHANGELOG section. A tag with a suffix is marked a pre-release. A version's assets are written once and never replaced: to fix a release, ship a new version.

Secrets it needs, stored as **environment secrets** of the `release` environment (Settings > Environments > release), not as repository secrets: a repository secret can be read by a workflow on any branch, an environment secret only by runs the environment allows (here: `v*` tags, after approval):

| Secret | What |
|---|---|
| `MACOS_CERTIFICATE` | the "Developer ID Application" certificate exported as a .p12, base64-encoded |
| `MACOS_CERTIFICATE_PASSWORD` | the .p12's password |
| `APPLE_API_KEY` | an App Store Connect API key (.p8), base64-encoded |
| `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID` | that key's ID and its issuer ID |

Without the certificate and key the workflow fails: there is no unsigned release.

## Repository protections

`scripts/protect-repo.sh` applies them through the GitHub API (needs a public repository or a paid plan, and admin rights; it can be run again safely): `main` changes only through a pull request whose `Swift` check passes, with no force-push or deletion; only an admin can create, move or delete a `v*` tag; the `release` environment only accepts `v*` tags (and asks for your approval where the plan allows reviewers); third-party actions must be pinned to commit SHAs (Dependabot keeps the pins current); the default token is read-only; pull requests from outside contributors need approval before their workflows run. Secret values cannot be read back through the API, so moving the five secrets into the `release` environment and deleting the repository copies is done by hand.

`make dmg` builds `build/MacModemControl-X.Y.Z.dmg` locally (ad-hoc signed, for trying the packaging).
