# Homebrew Cask (published personal tap)

The published personal tap is
[`narendran-kannan/homebrew-quietcontrol`](https://github.com/narendran-kannan/homebrew-quietcontrol),
with the cask at `Casks/quietcontrol.rb`. It currently serves
`v1.0.0-rc.2` (Developer ID signed, notarized, and stapled; DMG SHA-256
`9674b26b51fa0f5586b721d405da3639427d79be9049550e73ca94dd08292d06`).
See the tap README for install, tap-trust, and verification steps.

`quietcontrol.rb` in this directory remains a release-agnostic **template**
with placeholder `version`/`sha256` values (the rc.1 values live in the tap).
Never commit placeholder checksums to the tap as final. Keep the template
caveats in sync when the tap cask changes.

## Install the published rc.2 tap

Homebrew 6+ requires explicit trust for non-official taps/casks. Install with
the fully qualified name (trusts only this cask) or tap and trust it first:

```sh
brew install --cask narendran-kannan/quietcontrol/quietcontrol
# or:
brew tap narendran-kannan/quietcontrol
brew trust --cask narendran-kannan/quietcontrol/quietcontrol
brew install --cask quietcontrol
```

Upgrade with `brew upgrade --cask quietcontrol`. Before uninstalling, turn off
Launch at Login in QuietControl's footer and remove QuietControl from
**System Settings → General → Login Items** if it is still listed; then run
`brew uninstall --cask quietcontrol` (add `--zap` to remove
`~/Library/Application Support/QuietControl` and the app-group container path).

## Why this is a personal tap (not yet official `homebrew/cask`)

Homebrew 5+ requires macOS apps in the official `homebrew/cask` tap to pass
Homebrew's Gatekeeper checks (Developer ID signed and notarized) and deprecates/
removes `--no-quarantine`. QuietControl `v1.0.0-rc.2` is now Developer ID
signed, notarized, and stapled, so it meets that signing bar, but it has **not**
been submitted to `homebrew/cask`; this personal tap remains optional and is not
official Homebrew. The earlier rc.1 was ad-hoc signed and not notarized.

The primary distribution remains GitHub Releases + the personal website
(`docs/WEBSITE.md`, `docs/RELEASING.md`).

## Gatekeeper and trust caveats (shown to tap users)

- Homebrew verifies the cask's pinned DMG SHA-256. `v1.0.0-rc.2` is Developer
  ID signed, notarized by Apple, and stapled (app and DMG), so Gatekeeper
  accepts it as `source=Notarized Developer ID` on personal Macs and managed
  Macs that allow App Store and identified developers.
- Do not recommend `--no-quarantine` (deprecated in Homebrew 5 and removed in
  current Homebrew) and never claim an ad-hoc/unnotarized build is notarized.
- The earlier rc.1 was ad-hoc signed and not notarized: it required **Open
  Anyway** or deliberate `xattr -dr com.apple.quarantine
  /Applications/QuietControl.app` after verifying trust and was blocked on
  managed Macs restricted to App Store and identified developers.
- Macs restricted to **App Store only** still require a future Mac App Store
  listing; do not tell users to bypass work profiles.
- Only QC Ultra Headphones Gen 1 (`0x4066`, firmware `1.6.7+g6ebabd2`) is
  live-verified; Gen 2 and Earbuds 2 remain unverified.
- Release rebuilds are notarized with the same Developer ID team, so upgrades
  should preserve TCC/Login Items permissions better than ad-hoc rebuilds; still
  turn Launch at Login off before uninstalling.

## Validation status and updating the tap

At rc.2 publication the cask passes `ruby -c Casks/quietcontrol.rb`, and the
published DMG URL/checksum match the public release's `SHA256SUMS`. Homebrew
was not installed on the build Mac, so `brew style`, `brew audit`, and a
functional `brew install --cask` / uninstall test remain manual checks on a
Mac with Homebrew.

For each future release:

1. Complete `docs/RELEASING.md` and publish a public tagged GitHub Release with
   `QuietControl-<version>.dmg`, `QuietControl-<version>.zip`, and
   `SHA256SUMS`.
2. In the tap repository's `Casks/quietcontrol.rb`, set `version` to the
   released SemVer without the leading `v` and `sha256` to the `.dmg` SHA-256
   from the published `SHA256SUMS` (and keep homepage/caveats accurate). Update
   this directory's template caveats if the wording changed.
3. Validate with `ruby -c Casks/quietcontrol.rb`, `brew style` where available,
   and a functional `brew install --cask narendran-kannan/quietcontrol/quietcontrol`
   / launch / `brew uninstall --cask quietcontrol` test. Homebrew 6+ may require
   trusting the third-party tap/cask before installing.
4. `livecheck` with `:github_latest` ignores GitHub pre-releases (such as
   rc.2), so the rc.2 cask intentionally omits it. Add/restore livecheck once a
   stable `v1.0.0` release exists, or keep updating `version`/`sha256` manually.
5. Releases from rc.2 onward are Developer ID signed and notarized and meet the
   signing bar for official `homebrew/cask`; official submission remains a
   separate decision. Do not describe this personal tap as official Homebrew.
