# App Review notes (draft)

Paste into App Store Connect → App Review Information → Notes. Replace
bracketed placeholders once the demo video is recorded and attached.

---

QuietControl is an unofficial, open-source, local-only macOS menu-bar utility
that controls listening modes, EQ, Smart EQ, Immersive audio, and related
settings on compatible Bose QuietComfort Ultra headphones over Bluetooth. It
is not affiliated with, endorsed by, or sponsored by Bose Corporation.

**Opening the app:** QuietControl is a menu-bar-only app (`LSUIElement`), so it
has no Dock icon. After launch, click the headphones icon in the menu bar to
open the panel. Opening `quietcontrol://status` (or using the "Show
QuietControl Panel" Shortcuts action) also opens the panel. Without compatible
paired headphones the panel shows "No compatible headphones found"; that is
expected.

**Hardware needed / demo video:** QuietControl requires real Bose QC Ultra
Headphones (Gen 1, product ID 0x4066) connected over Bluetooth Low Energy.
Reviewers will not have compatible headphones, so the attached 32-second
screen recording (`QuietControl-Gen1-demo.mp4`) shows the app connected to
real Gen 1 hardware (firmware 1.6.7+g6ebabd2, battery 40%) and switching
Quiet → Aware → Immersion → Quiet with each confirmed state visible in the
panel. The personal headphone name in the recording has been replaced with
the generic placeholder `QC Ultra Headphones`. Only Gen 1 is live-verified;
Gen 2 and Earbuds 2 remain unverified and are not claimed as verified.

**Clean-room implementation:** QuietControl is an independent, clean-room
implementation written by the developer using public Bluetooth profiles and
observed device behavior for interoperability. It contains no Bose code,
assets, services, or servers, and makes no network requests. Compatibility
with Bose hardware is factual; the app name, subtitle, keywords, icon, and
screenshots do not use Bose or QuietComfort branding.

**Privacy:** QuietControl collects no data and has no networking entitlement.
There are no accounts, ads, analytics, telemetry, or third-party SDKs. The app
is sandboxed with Bluetooth and App Group entitlements; the widget is
sandboxed with the App Group only (no Bluetooth, network, microphone, camera,
Apple Events, or file-picker entitlements). The optional widget reads a local
JSON snapshot from the App Group container containing the headphone display
name, battery percentage, and confirmed listening mode.

The "frontmost app" and "microphone in use" signals are read in memory only to
evaluate user-created automation rules and are never stored or transmitted.
Smart EQ is off by default; when enabled it reads local now-playing metadata
in memory to match EQ presets and never saves or transmits track information.

**App Store build:** Version 1.0.0 (build 1), App Group
`group.io.github.narendran-kannan.quietcontrol`, bundle ID
`io.github.narendran-kannan.quietcontrol`, macOS 14.0+. The App Store build is
the menu-bar app plus widget; the separate CLI/Homebrew helper is not included.

---

## Demo video checklist (before attaching)

- [x] Panel recorded with the real connected Gen 1 device visible (firmware
      1.6.7+g6ebabd2, battery 40%).
- [x] Switch Quiet → Aware → Immersion → Quiet with the panel visible and each
      confirmed state shown.
- [x] Personal headphone name sanitized to `QC Ultra Headphones`; no MAC
      addresses, host names, notifications, or track metadata in frame.
- [ ] Attach `build/appstore/demo/QuietControl-Gen1-demo.mp4` to App Review
      notes (App Review notes do not always accept large video files; upload
      if the attachment field rejects it).

## Submission sanity checks

- [ ] Build 1 finished processing in App Store Connect; select it for 1.0.0.
- [ ] Listing copy from `docs/APP_STORE_LISTING.md` entered; no Bose /
      QuietComfort / QC Ultra in name, subtitle, keywords, or screenshots.
- [ ] Privacy policy, support, and marketing URLs resolve publicly.
- [ ] Screenshots uploaded from `build/appstore/screenshots/` (2880×1800).
- [ ] App Privacy: Data Not Collected; export compliance: no exempt encryption.
- [ ] Demo video attached; review notes pasted and placeholders replaced.
- [ ] TestFlight / signed-build sandbox smoke checks completed (Bluetooth,
      Launch at Login, widget, Shortcuts, URL scheme, settings migration).
