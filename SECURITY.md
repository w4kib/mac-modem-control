# Security

Please report security problems privately through GitHub's "Report a vulnerability" (Security tab) rather than a public issue.

Areas that matter most here: the Winlink password in Pat's `config.json`, the install and update paths, and anything that could key a transmitter unintentionally.

Install and Update do not trust upstream to the same degree:

- **Install** gets the versions pinned in `versions.env`. VardeFM and Data2G archives are checked against SHA-256 sums stored in this repo, Mercury is built from a pinned commit (checked after the fetch), and Pat is built with `go install` at a pinned tag, which Go's checksum database protects.
- **Update** installs upstream's newest release, which is not pinned. It trusts what upstream publishes under that tag now: VardeFM's checksum comes from the release's own `checksums.txt`, Data2G's from GitHub's asset digest, Mercury builds whatever commit the tag points to (the log names it), and Pat goes through Go's checksum database. Only tags that are plain version numbers are offered or installed.
- Pat's `config.json` and the app's one-time backup of it are kept private to your account (mode 0600), and so is the app's `settings.json`.
- The app is offline unless you switch on the launch update check (Pat > Settings > Updates) or press "Check now".
- A program path set in Settings is launched only if it is owned by you or root and not writable by other users, because programs the app launches inherit its microphone permission. Call sign, locator and sound card names are validated before they are written into a config file or sent to a modem.

Releases: DMGs are built only from `v*` tags on `main`; signing secrets live in a `release` environment that only `v*` tag runs can use, and only an admin can create those tags (`docs/releasing.md`).

Only the latest release is supported.
