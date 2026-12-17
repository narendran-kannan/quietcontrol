# QuietControl

An unofficial, open-source, native macOS menu-bar controller for Bose QuietComfort Ultra headphones and earbuds.

> Status: **early scaffold / private**. The buildable skeleton exists (QC-01); no
> releases and no hardware features yet.

QuietControl is an independent project. It is not affiliated with, endorsed by, or sponsored by Bose Corporation. Bose, QuietComfort, QC Ultra, and related marks are trademarks of Bose Corporation, used here only to describe compatible hardware.

## Why another Bose Mac app?

- **BLE-first, with Classic fallback planned.** Talks BMAP over the `FEBE` GATT service so it can coexist with the Bose phone app and inspect state without waking the Mac audio link.
- **Context rules.** Automatically switch to Aware for meetings, Quiet + EQ for music, and restore your previous mode afterwards.
- **Private Smart EQ.** Optional track-aware EQ driven by local mappings and the headphones' own now-playing metadata, with no cloud relay.
- **Native macOS automation.** Shortcuts / App Intents, URL scheme, CLI, hotkeys, and a widget.
- **No licence, account, telemetry, or trial.** MIT licensed.

## Planned scope

| Release | Theme | Highlights |
|---|---|---|
| v0.1 | Modes MVP | BLE connection, battery, Quiet / Aware / Immersion, reconnect, launch at login |
| v0.2 | Sound | Immersive Audio Still / Motion, 3-band EQ with presets |
| v0.3 | Sources | Active / connected / remembered audio sources, switching, pairing, Mac audio recovery |
| v0.4 / v1.0 | Automation | Context rules, Shortcuts actions, hotkeys, widget, local Smart EQ, optional RFCOMM fallback |

## Documentation

- [Analysis and reverse-engineering notes](docs/ANALYSIS_AND_PLAN.md) — what ANCBuddy does, how BMAP works, competitive landscape, risks.
- [Implementation plan](docs/IMPLEMENTATION_PLAN.md) — architecture, ordered backlog, release gates, definition of done.
- [Architecture and simulator guide](docs/ARCHITECTURE.md) — module boundaries, `VirtualHeadphone` test harness, fault injection, and how to add a scenario.
- [Issue map](docs/ISSUE_MAP.md) — local backlog IDs (QC-01…QC-26) mapped to GitHub issue numbers, milestones, and dependencies.
- [ADR 0001: base stack and licensing](docs/adr/0001-base-stack-and-licensing.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)

The task backlog lives in GitHub Issues and Milestones (M0–M7). Each issue is also mirrored in `docs/issues/` so the plan is readable offline. The backlog can be re-synced idempotently with `python3 scripts/create_issues.py --repo narendran-kannan/quietcontrol`.

## Build

Requirements: macOS 14 or later and a Swift 6 toolchain. Xcode Command Line Tools are
enough — full Xcode is not required. There are no third-party dependencies.

```sh
swift build              # debug build of all modules and both executables
swift test               # BmapCore / BmapLink / BmapSession / VirtualHeadphone / BmapBLE / MacAudio / QuietControl tests
swift build -c release   # release binaries under .build/release

./scripts/bundle.sh --no-sign          # assemble build/QuietControl.app (ad-hoc signed)
open build/QuietControl.app            # menu-bar item appears; no Dock icon, no window
```

The menu-bar app currently provides the QC-10 shell, QC-11 header status, and QC-12
listening modes: a `MenuBarExtra` panel with onboarding/permission states, a header
bound to `HeadphoneSession` showing device identity, explicit connection/reconnect/error
copy, and a `2.2` battery pill with refresh/stale handling, plus a dynamic menu-bar label
(headphones glyph and, only when connected with a fresh known reading, the battery
percentage). The **Listening Mode** section reads `31.3` GET, shows Quiet (“Full noise
cancellation”), Aware (“Hear your surroundings”), and Immersion (“Wider, more spacious
sound”) with honest pending spinner/confirmed checkmark/error-with-Retry-and-Cancel
states, and switches with `31.3` START `[0/1/2, 0]` confirmed only by a matching RESULT
or one bounded read-back GET. Live-modified `0xFF`/unknown indices show “Current mode
was changed on the headphones” without highlighting a preset; Cinema/custom show a
neutral current-mode note. Clearly-marked placeholder sections remain for Sound and
Audio Sources, alongside an About sheet and localized strings copied into
`Contents/Resources` by the bundle script. It makes no Bluetooth or audio calls at
launch; `CBCentralManager` is created lazily only when the panel opens and the session
connects. Battery reads are read-only `2.2` GETs; unknown (`0xFF`) readings show `—`,
never `0%`.

### Read-only BLE probe

