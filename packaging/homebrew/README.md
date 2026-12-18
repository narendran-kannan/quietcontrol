# Homebrew Cask template (personal tap only)

`quietcontrol.rb` in this directory is a **template only** for an optional
future personal tap (for example `narendran-kannan/homebrew-quietcontrol`). It
contains placeholder `version`/`sha256` values and must not be installed,
submitted, or presented as a published cask until a real public GitHub Release
exists.

## Why this is not an official `homebrew/cask` submission

Homebrew 5+ requires macOS apps in the official `homebrew/cask` tap to pass
Homebrew's Gatekeeper checks (Developer ID signed and notarized). Unsigned or
ad-hoc casks are deprecated/disabled, and `--no-quarantine` is deprecated.
QuietControl v1 is distributed without a paid Apple Developer account, so it is
**not eligible for `homebrew/cask`** (see
`docs/adr/0003-adhoc-github-website-distribution.md`). Homebrew maintainers
suggest personal/third-party taps for unsigned software, but those taps do not
bypass Gatekeeper and add another repository to maintain and trust.

The primary v1 distribution is GitHub Releases + the personal website
(`docs/WEBSITE.md`, `docs/RELEASING.md`). Treat Homebrew as a later,
maintainer-opt-in convenience only if there is demand.

## If you later choose to publish a personal tap

1. Complete `docs/RELEASING.md` and publish a public tagged GitHub Release with
   `QuietControl-<version>.dmg`, `QuietControl-<version>.zip`, and
   `SHA256SUMS`.
2. Copy the `.dmg` SHA-256 from the published `SHA256SUMS` into `sha256` and set
   `version` to the released SemVer without the leading `v`.
3. Verify the cask against the real release:
   ```sh
   brew style ./quietcontrol.rb
   brew install --cask ./quietcontrol.rb
   brew uninstall --cask quietcontrol
   ```
   `brew audit` may reject/flag an ad-hoc unsigned app by design; do not
   misrepresent the result to users. Newer Homebrew versions may require users
   to trust the third-party tap before installing its casks; verify the current
   Homebrew behavior against its docs.
4. Publish the personal tap and document the trust/tap steps plus the Gatekeeper
   caveats accurately. Do not claim the app is notarized, do not recommend
   disabling Gatekeeper/SIP, and do not promise `--no-quarantine` (deprecated in
   Homebrew 5). Users must verify `SHA256SUMS` and approve the app via
   **System Settings → Privacy & Security → Open Anyway** or deliberate
   `xattr -dr com.apple.quarantine` removal after checking the checksum.

The cask URLs point at GitHub Releases under
`narendran-kannan/quietcontrol`, use bundle id
`io.github.narendran-kannan.quietcontrol`, and zap only paths used by the app's
sources/privacy documentation. Launch at Login is managed by
`SMAppService.mainApp`; there is no custom login-item file to delete, and the
cask caveats instruct users to turn it off/remove it in System Settings.
