# Privacy

QuietControl is a local-only macOS app. It has **no network access**, no
telemetry, no analytics, no accounts, no cloud sync, no ads, and no third-party
dependencies. It talks only to your headphones over local Bluetooth
(BLE BMAP, or optional Classic RFCOMM), to macOS CoreAudio for local audio
output/microphone-in-use state, and to local files on your Mac.

This document describes what the app reads, stores and logs as implemented in
the current sources. If code changes the storage or network posture, this file
and the CI network guard must change with it.

## What is stored locally

All app settings live as pretty-printed JSON under:

```
~/Library/Application Support/QuietControl/
```

Missing, corrupt, or unsupported-version files recover safely (defaults plus an
in-app error message). No `UserDefaults` keys are used by the app.

| File | Written by | Contents | Notes |
|---|---|---|---|
| `rules.json` | Rules engine (`FileRuleStore`) | `schemaVersion: 1` + rules array: user-authored rule names, enabled flag, normalized priority, triggers (including frontmost-app bundle IDs/app names the user chose, microphone/headphones/audio-route/Focus trigger kinds), optional app-filter conditions, actions (mode, Immersive Still/Motion, built-in/custom EQ preset reference), and `restoreOnEnd`. | Local labels/keywords are user-authored. The in-memory rule activity log (max 60 entries, cleared on quit/Clear) records timestamps, bundle IDs (never app names/paths), rule names and outcomes; it is not persisted. |
| `smart-eq.json` | Smart EQ (`FileSmartEQStore`) | `schemaVersion: 1`, `enabled` toggle (default false), `fallbackPreset` reference, and user-authored mappings: optional labels, match field (`appBundleID`/`genre`/`title`/`artist`), keywords, priority, enabled flag, built-in/custom preset reference, and generated mapping UUIDs. | **No track metadata is stored.** Keywords are user-written matching terms, not the current track. See [Smart EQ below](#smart-eq-and-now-playing-metadata). |
| `hotkeys.json` | Global hotkeys (`FileHotkeyConfigurationStore`) | `schemaVersion: 1`, `isEnabled` (default false), and per-action key code + Carbon modifier mask for quiet/aware/immersion/cycle. | Written when hotkeys are changed/enabled/disabled. Actual OS registration is via Carbon `RegisterEventHotKey` and removed on disable/quit. |
| `connection.json` | Connection settings (`FileConnectionSettingsStore`) | `schemaVersion: 1`, `classicFallbackEnabled` boolean (default false). | Controls the optional Classic RFCOMM fallback. No device address/name is persisted here. |
| `custom-eq-presets.json` | Sound section (`FileCustomEQPresetStore`) | JSON array of `{ "id": "<uuid>", "name": "...", "values": [bass, mid, treble] }` user-saved custom EQ presets. | Names/values are user-authored; IDs are random UUIDs. |
| `widget-snapshot.json` | App (`FileWidgetSnapshotStore` / `WidgetSnapshotPublisher`) | `schemaVersion: 1`, `deviceName` (headphone display name, optional), `batteryPercent` (0–100 or absent), `connected`, confirmed `mode` token, `timestamp`. | Contains the headphone's display name. Normally under the `QuietControl/` Application Support directory (inside the sandbox container for App Store builds). Only when the bundle's Info.plist configures `QuietControlAppGroup` (App Store/sandboxed builds) does the app use the matching App Group container so the widget can read it; unentitled/GitHub builds omit that key and never query a group container (avoiding the macOS 15+ cross-app data prompt and the Gen 1 smoke fallback issue). The file is written with `0600` permissions. Written only when confirmed connection/battery/mode content changes; corrupt/version-mismatched files load as "no snapshot". |

### Other local/OS state

- **Launch at Login** uses macOS `SMAppService.mainApp` (the system login-item
  registry). The app reads the status and registers/unregisters only when you
  toggle the footer control; it stores no custom JSON or `UserDefaults` for it.
- **macOS Bluetooth permission (TCC)** is managed by macOS for the app/terminal
  process; QuietControl does not store permission data itself.
- **Unified logs** (see below) are written to macOS unified logging, which the
  OS may retain according to system log settings. QuietControl writes no log
  files of its own.
- **Temporary/in-memory state:** connection/device identity, battery/mode/EQ/
  Immersive/audio-source/pairing snapshots, Mac audio device names/UIDs and
  default-output state, frontmost-app context, rule execution state/activity
  log, and Smart EQ current-track state exist only in memory for the running
  process. Hotkey/snapshot files can be absent; deleting any of the JSON files
  above resets that feature's settings.

## What is never collected or sent

- **No network calls, endpoints, accounts, telemetry, analytics, crash
  reporting, or cloud AI.** Sources contain no `URLSession`, `Network`/
  `NetworkExtension`/`CFNetwork` imports, sockets, or remote API clients. A CI
  script and Swift Testing source guard enforce this.
- **No headphone metadata persistence or logging.** Smart EQ reads now-playing
  information over the local BMAP connection only; titles, artists, albums,
  genres and track numbers stay in memory for the current session and are
  redacted in `description` strings. They are not written to disk or unified
  logs.
- **No microphone recording or audio capture.** Rule microphone detection only
  reads CoreAudio HAL's "input device is running" state; it does not record
  audio or request microphone permission. Smart EQ uses no MediaRemote, private
  framework, AppleScript/Perl host, or Apple Events provider.
- **No advertising ID, device fingerprinting, licence/trial checks, or usage
  statistics.**
- **No third-party SDKs or bundled code/assets.** See
  [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

### Network-adjacent URLs (opened only on your click)

The app contains a small set of static strings used only when you click a
button; it never fetches them itself:

- `https://github.com/narendran-kannan/quietcontrol` (repository)
- `https://github.com/narendran-kannan/quietcontrol/tree/main/docs` (documentation)
- `https://github.com/narendran-kannan/quietcontrol/issues` (issues)
- `https://github.com/narendran-kannan/quietcontrol/blob/main/THIRD_PARTY_NOTICES.md`
  (acknowledgements)

These are opened through `NSWorkspace.shared.open` in your default browser.
**Open Bluetooth Settings** opens `x-apple.systempreferences:com.apple.BluetoothSettings`
in System Settings. The `quietcontrol` CLI forwards local `quietcontrol://` URLs
to `/usr/bin/open -g` so LaunchServices routes them to the app. None of these
paths makes a network request from QuietControl or adds analytics.

## Smart EQ and now-playing metadata

- Smart EQ is **off by default** and fully local/deterministic. It reads the
  headphones' own BMAP `5.6` now-playing metadata over the existing Bluetooth
  link.
- Current track fields are kept only in memory for the panel/equivalence
  checks; the dedupe key (`np1-…`, a local FNV-1a fingerprint of normalized
  title/artist/album/track number) is in-memory only and is not a cryptographic
  hash or persisted.
- `smart-eq.json` stores only the enabled toggle, fallback preset reference, and
  user-authored mapping rules/labels/keywords. Mapping keywords may be words
  you type, but the app never writes the currently playing track there.
- No network/LLM/relay/MediaRemote/Apple Events calls are made. See
  [`docs/SMART_EQ.md`](docs/SMART_EQ.md) for behavior and hardware caveats.

## Logging and diagnostics

- Session/lifecycle logs use macOS unified logging with subsystem
  `io.github.narendran-kannan.quietcontrol` (categories include `session` and
  `url`). Log entries contain state transitions, model/product/firmware
  capability diagnostics, redacted transport metadata (characteristic role,
  discovery path, RSSI), battery record counts, mode labels, pairing phase and
  typed errors. Structural logs omit peripheral identifiers, advertised/device
  names, host addresses, and track metadata.
- `SessionLogRedaction` replaces UUID-shaped and colon/dash MAC-shaped runs with
  `<redacted-uuid>` / `<redacted-mac>` as defence in depth.
- URL handling logs only the intent type (mode/status/cycle or rejection
  reason), not device data.
- BMAP packet tracing is **off by default**. `BmapLink` tracing is opt-in and
  the read-only probe's `--trace` prints to stdout; raw traces can include
  addresses/names in payloads and must be sanitized before sharing. Kernel/
  system logs or CoreBluetooth diagnostics you collect separately are outside
  the app's control.
- See [`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md) for log collection
  and sanitization commands.

## Local audio and microphone-in-use inspection

- **Mac audio (`MacAudio`)**: enumerates CoreAudio output devices (name, UID,
  output capability), reads/possibly changes the default output only on your
  explicit action or high-confidence post-switch recovery, and observes change
  notifications while needed. Names/UIDs are used locally and not persisted.
- **Microphone-in-use rule trigger**: read-only CoreAudio HAL running-state
  check with debounce; no audio samples are read or stored and no microphone
  permission is requested.
- **Frontmost app rule trigger**: uses `NSWorkspace` to read the frontmost
  application's bundle ID/name locally; QuietControl ignores its own
  activation and logs only bundle IDs in the in-memory activity log.

## Permissions summary

- **Bluetooth**: required to connect to headphones (macOS TCC prompt on first
  connect).
- **No** network, microphone recording, camera, contacts, Location, Focus
  status, or Apple Events sending permission is requested. The app's `Info.plist`
  declares Bluetooth usage strings and the `quietcontrol` URL scheme (no other
  privacy usage descriptions). URL delivery uses macOS LaunchServices/Apple
  Event reception.

## Changes

If a future optional feature would need network access, it requires a new ADR,
explicit user opt-in, a privacy update, and CI guard updates. No such feature
exists today.

For vulnerability reporting and the network policy enforcement details, see
[`SECURITY.md`](SECURITY.md).
