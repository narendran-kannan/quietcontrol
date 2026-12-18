# Homebrew Cask (published personal tap)

The published personal tap is
[`narendran-kannan/homebrew-quietcontrol`](https://github.com/narendran-kannan/homebrew-quietcontrol),
with the cask at `Casks/quietcontrol.rb`. It currently serves
`v1.0.0-rc.1` (DMG SHA-256
`23bfc218e443f5256f6d9392a380133129825d4182d53ca341d58343c40fa8ae`).
See the tap README for install, tap-trust, and Gatekeeper steps.

`quietcontrol.rb` in this directory remains a release-agnostic **template**
with placeholder `version`/`sha256` values (the rc.1 values live in the tap).
Never commit placeholder checksums to the tap as final. Keep the template
caveats in sync when the tap cask changes.

## Install the published rc.1 tap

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

## Why this is not an official `homebrew/cask` submission

Homebrew 5+ requires macOS apps in the official `homebrew/cask` tap to pass
Homebrew's Gatekeeper checks (Developer ID signed and notarized). Unsigned or
ad-hoc casks are deprecated/disabled, and `--no-quarantine` is
deprecated/removed. QuietControl v1 is distributed without a paid Apple
Developer account, so it is **not eligible for `homebrew/cask`** (see
`docs/adr/0003-adhoc-github-website-distribution.md`). Homebrew maintainers
suggest personal/third-party taps for unsigned software, but those taps do not
bypass Gatekeeper and add another repository to maintain and trust.

The primary v1 distribution remains GitHub Releases + the personal website
(`docs/WEBSITE.md`, `docs/RELEASING.md`). The personal tap is an optional
convenience; it does not make the Gatekeeper warning disappear.

## Gatekeeper and trust caveats (shown to tap users)

- QuietControl v1 releases are ad-hoc signed and **NOT notarized** (no paid
  Apple Developer certificate). Homebrew verifies the cask's pinned DMG
  SHA-256 and still applies quarantine; first launch is blocked by Gatekeeper.
- Users must verify the checksum/source and approve the app via
  **System Settings → Privacy & Security → Open Anyway** (requires an
  administrator password) or deliberately run `xattr -dr com.apple.quarantine
  /Applications/QuietControl.app` only after trusting the release. Do not
  disable Gatekeeper or SIP.
- Do not recommend `--no-quarantine` (deprecated in Homebrew 5 and removed in
  current Homebrew) and never claim the app is notarized.
- On managed/work Macs restricted to App Store and identified ("Known")
  developers, Gatekeeper overrides are disabled so this ad-hoc tap cask cannot
  run; becoming an identified developer requires paid Apple Developer Program
  membership with a Developer ID certificate and notarization (or App Store
  distribution). Do not tell users to bypass work profiles.
- Only QC Ultra Headphones Gen 1 (`0x4066`, firmware `1.6.7+g6ebabd2`) is
  live-verified; Gen 2 and Earbuds 2 remain unverified.
- Ad-hoc rebuilds change the code identity, so upgrades may require re-granting
  Bluetooth permission and re-toggling Launch at Login.

## Validation status and updating the tap

At rc.1 publication the cask passed `ruby -c Casks/quietcontrol.rb`, and the
published DMG URL/checksum match the public release's `SHA256SUMS`. Homebrew
was not installed on the build Mac, so `brew style`, `brew audit`, and a
functional `brew install --cask` / uninstall test remain manual checks on a
Mac with Homebrew; `brew audit` may flag the unsigned ad-hoc build by design.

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
   rc.1), so the rc.1 cask intentionally omits it. Add/restore livecheck once a
   stable `v1.0.0` release exists, or keep updating `version`/`sha256` manually.
5. If a future release is Developer ID signed and notarized, it becomes eligible
   for an official `homebrew/cask` submission; revisit the tap/ADR at that time
   rather than misrepresenting the ad-hoc tap.
