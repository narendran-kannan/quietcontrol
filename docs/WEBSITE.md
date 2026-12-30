# Personal-website release snippet

QuietControl's primary v1 distribution is GitHub Releases linked from the
maintainer's personal website (ADR 0003). This file is a ready-to-adapt website
section; replace `<version>` with the published SemVer when a release is cut,
and keep the wording honest about signing/notarization and unverified hardware.

## Current published release: v1.0.0-rc.2 (2026-12-30, notarized)

- Release page: `https://github.com/narendran-kannan/quietcontrol/releases/tag/v1.0.0-rc.2`
- DMG: `https://github.com/narendran-kannan/quietcontrol/releases/download/v1.0.0-rc.2/QuietControl-1.0.0-rc.2.dmg`
- ZIP: `https://github.com/narendran-kannan/quietcontrol/releases/download/v1.0.0-rc.2/QuietControl-1.0.0-rc.2.zip`
- Checksums: `https://github.com/narendran-kannan/quietcontrol/releases/download/v1.0.0-rc.2/SHA256SUMS`
- Published DMG SHA-256:
  `9674b26b51fa0f5586b721d405da3639427d79be9049550e73ca94dd08292d06`
- Published ZIP SHA-256:
  `be53c40140d86d22c780d47d86db84e3faf6c3ff396f92bca9075b5b9c3186e0`

Use these concrete URLs in the website download section for rc.2, and update
them when the next version is published. The earlier `v1.0.0-rc.1` release was
ad-hoc signed and **not notarized**; keep historical wording only as a legacy
note (it required **Open Anyway** or `xattr -dr com.apple.quarantine`).

Suggested stable links:

- Latest release page:
  `https://github.com/narendran-kannan/quietcontrol/releases/latest`
- Latest checksums file:
  `https://github.com/narendran-kannan/quietcontrol/releases/latest/download/SHA256SUMS`
- Versioned downloads (replace `<version>`):
  `https://github.com/narendran-kannan/quietcontrol/releases/download/v<version>/QuietControl-<version>.dmg`
  and
  `https://github.com/narendran-kannan/quietcontrol/releases/download/v<version>/QuietControl-<version>.zip`

## Markdown/HTML section

```html
<section id="quietcontrol">
  <h2>QuietControl</h2>
  <p>
    An unofficial, MIT-licensed macOS menu-bar controller for Bose QuietComfort
    Ultra headphones and earbuds. Local-only: no account, no telemetry, no
    network calls. Not affiliated with or endorsed by Bose Corporation.
  </p>
  <p>
    <a href="https://github.com/narendran-kannan/quietcontrol/releases/download/v<version>/QuietControl-<version>.dmg">
      Download QuietControl <version> (DMG, Universal)
    </a>
    &middot;
    <a href="https://github.com/narendran-kannan/quietcontrol/releases/download/v<version>/QuietControl-<version>.zip">
      ZIP
    </a>
    &middot;
    <a href="https://github.com/narendran-kannan/quietcontrol/releases/latest/download/SHA256SUMS">
      SHA256SUMS
    </a>
    &middot;
    <a href="https://github.com/narendran-kannan/quietcontrol/releases/latest">Release notes</a>
  </p>
  <p><strong>Requires macOS 14 or later (Apple Silicon or Intel).</strong></p>
  <p>
    <strong>Developer ID signed, notarized, and stapled:</strong> QuietControl
    rc.2 is signed with a paid Apple Developer Program Developer ID Application
    certificate and accepted by Apple's notary service, so Gatekeeper accepts
    it as <code>source=Notarized Developer ID</code> on personal Macs and
    managed Macs that allow <em>App Store and identified developers</em>. See
    the
    <a href="https://github.com/narendran-kannan/quietcontrol/blob/main/docs/VERIFYING_RELEASES.md">verification guide</a>.
    Macs restricted to <em>App Store only</em> still need a future Mac App Store
    listing; do not bypass your work profile. Legacy rc.1 was ad-hoc signed and
    not notarized and needed <em>Open Anyway</em> or
    <code>xattr -dr com.apple.quarantine</code>.
  </p>
  <p>
    Verify before installing:
    <code>shasum -a 256 -c SHA256SUMS</code>.
    Only live-verified on QC Ultra Headphones Gen 1 (0x4066, firmware
    1.6.7+g6ebabd2); Gen 2 and Earbuds 2 remain unverified. No automatic
    updates: check back here or on GitHub Releases.
  </p>
  <p>
    Prefer building from source? See the
    <a href="https://github.com/narendran-kannan/quietcontrol#build-bundle-and-install">README</a>
    (Command Line Tools only).
  </p>
</section>
```

## Install/update notes to display alongside the snippet

1. Download the DMG/ZIP and `SHA256SUMS` from the same GitHub Release.
2. Run `shasum -a 256 -c SHA256SUMS` in the download folder; confirm both files
   report `OK`.
3. Open the DMG and drag `QuietControl.app` to `/Applications` (or unzip and
   move the app).
4. First launch: rc.2 is Developer ID signed, notarized, and stapled, so open
   the app normally; Gatekeeper accepts it on personal Macs and managed Macs
   allowing App Store and identified developers. Macs restricted to App Store
   only still need a future Mac App Store listing. Do not disable Gatekeeper or
   SIP. (Legacy rc.1 was ad-hoc signed and not notarized and required Open
   Anyway or `xattr -dr com.apple.quarantine` after verifying the checksum.)
5. Grant Bluetooth when prompted. Turn Launch at Login off before moving or
   deleting the app.
6. Uninstall: quit, disable Launch at Login, remove the widget, delete
   `/Applications/QuietControl.app`, and optionally delete
   `~/Library/Application Support/QuietControl/`. If installed from the personal
   tap: `brew uninstall --cask quietcontrol` (add `--zap` to remove local
   settings).

Homebrew is not an official v1 installation path: `homebrew/cask` requires
Developer ID signing and notarization under Homebrew 5 policy. rc.2 meets that
signing bar, but has not been submitted to `homebrew/cask`. An optional
personal tap is published at
[`narendran-kannan/homebrew-quietcontrol`](https://github.com/narendran-kannan/homebrew-quietcontrol):
`brew install --cask narendran-kannan/quietcontrol/quietcontrol` (Homebrew 6+
requires trusting the non-official cask/tap). It installs the notarized rc.2
DMG. Do not recommend `--no-quarantine`; see `packaging/homebrew/README.md`.

Do not add analytics, remote fonts, or other network calls to the download
section of the personal website; keep downloads/checksums static or linked
directly to GitHub Releases.
