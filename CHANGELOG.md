# Changelog

All notable changes to QuietControl are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
QuietControl is an unofficial, MIT-licensed project and is not affiliated with,
endorsed by, or sponsored by Bose Corporation.

## [Unreleased]

Post-rc.1 changes will be listed here.

### Distribution

- Published an optional personal Homebrew tap,
  `narendran-kannan/homebrew-quietcontrol`, with a `quietcontrol` cask for the
  `v1.0.0-rc.1` DMG (ad-hoc signed, not notarized; Homebrew 6+ tap trust and
  Gatekeeper Open Anyway still apply; not eligible for official
  `homebrew/cask`). See `packaging/homebrew/README.md`.
- Documented the managed/work-Mac Gatekeeper limitation: profiles allowing only
  App Store and identified ("Known") developers disable Open Anyway and block
  ad-hoc builds; becoming identified requires paid Apple Developer Program
  membership (~US$99/year) with Developer ID signing and notarization (or App
  Store distribution), with fee waivers only for eligible nonprofits, schools,
  and government entities.

## [1.0.0-rc.1] - 2026-12-18

**Status:** first public release candidate; ad-hoc signed and NOT notarized (no paid Apple Developer account; ADR 0003). Distributed via GitHub Releases and the personal website. See `docs/release-notes/v1.0.0-rc.1.md` for artifacts, verification, hardware matrix, and known limitations.

### Release engineering (QC-26)


- Universal macOS packaging support in `scripts/bundle.sh`
  (`--arch native|arm64|x86_64|universal` / `QUIETCONTROL_ARCH`): per-architecture
  SwiftPM `--triple` builds, `lipo`-combined app/CLI/widget executables, and
  `lipo -archs` verification for each executable. Default native builds remain
  unchanged for fast local/CI runs; universal is used for release packaging.
- Version/build metadata resolution from `QUIETCONTROL_VERSION` /
  `QUIETCONTROL_BUILD_NUMBER`, GitHub tag/run environment, or exact git tags,
  plus deterministic bundle contents best-effort (`COPYFILE_DISABLE=1`,
  `.DS_Store`/AppleDouble/xattr cleanup, `SOURCE_DATE_EPOCH` timestamp
  normalization) and complete Info.plist metadata (non-affiliation copyright,
  category, signature, widget version/copyright) without adding unused
  entitlements or usage strings.
- `scripts/package-release.sh`: builds/verifies the bundle and produces
  `QuietControl-<version>.dmg` (Applications symlink, LICENSE, notices),
  `QuietControl-<version>.zip` (ditto-preserved bundle), and `SHA256SUMS` under
  gitignored `build/release/`; supports ad-hoc, unsigned, and optional
  Developer ID signing/notarization (`notarytool submit --wait`, `stapler
  staple/validate`, `spctl -a -vv`) with clear skip/partial-configuration
  failures and no secret echoing.
- `scripts/verify-release.sh`: offline verification of checksums, ZIP
  extraction, DMG read-only mount/contents, Info.plist, lipo architectures,
  codesign, and optional stapler/spctl checks.
- `.github/workflows/release.yml`: tag `v*` release workflow plus
  `workflow_dispatch` dry-run/publish gate; runs debug/release builds, tests,
  import/network/proprietary/shell guards, optional temporary-keychain Developer
  ID signing/notarization (skipped cleanly when secrets are absent), universal
  packaging/verification, artifact upload, and a `contents: write` publish job
  gated by the protected `release` environment and refusing to publish from a
  private repository. Ad-hoc GitHub Releases + personal-website distribution is
  the primary v1 path (ADR 0003).
- `scripts/check-imports.sh` shared import-boundary guard (also called by CI).
- ADR 0002 (`docs/adr/0002-omit-sparkle-for-v1.md`): omit Sparkle/auto-update
  for v1.0; manual GitHub Releases/Homebrew updates only, with requirements for
  a future self-owned keypair/feed recorded.
- Homebrew Cask template (`packaging/homebrew/quietcontrol.rb` and
  `packaging/homebrew/README.md`) for an optional future **personal tap only**
  (official `homebrew/cask` requires Developer ID signing/notarization under
  Homebrew 5 policy and deprecates `--no-quarantine`), with clearly marked
  placeholders, uninstall/zap paths verified against the app, livecheck, Launch
  at Login notes, and Gatekeeper/quarantine caveats.
- Release documentation: `docs/RELEASING.md` (release checklist, ad-hoc GitHub
  + website path, optional future secrets/signing/notarization, tagging,
  personal-tap notes, rollback/reproducibility),
  `docs/VERIFYING_RELEASES.md` (checksum/plist/lipo/codesign/stapler/spctl,
  Gatekeeper/Open Anyway, clean-Mac test, ad-hoc TCC reset notes),
  `docs/WEBSITE.md` (personal-website download/install snippet),
  `docs/release-notes/v1.0.0.md` draft, ADR 0003
  (`docs/adr/0003-adhoc-github-website-distribution.md`), and README
  installation/upgrade/uninstall/verification/troubleshooting updates.
