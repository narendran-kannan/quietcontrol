# QuietControl

An unofficial, open-source, native macOS menu-bar controller for Bose QuietComfort Ultra headphones and earbuds.

> Status: **v1.0.0-rc.1 release candidate** — the first public pre-release is
> published on [GitHub Releases](https://github.com/narendran-kannan/quietcontrol/releases/tag/v1.0.0-rc.1)
> (universal ad-hoc-signed DMG/ZIP + `SHA256SUMS`); see
> [`docs/release-notes/v1.0.0-rc.1.md`](docs/release-notes/v1.0.0-rc.1.md).
> No paid Apple Developer account is required and artifacts are **not
> notarized** (ADR 0003); the personal website links to the release via the
> snippet in [`docs/WEBSITE.md`](docs/WEBSITE.md). A clean user-state
> Gatekeeper/Open Anyway, Bluetooth TCC, Launch at Login, URL/CLI, ZIP
> reinstall, and uninstall check passed on macOS 27 arm64; a separate
> clean-Mac/second-account test remains recommended. Final `v1.0.0` stable is
> still gated on #22/#23 and second-model hardware verification. Only Gen 1 QC
> Ultra Headphones (`0x4066`, variant `0x01`, firmware `1.6.7+g6ebabd2`) have
> live hardware evidence; Gen 2 and Earbuds 2 remain hardware-unverified.
> Official Homebrew (`homebrew/cask`) requires Developer ID signing and
> notarization under Homebrew 5 policy, so QuietControl is not available there.
> An optional **personal tap**
> ([`narendran-kannan/homebrew-quietcontrol`](https://github.com/narendran-kannan/homebrew-quietcontrol))
> serves the same ad-hoc rc.1 DMG without bypassing Gatekeeper. **Managed/work
> Macs** restricted to App Store and identified ("Known") developers disable
> Open Anyway, so this ad-hoc build cannot run there until a notarized Developer
> ID release is available. See [`docs/hardware-notes.md`](docs/hardware-notes.md)
> for the sanitized live evidence log, [`docs/BMAP.md`](docs/BMAP.md) for
> protocol verification status, [`docs/RELEASING.md`](docs/RELEASING.md) for the
> release gates, [`docs/WEBSITE.md`](docs/WEBSITE.md) for the website
> download/install snippet, and [`docs/APP_STORE.md`](docs/APP_STORE.md) for
> Mac App Store audit follow-up (what is fixed now vs what remains blocked on
> full Xcode and the paid Apple Developer Program). No screenshots are included
> yet; release screenshots must be captured from the real app and must not be
> fabricated.

QuietControl is an independent project. It is not affiliated with, endorsed by, or sponsored by Bose Corporation. Bose, QuietComfort, QC Ultra, and related marks are trademarks of Bose Corporation, used here only to describe compatible hardware.

## Why another Bose Mac app?

- **BLE-first, with opt-in Classic fallback.** Talks BMAP over the `FEBE` GATT service so it can coexist with the Bose phone app and inspect state without waking the Mac audio link. An off-by-default Classic Bluetooth RFCOMM fallback can be enabled in Connection settings (diagnostics explain the wake/audio and channel-busy trade-offs).
- **Context rules.** Automatically switch to Aware for meetings, Quiet + EQ for music, and restore your previous mode afterwards.
- **Private Smart EQ.** Optional track-aware EQ driven by local mappings and the headphones' own now-playing metadata, with no cloud relay.
- **Native macOS automation.** Shortcuts / App Intents, URL scheme, CLI, hotkeys, and a widget.
- **No licence, account, telemetry, or trial.** MIT licensed.

## Release status and scope

Features on `main` are organized by the original milestones. They are built
and tested, but **no version tags or release artifacts have been published
yet**; #26 has prepared universal ad-hoc-signed DMG/ZIP/checksums, the release
workflow, and release/verification/website docs for GitHub Releases + personal
website distribution (ADR 0003). Publication is still gated on making the
repository public, clean-Mac verification, `release` environment approval, a
second hardware-verified model, and pending #22/#23 items (see
[`docs/RELEASING.md`](docs/RELEASING.md)). Hardware status is tracked separately
in [`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md) and
[`docs/BMAP.md`](docs/BMAP.md).

| Milestone / release | Highlights | Current status on `main` |
|---|---|---|
| M0–M3 / v0.1 | BLE probe + BmapCore/BmapLink/BmapSession, menu-bar app shell, header/battery, Quiet/Aware/Immersion, Launch at Login, URL scheme/CLI, bundle script | Implemented; live-verified on Gen 1 (modes, reconnect, TCC-pending timeout, quit, URL/CLI, Launch at Login registration) |
| M4 / v0.2 | Immersive Audio Still/Motion (`5.15` Gen 1, guarded `31.10` Gen 2/Earbuds), manual 3-band EQ with presets/custom presets | Implemented; Gen 1 Immersive/EQ live-verified (Gen 1 Still/Motion can detach `31.3` to `0xFF`); Gen 2/Earbuds Immersive writes disabled by default/unverified |
| M5 / v0.3 | Audio Sources read model/switching, pairing, Mac audio recovery, earbuds battery/charging | Implemented; Gen 1 live probes found `5.1`/`4.9` work, `4.4`/`4.5` time out, `4.12` returns `FuncNotSupported`, pairing start/cancel/read-back works; switches/Mac audio Bose matching/earbuds components remain limited/unverified as noted below |
| M6 / v0.4 | Context rules, App Intents/hotkeys/widget, local Smart EQ, opt-in RFCOMM fallback | Implemented; rules frontmost-app and RFCOMM explicit Classic/hotkeys live-verified on Gen 1. #22 remains open/blocked for Xcode `appintentsmetadataprocessor` (Shortcuts metadata/discovery) and widget-gallery verification; #23 remains open/blocked for real AVRCP `5.6` metadata (Gen 1 returns unavailable); RFCOMM automatic BLE-failure fallback/cross-host busy copy still need smoke |
| M7 / v1.0 | Protocol/privacy/security/contributor/hardware docs, CI guards, release packaging | #25 docs/templates/guards implemented; #26 universal packaging, DMG/ZIP/checksums, release workflow, ADR 0002 (omit Sparkle), ADR 0003 (ad-hoc GitHub + website distribution), published personal Homebrew tap (`narendran-kannan/homebrew-quietcontrol`), `CHANGELOG.md`/`RELEASING`/`VERIFYING_RELEASES`/`WEBSITE` prepared; **v1.0.0-rc.1 published** with clean user-state install checks. Final v1.0.0 still pending #22/#23, Gen 2/Earbuds 2 hardware reports, and separate clean-Mac/website-link verification; #26 remains open for the final release |

## Documentation

- [Analysis and reverse-engineering notes](docs/ANALYSIS_AND_PLAN.md) — research snapshot: ANCBuddy study, BMAP background, community project landscape, open questions.
- [Implementation plan](docs/IMPLEMENTATION_PLAN.md) — architecture, ordered backlog, release gates, definition of done.
- [BMAP protocol reference](docs/BMAP.md) — maintained packet/transport/operation reference, verification status/evidence, capability matrix per model, safe/unsafe paths, sanitized examples (QC-25).
- [Hardware testing guide](docs/HARDWARE_TESTING.md) — per-model/firmware test matrix/checklist, safe testing rules, log collection, sanitization, filling hardware reports; evidence log in [hardware-notes.md](docs/hardware-notes.md).
- [Architecture and simulator guide](docs/ARCHITECTURE.md) — module boundaries, data flow, concurrency/session lifecycle, request expectations, rules/Smart EQ/RFCOMM details, and `VirtualHeadphone` test harness.
- [Context rules engine](docs/RULES.md) — rule model, triggers/debounce, priority, restore/manual-override semantics, providers, persistence, UI, and limitations (QC-21).
- [Native automation surface](docs/APP_INTENTS.md) — App Intents/App Shortcuts actions, metadata/Xcode build limitation, global hotkeys, widget snapshot/extension, deep links, and verification status (QC-22).
- [Local Smart EQ](docs/SMART_EQ.md) — local now-playing reader (`5.6`), mapping model/precedence, confirmed-EQ apply/fallback/manual/rules semantics, privacy, persistence, limitations, and hardware-smoke status (QC-23).
- [Cookbook](docs/COOKBOOK.md) — Shortcuts/CLI/URL/Raycast/Alfred/Stream Deck/rule/Smart EQ recipes using implemented surfaces.
- [Privacy policy](PRIVACY.md) — exact local JSON storage inventory, what is never collected, Smart EQ/now-playing handling, logging/redaction, and no-network stance.
- [Security policy](SECURITY.md) — supported versions, private vulnerability reporting via GitHub Security Advisories, scope, local-only network policy, trace redaction, provenance, no-warranty expectations.
- [Contributing guide](CONTRIBUTING.md) — CLT-only setup/build/test/bundle workflow, issue/PR workflow, Swift Testing, coding conventions, fixture provenance, adding device profiles/rules/strings, provenance rules; [Code of Conduct](CODE_OF_CONDUCT.md).
- [Issue map](docs/ISSUE_MAP.md) — local backlog IDs (QC-01…QC-26) mapped to GitHub issue numbers, milestones, and dependencies.
- [Changelog](CHANGELOG.md) — Keep a Changelog/SemVer `1.0.0-rc.1` release candidate entries, release-engineering prep, known limitations, and hardware verification matrix.
- [v1.0.0-rc.1 release notes](docs/release-notes/v1.0.0-rc.1.md) — published release candidate artifacts, verification, install/Gatekeeper steps, hardware matrix, and known limitations.
- [Releasing guide](docs/RELEASING.md) — current v1.0.0 blockers, ad-hoc GitHub Releases + personal-website path, versioning, universal build/package, optional future signing/notarization, tag/release workflow, personal-tap Homebrew notes, and rollback/reproducibility.
- [Website release snippet](docs/WEBSITE.md) — ready-to-adapt download/install/verification section for the personal website (links to GitHub Releases and `SHA256SUMS`).
- [Verifying releases](docs/VERIFYING_RELEASES.md) — `SHA256SUMS`, `lipo`, `plutil`, `codesign`, `stapler`, `spctl`, Gatekeeper/Open Anyway, clean-Mac test, ad-hoc TCC reset, and reproducibility limits.
- [ADR 0001: base stack and licensing](docs/adr/0001-base-stack-and-licensing.md)
- [ADR 0002: omit Sparkle for v1](docs/adr/0002-omit-sparkle-for-v1.md) — no auto-update framework/feed/EdDSA key in v1; manual GitHub Releases/website updates.
- [ADR 0003: ad-hoc GitHub + website distribution for v1](docs/adr/0003-adhoc-github-website-distribution.md) — no paid Apple Developer account; official Homebrew requires notarization, personal tap published for rc.1.
- [Homebrew Cask (personal tap)](packaging/homebrew/README.md) — published personal tap `narendran-kannan/homebrew-quietcontrol`, template for future releases, not an official `homebrew/cask` submission.
- [Third-party notices and provenance](THIRD_PARTY_NOTICES.md) — no third-party code copied; reference projects and excluded proprietary material.

The task backlog lives in GitHub Issues and Milestones (M0–M7). Each issue is also mirrored in `docs/issues/` so the plan is readable offline. The backlog can be re-synced idempotently with `python3 scripts/create_issues.py --repo narendran-kannan/quietcontrol`.

## Build, bundle, and install

Requirements: macOS 14 or later and a Swift 6 toolchain. Development/live
testing used Swift 6.4 with **Command Line Tools only** (no Xcode or
`xcodebuild`) on macOS 27 arm64. There are no third-party dependencies.

```sh
swift build              # debug build of all modules and executables (app, CLI, probe, widget)
swift test               # all Swift Testing suites (no hardware/Bluetooth/audio needed)
swift build -c release   # release binaries under .build/release
./.build/debug/quietcontrol --help

./scripts/bundle.sh --no-sign          # assemble build/QuietControl.app (ad-hoc signed, native arch)
./scripts/bundle.sh --no-sign --arch universal  # arm64 + x86_64 bundle (lipo-verified)
for bin in Contents/MacOS/QuietControl Contents/Helpers/quietcontrol \
  Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget; do
  lipo -archs "build/QuietControl.app/$bin"
done
plutil -lint build/QuietControl.app/Contents/Info.plist
codesign --verify --deep --strict --verbose=2 build/QuietControl.app

./scripts/package-release.sh --arch universal --no-sign  # build/release DMG+ZIP+SHA256SUMS (gitignored)
./scripts/verify-release.sh --dir build/release --arch universal  # checksums, ZIP, DMG mount, lipo, plist, codesign
./scripts/check-imports.sh
./scripts/lint-no-proprietary.sh
./scripts/check-no-network.sh           # no network frameworks/APIs/endpoints in Sources
open build/QuietControl.app            # menu-bar item appears; no Dock icon, no window

# Xcode project (app + widget + embedded App Intents metadata; Debug local ad-hoc)
xcodebuild -project QuietControl.xcodeproj -scheme QuietControl \
  -configuration Debug -derivedDataPath build/xcode build
```

### Bundle layout

- `build/QuietControl.app/Contents/MacOS/QuietControl` — app executable (SwiftPM product `QuietControlApp`; target/module remains `QuietControl`).
- `Contents/Helpers/quietcontrol` — CLI (kept in a separate directory because APFS is case-insensitive: `quietcontrol` and `QuietControl` cannot coexist as files in `Contents/MacOS`); omitted from `--app-store` builds.
- `Contents/Resources/en.lproj/Localizable.strings` — localized string catalog (plus SwiftPM resource bundle).
- `Contents/Resources/AppIcon.icns` and `Contents/Resources/PrivacyInfo.xcprivacy` — app icon and minimal privacy manifest (also included in the widget extension).
- `Contents/PlugIns/QuietControlWidget.appex` — WidgetKit extension (bundle id `io.github.narendran-kannan.quietcontrol.widget`), built/embedded/signed by `bundle.sh` when the toolchain supports it.
- `Contents/Info.plist` — `LSUIElement=true`, `LSMinimumSystemVersion=14.0`, bundle id `io.github.narendran-kannan.quietcontrol`, `CFBundleIconFile=AppIcon`, `ITSAppUsesNonExemptEncryption=false`, `NSBluetoothAlwaysUsageDescription` only (the obsolete `NSBluetoothPeripheralUsageDescription` is not emitted), `quietcontrol://` URL scheme, version/build, copyright/non-affiliation note, category/signature metadata. App Intents metadata (`Metadata.appintents`) is **not** embedded by CLT-only `bundle.sh` builds; the Xcode project (`QuietControl.xcodeproj`, verified with Xcode 27.3) embeds it with all actions/App Shortcut phrases (see [`docs/APP_INTENTS.md`](docs/APP_INTENTS.md)). App Store builds add `QuietControlAppGroup` to both app and widget plists; GitHub/Homebrew builds omit it and never query an App Group container.
- `bundle.sh` flags: `--arch native|arm64|x86_64|universal` (or `QUIETCONTROL_ARCH`; native default is fast for local/CI, universal is release-oriented), `--no-sign` ad-hoc without credential lookup, `--unsigned` skip signing, `--identity <name>` Developer ID with hardened runtime + timestamp, `--app-store` sandboxed layout (requires numeric `X.Y.Z` version, adds sandbox + Bluetooth + App Group entitlements and `QUIETCONTROL_APP_GROUP`, omits the CLI; ad-hoc `--app-store` is a smoke build only, not a submittable archive); default is ad-hoc or uses `DEVELOPMENT_TEAM`/`SIGNING_IDENTITY` if configured. `QUIETCONTROL_VERSION`/`QUIETCONTROL_BUILD_NUMBER` override plist versions; otherwise a `vX.Y.Z` GitHub tag/exact git tag derives the version and `GITHUB_RUN_NUMBER` the build number. `SOURCE_DATE_EPOCH` normalizes bundled timestamps (default 2024-01-01Z) and `.DS_Store`/AppleDouble/xattrs are stripped best-effort.
- `package-release.sh` supports ad-hoc (`--no-sign`), unsigned (`--unsigned`), and optional Developer ID signing/notarization when a complete notary credential scheme is configured; without credentials it skips notarization explicitly and never labels the artifact notarized. `verify-release.sh` automates checksum/ZIP/DMG/codesign/lipo/plist checks and `--expect-notarized` stapler/spctl checks.

### Installation, upgrade, and uninstall

**Current state (honest):** **v1.0.0-rc.1** is published as the first public
release candidate on [GitHub Releases](https://github.com/narendran-kannan/quietcontrol/releases/tag/v1.0.0-rc.1)
(ad-hoc signed universal DMG/ZIP + `SHA256SUMS`, not notarized; ADR 0003). No
final `v1.0.0` stable release has been tagged yet; it remains gated on #22/#23,
Gen 2/Earbuds 2 hardware reports, and a separate clean-Mac/website-link check
(see [`docs/RELEASING.md`](docs/RELEASING.md)). Official Homebrew is not
available for this ad-hoc build.

**Install from a local build (works today):**

1. Build `./scripts/bundle.sh --no-sign --arch universal` (app at
   `build/QuietControl.app`) or package locally with
   `./scripts/package-release.sh --arch universal --no-sign` (artifacts under
   gitignored `build/release/`). The local fallback version is `1.0.0-rc.1 (1)`
   unless `QUIETCONTROL_VERSION`/tag/env sets a release version.
2. Copy/drag `QuietControl.app` to `/Applications` for reliable Launch at Login
   (`SMAppService.mainApp`); the Launch at Login smoke used a copy in
   `/Applications` and removed it afterward. Launch at Login status `.notFound`
   on a fresh packaged app is treated as Off (not an error).
3. An ad-hoc build is not notarized. Locally built apps normally launch; a
   downloaded ad-hoc copy may be quarantined by Gatekeeper (verify checksums and
   use Open Anyway; see [`docs/VERIFYING_RELEASES.md`](docs/VERIFYING_RELEASES.md)).
4. Optional CLI: symlink `Contents/Helpers/quietcontrol` from the bundle if
   wanted (see [CLI](#cli)); it is not installed globally by default.

**Install v1.0.0-rc.1 (published GitHub Release):**

- Download `QuietControl-1.0.0-rc.1.dmg` (or `.zip`) and `SHA256SUMS` from the
  [v1.0.0-rc.1 GitHub Release](https://github.com/narendran-kannan/quietcontrol/releases/tag/v1.0.0-rc.1)
  (also linked from the personal website), verify
  `shasum -a 256 -c SHA256SUMS`, open the DMG, and drag `QuietControl.app` to
  `/Applications`. rc.1 artifacts are ad-hoc signed and **not notarized**;
  first launch shows a Gatekeeper block, so use **System Settings → Privacy &
  Security → Open Anyway** (requires an administrator password; macOS then
  marks the app user-approved) or deliberately run `xattr -dr
  com.apple.quarantine /Applications/QuietControl.app` after verifying the
  checksum. Managed/work Macs restricted to App Store and identified developers
  cannot use Open Anyway and will block this ad-hoc build until a notarized
  Developer ID release is available (see below). See
  [`docs/WEBSITE.md`](docs/WEBSITE.md) for the website snippet and
  [`docs/VERIFYING_RELEASES.md`](docs/VERIFYING_RELEASES.md) for verification.
- Homebrew (optional personal tap): official `homebrew/cask` requires Developer
  ID signing and notarization under Homebrew 5 policy, so QuietControl v1 is
  **not** available there without a paid Apple Developer account. The optional
  personal tap [`narendran-kannan/homebrew-quietcontrol`](https://github.com/narendran-kannan/homebrew-quietcontrol)
  serves the same ad-hoc rc.1 DMG:
  `brew install --cask narendran-kannan/quietcontrol/quietcontrol`
  (Homebrew 6+ trusts the fully qualified cask; or
  `brew tap narendran-kannan/quietcontrol` then
  `brew trust --cask narendran-kannan/quietcontrol/quietcontrol`). It does not
  bypass Gatekeeper: after `brew install`, approve the app via **Open Anyway**
  or deliberate quarantine removal as above. Primary install/upgrade remains
  replacing the app from GitHub Releases or the personal website.
- **Managed/work Macs ("Known Developers"):** if your Mac is managed by an MDM
  or work profile that allows only **App Store and identified developers** (or
  App Store only), macOS disables the Gatekeeper **Open Anyway** override, so
  neither the DMG nor the personal tap can launch this ad-hoc build.
  "Identified/Known Developer" means an Apple Developer Program member signing
  with a **Developer ID Application** certificate and **Apple notarization**
  (or App Store distribution). That requires the paid Apple Developer Program
  (~US$99/year; there is no individual/student discount and fee waivers apply
  only to eligible nonprofits, accredited schools, and government entities).
  Managed-Mac users need IT/MDM approval or a future notarized release; do not
  try to bypass the work profile.

**Upgrade:**

- Quit QuietControl, replace `/Applications/QuietControl.app` with the newer
  build from the GitHub Release/personal website (or
  `brew upgrade --cask quietcontrol` if you installed from the personal tap),
  verifying the checksum first. Settings JSON under `~/Library/Application Support/QuietControl/`
  is preserved across upgrades (tested with a ZIP reinstall of rc.1). Check
  About or the app bundle Info.plist for the version (the unbundled CLI
  fallback reports the source `QuietControlBuild` version, currently
  `1.0.0-rc.1`).
- Replacing/rebuilding an ad-hoc binary changes its code identity; Bluetooth
  TCC permission or Launch at Login registration may need to be re-granted (see
  [Troubleshooting](#troubleshooting)).

**Uninstall:**

1. Quit QuietControl from the footer or menu bar.
2. Turn off Launch at Login in the footer if enabled, and remove QuietControl
   from **System Settings → General → Login Items** if it is still listed
   (`SMAppService.mainApp`; there is no custom login-item file).
3. Remove the widget from Notification Center/Widget gallery if you added one.
4. Delete `/Applications/QuietControl.app` (or run
   `brew uninstall --cask quietcontrol` if you installed from the personal
   tap; add `--zap` to remove local settings).
5. Optional full data removal: quit the app and delete
   `~/Library/Application Support/QuietControl/`, which contains
   `rules.json`, `smart-eq.json`, `hotkeys.json`, `connection.json`,
   `custom-eq-presets.json`, and `widget-snapshot.json`. App Store/sandboxed
   builds keep settings and the widget snapshot in their sandbox/App Group
   containers instead; remove the app to remove its container. A personal-tap
   `--zap` removes these if you installed that way.
6. Remove any CLI symlink such as `/usr/local/bin/quietcontrol`, and optionally
   remove QuietControl from **System Settings → Privacy & Security → Bluetooth**.
   The app creates no log files and stores no `UserDefaults`/Preferences plist
   keys; unified logs are managed by macOS.

The menu-bar app currently provides the QC-10 shell, QC-11 header status, QC-12
listening modes, QC-13 Launch at Login / About / URL / CLI integration, QC-14
Immersive Audio Still/Motion with guarded writes and read-only `0xFF` resolution,
QC-15 manual 3-band EQ with verified presets and reset, QC-16 read-only
Audio Sources fast/metadata read model with reconciliation, and QC-17 Audio
Sources switching with capability-gated `4.12` routing, `4.1`/`4.2` fallbacks,
explicit consent prompts, bounded read-only confirmation, and cancellation. An
AppKit status item (same template headphones glyph, optional low-battery warning glyph,
and fresh-known battery percentage as before) toggles a popover hosting `PanelView`; this
replaces SwiftUI's `MenuBarExtra` so `quietcontrol://status` and the CLI `show` command
can programmatically open and focus the panel. The header is bound to `HeadphoneSession`
showing device identity, explicit connection/reconnect/error copy, and a `2.2` battery
pill with refresh/stale handling. The **Listening Mode** section reads `31.3` GET, shows
Quiet (“Full noise cancellation”), Aware (“Hear your surroundings”), and Immersion
(“Wider, more spacious sound”) with honest pending spinner/confirmed checkmark/error-
with-Retry-and-Cancel states, and switches with `31.3` START `[0/1/2, 0]` confirmed only
by a matching RESULT or one bounded read-back GET. Live-modified `0xFF`/unknown indices
show “Current mode was changed on the headphones” without highlighting a preset;
Cinema/custom show a neutral current-mode note. When Immersion is the effective mode,
a Still | Motion control appears under Listening Mode; `0xFF` resolved read-only to
Still/Motion merges into “Modified — Immersive (Still/Motion)” without highlighting a
preset. The **Sound** section provides the 3-band equalizer (Bass/Mid/Treble) with
verified read-back/pending/error states, built-in and custom presets, Reset Flat, and a
Save Preset sheet. The **Audio Sources** section paints
remembered/active/connected/This Mac state from a fast pass then merges per-host
metadata asynchronously, with honest unreported/unsupported/partial-error states.
QC-17 adds Switch/Connect row actions with disabled explanations, pending
spinners, explicit two-host/disconnect consent prompts, Stop Waiting/Cancel,
inline Retry/Cancel errors, and read-only reconciliation. QC-18 adds Pair New
Device inside the Audio Sources section with a confirmed pairing state machine
(`4.8` GET / START `[01]`/`[00]`), waiting-for-new-device instructions, Cancel
Pairing, distinct Retry/Dismiss errors for unsupported/rejected/unconfirmed/
timeout/disconnect, and read-only source refresh after pairing transitions.
QC-19 adds a CoreAudio-backed **Mac audio** row inside Audio Sources with
default-output detection, Bose output matching (UID exact when this Mac's
Bluetooth address is known; conservative name fallback otherwise), an explicit
“Use This Mac” action, bounded cancellable recovery polling after a successful
switch to This Mac, missing-output guidance with **Open Bluetooth Settings**,
and clear “Using This Mac” feedback. QC-20 adds grouped earbuds battery
components (Right / Left / Case plus a combined/lower-of-buds aggregate that
never uses the charging case) and read-only `2.5` charging-cable state
(“Cable connected” / “On battery”) while keeping headphones' single battery
pill unchanged. QC-21 adds a local event-driven context rules engine and
Rules sheet (meeting/mic, frontmost app, headphones connect, Bose output, gated
Focus triggers; confirmed mode/immersive/EQ actions; priority and restore/manual-
override semantics; JSON persistence; debounced CoreAudio mic monitoring) with
deterministic tests. QC-22 adds the native automation surface: App Intents /
App Shortcuts actions using the same confirmed AppModel flows, Carbon global
hotkeys with a Settings sheet (disabled by default, record/clear, conflict and
registration errors, local `hotkeys.json`), a versioned local widget snapshot
with WidgetKit reload hooks, a small/medium WidgetKit extension embedded by the
bundle script, and `quietcontrol://cycle`. QC-24 adds an optional,
off-by-default Classic RFCOMM fallback behind the footer **Connection** sheet:
`BmapRFCOMM` owns IOBluetooth (no CoreBluetooth imports), writes raw BMAP bytes
without BLE segmentation, feeds inbound RFCOMM bytes through
`PacketStreamParser`, resolves paired devices/channels via SDP `0x1101` with a
channel-2 fallback, retries safe first-write `kIOReturnUnderrun` a bounded
number of times, and enforces one RFCOMM client at a time. BLE stays the default
and RFCOMM is tried only after a BLE failure when **Allow Classic fallback** is
enabled (or via the explicit **Connect via Classic** action); preference is
stored at `Application Support/QuietControl/connection.json` (default off,
corrupt recovery), diagnostics show active transport (BLE/RFCOMM/unknown) and
the last fallback failure, and busy/refused/not-paired errors surface clear
copy with no retry loop. Live Gen 1 smoke verified the off-by-default path,
explicit **Connect via Classic** over channel 2 (SDP `0x1101`), battery/mode
reads, mode switch and restore over RFCOMM, corrupt-settings recovery, and a
clear timed-out fallback error with no retry loop when another local client
held channel 2 (see `docs/hardware-notes.md`); automatic BLE-failure fallback
and phone-held busy/refused paths remain unit-test/policy covered pending
cross-host smoke (issue #24). CLT-only builds compile/test the
intent types and widget extension but cannot run Xcode's
`appintentsmetadataprocessor`, so Shortcuts metadata/discovery requires a full
Xcode build (documented in `docs/APP_INTENTS.md`); global hotkeys, rules
frontmost-app triggers, pairing, Mac audio enumeration/default switching, Local
Smart EQ's unavailable path, and explicit RFCOMM fallback were live-smoked on
Gen 1 (`docs/hardware-notes.md`), while Shortcuts discovery, widget
gallery/timeline, and real AVRCP track metadata remain unverified (#22/#23
open/blocked). No placeholder sections remain. The footer has a real Launch at Login toggle with state detail/approval/error handling and
an “Open Login Items Settings” button when needed, plus repository, version,
Connection (off-by-default Classic RFCOMM fallback toggle, trade-off copy,
transport/last-fallback diagnostics, explicit Connect via Classic), Rules, Hotkeys,
About (with non-affiliation/MIT copy and an Acknowledgements link to
`THIRD_PARTY_NOTICES.md`), and Quit. It makes no Bluetooth or audio calls at launch;
`CBCentralManager` is created lazily only when the panel opens and the session connects,
and the RFCOMM adapter/central is created lazily only when the selection policy
requests Classic fallback.
Battery reads are read-only `2.2` GETs plus read-only `2.5` charging GETs;
unknown (`0xFF`) readings show `—`, never `0%`.

### Immersive Audio (QC-14)

Immersive Audio uses per-device protocol profiles resolved from the read-only `0.3`
product ID + `0.5` firmware capabilities snapshot:

| Product | Path | Guarded write profile | Default writes |
|---|---|---|---|
| QC Ultra Headphones Gen 1 (`0x4066`) | `5.15` spatial | `.spatialAudio5_15` | **enabled** (guarded; hardware-verified on firmware `1.6.7+g6ebabd2` — see hardware notes) |
| QC Ultra Headphones Gen 2 (`0x4082`) | `31.10` live settings | `.audioModesSettings31_10` | **disabled by default** (unverified; read-only resolution still works) |
| QC Ultra Earbuds 2 (`0x4062`) | `31.10` live settings | `.audioModesSettings31_10` | **disabled by default** (unverified; read-only resolution still works) |
| unknown product | `.none` | `.none` | disabled |

`DeviceCapabilities` exposes `immersivePath`, `immersiveWriteProfile`,
`immersiveWritesEnabled`, `supportsImmersiveWrites`, and `supportsImmersiveRead`;
`DeviceCapabilityOverride(immersiveWritesEnabled:)` is the documented test/future
hardware-verification hook to enable the Gen 2 guarded profile. Unsupported/gated
profiles show a disabled control with “Immersive Audio unavailable” and send no writes.

- **Read/resolve:** `HeadphoneSession.readImmersive()` strictly validates the payload
  (`5.15` exactly one byte 0/1/2; `31.10` exactly five bytes with supported spatial).
  `resolveImmersiveMode()` performs a fresh read-only `31.3` GET and, only for Immersion
  (`2`) or live-modified (`0xFF`), a read-only Immersive GET inside one serialized
  `withLink` closure. `0xFF` maps to modified Immersion Still/Motion only when the read
  yields a supported Still/Motion; Off/unknown/unsupported/missing path stays unresolved
  (generic “Current mode was changed on the headphones” banner, no control). Resolution
  never sends SETGET/START.
- **Guarded set:** `setImmersive(_ target: .still | .motion)` accepts only typed
  Still/Motion targets and runs the entire fresh mode check (`0xFF` resolution included),
  read-modify-write, SETGET echo verification, read-back verification, and post-write
  `31.3` mode check inside one serialized `withLink` closure. Gen 2 validates the fresh
  five-byte tuple with `AudioModesSettingsWriteGuard` (Immersion active, `autoCNC == 0`,
  only spatial changes), preserves `cnc`/`autoCNC`/`windBlock`/`anc` exactly, and
  verifies the read-back has the target spatial and identical protected siblings. Gen 1
  sends only validated five-byte `5.15` SETGET `[05 0F 02 01 spatial]`. On real Gen 1
  hardware (firmware `1.6.7+g6ebabd2`) changing Still/Motion detaches preset Immersion
  (`2`) to `0xFF`; this is accepted only after the read-back confirms the target
  Still/Motion, and the UI resolves it as modified Immersion. Gen 2 requires `31.3` to
  remain `2`. Starting from resolved `0xFF` accepts staying `0xFF` or becoming `2` only
  when Immersion remains effective with the verified target. Any failure returns a typed
  error with no fallback/retry write; concurrent set calls are rejected as busy.
- **App/UI:** `AppModel` maintains `ImmersiveAudioStatus` (confirmed setting, pending
  target, typed set failure/retry, freshness, capability path/write gate) and resolves
  on ready/reconnect/panel open/mode refresh/mode switch success/mode push. Taps show a
  pending spinner/disabled segments and confirm only after matching read-back; failures
  roll back to the previous confirmed setting with Retry/Cancel and localized copy
  (“Change rejected. Try again.”, “Couldn't confirm immersive audio”, “Immersive Audio
  unavailable”). Mode changes to Quiet/Aware/Cinema/custom/unknown hide the control and
  clear pending/error state without writes.

### Manual 3-band EQ (QC-15)

The Sound section reads and edits the headphones' `1.7` 3-band equalizer with every
write verified:

- **Protocol/controller:** `EQController` issues only `1.7` GET (`01 07 01 00`) and
  guarded `1.7` SETGET `[signed_value, band]` (Bass 0, Mid 1, Treble 2; signed two's
  complement, e.g. `−10` = `0xF6`). Reads strictly decode the 12-byte profile
  `[min, max, current, band] × 3` via `EQProfile(payload:)` and preserve device-reported
  signed min/max/current values. Device `FuncNotSupported`/`OpNotSupported`/
  `FBlockNotSupported` errors (BMAP codes 3/4/5) map to a typed `.unsupported` failure;
  malformed/empty/short/duplicate-band/out-of-range payloads map to
  `.malformedResponse` (never guessed). `SessionConfiguration.eqReadTimeout` and
  `eqWriteTimeout` default to 4 s; timeout/error leaves the session ready.
- **Verified band set:** `setEQBand(band:value:)` reads a fresh profile, validates the
  signed value against both the protocol −10…+10 range and the device-reported
  `min...max`, rejects out-of-range/invalid inputs before any SETGET (no implicit
  clamping at the session layer), and returns a zero-write no-op when the freshly read
  current value already equals the target. Otherwise it sends one SETGET
  (`BmapLink` `.setGetStatus`) and validates the STATUS reply: real Gen 1 hardware returns
  the updated 12-byte EQ profile (which must confirm the requested target with unchanged
  siblings), while some firmware/simulators echo the exact two-byte `[value, band]`;
  either form is accepted only when it confirms the change. It then reads back `1.7` and
  requires the target band's current value to match and every sibling band to be
  unchanged, all inside one serialized `withLink` closure. Reply/echo mismatch/ignored
  writes, read-back mismatch, sibling changes, device errors, timeouts, disconnects, and
  not-ready states map to typed `EQFailure` with no fallback/retry write.
- **Preset/preset apply:** `applyEQ(targets:)` runs in one serialized `withLink` closure:
  fresh read, upfront validation of all targets against the device range, diff against
  the confirmed current values (matching bands are skipped), then sequential verified
  SETGET + read-back per differing band in Bass → Mid → Treble order. The first failure
  stops immediately with `.partialApply(failedBand:applied:failure:)`; remaining bands
  are never written. Concurrent set/apply calls are rejected with `.busy` (single-flight
  EQ write token), and results are guarded against shutdown/generation/link changes.
- **App/UI state and presets:** `AppModel` maintains `EQStatus` (confirmed profile,
  freshness, unsupported/stale/read failure, pending targets/operation, write failure)
  and derives `SoundPresentation`. Presets live in one editable table:
  Flat `(0,0,0)`, Bass+ `(+4,+1,+2)`, Vocal `(0,+3,+1)`, Podcast `(−2,+3,0)`, Bright
  `(0,+1,+4)`. Preset application clamps each target to the fresh device-reported
  min/max (and −10…+10) before diffing/applying; the active preset highlight appears
  only when the fresh confirmed profile matches the clamped preset values. Reset Flat
  uses the same verified apply path. EQ refreshes on ready/reconnect and the shared
  panel-open debounce (battery → mode → EQ); disconnect/reconnect/unavailable/failed/
  idle marks retained values stale, product changes clear them, and stale/out-of-order
  reads are ignored. No preset is auto-applied on connect/first launch.
- **Truthful pending/error UI:** sliders commit only on release, keep a local draft while
  dragging, display the last confirmed signed numeric value (`+4`, `0`, `−2`) at all
  times, and show intended pending targets only as subtle “Applying ……” text/spinner.
  Failed writes never leave the unconfirmed target as stored: `AppModel` performs a
  read-only `1.7` reconciliation read and updates the confirmed profile to hardware truth
  when possible (or keeps the last confirmed values if that read fails), clears pending,
  and shows a localized error row with Retry (only when retryable/ready) and
  Cancel/Dismiss. Unsupported EQ shows a disabled “Equalizer unavailable” state and
  sends no writes. Custom presets are saved from the last confirmed hardware values,
  validated (trimmed non-empty, up to 32 characters, ±10 values, unique
  case-insensitive names including built-ins), and stored locally as JSON in
  `Application Support/QuietControl/custom-eq-presets.json` (missing/corrupt/partially
  invalid files recover safely and record an error). Explicit test `AppModel`
  initializers default to an in-memory/no-op store so tests never touch disk. There are
  no network calls.

### Audio Sources read model (QC-16)

QC-16 adds a strictly read-only, two-pass audio-sources read model. No `4.1`/`4.2`/
`4.8`/`4.12` START, no SET/SETGET, no `4.14` writes, pairing, or routing commands are
sent; the app only sends GETs expecting STATUS for `4.4`, `5.1`, `4.9`, and `4.5`.

- **Defensive decoders (`BmapCore`):** `HostList` (`4.4`) canonicalizes host order
  by raw six-byte address (deduplicated, stable across shuffled reads; `rawAddresses`
  keeps wire order; header byte variants preserved; misaligned trailing bytes
  rejected). `HostInfo` (`4.5`) preserves raw `status`/`flags` (only bit 0 is
  documented linked) and decodes names safely to `String?` (NUL/empty/whitespace/
  invalid UTF-8 -> nil, never throws/crashes; raw bytes preserved for diagnostics).
  `AudioSource` (`5.1`) accepts documented type 0 none / 1 Bluetooth / 2 auxiliary
  and firmware that uses byte 2 as an address count (e.g. type 2 with two complete
  addresses or count 3 with three): whole 6-byte addresses are parsed, `activeAddress`
  is the deterministic first Bluetooth address, `activeAddresses` keeps all,
  `auxiliaryActive` is true only for aux, and `activeReported` is false for unknown/
  address-less payloads so the UI says “Active stream not reported” instead of
  guessing. Partial trailing addresses are rejected. `LocalAddress` (`4.9`) requires
  exactly six bytes.
- **Reader/session:** `AudioSourcesReader` implements the **fast pass** (`4.4` + `5.1`
  + cached/once-per-connection `4.9`) with per-request timeouts
  (`audioSourcesListTimeout` default 4 s) and **partial failure indicators** (host
  list vs active source vs local address failures recorded separately; cancellation
  aborts without stale results). `4.9` successes/unsupported/malformed results are
  cached for the connection generation; reconnect resets the cache and refreshes.
  `HeadphoneSession.readAudioSourcesFast()` and
  `readHostMetadata(address:)` (`audioSourcesMetadataTimeout` default 3 s) run under
  the serialized `withLink` FIFO gate, tag results with `connectionGeneration`, stay
  ready on errors, and map failures to typed `AudioSourcesFailure` (`notReady`,
  `disconnected`, `cancelled`, `timeout`, `unsupported`, `malformedResponse`, device/
  protocol errors). `4.14` is not used by the app; `BmapRequests` exposes a
  documented read-only probe helper only, and the probe CLI accepts `--probe-4-14`
  for optional raw hardware investigation.
- **App state/UI:** `AppModel` owns `AudioSourcesStatus` (reconciled snapshot,
  freshness, stale/error/unsupported state, metadata pass in progress) and derives
  `AudioSourcesPresentation` + read-only `AudioSourcesSectionView` below Sound.
  Auto-refresh runs on ready/reconnect (including the shared 200 ms panel-open
  debounce after battery/mode/EQ), plus an explicit Refresh button. The sequential
  metadata pass (`4.5` per canonical host) publishes per-host updates merged in place
  without reordering or losing active/This Mac selection fields; unsupported/failed
  metadata marks only that host failed without dropping it. Closing the panel or a
  new refresh cancels/supersedes the metadata pass; stale generation/product/serial
  results are ignored; product changes clear retained sources; disconnect/reconnect
  mark retained data stale. A refresh/whole-pass error or partial failure never
  blanks the panel. Rows show active/playing, connected, remembered, and This Mac
  markers plus per-host metadata loading/failed indicators and accessibility
  identifiers (`section.audioSources`, `audioSources.refreshButton`,
  `audioSources.status`, `audioSources.active`, `audioSources.thisMac`,
  `audioSources.metadataLoading*`, `audioSources.error.*`, `audioSources.row.*`).
  Names/addresses are synthetic in tests and are displayed locally only; the app
  does not log real names/addresses. Switching/routing are addressed in QC-17
  and pairing in QC-18.

### Audio Sources switching (QC-17)

QC-17 adds `AudioSourceSwitcher` (`BmapSession`, Foundation-only) and
`HeadphoneSession.switchAudioSource(to:consent:knownSnapshot:)` with explicit
consent, read-only confirmation, and no optimistic state:

- **Commands and gating:** the only writes possible are three validated STARTs:
  `4.12` route `[0x82, addr×6]`, `4.1` connect `[0x00, addr×6]`, and `4.2`
  disconnect `[addr×6]` (no plain SET/SETGET, `4.8` pairing, `4.14`, pairing
  UI, or Mac audio calls). `4.12` is capability-gated per connection generation
  (starting from the product profile, usually `.unknown`): RESULT is accepted
  only as 7 bytes ending in the target address and STATUS only as 8 bytes whose
  last six are the target address (new `BmapLink` `.resultOrStatus`
  expectation tolerates PROCESSING and accepts either reply shape); ERROR
  codes 4/5/3 (`FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported`) mark
  routing `.unsupported` for that generation and fall back safely. Capability
  resets on reconnect/product change and is exposed on `SessionSnapshot` and
  switch results/events. Other ERROR/unexpected/timeout/disconnect responses
  fail typed with no retry/fallback write spam.
- **Fresh snapshot and confirmation:** each operation starts with a fresh
  read-only `4.4`/`5.1`/`4.9` fast pass plus a fresh `4.5` target check; a
  target already equal to the deterministic `5.1` `activeAddress` is a
  zero-write `.alreadyActive` no-op. Multiple `5.1` addresses are retained, but
  only the first/`activeAddress` counts as confirmed active. A linked target
  routes via `4.12` when capability is unknown/supported and requires a fresh
  `5.1` `activeAddress == target` poll within `audioSourceConfirmTimeout`
  (default 5 s, polled every 500 ms); mismatch/timeout maps to `.unconfirmed`
  (“Streaming may have changed, but Bose did not confirm the active source”)
  and never highlights the target. An unlinked target goes through `4.1`
  PROCESSING-only connect polling `4.5` linked / `5.1` active up to
  `audioSourceConnectTimeout` (default 15 s; `.connectTimeout` on expiry).
- **Safe fallbacks and explicit consent:** when routing is unsupported and the
  target is linked, the session never disconnects silently: it returns a
  `disconnectFallback` prompt naming the currently active host, and sends `4.2`
  only after the UI passes `.disconnectHost(exactHost)` consent for that host;
  a mismatched/stale consent or decline sends nothing. With no active Bluetooth
  host to disconnect it returns `.unsupported(.firmwareCannotRoute)` so the UI
  says source switching is not supported by this firmware. Connecting an
  unlinked third host while two others are linked returns a `twoHostsWarning`
  prompt and requires explicit `.connectWithTwoHosts` consent before `4.1`; if
  `4.5` cannot report linked state and routing is unsupported, the operation
  fails `.connectionStateUnknown` rather than guessing connect vs disconnect.
  After a consented `4.2`, the switcher confirms `5.1` active target (and only
  sends `4.1` if the target is no longer linked); the VirtualHeadphone
  multipoint-takeover behavior is opt-in for tests.
- **Single-flight, timeouts, cancellation, hooks:** concurrent switches fail
  `.busy` before traffic; each operation runs in one serialized `withLink`
  closure and is guarded against shutdown, disconnect, link/generation changes,
  and product changes. Defaults: route command timeout 4 s, connect/disconnect
  command timeout 4 s, poll interval 500 ms, confirm timeout 5 s, connect
  timeout 15 s (all injectable via `SessionConfiguration`). Cancelling
  (`stopWaitingForAudioSourceSwitch` / `cancelAudioSourceSwitch` / task
  cancellation) stops polling and prevents further requests, while an
  already-sent START cannot be undone and may finish in the background. The
  session exposes `audioSourceSwitchEvents` (progress/prompt/completed/
  unsupported/failed/cancelled) for the app and future rules/Mac-audio hooks.
- **App/UI:** `AppModel` adds `AudioSourceSwitchStatus` (pending target,
  staged progress, consent prompt, inline failure with Retry, stopped-waiting
  notice, routing capability) and a read-only reconciliation pass after
  confirmation/failure/cancel. Rows show Switch/Connect disabled with an
  explanation when not ready/stale/unsupported/busy/already active/metadata
  loading; duplicate names are numbered (“Name (2)”); pending rows show a
  spinner and guidance (“Still waiting for X. Bose may finish connecting in
  the background.”) with Stop Waiting/Cancel; consent prompts are explicit
  inline confirm/cancel choices with no default auto-confirm; errors show
  localized copy plus Retry/Cancel; an unsupported-routing notice explains
  firmware limits. Panel close cancels the background metadata pass but does
  not silently cancel a user-confirmed switch; disconnect/reconnect/product
  change/shutdown cancel it. Accessibility identifiers cover row actions,
  pending spinners, progress, prompts, errors, retry/cancel/stop, and routing
  note. Pairing is covered by QC-18 below; Mac audio output remains out of scope.
- **Known Gen 1 limitation / hardware status:** on QC Ultra Headphones Gen 1
  `0x4066` firmware `1.6.7+g6ebabd2`, live probes verified `5.1` active source
  and `4.9` local address, while `4.4`/`4.5` GETs timed out (with empty/`[00]`
  probes) and `4.12` returned `ERROR 04` (`FuncNotSupported`) while the active
  source stayed unchanged (`4.14` returned informational `[00]`). The UI paints
  the active summary plus partial-failure copy and guesses no hosts or switch
  targets. Remembered-host switching, the `4.12` success path, `4.1`/`4.2`
  consent fallback, two-host warning, and Stop Waiting/cancellation were not
  live-exercised (no remembered host target) and remain covered by
  VirtualHeadphone/unit tests; see `docs/hardware-notes.md` #16/#17 and
  [`docs/BMAP.md`](docs/BMAP.md).

### Pairing mode (QC-18)

QC-18 adds `PairingController` (`BmapSession`, Foundation-only) and
`HeadphoneSession.startPairing()` / `cancelPairing()` / `readPairingState()` /
`refreshPairingState()` / `dismissPairingFailure()` with a persistent
per-connection-generation pairing status (`PairingStatus` on `SessionSnapshot`
and `HeadphoneSession`) and a `pairingEvents` stream:

- **States/commands:** `idle`, `starting`, `pairing` (waiting for a new device),
  `canceling`, `failed(reason)`, and `unsupported`, with last confirmed
  `PairingPhase`, timestamps, failure/`failedOperation`, capability, and
  connection generation. The only writes are `4.8` START `[0x01]` (enter
  pairing) and `[0x00]` (cancel); reads are `4.8` GET expecting STATUS `[state]`.
  No plain SET/SETGET, no other register, and no `4.1`/`4.2`/`4.12`/`4.4`/`4.5`
  command is sent by pairing code. `PairingState` decodes defensively (empty/
  >2-byte payloads -> malformed; unknown phase bytes rejected without guessing).
- **Confirmation:** a START RESULT `[state, 1]` confirms only when the phase
  matches the request and the confirmation byte is `1` (a one-byte `[state]`
  RESULT is accepted defensively). Real Gen 1 hardware answers cancel-while-pairing
  with RESULT `[state, 7]`; the controller does not guess vendor-specific non-zero
  confirmation bytes and instead confirms them through a bounded `4.8` GET read-back
  before reporting success. A zero confirmation byte, mismatched phase, or failed
  read-back is a typed `.unconfirmed`; malformed payloads are `.malformedResponse`.
  If START times out (for example PROCESSING-only firmware), the controller polls
  read-only `4.8` GET every `pairingPollInterval` (default 500 ms) up to
  `pairingConfirmTimeout` (default 5 s): pairing confirms start only on phase
  `pairing`, and cancel confirms stop only on phase `idle`. A read-back that
  stays idle/ pairing ends in `.unconfirmed(...)` with the last observed phase;
  no usable read-back ends in `.timeout(start|cancel)`; malformed read-back ends
  in `.malformedResponse`. Device `ERROR` codes 4/5/3 map to `.unsupported` and
  mark `pairingCapability` `.unsupported` for the connection generation (no
  repeated writes); other ERROR codes map to `.rejected(detail)`.
- **Single-flight/double-start/cancel semantics:** `startPairing()` while a
  request is in flight or canceling throws `.busy` before any traffic; a start
  while pairing is already confirmed is a zero-write `.alreadyPairing` no-op;
  `cancelPairing()` while idle/unsupported is a zero-write `.notPairing` no-op.
  Canceling from confirmed pairing sends `[0x00]` once and confirms idle via
  RESULT or read-back; unconfirmed/timeout cancel keeps the truthful
  `confirmedPhase` (for example `pairing` with failed stage) and Retry retries
  cancel, never start. Dismiss clears the inline error back to active `.pairing`
  when the confirmed phase was still pairing, otherwise idle.
- **Lifecycle/cancellation/timeouts:** defaults are `pairingReadTimeout` 4 s,
  `pairingCommandTimeout` 4 s, `pairingConfirmTimeout` 5 s, and
  `pairingPollInterval` 500 ms (all injectable in `SessionConfiguration`).
  Disconnect/deactivate/shutdown cancels polling/active work and marks an active
  pairing state `.failed(.disconnected)` with `confirmedPhase = nil`, so the UI
  never pretends pairing is still active; reconnect resets to idle/unsupported
  from the product capability profile. Task cancellation stops further
  requests/polls and restores the last confirmed stage. Closing the panel does
  not cancel pairing or the operation. Quitting/disconnecting does not send an
  extra `[00]`: an already-sent START cannot be undone locally, and reconnect
  resets the state truthfully.
- **Source refresh hook & expectations:** `pairingEvents` emits stage/phase/
  confirmation/failure/cancel events plus `.sourcesMayHaveChanged` triggers on
  confirmed pairing-mode start/stop and observed phase transitions (including
  unsolicited `4.8` STATUS pushes). `AppModel` consumes events and triggers its
  existing read-only Audio Sources refresh after confirmed start/cancel and
  phase changes without touching any in-flight source-switch state. Pairing
  completion itself is driven by the new device/headphones; the UI tells the
  user to choose the headphones in Bluetooth settings on the new device and
  notes that the headphones may drop one connected device while pairing.
- **UI:** inside the Audio Sources section, “Pair New Device” is disabled with
  an explanation when not ready/unsupported/already pairing/in-flight/failed.
  Starting shows “Starting…” with a spinner and disabled Cancel; pairing shows
  “Waiting for New Device”, instructions, detail, and an enabled “Cancel
  Pairing”; canceling shows “Stopping…” with disabled Cancel. Unsupported shows
  a distinct explanation with no Retry; failures show distinct unconfirmed/
  rejected/timeout/disconnected/malformed copy with Retry (when ready and
  retryable) and Dismiss. Identifiers include
  `audioSources.pairNewDeviceButton`, `pairing.card`, `pairing.status`,
  `pairing.instructions`, `pairing.detail`, `pairing.spinner`,
  `pairing.cancelButton`, `pairing.error`, `pairing.error.detail`,
  `pairing.retryButton`, `pairing.dismissButton`, and `pairing.unsupported`.
  Panel close/reopen keeps the live stage. SF Symbols only; all copy is
  localized; no CoreBluetooth/BmapBLE imports were added outside the adapter.
- **Known Gen 1 limitation / hardware status:** on QC Ultra Headphones Gen 1
  `0x4066` firmware `1.6.7+g6ebabd2`, live smoke verified `4.8` GET idle
  `[00]`, start `PROCESSING` → `RESULT [01 01]` with GET read-back `[01]`, and
  cancel `PROCESSING` → `RESULT [00 07]` (vendor confirmation byte 7) confirmed
  via GET read-back `[00]`; the cancel-while-idle response was `RESULT [00 01]`.
  A transient BLE drop while entering pairing showed honest disconnected state
  and recovered. `31.6`/custom modes are not used. Completing pairing with a
  new device from the other device's Bluetooth settings, pairing while two
  hosts are linked, error paths, and post-pairing new-source discovery
  (`4.4`/`4.5` timeouts and `4.12` unsupported on Gen 1) remain unverified live
  and covered by VirtualHeadphone/unit tests; see `docs/hardware-notes.md` #18.

### Mac audio output monitor and recovery (QC-19)

Mac audio routing is a separate macOS CoreAudio layer from BMAP source
switching: the headphones can be connected/streaming while macOS still uses
other speakers or has not exposed a Bose output device yet. QC-19 adds the
`MacAudio` module (`CoreAudio` + `Foundation` + `BmapCore` only; no Bluetooth
protocol/CoreBluetooth/IOBluetooth/BmapSession/BmapLink/SwiftUI imports) and
integrates it into `AppModel` and the Audio Sources section:

- **HAL backend/provider:** `AudioDeviceProviding` abstracts device
  enumeration, default-output read/set, and change observation so tests use
  `FakeAudioDeviceProvider`/`NoopAudioDeviceProvider` and never touch real
  macOS audio. `CoreAudioDeviceProvider` enumerates
  `kAudioHardwarePropertyDevices`, filters output-capable devices by output
  `kAudioDevicePropertyStreamConfiguration` channel count > 0, reads names/UIDs
  defensively from CFString properties with no force unwraps, and reads/sets
  the default output via `kAudioHardwarePropertyDefaultOutputDevice` with
  `AudioObjectGetPropertyData`/`AudioObjectSetPropertyData`. It intentionally
  leaves `kAudioHardwarePropertyDefaultSystemOutputDevice` (alert/system
  sounds) untouched so a separate system-sound preference is not overridden.
  No microphone recording/audio capture or special permissions are involved,
  and creating the provider/AppModel performs no CoreAudio calls at launch.
  Change observation uses CoreAudio property listener blocks on the system
  object for devices + default output, dispatched on a private serial queue,
  with explicit removal on stop/deinit. AppModel observes lazily after the
  panel first uses Mac audio and stops on panel close/shutdown/quit.
- **Matching/confidence:** the preferred UID pattern is
  `<ADDR-WITH-HYPHENS-UPPERCASED>:output` (e.g.
  `AA-BB-CC-DD-EE-FF:output`), formatted by `BoseAudioOutputUID` from a
  `DeviceAddress`, raw bytes, or common address string formats with leading
  zeros preserved and case-insensitive comparison. This Mac's local Bluetooth
  address comes from `4.9` (`thisMacAddress`) and is cached for the launch.
  When the local address is known, only an exact UID match is a candidate
  (high confidence; renamed devices still match; name-only outputs are not
  guessed). When unknown, conservative case-insensitive Bose name terms
  (`Bose`, `QuietComfort`, `QC Ultra`, etc.) on output-capable, non-built-in,
  non-`:input` devices are low-confidence candidates; a renamed device with no
  known address yields no candidate. Multiple candidates are deterministic
  (confidence, current default, name, id).
- **Recovery flow:** `MacAudioRecoveryController` polls with an injectable
  `MacAudioClock` (default 8 s window, 500 ms poll interval; both
  configurable), checks cancellation before every enumeration/set/sleep, only
  ever calls `setDefaultOutputDevice` for a matched Bose candidate, verifies
  the switch by reading the default back, and returns typed
  switched/already-using/missing/requires-confirmation/cancelled/failed
  results. Never switches to non-Bose devices or claims Mac audio active from
  headphone connection/source alone.
- **App/UI:** `AppModel` exposes `refreshMacAudio()`, `useThisMac()`,
  `recoverMacAudio()`, `retryMacAudio()`, and `cancelMacAudioRecovery()` with
  an injectable provider/configuration/clock (explicit test initializers use a
  no-op provider and zero-wait recovery; production `AppModel()` injects
  `CoreAudioDeviceProvider` and the 8 s window). Mac audio refreshes on panel
  open/debounced panel refresh/URL status/app activation, after source-switch
  completion and pairing source refreshes, and when the cached local address
  changes; disconnect/reconnect/product change/shutdown/quit cancel in-flight
  recovery, while panel close keeps the short bounded recovery running and
  stops CoreAudio observation. After an explicit successful BMAP switch whose
  target equals this Mac's cached local address, the bounded recovery check
  runs in the background and auto-switches the default output only for a
  high-confidence UID match with visible “Mac audio: &lt;name&gt;” feedback;
  low-confidence name-only matches return a confirmation prompt with zero
  writes. Launch, headphone connect, panel open, switches to other hosts, and
  failed/declined/unsupported switches never auto-switch.
- **UI states/identifiers:** the compact row in `AudioSourcesSectionView`
  shows the observed current default output, Bose candidate/confidence,
  “Use This Mac” or confirmed “Using This Mac”, “Mac audio unavailable” with
  guidance + Open Bluetooth Settings (existing safe
  `x-apple.systempreferences:com.apple.BluetoothSettings` URL through the
  injectable opener) + Retry, Refresh, cancellable “Looking for Mac audio…”
  polling with Stop, actionable errors, and an informational note when the
  active headphone source is not this Mac/unreported. Identifiers include
  `macAudio.row`, `macAudio.defaultOutput`, `macAudio.useThisMacButton`,
  `macAudio.usingThisMac`, `macAudio.unavailable`,
  `macAudio.openBluetoothSettingsButton`, `macAudio.refreshButton`,
  `macAudio.retryButton`, `macAudio.stopButton`, `macAudio.error`,
  `macAudio.note`, and `macAudio.recoveryStatus`. SF Symbols only; all copy is
  localized; views/AppModel use the `MacAudio` abstraction only (no CoreAudio
  imports in `QuietControl`).
- **Hardware status:** live CoreAudio smoke on macOS 27 verified real output
  enumeration, missing-output guidance, temporary default-output switching to
  another device and back with read-back, and **Open Bluetooth Settings**
  opening the Bluetooth pane. No Bose Bluetooth output device was exposed
  during that smoke, so a real Bose UID/name match and the Use this Mac/
  automatic post-switch recovery path were not live-exercised (covered by
  MacAudio/AppModel fake-provider tests). Hardware-notes #20 also recorded a
  safe false negative: with the headphones connected for Classic audio, macOS
  exposed a renamed default output with UID `<headphone-Bluetooth-address>:output`
  (matching the headphones' Classic address, not the Mac controller address
  from BMAP `4.9`), and the conservative name heuristic did not match, so the
  app showed “Mac audio unavailable” without selecting a wrong device. See
  `docs/hardware-notes.md` #19/#20 for details.

### Earbuds battery components and charging status (QC-20)

QC-20 adds grouped `2.2` battery components and read-only `2.5` charging-cable
state without changing headphones' single battery display:

- **Grouped battery model (`BmapCore`):** `BatterySnapshot` (and
  `BatteryComponentLevel`) groups decoded `2.2` records by component ID
  (`0` legacy/primary/headphones, `1` right, `2` left, `3` case, `4` combined
  buds), never by wire position, and exposes canonical component-ID order,
  per-component levels with unknown markers (`percent == nil` for `0xFF`,
  `minutesRemaining == nil` for `0xFFFF`), duplicate component IDs, and the
  selected aggregate. Duplicate component records are ignored after the first
  record for that component (and counted in `duplicateComponentIDs`); unknown
  component IDs are preserved (`component N`) but never contribute to the
  aggregate. Malformed/short/unaligned payloads still throw
  `BmapDecodeError.invalidLength`/`valueOutOfRange` (no partial guessing).
  `BatteryStatus` keeps its existing API and adds grouped component accessors
  plus `charging: BatteryChargingStatus` (`.unknown`, `.onBattery`,
  `.cableConnected`, `.unsupported`; `isCharging` remains a compatibility view).
- **Aggregate rule:** prefer a known `combined` (`4`) level; otherwise use the
  lower known right (`1`) / left (`2`) bud level (a lone known bud is used as
  the single-value fallback; ties prefer right); otherwise use a known legacy
  `primary` (`0`) single/headphones record; otherwise unknown (`—`). The
  charging case (`3`) is **never** used as the header/menu-bar aggregate, and
  unknown/out-of-range component IDs never contribute. `remainingMinutes`
  follows the selected representative record and stays `nil` when its minutes
  are `0xFFFF`. Headphones keep their single `0` record behavior unchanged.
- **Charging `2.5` semantics/copy:** `ChargingState` strictly decodes a
  one-byte STATUS `[0/1]`: `1` means the charging cable is connected (not a
  measured charge rate), `0` means running on battery (`isCableConnected` /
  `isOnBattery`; `isCharging` retained for compatibility). Copy is accurate:
  **“Cable connected”** vs **“On battery”**, with tooltip/accessibility labels
  that explicitly note the charging rate is not reported. Empty/multi-byte/
  unsupported (`2+`/`0xFF`) payloads are rejected defensively.
- **Session read (read-only):** `HeadphoneSession.readChargingState(timeout:)`
  issues only `2.5` GET expecting STATUS via `withLink` with
  `SessionConfiguration.chargingReadTimeout` (default 4 s), returns
  `ChargingReadResult` tagged with `connectionGeneration`, and guards results
  against shutdown/disconnect/link/generation changes. Unsupported firmware
  (ERROR `FBlockNotSupported`/`FuncNotSupported`/`OpNotSupported`, codes 3/4/5)
  returns `state == nil` with `isUnsupported == true`; malformed/timeout/fault
  outcomes return `state == nil` with a mapped `BatteryFailure`; every outcome
  leaves the session ready, and only not-ready/stale reads throw
  `SessionError.notReady`. No writes are constructed by `2.2`/`2.5` paths, and
  unsolicited `2.5` pushes are ignored (not required/observed; charging is
  fetched via bounded GETs).
- **AppModel refresh/truthfulness:** `refreshBattery()` remains `2.2`-only;
  `refreshCharging()` reads `2.5` and updates only the charging field without
  disturbing the `2.2` reading. Charging refreshes on ready/reconnect, the
  shared panel-open debounce, header Refresh/`refreshBatteryAndCharging()`,
  URL status refresh, and after battery pushes, coalescing to one in-flight
  read plus at most one follow-up (no periodic polling loop). Unsupported or
  failed reads silently clear the indicator; they never mark the battery
  stale. Disconnect/reconnecting clears retained cable state so an old link's
  charging status is never shown fresh after reconnect; product changes clear
  battery + charging; stale generation/product/serial results are ignored.
  Headphones still perform the read-only `2.5` read (for diagnostics/future
  copy), but their single-battery presentation omits components/charging.
- **UI/identifiers:** For QC Ultra Earbuds 2 (`0x4062`) and generic unknown
  multi-record devices (component IDs right/left/case/unknown), the header
  shows the aggregate `%` pill plus a compact Right / Left / Case pill row
  (`—` for unknown/missing, red per component when fresh `<= 20%`) and a
  charging indicator when fresh and known; the menu bar uses only the
  aggregate percentage/low warning and never the case. Headphones keep the
  exact single pill. Identifiers retain `header.battery` for the aggregate
  pill and add `battery.aggregate` in presentation, `battery.components`,
  `battery.component.right/left/case` (plus numeric IDs), `battery.charging`,
  `battery.cableConnected`, and `battery.onBattery`; all copy is localized via
  `L10n` + `en.lproj/Localizable.strings`, SF Symbols only, no
  CoreBluetooth/BmapBLE imports in views/AppModel/presentation.
- **Tests/hardware status:** green unit tests cover grouped/shuffled/duplicate/
  unknown/case-only/legacy payloads, charging 0/1/malformed/unsupported,
  VirtualHeadphone responders/pushes/faults/scripts, session timeouts/
  generation/disconnect/shutdown guards and read-only wire assertions, and
  AppModel/presentation refresh/staleness/low-threshold/UI-copy states. Live Gen 1
  headphone smoke verified single-record `2.2` battery (50%), `2.5` `[00]`
  on-battery, unchanged single battery pill/menu bar, and no battery writes
  (`docs/hardware-notes.md` #20). **QC Ultra Earbuds 2 hardware is unverified:**
  per-bud/case/combined values, `2.5` `[01]` charging-cable state, and the
  component/charging UI are checked only with synthetic fixtures and
  VirtualHeadphone; issue #20 retains `hardware-needed`.

### Context rules engine (QC-21)

The Rules sheet (footer **Rules** button) provides a local, event-driven context
rules engine for calls, apps, headphones connect/Bose Mac audio output, and gated
Focus status:

- **Rule model/persistence:** Codable `ContextRule` (id, name, enabled, priority,
  triggers, optional app-filter conditions, optional listening mode / Immersive
  Still-Motion / built-in or custom EQ preset actions, `restoreOnEnd`) stored
  locally as versioned JSON at `Application Support/QuietControl/rules.json`
  (`schemaVersion: 1`; missing/corrupt/unsupported/partially invalid files recover
  safely with recorded errors; priorities normalize to unique contiguous `1...n`).
  Explicit test `AppModel` initializers default to an in-memory store. Templates:
  Meeting → Aware, Music → Quiet + Bass+, Podcasts → Quiet + Vocal, On connect →
  Quiet. No network, scripts, or private APIs.
- **Engine semantics:** `RuleEngine` (`@MainActor`, event-driven, coalesced single
  evaluation task, no polling) picks the highest-priority matching enabled rule
  (lower numeric priority wins, declaration/UUID tie-break). Actions use normal
  confirmed `AppModel` paths (mode `31.3`, guarded Immersive, verified EQ) and are
  skipped when already satisfied or while not ready; failures log once per trigger
  episode without retry loops. Restore baselines are captured per field the first
  time a `restoreOnEnd` rule changes it; manual changes from panel/URL/CLI mark the
  affected fields as overriding and clear pending restore until matching triggers
  end (explicit re-enable clears overrides). Overlapping triggers preempt
  deterministically: fields owned by a lower rule that the new winner does not
  target restore while preempted, and re-apply when the higher-priority context
  ends. Per-rule statuses (`inactive`/`active`/`applying`/`failed` + reason) and a
  redacted in-memory activity ring buffer (max 60; timestamps, events, actions,
  outcomes; frontmost app events log bundle IDs only) are shown in the Rules sheet.
- **Providers:** `MicrophoneActivityMonitor` in `MacAudio` uses read-only CoreAudio
  HAL input-device running state with injectable clock/config and debounce defaults
  **1.5 s start / 3 s end**, event-driven property listeners, no recording or
  microphone permission, graceful typed failures. `NSWorkspaceFrontmostAppMonitor`
  observes app activations (ignoring QuietControl itself) and supplies running apps
  for the editor app picker. Headphones-connected and Bose-output events reuse
  existing `AppModel` session/MacAudio state. Focus is gated off by default with a
  documented explanation (no Focus permission prompt/private APIs); tests inject a
  supported fake.
- **UI/tests:** Rules sheet (430×560) lists templates, enable toggles, deterministic
  priority up/down, edit/test/delete, per-rule status, inline custom editor
  (name, trigger, app bundle ID/name + running-app picker, mode, conditional
  Immersive Still/Motion, EQ preset, restore toggle, enabled, validation) and
  activity log with Clear. Test rule is a safe dry-run log (no headphone writes).
  All copy is localized via `L10n`/`Localizable.strings` with accessibility
  identifiers (`rules.button`, `rules.panel`, `rules.row.<id>`,
  `rules.toggle.<id>`, `rules.priorityUp/Down.<id>`, `rules.edit/delete/testButton.<id>`,
  `rules.template.meeting/music/podcasts/connect`, `rules.addButton`,
  `rules.editor.*`, `rules.activityLog`, `rules.clearActivityButton`). Views use SF
  Symbols only and keep the 340×620 panel/footer unchanged. Deterministic fake
  clock/provider/FakeSession tests cover model/store recovery, engine
  priority/restore/manual-override/failure paths, mic debounce, AppModel CRUD
  persistence, presentation/strings identifiers. Live Gen 1 smoke verified
  frontmost-app rule apply/restore/manual override and dry-run logging
  (`docs/hardware-notes.md` #21); microphone/meeting, Focus (gated off), and
  audio-route triggers were not live-exercised and remain fake-provider/
  VirtualHeadphone-covered. Cleanup removed all test rules.

### Launch at Login

The footer toggle wraps `SMAppService.mainApp` via `LaunchAtLoginManager` behind an
injectable service protocol. Creating the app reads status only; it never registers or
prompts automatically. Status is mapped as `.enabled` (“On”), `.notRegistered` (“Off”),
`.requiresApproval` (“Approval needed in System Settings”, never shown as on),
`.notFound` (“Off” — the normal pre-registration baseline for a packaged app on macOS 26+,
toggle usable, settings button offered) and `.unknown` (“Status unavailable”, toggle
disabled), and register/unregister failures show mapped error copy while
preserving/refreshing the real service status. `.requiresApproval`, `.notFound`, and
errors surface **Open Login Items Settings**
(`SMAppService.openSystemSettingsLoginItems()`). State refreshes when the panel opens
and when the app becomes active (returning from System Settings). Tests inject a fake
service; unit tests never touch the real login-item registry.

### URL scheme

`Info.plist` registers `quietcontrol://`. `AppDelegate` registers a `kAEGetURL` Apple
Event handler in `applicationWillFinishLaunching` (single dispatch path — no
`.onOpenURL`), so URLs work when QuietControl is already running or is launched by
`open quietcontrol://...`, including with the panel closed. The shared Foundation-only
`QuietControlAutomation` parser builds a typed result; unknown, unsupported, and
malformed URLs are logged and ignored without crashing or sending headphone commands.

Grammar (scheme, host, and mode are case-insensitive):

- `quietcontrol://mode/quiet` · `quietcontrol://mode/aware` ·
  `quietcontrol://mode/immersion` — optional query `announce=1` or `announce=0`
  (default `0`). Unknown query parameters are ignored; repeated `announce` values are
  accepted only when they agree. Conflicting or invalid values (anything but exact
  `0`/`1`, empty, or bare `announce`) reject the whole URL instead of switching.
  One optional trailing slash is accepted. The intent routes through the normal
  `AppModel` confirmed mode-switch path (`31.3` START, never optimistic): if the app was
  launched idle/connecting/reconnecting by the URL, the session is activated, the latest
  URL intent is queued (latest wins), and it runs once ready and not blocked by an
  in-flight auto-refresh. Failures restore the previous row and show the inline error;
  disconnect/reconnect/failure/shutdown clears a queued intent.
- `quietcontrol://status` — opens/focuses the panel and refreshes battery/mode if ready.
  Empty path or `/` is accepted; query parameters are ignored; any extra path is
  unknown.
- `quietcontrol://cycle` — advances the confirmed listening mode through Quiet →
  Aware → Immersion (Quiet next from Immersion) using the confirmed automation
  path; unknown/modified modes are reported/logged rather than guessed. Empty path
  or `/` is accepted; query parameters are ignored; any extra path is unknown.
- `quietcontrol://eq/...`, `quietcontrol://immersive/...`, `quietcontrol://rule/...` —
  recognized as future/unsupported intents for later milestones and logged/ignored in
  v0.1. Unknown hosts/modes/paths, other schemes, userinfo/port, and invalid percent
  encoding are rejected.

Examples:

```sh
open "quietcontrol://mode/aware"
open "quietcontrol://mode/immersion?announce=1"
open "quietcontrol://status"
open "quietcontrol://cycle"
```

### CLI

The Foundation-only `quietcontrol` CLI (SwiftPM target `QuietControlCLI`) is copied into
the app bundle at `QuietControl.app/Contents/Helpers/quietcontrol` and signs with the
bundle. It validates arguments with the shared parser and forwards accepted URLs via
`/usr/bin/open -g <url>` (`-g` keeps Terminal/foreground focus). Invalid input prints a
helpful error to stderr and exits non-zero (2) without opening anything; an `open`
failure exits non-zero (1 or `open`'s status). Help/version exit 0.

```sh
quietcontrol mode quiet|aware|immersion [--announce]
quietcontrol show
quietcontrol url <quietcontrol://...>
quietcontrol --help | -h
quietcontrol --version | -v        # prints quietcontrol 1.0.0-rc.1 (1)
```

Install from the built bundle:

```sh
ln -s "$PWD/build/QuietControl.app/Contents/Helpers/quietcontrol" /usr/local/bin/quietcontrol
quietcontrol mode aware
```

Limitations: this is URL-only automation with no IPC/return channel, so `show`/`status`
opens the panel and refreshes it but cannot print battery or mode values to the shell —
open the panel to read live state. `quietcontrol url` accepts only recognized
`quietcontrol://mode/...`, `quietcontrol://status`, and `quietcontrol://cycle` URLs
(other schemes, unknown paths, and recognized future namespaces are rejected). The
app must be available to LaunchServices (`open` launches it if not running).

### Native automation: App Intents, hotkeys, widget (QC-22)

- **App Intents / App Shortcuts:** `SetListeningModeIntent`, `CycleListeningModeIntent`,
  `SetImmersiveIntent`, `SetEQPresetIntent`, `GetBatteryIntent`, `GetCurrentModeIntent`,
  `EnableRuleIntent`, `DisableRuleIntent`, `RunRuleIntent`, and `ShowPanelIntent` share
  `AutomationController`, which invokes the normal confirmed `AppModel` flows (session
  activation/ready wait, no optimistic success, typed errors for unsupported/unconfirmed/
  unknown/ambiguous cases). `QuietControlShortcuts` declares App Shortcut phrases.
  The action types and pure controller are compiled/unit-tested with CLT; **Shortcuts
  action discovery requires Xcode's `appintentsmetadataprocessor` (`ExtractAppIntentsMetadata`)**,
  which is absent from Command Line Tools and not run by SwiftPM. `bundle.sh` logs this
  limitation; exact Xcode build/verification steps are in
  [docs/APP_INTENTS.md](docs/APP_INTENTS.md). No Shortcuts/menu runtime verification is
  claimed here.
- **Global hotkeys:** Carbon `RegisterEventHotKey` manager (no Accessibility permission,
  no third-party dependencies) with defaults Quiet ⌥⌘1, Aware ⌥⌘2, Immersion ⌥⌘3, Cycle
  ⌥⌘0, **disabled by default**. The footer Hotkeys button opens a Settings sheet with an
  enable toggle, per-action record/clear/reset, and visible validation/conflict/OS
  registration errors. Configuration persists locally at
  `Application Support/QuietControl/hotkeys.json` (corrupt/version mismatch recovers to
  disabled defaults with an error). Triggered hotkeys use the same confirmed automation
  path and unregister cleanly on disable/quit. Explicit test initializers use a no-op
  registrar and in-memory store. Live Gen 1 smoke verified enabling all four hotkeys,
  triggering Quiet/Aware/Cycle from another app, disabling/unregistering, and removing
  temporary `hotkeys.json` (`docs/hardware-notes.md` #22).
- **Widget:** Foundation-only `WidgetSnapshot` (schema v1: device name, aggregate battery
  or unknown, confirmed mode including non-preset/`0xFF`/unknown, connected flag,
  timestamp) is written atomically to
  `Application Support/QuietControl/widget-snapshot.json` (or an eligible App Group
  container) when confirmed connection/battery/mode content changes, and triggers an
  injectable `WidgetCenter.reloadTimelines(ofKind: "QuietControlWidget")` hook. The
  `QuietControlWidget` SwiftPM executable target (WidgetKit + SwiftUI, small/medium
  layouts, not-connected state, `quietcontrol://status` deep link, no widget buttons)
  builds with CLT and `bundle.sh` embeds/signs it at
  `Contents/PlugIns/QuietControlWidget.appex`. Smoke found unentitled ad-hoc builds
  could not write the non-nil App Group container path; `defaultURL` now falls back
  to Application Support when the group container is not writable/creatable (unit
  test added), and a disconnected snapshot wrote successfully. Live widget-gallery/
  timeline verification remains pending GUI/Xcode smoke (see
  [docs/APP_INTENTS.md](docs/APP_INTENTS.md)).

### Local Smart EQ (QC-23)

- **Off by default, local only.** The Sound section includes a Smart EQ subsection
  that can map the headphones' own BMAP `5.6` now-playing metadata to built-in or
  custom 3-band EQ presets through explicit local mappings. It uses no cloud,
  network, LLM, MediaRemote, Perl host, or Apple Events provider; raw track
  metadata stays in memory and is never persisted or logged (see
  [docs/SMART_EQ.md](docs/SMART_EQ.md) for the privacy statement and caveats).
- **Reader/session:** `BmapRequests.startNowPlaying()` sends one `START 5.6 [0]`;
  `NowPlayingReader`/`HeadphoneSession.readNowPlaying()` collect a bounded
  `STATUS` stream with a quiet window and defensively decode title, artist/album
  (probable/unverified), track/total, and genre while tolerating malformed/
  unknown/short/duplicate/NUL/UTF-8/long payloads. Empty `Runtime` responses map
  to "no track"; unsupported/timeout/disconnect/cancel are typed. The real `5.6`
  wire layout remains hardware-unverified (simulator approximation documented in
  `docs/SMART_EQ.md`).
- **Controller/UI:** `SmartEQController` persists `enabled`, a configurable
  fallback preset (default Flat), and ordered mappings to
  `Application Support/QuietControl/smart-eq.json` (corrupt/missing/partial
  recovery; explicit test models use an in-memory store). On track change it
  debounces (1.5 s default), evaluates priority/declaration-order mappings
  (first match wins; app bundle/genre/title/artist keywords normalized), and
  applies the selected preset through the verified EQ path with clamping,
  confirmed-profile equality skip, per-track dedupe, error/Retry/Dismiss, and
  no auto-loop. Manual EQ changes pause auto until the next distinct track; the
  #21 rules engine owns EQ precedence while an active EQ rule/manual override is
  active; disabling restores the configured fallback when ready. The Sound
  subsection shows toggle, truncated current track (full accessibility), preset/
  reason, phases ("Reading current track…", "Choosing sound profile…", "Tuned
  for current track", "No match — using …", "Now playing unavailable", "Auto
  paused until next track", paused by rule), fallback picker, Check Now, and a
  mappings sheet editor (add/edit/delete/enable/reorder, opt-in suggested rules).
- **Tests/hardware status:** unit/simulator tests cover decoders, session
  guards/wire policy, mapping precedence/store recovery, controller/AppModel
  flows (including real `HeadphoneSession` + `VirtualHeadphone` end-to-end and
  rules precedence), presentation/localized keys, privacy/no-network guards.
  Live Gen 1 `5.6` probe/smoke verified the unavailable path: GET returned
  `ERROR [05]` (`OpNotSupported`) and START `[00]`/`[]`/`[01]` returned
  `PROCESSING` then `ERROR [06]` (`InvalidData`) with no `STATUS` attribute
  records, so the panel showed “Now playing unavailable” with confirmed EQ
  unchanged and no retries/writes; mappings/settings persistence and disable
  state worked (`docs/hardware-notes.md` #23). Real AVRCP metadata decode,
  track-change debounce, mapped-preset apply, fallback/manual-pause/rules
  precedence on hardware remain unverified; issue #23 retains
  `blocked`/`hardware-needed`.

### Read-only BLE probe

`quietcontrol-probe` is a read-only CoreBluetooth probe for the `FEBE` GATT service. It
sends only BMAP GET requests (`0.3` product ID, `0.5` firmware, `2.2` battery, `31.3`
listening mode; optional `--probe-4-14` raw read-only probe for the undocumented
audio-sources metadata address, treated as informational and never depended on by the
app) and prints raw hex plus decoded fields. There are no write, START, STOP,
or mode-switching commands.

```sh
swift build
./.build/debug/quietcontrol-probe --help
./.build/debug/quietcontrol-probe --timeout 10 --trace
./.build/debug/quietcontrol-probe --characteristic secure --trace
./.build/debug/quietcontrol-probe --timeout 10 --probe-4-14 --trace
```

On first use macOS asks for Bluetooth permission for the terminal/probe process. In
`auto` mode the probe prefers the secure characteristic and falls back to the unsecure
one only if the secure characteristic is missing or unusable; the selected
characteristic is printed. Sanitized hardware notes live in
[docs/hardware-notes.md](docs/hardware-notes.md).

### Bundle script

`scripts/bundle.sh` builds the release app, `quietcontrol` CLI, and
`QuietControlWidget` widget extension binaries, copies the CLI into
`Contents/Helpers/quietcontrol`, copies the SwiftPM resource bundle and
`en.lproj/Localizable.strings` into `Contents/Resources`, embeds the widget appex at
`Contents/PlugIns/QuietControlWidget.appex`, signs the app/CLI/appex, and writes
`build/QuietControl.app` with `LSUIElement=true`, `LSMinimumSystemVersion=14.0`,
bundle id `io.github.narendran-kannan.quietcontrol`, version/build, copyright/
non-affiliation note, category/signature metadata, Bluetooth usage strings only (no
unused entitlement/usage keys), and the `quietcontrol://` URL scheme. If the widget
target cannot build, the script warns and omits the appex rather than leaving a
broken bundle. App Intents metadata (`Metadata.appintents`) is not generated by
SwiftPM/CLT; see [docs/APP_INTENTS.md](docs/APP_INTENTS.md) for the Xcode build
requirement.

- default: ad-hoc signature; uses `DEVELOPMENT_TEAM` / `SIGNING_IDENTITY` when set
- `--arch native|arm64|x86_64|universal` (or `QUIETCONTROL_ARCH`): native is the
  fast default; universal compiles both architectures via SwiftPM `--triple`,
  combines binaries with `lipo`, and verifies `lipo -archs` on app/CLI/widget
- `--no-sign`: ad-hoc sign without looking for Developer ID credentials
- `--unsigned`: skip `codesign` entirely
- `--identity <name>`: sign with a specific identity (hardened runtime + timestamp)
- `QUIETCONTROL_VERSION` / `QUIETCONTROL_BUILD_NUMBER` override the plist versions;
  otherwise a `vX.Y.Z` GitHub tag/exact git tag derives the version and
  `GITHUB_RUN_NUMBER` the build number
- `SOURCE_DATE_EPOCH` (default `1704067200`) normalizes bundle timestamps; `.DS_Store`/
  AppleDouble files and xattrs are stripped best-effort. DMG/ZIP artifacts are not
  guaranteed bit-identical (see [`docs/VERIFYING_RELEASES.md`](docs/VERIFYING_RELEASES.md)).

### Checks

```sh
plutil -lint build/QuietControl.app/Contents/Info.plist
codesign --verify --deep --strict --verbose=2 build/QuietControl.app
test -x build/QuietControl.app/Contents/MacOS/QuietControl
test -x build/QuietControl.app/Contents/Helpers/quietcontrol
test -x build/QuietControl.app/Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget
build/QuietControl.app/Contents/Helpers/quietcontrol --version
./scripts/check-imports.sh       # module import boundaries
./scripts/lint-no-proprietary.sh   # no ANCBuddy/Lemon Squeezy/Supabase material in code
./scripts/check-no-network.sh      # no network frameworks/APIs/endpoints in Sources
./scripts/verify-release.sh --dir build/release --arch universal  # after package-release.sh
```

CI (`.github/workflows/ci.yml`) runs the debug build, tests, release build, bundle,
plist and signature checks on a GitHub-hosted macOS runner, plus import/network/proprietary/
shell guards. The release workflow (`.github/workflows/release.yml`, scheduled for `v*`
tags and manual dispatch dry-runs; see [`docs/RELEASING.md`](docs/RELEASING.md)) builds
and verifies universal DMG/ZIP/`SHA256SUMS` artifacts, optionally signs/notarizes when
secrets are configured, and gates GitHub Release publication on the protected `release`
environment. Source guard tests and
CI grep steps keep `BmapCore`, `BmapLink`, `BmapSession`, and `VirtualHeadphone` free of
CoreBluetooth and IOBluetooth imports; keep `CoreAudio`/`MacAudio`
imports isolated to `Sources/MacAudio`; keep `MacAudio` free of Bluetooth/protocol/UI
imports; enforce no network frameworks/APIs/endpoints (only the static GitHub
repo/docs/issues/notices link constants in `AppPresentation.swift` are allowed and
opened in the browser on user click); and keep required docs/templates present via a
Swift Testing docs guard. `MacAudioTests`, `MacAudioAppModelTests`, and `MacAudioPresentationTests`
cover UID/name matching, HAL-provider abstraction/default switching/read-back,
polling/cancellation, source-switch integration, UI states, and localized copy with
fake providers (no real audio defaults are changed by tests). See
[`docs/BMAP.md`](docs/BMAP.md), [`PRIVACY.md`](PRIVACY.md), [`SECURITY.md`](SECURITY.md),
[`CONTRIBUTING.md`](CONTRIBUTING.md), and [`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md)
for detailed protocol/privacy/testing/contributor documentation.

Tests can import the Foundation-only `VirtualHeadphone` library: a deterministic
in-memory BMAP headphone implementing `BmapTransport` with default responders for
product/firmware/battery/modes/EQ/Immersive/hosts/sources/pairing/now-playing, fault
injection (delay, error, drop, silence, duplicate, malformed, unsolicited push),
scripted responses, a shared `VirtualClock`, and a wire traffic log. QC-16 adds
per-operation `4.4`/`4.5`/`4.9`/`5.1` capability flags for unsupported-path tests and
`rawNameBytes` for NUL/empty/invalid-UTF-8 host-name fixtures. QC-17 adds `4.12`
route error variants (`FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported`),
opt-in multipoint takeover `autoActivateRemainingLinkedHostOnDisconnect`, and
`.resultOrStatus` broker tests for RESULT/STATUS route replies. QC-18 adds
`VirtualResponderBehavior.pairingSendsResult` / `pairingUpdatesState` (default
true; false models PROCESSING-only or ignored `4.8` STARTs for read-back and
unconfirmed tests), `pushPairingChange(_:after:)` for unsolicited `4.8` STATUS
pushes, and the existing `pairingState`/`pairingSendsProcessing`/
`pairingResultDelay`/`capabilities.pairingSupported` controls. QC-20 adds
`VirtualCapabilities.chargingSupported` (default true; false returns
`FuncNotSupported` for `2.5`) and `pushChargingChange(_:after:)` alongside
`isCharging`, custom scripts/faults, and battery-record updates for grouped
`2.2` and charging tests. QC-23 uses the existing synthetic `5.6`
`nowPlayingRecords` responder, `capabilities.nowPlayingSupported`,
`behavior.emptyNowPlayingReturnsRuntimeError`, scripts/faults, and the shared
`VirtualClock` for now-playing reader/decoder/Smart EQ tests. See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Session layer

`BmapSession` owns `HeadphoneSession` (QC-08), above `BmapLink` and independent of
CoreBluetooth/UI: connection/reconnect policy (one immediate fresh retry, then 1–30 s
capped backoff while active), 45 s idle release, `disconnectNow()`/clean shutdown, and a
read-only capability snapshot (`0.3` product ID + `0.5` firmware only — GET-only probing;
`4.12` routing starts `.unknown` or comes from a profile override). The Immersive path
(`5.15` for Gen 1 `0x4066`, `31.10` for Gen 2 `0x4082` and Earbuds 2 `0x4062`, `.none`
for unknown products) and the guarded write profile/write gate are exposed through
`DeviceCapabilities` (`immersivePath`, `immersiveWriteProfile`, `immersiveWritesEnabled`,
`supportsImmersiveWrites`). QC-14 adds `ImmersiveAudioController` plus
`readImmersive()`, `resolveImmersiveMode()`, and guarded `setImmersive(_:)`: Gen 1 `5.15`
writes are enabled by default and live-verified on firmware `1.6.7+g6ebabd2`; Gen 2/Earbuds 2 `31.10`
writes are gated off by default (read-only resolution still allowed) and can only be
enabled through the documented per-product capability override. Whole `withLink`
operations are serialized so guarded read/resolve/write sequences cannot interleave.
QC-11 adds `readBattery()` (bounded `2.2` GET expecting STATUS) and a validated
`batteryUpdates` stream for unsolicited `2.2` STATUS pushes from the current ready link
(only `2.2` STATUS; malformed/unrelated/stale-link-generation packets are ignored).
QC-20 adds read-only `readChargingState()` (`2.5` GET expecting STATUS bounded by
`chargingReadTimeout`, default 4 s; unsupported/malformed/fault/timeout return
`ChargingReadResult` with `state == nil` and keep the session ready) while `readBattery()`
keeps returning all decoded records for grouped `BatterySnapshot`/`BatteryStatus`
derivation.
QC-12 adds `readMode()` (`31.3` GET → STATUS, exact 1-byte decode including `0xFF`,
Cinema, custom, and unknown indices), `selectMode(index:announce:timeout:)` (single-flight
`31.3` START `[0/1/2, 0]`; matching RESULT required; optional PROCESSING tolerated;
timeout allows exactly one bounded read-back GET; ERROR/mismatched results fail without
confirmation), and a validated `modeUpdates` stream for unsolicited `31.3` STATUS pushes.
QC-15 adds `readEQ()`, verified single-band `setEQBand(_:value:)`, and serialized
preset/multi-band `applyEQ(_:)` over `EQController` (fresh read, device-range validation,
SETGET reply validation (echo or updated profile) plus read-back/sibling verification,
diffing in Bass → Mid → Treble order,
stop-on-first-failure `.partialApply`, single-flight `.busy` write token, bounded
`eqReadTimeout`/`eqWriteTimeout`). QC-16 adds read-only
`readAudioSourcesFast()` and `readHostMetadata(address:)` over `AudioSourcesReader`
with `4.4`/`5.1`/`4.9` fast pass, sequential `4.5` metadata, per-connection `4.9`
caching, partial-failure snapshot indicators, cancellation/generation guards, and
bounded `audioSourcesListTimeout`/`audioSourcesMetadataTimeout`; no writes are
possible through these APIs. QC-17 adds `switchAudioSource(to:consent:knownSnapshot:)`
over `AudioSourceSwitcher` with capability-gated `4.12`, `4.1` connect, explicit
`4.2` disconnect consent, read-only `5.1`/`4.5` confirmation, bounded switching
timeouts, single-flight/cancellation, `audioSourceSwitchEvents`, and session-scoped
`audioSourceRoutingCapability` exposed in `SessionSnapshot`. QC-18 adds
`startPairing()`, `cancelPairing()`, `readPairingState()`/`refreshPairingState()`,
and `dismissPairingFailure()` over the Foundation-only `PairingController` with
`4.8` GET and START `[0x01]`/`[0x00]`, RESULT or bounded read-back confirmation,
single-flight/double-start/cancel semantics, bounded
`pairingReadTimeout`/`pairingCommandTimeout`/`pairingConfirmTimeout`/
`pairingPollInterval`, `pairingEvents`, unsolicited `4.8` STATUS push handling,
and `pairingStatus` in `SessionSnapshot`. All mode/EQ/audio-sources/pairing results/pushes carry the
connection generation. Transports are injected through
`HeadphoneConnectionFactory`; M3 provides the `BmapBLE` adapter and an `OSLog`/UI bridge.

Tests use [Swift Testing](https://github.com/swiftlang/swift-testing) (`import Testing`)
rather than XCTest: the Command Line Tools toolchain ships `Testing` but not
`XCTest`, and XCTest is not needed for these pure logic tests. The test suite includes
source guards for module imports, no-network/no-MediaRemote/no-AppleScript tokens,
widget boundaries, required docs/templates, and Smart EQ privacy.

## Privacy and security

- **No network, telemetry, analytics, accounts, or third-party dependencies.**
  QuietControl stores only local JSON settings under
  `~/Library/Application Support/QuietControl/` (`rules.json`, `smart-eq.json`,
  `hotkeys.json`, `connection.json`, `custom-eq-presets.json`,
  `widget-snapshot.json`) and uses macOS unified logging under subsystem
  `io.github.narendran-kannan.quietcontrol`. Smart EQ track metadata stays in memory
  only and is never persisted/logged. Static GitHub repo/docs/issues/notices links are
  opened in the browser only when you click them. See [`PRIVACY.md`](PRIVACY.md) for the
  exact storage inventory and what is never collected.
- **Reporting security issues:** use GitHub Security Advisories on the repository
  (`https://github.com/narendran-kannan/quietcontrol/security/advisories/new`); do not
  post sensitive captures in public issues. See [`SECURITY.md`](SECURITY.md) for scope,
  supported versions (pre-1.0 `main` only; v1 planned), local-only network policy, and
  trace/fixture redaction rules.

## Troubleshooting

- **Build/test on Command Line Tools only:** `swift build`, `swift test`,
  `swift build -c release`, `./scripts/bundle.sh --no-sign` (native or `--arch universal`),
  and `./scripts/package-release.sh --no-sign --arch universal` need only Swift 6.4+
  CLT; do not run `xcodebuild`. `Package.swift` adds the CLT Swift Testing plugin path
  automatically. If a CLT command fails to find `Testing`, verify
  `/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` exists (the
  `cltTestingPluginPath` in `Package.swift`). We sign/notarize only when credentials are
  explicitly provided; without them artifacts are ad-hoc and not notarized.
- **App Intents/Shortcuts metadata missing:** expected in CLT-only builds;
  `appintentsmetadataprocessor`/`ExtractAppIntentsMetadata` ships with full Xcode and is
  not run by SwiftPM. `bundle.sh` logs this instead of faking metadata. Follow
  [`docs/APP_INTENTS.md`](docs/APP_INTENTS.md) for the Xcode build steps; do not expect
  Shortcuts action discovery from a `--no-sign` CLT bundle.
- **Bluetooth TCC prompt / denied permission (and reset after rebuild):** the first
  panel-open/connect or `quietcontrol-probe` run prompts for Bluetooth. If manually
  denied, macOS may cache the denial; quit and relaunch (or reset Bluetooth permission in
  System Settings → Privacy & Security → Bluetooth) and use a generous first-run timeout
  (the probe used 10–15 s; panel connect is 10 s). A pending prompt can time out
  gracefully into reconnect. Ad-hoc rebuilds/resigns change the code identity, so macOS
  may treat the app as new: reset/re-grant Bluetooth permission via System Settings or
  `tccutil reset Bluetooth io.github.narendran-kannan.quietcontrol` (where supported),
  and re-toggle Launch at Login (remove/re-add in System Settings → General → Login
  Items if needed, using a copy in `/Applications`).
- **Ad-hoc signature / Gatekeeper:** `bundle.sh --no-sign` ad-hoc signs the app/CLI/
  widget; `codesign --verify --deep --strict --verbose=2 build/QuietControl.app` should
  pass. v1.0.0-rc.1 is published (#26); v1 releases are ad-hoc signed and not
  notarized, so `spctl -a -vv` rejects them and browser/website downloads are
  quarantined. Verify `SHA256SUMS` and use **System Settings → Privacy &
  Security → Open Anyway** (or right-click → Open) if blocked, or deliberately run
  `xattr -dr com.apple.quarantine /Applications/QuietControl.app` after verifying the
  checksum. Official `homebrew/cask` requires Developer ID signing and notarization
  under Homebrew 5 policy; the optional personal tap (`narendran-kannan/homebrew-quietcontrol`)
  does not bypass Gatekeeper and `--no-quarantine` is deprecated/removed. A notarized Developer ID release (if enabled in the
  future via secrets) passes Gatekeeper normally. `stapler validate` fails for ad-hoc
  builds (no ticket) — never treat that as notarized. See
  [`docs/VERIFYING_RELEASES.md`](docs/VERIFYING_RELEASES.md).
- **Headphones asleep / not found:** wake the headphones (or connect them once), check
  they are in range and not held by another host; the app shows unavailable/retrying
  states rather than pretending connected. Powering headphones off/on triggers
  reconnect when active; closing the panel releases the link after the 45 s idle
  timeout.
- **Classic RFCOMM busy/refused:** opening RFCOMM can wake headphones/bring up Classic
  audio, and only one RFCOMM client can hold the channel. Quit the Bose phone app/other
  control tool or use BLE; fallback is off by default and failures are terminal for that
  attempt with no retry loop. `connection.json` corrupt/unsupported versions recover to
  off with an error.
- **Mac audio false negative:** if macOS exposes a renamed Bose output whose UID/name
  does not match the local-address/name heuristics (for example a renamed output whose
  UID uses the headphone Classic audio address rather than the Mac controller address),
  the app may show “Mac audio unavailable” while the output is actually selected; it
  does not select a wrong device. Use **Open Bluetooth Settings** to connect audio, or
  click **Use This Mac** when a matched candidate appears. See `docs/hardware-notes.md`
  #19/#20.
- **Release verification / install problems:** see
  [`docs/VERIFYING_RELEASES.md`](docs/VERIFYING_RELEASES.md) for `SHA256SUMS`, `lipo`,
  `plutil`, `codesign`, `stapler`/`spctl`, clean-Mac test steps, and quarantine/TCC
  notes. `./scripts/verify-release.sh --dir build/release --arch universal` checks local
  artifacts; no v1.0.0 tag/artifacts exist yet (release gates in
  [`docs/RELEASING.md`](docs/RELEASING.md)).
- **No remembered hosts / source switching unsupported on Gen 1:** live Gen 1
  firmware `1.6.7+g6ebabd2` times out `4.4`/`4.5` and returns `FuncNotSupported` for
  `4.12`; the panel shows partial-failure/unsupported copy without guessing hosts or
  sending unsafe disconnects. This is a firmware limitation documented in
  [`docs/BMAP.md`](docs/BMAP.md), not a silent failure.
- **Corrupt local settings:** each JSON store recovers to safe defaults and surfaces an
  error in its sheet/section (rules, Smart EQ, hotkeys, connection, custom EQ presets);
  delete the relevant file under `Application Support/QuietControl/` to reset it.
- **Logs for a report:** use `log show --last 15m --info --debug --style compact
  --predicate 'subsystem == "io.github.narendran-kannan.quietcontrol"'` and sanitize
  MACs/serials/device names/UUIDs/track metadata before posting; see
  [`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md).

## Disclaimer, licence and acknowledgements

QuietControl is an independent, unofficial open-source project. It is **not affiliated
with, endorsed by, or sponsored by Bose Corporation.** Bose, QuietComfort, QC Ultra, and
related marks are trademarks of Bose Corporation, used only to describe compatible
hardware. Use at your own risk; see [`LICENSE`](LICENSE).

- Licence: MIT (`LICENSE`).
- Acknowledgements/provenance: [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) (no
  third-party code copied; MIT reference projects consulted for protocol/design facts;
  no ANCBuddy/Bose code or assets).
- ADRs: [`docs/adr/0001-base-stack-and-licensing.md`](docs/adr/0001-base-stack-and-licensing.md),
  [`docs/adr/0002-omit-sparkle-for-v1.md`](docs/adr/0002-omit-sparkle-for-v1.md).
- Release docs: [`CHANGELOG.md`](CHANGELOG.md), [`docs/RELEASING.md`](docs/RELEASING.md),
  [`docs/VERIFYING_RELEASES.md`](docs/VERIFYING_RELEASES.md).
- The app's About sheet includes repository, documentation, issues, MIT/disclaimer copy,
  and an Acknowledgements link to `THIRD_PARTY_NOTICES.md`.

## Licence

MIT — see [LICENSE](LICENSE).