`quietcontrol-probe` is a read-only CoreBluetooth probe for the `FEBE` GATT service. It
sends only BMAP GET requests (`0.3` product ID, `0.5` firmware, `2.2` battery, `31.3`
listening mode) and prints raw hex plus decoded fields. There are no write, START, STOP,
or mode-switching commands.

```sh
swift build
./.build/debug/quietcontrol-probe --help
./.build/debug/quietcontrol-probe --timeout 10 --trace
./.build/debug/quietcontrol-probe --characteristic secure --trace
```

On first use macOS asks for Bluetooth permission for the terminal/probe process. In
`auto` mode the probe prefers the secure characteristic and falls back to the unsecure
one only if the secure characteristic is missing or unusable; the selected
characteristic is printed. Sanitized hardware notes live in
[docs/hardware-notes.md](docs/hardware-notes.md).

### Bundle script

`scripts/bundle.sh` builds the release binary, copies the SwiftPM resource bundle and
`en.lproj/Localizable.strings` into `Contents/Resources`, and writes
`build/QuietControl.app` with `LSUIElement=true`, `LSMinimumSystemVersion=14.0`, bundle id
`io.github.narendran-kannan.quietcontrol`, Bluetooth usage strings and the
`quietcontrol://` URL scheme.

- default: ad-hoc signature; uses `DEVELOPMENT_TEAM` / `SIGNING_IDENTITY` when set
- `--no-sign`: ad-hoc sign without looking for Developer ID credentials
- `--unsigned`: skip `codesign` entirely
- `--identity <name>`: sign with a specific identity (hardened runtime + timestamp)
- `QUIETCONTROL_VERSION` / `QUIETCONTROL_BUILD_NUMBER` override the plist versions

### Checks

```sh
plutil -lint build/QuietControl.app/Contents/Info.plist
codesign --verify --deep --strict --verbose=2 build/QuietControl.app
./scripts/lint-no-proprietary.sh   # no ANCBuddy/Lemon Squeezy/Supabase material in code
```

CI (`.github/workflows/ci.yml`) runs the debug build, tests, release build, bundle,
plist and signature checks on a GitHub-hosted macOS runner. Source guard tests and a
CI grep step keep `BmapCore`, `BmapLink`, `BmapSession`, and `VirtualHeadphone` free of
CoreBluetooth and IOBluetooth imports.

Tests can import the Foundation-only `VirtualHeadphone` library: a deterministic
in-memory BMAP headphone implementing `BmapTransport` with default responders for
product/firmware/battery/modes/EQ/Immersive/hosts/sources/pairing/now-playing, fault
injection (delay, error, drop, silence, duplicate, malformed, unsolicited push),
scripted responses, a shared `VirtualClock`, and a wire traffic log. See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Session layer

`BmapSession` owns `HeadphoneSession` (QC-08), above `BmapLink` and independent of
CoreBluetooth/UI: connection/reconnect policy (one immediate fresh retry, then 1–30 s
capped backoff while active), 45 s idle release, `disconnectNow()`/clean shutdown, and a
read-only capability snapshot (`0.3` product ID + `0.5` firmware only — GET-only probing;
`4.12` routing starts `.unknown` or comes from a profile override). The Immersive path
(`5.15` for Gen 1 `0x4066`, `31.10` for Gen 2 `0x4082` and Earbuds 2 `0x4062`, `.none`
for unknown products) is exposed to QC-14 via `DeviceCapabilities.immersivePath`.
QC-11 adds `readBattery()` (bounded `2.2` GET expecting STATUS) and a validated
`batteryUpdates` stream for unsolicited `2.2` STATUS pushes from the current ready link
(only `2.2` STATUS; malformed/unrelated/stale-link-generation packets are ignored).
QC-12 adds `readMode()` (`31.3` GET → STATUS, exact 1-byte decode including `0xFF`,
Cinema, custom, and unknown indices), `selectMode(index:announce:timeout:)` (single-flight
`31.3` START `[0/1/2, 0]`; matching RESULT required; optional PROCESSING tolerated;
timeout allows exactly one bounded read-back GET; ERROR/mismatched results fail without
confirmation), and a validated `modeUpdates` stream for unsolicited `31.3` STATUS pushes.
All mode results/pushes carry the connection generation. Transports are injected through
`HeadphoneConnectionFactory`; M3 provides the `BmapBLE` adapter and an `OSLog`/UI bridge.

Tests use [Swift Testing](https://github.com/swiftlang/swift-testing) (`import Testing`)
rather than XCTest: the Xcode Command Line Tools toolchain ships `Testing` but not
`XCTest`, and XCTest is not needed for these pure logic tests.

## Licence

MIT — see [LICENSE](LICENSE).
