# Homebrew Cask template

`quietcontrol.rb` in this directory is a **template only** for a future
`homebrew-quietcontrol` tap or a `homebrew/cask` submission. It intentionally
contains placeholder `version`/`sha256` values and must not be installed,
submitted, or presented as a published cask until a real GitHub Release exists.

Before using it:

1. Complete `docs/RELEASING.md` and publish a tagged GitHub Release with
   `QuietControl-<version>.dmg`, `QuietControl-<version>.zip`, and
   `SHA256SUMS`.
2. Copy the `.dmg` SHA-256 from the published `SHA256SUMS` into `sha256` and set
   `version` to the released SemVer without the leading `v`.
3. Verify the cask against the real release:
   ```sh
   brew audit --cask --strict ./quietcontrol.rb
   brew style ./quietcontrol.rb
   brew install --cask ./quietcontrol.rb
   ```
4. Only then publish the tap or open a `homebrew/cask` PR. Do not create a
   public tap or submit a cask as part of this repository's release-engineering
   prep without a maintainer decision and credentials.

The cask URLs point at GitHub Releases under
`narendran-kannan/quietcontrol`, use bundle id
`io.github.narendran-kannan.quietcontrol`, and zap only paths used by the app's
sources/privacy documentation. Launch at Login is managed by
`SMAppService.mainApp`; there is no custom login-item file to delete, and the
cask caveats instruct users to turn it off/remove it in System Settings.