- Source-guard coverage for the new release docs/scripts/workflows and
  no-secret/no-network guardrails.

### Security

- Release workflow uses least privileges (`contents: read` for build/package,
  `contents: write` only for the publish job), never prints secrets, uses a
  temporary keychain cleaned up with `always()`, and fails clearly on partial
  signing/notary credential configuration instead of producing mislabeled
  artifacts.

### Added

- Native macOS menu-bar app with no Dock icon or launch-time Bluetooth/audio
  activity, SwiftUI panel hosted by an AppKit status item, onboarding/permission
  states, header device identity/battery/connection states, and About/footer
  controls (QC-10, QC-11, QC-13).
- BLE-first BMAP transport (`BmapCore` packet/LE codec, typed decoders/builders,
  validation/safety guards; `BmapLink` single-flight request broker; `BmapBLE`
  CoreBluetooth adapter; `BmapSession` lifecycle/reconnect/idle/capability
  state), plus a Foundation-only in-memory `VirtualHeadphone` simulator and
  deterministic test suite (QC-03…QC-09).
- Read-only `quietcontrol-probe` BLE CLI for product/firmware/battery/mode
  inspection with sanitization guidance (QC-02).
- Listening modes Quiet/Aware/Immersion with pending/confirmed/error/retry
  states, bounded confirmation and live-modified `0xFF` handling (QC-12).
- Immersive Audio Still/Motion with per-device profiles: guarded Gen 1 `5.15`
  path enabled by default (hardware-verified), and read-only/guarded gated Gen 2
  & Earbuds 2 `31.10` path disabled by default pending hardware verification
  (QC-14).
- Manual 3-band EQ with verified SETGET/read-back, device-range validation,
  built-in/custom presets, reset, and local preset persistence (QC-15).
- Read-only two-pass Audio Sources model (fast + per-host metadata) with honest
  partial/unsupported states, plus switching/pairing/Mac-audio recovery flows:
  capability-gated `4.12` routing with safe `4.1`/`4.2` fallbacks and explicit
  consent (QC-16, QC-17), pairing start/cancel state machine (QC-18), CoreAudio
  default-output matching/recovery with explicit “Use This Mac” action (QC-19),
  and grouped earbuds battery components plus read-only `2.5` charging/cable
  state (QC-20).
- Local event-driven context rules engine with Rules sheet, triggers (mic,
  frontmost app, headphones connect, Bose output, gated Focus), priority,
  restore/manual-override semantics, JSON persistence and redacted activity log
  (QC-21).
- Native automation surface: App Intents/App Shortcuts actions,
  Carbon global hotkeys (disabled by default), versioned widget snapshot and
  WidgetKit extension, and `quietcontrol://` URLs including
  `mode/quiet|aware|immersion`, `status`, and `cycle` (QC-22).
- Local, off-by-default Smart EQ: BMAP `5.6` now-playing reader, deterministic
  local mapping rules, verified EQ apply/fallback/manual-pause/rules precedence,
  and local JSON mappings with no track-metadata persistence/logging (QC-23).
- Optional, off-by-default Classic Bluetooth RFCOMM fallback behind Connection
  settings: IOBluetooth SPP transport, single-client gate, SDP channel-2
  fallback, bounded first-write retry, explicit diagnostics, and safe
  terminal busy/refused/not-paired errors alongside BLE-first selection policy
  (QC-24).
- Docs and hardening: BMAP protocol reference, hardware testing matrix/evidence
  log, privacy policy, security policy, contributor guide, cookbook, issue
  map, ADRs, source guards, issue/PR templates, and local-only network/proprietary
  checks (QC-25).
- Release-engineering tooling: universal packaging, DMG/ZIP/SHA256SUMS scripts,
  verification script, release workflow, optional signing/notarization path,
  Homebrew Cask template, and release/verification documentation (QC-26; published as the 1.0.0-rc.1 release candidate).

### Changed

- Unified `QuietControlBuild` identity/version constants in
  `QuietControlAutomation`; bundle `Info.plist` includes version/build,
  copyright/non-affiliation note, Bluetooth usage strings, `LSUIElement`,
  minimum macOS 14.0, and the `quietcontrol` URL scheme.
- App talks to hardware only via local Bluetooth BMAP/CoreAudio and local JSON
  files; no network access, telemetry, analytics, accounts, third-party SDKs, or
  automatic updates (Sparkle omitted for v1 per ADR 0002).

### Fixed

