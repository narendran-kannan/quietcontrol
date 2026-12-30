# App Store Connect listing copy

Ready-to-paste copy for the QuietControl macOS App Store listing. Update the
**Name** field if the App Store Connect record uses a different unique name
(`QuietControl` was already taken when the record was created; the bundle ID,
SKU, and Xcode product name stay `io.github.narendran-kannan.quietcontrol` /
`quietcontrol-macos` / `QuietControl`).

## Core fields

- **Name** (30 max): `QuietControl for Headphones`
- **Subtitle** (30 max): `Unofficial headphone controls`
- **Bundle ID:** `io.github.narendran-kannan.quietcontrol`
- **SKU:** `quietcontrol-macos`
- **Platform:** macOS 14.0 or later
- **Primary category:** Utilities
- **Secondary category:** Productivity
- **Price:** Free
- **Age rating:** 4+
- **Copyright:** `© 2026 Narendran Kannan`
- **App Privacy:** Data Not Collected
- **Encryption:** `ITSAppUsesNonExemptEncryption = NO` (already in the
  Info.plist; answer "No" to the export-compliance question if prompted)

## URLs

- **Privacy Policy URL:** `https://github.com/narendran-kannan/quietcontrol/blob/main/PRIVACY.md`
  (switch to the deployed website privacy page once it is live)
- **Support URL:** `https://github.com/narendran-kannan/quietcontrol/issues`
- **Marketing URL:** `https://www.narendran.me/works` (verify the live deploy
  before submitting)

## Promotional text (170 max)

> Listening modes, a 3-band EQ, battery status, and Smart EQ — all from your
> menu bar. Local-only, no account, no network calls.

## Keywords (100 max)

```
headphones,bluetooth,equalizer,menu bar,listening modes,automation,shortcuts,audio,quiet
```

## Description (4000 max)

> QuietControl is an unofficial, open-source, local-only macOS menu-bar
> controller for compatible headphones. It gives you quick access to confirmed
> listening-mode switching (Quiet, Aware, Immersion), Immersive Audio, a
> 3-band EQ with built-in and custom presets, Smart EQ, battery status,
> context-aware rules, global hotkeys, Shortcuts actions, a widget, and a
> `quietcontrol://` URL scheme.
>
> QuietControl is a menu-bar utility: look for the headphones icon in your
> menu bar (it has no Dock icon). It works with Bose QC Ultra Headphones
> (Gen 1) over Bluetooth Low Energy. Other models have not yet been verified.
> You need compatible headphones — QuietControl does not play audio itself and
> is not a replacement for Bose's own app.
>
> QuietControl is not affiliated with, endorsed by, or sponsored by Bose
> Corporation. Bose, QuietComfort, and QC Ultra are trademarks of Bose
> Corporation, used only to describe compatible hardware.
>
> **Local-only and private:** no account, licence, ads, analytics, telemetry,
> or network calls. Settings stay on your Mac. Smart EQ reads local
> now-playing information in memory to match presets and never saves or
> transmits track information; frontmost-app and microphone-in-use signals are
> also evaluated in memory only for rules you create.
>
> Source code, issue tracker, and privacy policy:
> https://github.com/narendran-kannan/quietcontrol
>
> Requires macOS 14 or later.

## Screenshot captions / files

Sanitized 2880×1800 screenshots (generated from real Gen 1 hardware captures;
the personal headphone name was replaced with the generic placeholder
`QC Ultra Headphones` in the header and connected card):

1. `build/appstore/screenshots/01-listening-modes-2880x1800.png` —
   Listening modes (Quiet / Aware / Immersion).
2. `build/appstore/screenshots/02-sound-eq-2880x1800.png` —
   Sound section, 3-band EQ and presets.
3. `build/appstore/screenshots/03-smart-eq-2880x1800.png` —
   Smart EQ and its local-only privacy note.

Keep Bose / QuietComfort / QC Ultra out of the app name, subtitle, keywords,
promotional text, and screenshot captions. They appear only in the factual
description disclaimer above. Do not mention the CLI or Homebrew in App Store
metadata (they are not in the App Store build), and do not add donation or
sponsor links (guideline 3.1.1).
