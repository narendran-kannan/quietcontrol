# Personal-website release snippet

QuietControl's primary v1 distribution is GitHub Releases linked from the
maintainer's personal website (ADR 0003). This file is a ready-to-adapt website
section; replace `<version>` with the published SemVer when a release is cut,
and keep the wording honest about ad-hoc signing and unverified hardware.

## Current published release: v1.0.0-rc.1 (2026-12-18)

- Release page: `https://github.com/narendran-kannan/quietcontrol/releases/tag/v1.0.0-rc.1`
- DMG: `https://github.com/narendran-kannan/quietcontrol/releases/download/v1.0.0-rc.1/QuietControl-1.0.0-rc.1.dmg`
- ZIP: `https://github.com/narendran-kannan/quietcontrol/releases/download/v1.0.0-rc.1/QuietControl-1.0.0-rc.1.zip`
- Checksums: `https://github.com/narendran-kannan/quietcontrol/releases/download/v1.0.0-rc.1/SHA256SUMS`
- Published DMG SHA-256:
  `23bfc218e443f5256f6d9392a380133129825d4182d53ca341d58343c40fa8ae`
- Published ZIP SHA-256:
  `c5e896a2fa1ae3d89b1475fb962e192e8daaab899b25f2a89dafd0ff660c50e8`

Use these concrete URLs in the website download section for rc.1, and update
them when the next version is published.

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
    <strong>Unsigned/not notarized build:</strong> QuietControl is ad-hoc signed
    (no paid Apple Developer certificate). After verifying the checksum, macOS
    may show an unidentified-developer warning. Open
    <em>System Settings &rarr; Privacy &amp; Security</em> and click
    <em>Open Anyway</em>, or after verifying the checksum remove quarantine:
    <code>xattr -dr com.apple.quarantine /Applications/QuietControl.app</code>.
    See the
    <a href="https://github.com/narendran-kannan/quietcontrol/blob/main/docs/VERIFYING_RELEASES.md">verification guide</a>.
    On managed/work Macs restricted to App Store and identified developers,
    macOS disables Open Anyway and this ad-hoc build cannot run until a
    notarized Developer ID release is available.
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
4. First launch: approve the app via **System Settings → Privacy & Security →
   Open Anyway** after verifying the checksum. Do not disable Gatekeeper or SIP.
   On a managed/work Mac whose profile allows only App Store and identified
   ("Known") developers, Open Anyway is disabled and an ad-hoc build cannot run;
   "Known Developer" requires paid Apple Developer Program membership with a
   Developer ID certificate and notarization (or App Store distribution), so
   managed-Mac users need IT/MDM approval or a future notarized release.
5. Grant Bluetooth when prompted; grant again after upgrades if macOS treats the
   ad-hoc rebuild as a new app. Turn Launch at Login off before moving or
   deleting the app.
6. Uninstall: quit, disable Launch at Login, remove the widget, delete
   `/Applications/QuietControl.app`, and optionally delete
   `~/Library/Application Support/QuietControl/`. If installed from the personal
   tap: `brew uninstall --cask quietcontrol` (add `--zap` to remove local
   settings).

Homebrew is not an official v1 installation path: `homebrew/cask` requires
Developer ID signing and notarization under Homebrew 5 policy. An optional
personal tap is published at
[`narendran-kannan/homebrew-quietcontrol`](https://github.com/narendran-kannan/homebrew-quietcontrol):
`brew install --cask narendran-kannan/quietcontrol/quietcontrol` (Homebrew 6+
requires trusting the non-official cask/tap). It installs the same ad-hoc rc.1
DMG and does **not** bypass Gatekeeper: approve the app via **Open Anyway** or
deliberate quarantine removal after verifying trust. Do not recommend
`--no-quarantine`; see `packaging/homebrew/README.md`. Managed/work Macs
restricted to App Store and identified developers cannot override Gatekeeper
and will still block this ad-hoc tap cask.

Do not add analytics, remote fonts, or other network calls to the download
section of the personal website; keep downloads/checksums static or linked
directly to GitHub Releases.