- RFCOMM open-complete delegate reassignment recursion (QC-24).
- Smart EQ `5.6` reader handles `PROCESSING` and maps `InvalidData` to the
  unavailable state without retries or EQ writes (QC-23).
- Pairing cancel vendor acknowledgment is confirmed through a bounded `4.8`
  read-back rather than guessing vendor bytes (QC-18).
- EQ accepts the Gen 1 updated-profile SETGET reply shape in addition to echo
  replies; Gen 1 Immersive preset detach is handled only after verified
  read-back (QC-14, QC-15).
- Widget snapshot falls back to Application Support instead of failing when
  the App Group container is unavailable; app quit avoids a menu-bar panel
  deadlock (QC-13, QC-22).
- Test determinism fixes for timeout/START/fake-clock assertions across CI.

### Known limitations and hardware verification status

**Hardware matrix:**

| Model | Product ID / firmware | Status |
|---|---|---|
| QC Ultra Headphones Gen 1 | `0x4066`, variant `0x01`, firmware `1.6.7+g6ebabd2` | **Live hardware-verified** for BLE connect/modes/battery, charging on-battery (`2.5` `[00]`), EQ, Immersive Still/Motion guarded path, pairing start/cancel/read-back, Audio Sources read-only partial path, Mac audio enumeration/default switching/Bluetooth settings, rules frontmost-app apply/restore, hotkeys, explicit RFCOMM fallback, and Smart EQ unavailable path. Some paths remain limited by firmware (below). |
| QC Ultra Headphones Gen 2 | `0x4082` | **Hardware-unverified**: capability profiles, guarded `31.10` Immersive path (writes disabled by default), battery/charging, sources/pairing, rules/automation on hardware need sanitized hardware reports. |
| QC Ultra Earbuds 2 | `0x4062` | **Hardware-unverified**: grouped per-bud/case/charging values (`2.2`/`2.5`), guarded `31.10` Immersive, pairing/sources, and UI states are simulator/fixture-covered only. |

**Known limitations / pending verification (issues #22/#23 and firmware
limits):**

- Only Gen 1 `0x4066` firmware `1.6.7+g6ebabd2` is live-verified; the v1.0
  release gate of at least two supported models hardware-verified is not met
  yet. Gen 2/Earbuds 2 issues remain `hardware-needed`/documented as untested.
- **#22 (open/blocked):** CLT-only builds compile/test App Intents and the
  widget extension, but cannot run Xcode's `appintentsmetadataprocessor`
  (`Metadata.appintents` absent, Shortcuts action discovery not verified);
  widget-gallery/timeline GUI verification is pending full Xcode/GUI smoke.
- **#23 (open/blocked):** Real AVRCP `5.6` metadata on Gen 1 returned
  unavailable (`OpNotSupported`/`InvalidData`); real track metadata decoding,
  track-change debounce, mapped-preset apply, fallback/manual-pause/rules
  precedence on hardware remain unverified. Smart EQ works through its
  unavailable path and simulator/unit tests.
- Audio Sources on Gen 1: `4.4`/`4.5` GETs time out and `4.12` returns
  `FuncNotSupported`, so remembered-host switching/consent fallbacks were not
  live-exercised (simulator/unit-covered); pairing completion with a new
  device and post-pairing source discovery remain unverified.
- Mac audio: no real Bose output UID/name match/automatic post-switch recovery
  was live-exercised; a renamed Bose output can produce a safe false-negative
  “Mac audio unavailable” state without selecting a wrong device.
- RFCOMM automatic BLE-failure fallback and phone-held busy/refused paths still
  need cross-host hardware smoke; Classic fallback is off by default and can
  wake headphones/compete with the Bose app.
- Sparkle auto-updates are intentionally omitted for v1 (ADR 0002); updates are
  manual via GitHub Releases/Homebrew once published.
- No screenshots are bundled yet; release screenshots must be captured from the
  real app when release is prepared, never fabricated.
- Packaging/signing limits: v1 artifacts are ad-hoc signed and NOT notarized
  (no paid Apple Developer account; ADR 0003), so users must verify
  `SHA256SUMS` and approve via Gatekeeper Open Anyway / deliberate quarantine
  removal, and ad-hoc upgrades may require re-granting Bluetooth/Login Items
  permissions. Official Homebrew requires notarization; a personal tap is
  optional only. The v1.0.0-rc.1 clean user-state install test
  (checksum/DMG/Open Anyway + admin authentication/TCC/Login at Login/URL/CLI/
  ZIP reinstall/uninstall) passed on macOS 27 arm64; a separate clean-Mac or
  fresh-account check, website publication/link verification, and any future
  notarized-build verification remain manual/pending. Universal DMG/ZIP
  reproducibility is best-effort (see `docs/VERIFYING_RELEASES.md`).
