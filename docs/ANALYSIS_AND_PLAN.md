# ANCBuddy analysis and open-source reimplementation plan

Status: research + planning  
Date: 2026-12-16  
Target analysed: ANCBuddy 2.2.0 for macOS (build 20201)  
DMG: `ANCBuddy-2.2.0.dmg` from `denizaytac/ancbuddy-site` GitHub Releases (4,622,349 bytes)  
SHA-256: `737aef9e82d5cbcc493f2377600e9d890ec436cae0c2f75a96d1c143f7c51652`

## 0. Scope and method

This is an interoperability study of a publicly distributed binary, plus a review of public
documentation and existing open-source projects. Work done:

- Downloaded and statically inspected the public 2.2.0 DMG and app bundle.
- Read `Info.plist`, code-signing metadata, entitlements, linked libraries, bundled resources.
- Inspected the Swift symbol table, string literals and targeted disassembly of the protocol
  and state-machine code (arm64 slice).
- Read ANCBuddy's public website, changelog, privacy/trust/facts pages and GitHub release list.
- Reviewed existing open-source BMAP projects and protocol write-ups.

Not done:

- No runtime instrumentation of ANCBuddy, no TLS interception, no backend probing.
- No trial or licence bypass, no extraction of private API keys or user data.
- No packet capture against physical headphones in this session.

The goal of the study is to learn **how the app achieves interoperability**, not to copy its
implementation, assets, copy, backend or business logic.

---

## 1. Executive summary

ANCBuddy is a small closed-source, signed and notarised, universal macOS menu-bar app
(SwiftUI + AppKit) that talks to Bose QC Ultra headphones over **Bluetooth LE using Bose's BMAP
protocol**, not over Classic Bluetooth RFCOMM. That is its main technical distinction from most
older community tools: it works without opening the Classic control channel, so it can coexist
with the Bose phone app and does not change the Mac's audio route just to connect.

What the binary shows:

| Area | ANCBuddy 2.2.0 implementation | Evidence |
|---|---|---|
| UI | AppKit `NSPanel` hosting SwiftUI views; `LSUIElement` menu-bar app; optional glass background on newer macOS | `Info.plist`, symbols (`StatusPanel`, `PanelView`, `GlassPanelContainerView`, `NSGlassEffectView`) |
| Transport | CoreBluetooth central; BMAP GATT service `FEBE`; characteristics `D417…` (unsecure) and `C65B…` (secure) | Linked `CoreBluetooth`, constants in binary, symbols `BoseController.connect/scanForDevice/probeFBlocks` |
| Protocol | BMAP packet codec with `makeBmap(fblock:function:op:payload:)` and `parseResponse`; typed `BmapResponse`; multi-packet receive buffer | Symbols, strings, disassembly |
| Modes | Quiet / Aware / Immersion via AudioModes `31.3` GET/START; mode `0xFF` treated as a live-modified mode | Symbols `getListeningMode/setMode`, self-test strings, `setMode` -> `makeBmap(0x1F,0x03,START,…)` |
| Immersive Audio | Gen 2 reads/writes `31.10` five-byte live settings (read-modify-write); Gen 1 uses `5.15` SpatialAudio | Strings `Immersive Audio GET [31.10]`, `[05.0F]`, `SET_GET`, self-test strings |
| Battery | Status `2.2` with component records | `getBattery`, battery snapshots |
| Audio sources | DeviceManagement `4.4` list, `4.5` info, `5.1` active source, `4.1` connect, `4.2` disconnect, `4.12` route, `4.8` pairing mode | Symbols, strings, self-test names |
| Mac audio | CoreAudio monitor; finds Bose output and switches macOS default output when possible | Linked `CoreAudio`, `MacAudioOutputMonitor`, strings |
| Manual EQ | Settings `1.7` EQ bands, values −10…+10 | `getEQ/readEQLevels/setEQ/setEQLevel` |
| AI Auto-EQ | Opt-in: Now Playing via MediaRemote loaded into `/usr/bin/perl` (`adapter.pl` + framework), sends artist/title/album to a Supabase edge function, caches by hashed track key, applies 3-band EQ | `adapter.pl`, `ANCNowPlayingAdapter.framework`, symbols, strings |
| Launch at login | `SMAppService` (macOS 13+) with `System Events` AppleScript fallback | `ServiceManagement` link, strings |
| Updates | Sparkle 2.9.2, appcast `https://ancbuddy.com/appcast.xml` | `Info.plist`, bundled Sparkle |
| Licensing | 14-day trial + Lemon Squeezy licence API, 3-Mac limit, clock-rollback protection, migration from old BoseControl prefs | Symbols and strings |

**Recommendation:** build a new, clean-room, MIT-licensed native Swift menu-bar app rather than
cloning ANCBuddy or decompiling it into new source. Use the existing MIT Swift work as a base or
reference, especially `NightMachinery/bosectl` (pure Swift BMAP, CoreBluetooth LE, hosts) and
`egno/cans` (full native app UI), and add ANCBuddy-style audio-source and Immersive controls.
Drop the proprietary licensing, paid update backend, AI relay and the fragile MediaRemote-via-perl
hack. Target feature parity with ANCBuddy's **local** features, plus open-source strengths that
ANCBuddy does not have: scripting/CLI/shortcuts, no licence, no telemetry, optional RFCOMM
fallback, and a local-only EQ feature.

---

## 2. ANCBuddy: product and bundle breakdown

### 2.1 Public feature set (site, changelog, binary)

- Quiet / Aware / Immersion listening modes, with live confirmation after the headphones confirm.
- Still / Motion control inside Immersion on compatible devices (2.1.0+).
- Battery, connection and listening-mode status in the menu bar.
- Audio Sources (2.2.0+): active source, other connected sources, remembered devices; switch to
  a remembered source; start/cancel pairing; recover this Mac's Bose audio output.
- Manual sound controls via 3-band EQ (exposed through AI Auto-EQ profile UI and standard EQ).
- AI Auto-EQ: optional track-aware Bass/Mid/Treble profile, relayed through ANCBuddy's service.
- Launch at Login, Check for Updates (Sparkle), Contact Developer.
- 14-day trial, $9.99 one-time licence, Lemon Squeezy activation, 3-Mac limit.
- Supported devices: QC Ultra Headphones Gen 1 (`0x4066`), QC Ultra Headphones Gen 2 (`0x4082`),
  QC Ultra Earbuds 2nd Gen (`0x4062`).
- Not offered: firmware updates, first-time setup, Multipoint toggle, Cinema Mode control,
  custom modes, voice prompts, button remapping, arbitrary Bluetooth management.

### 2.2 Bundle contents

```
ANCBuddy.app/Contents/
├── MacOS/ANCBuddy                        3.9 MB universal (x86_64 + arm64)
├── Resources/
│   ├── adapter.pl                        1.1 KB Perl host for Now Playing adapter
│   └── AppIcon.icns                      2.1 MB
├── Frameworks/
│   ├── Sparkle.framework                 Sparkle 2.9.2 (updates)
│   └── ANCNowPlayingAdapter.framework    134 KB universal helper (MediaRemote access)
├── Info.plist
└── _CodeSignature/
```

`Info.plist` essentials:

- Bundle ID `com.deniz.ancbuddy`; version `2.2.0` (build `20201`); minimum macOS `12.0`.
- `LSUIElement = true` (menu-bar-only, no Dock icon).
- Bluetooth usage descriptions (`NSBluetoothAlwaysUsageDescription`, `NSBluetoothPeripheralUsageDescription`).
- Apple Events usage description for the Launch at Login fallback.
- Sparkle feed `https://ancbuddy.com/appcast.xml`; automatic update checks enabled, automatic install disabled.
- Signing: Developer ID Application: Deniz Aytac (Team `648T46FPWM`), hardened runtime.
- Entitlements: `com.apple.security.device.bluetooth`, `com.apple.security.automation.apple-events`.

Linked frameworks: Cocoa/AppKit, SwiftUI, Combine, CoreBluetooth, CoreAudio, CoreFoundation,
CoreGraphics, QuartzCore, CFNetwork, ServiceManagement (weak), Sparkle. No third-party analytics
SDK or Bluetooth library.

### 2.3 Main Swift types and responsibilities

The binary is a single Swift module named `main` (`main/ANCBuddy.swift`). Symbols expose a clear
separation of concerns:

| Type | Role |
|---|---|
| `BoseController` | CoreBluetooth central + BMAP request/response engine. Handles scan/retrieve, connect, handshake, FBlock probing, reads/writes, EQ, modes, Immersive Audio, audio sources, pairing. |
| `BoseSessionManager` | Owns a single controller/session; serialises connection setup, idle disconnect, retry after interruption, clean release on quit. |
| `PanelModel` | `ObservableObject` UI state: device name, connection/control state, battery, mode/pending/error, Immersive capability/state, audio sources, Mac audio output, Auto-EQ, launch-at-login, licence, version. |
| `AppDelegate` | Status item, panel lifecycle, wakes/hooks, coordinates managers and actions, debug command-line entry points. |
| `StatusPanel` / `PanelView` / subviews | AppKit panel + SwiftUI menu-bar UI (`ModeRow`, `AudioSourceRow`, `ImmersiveAudioControl`, `AutoEQSection`, `ToggleRow`, `ActionRow`, etc.). |
| `MacAudioOutputMonitor` | CoreAudio output-device discovery/selection and default-output switching. |
| `NowPlayingMonitor` | Launches `/usr/bin/perl Resources/adapter.pl <framework> stream`, parses JSON-lines track info. |
| `EQRecommendationService` / `AutoEQController` | Calls the relay, caches per hashed track key, debounces track changes, applies EQ through `BoseController`. |
| `LicenseManager` | Trial start/last-seen dates, clock-rollback guard, Lemon Squeezy activation/validation. |
| `LaunchAtLoginManager` | `SMAppService` and AppleScript fallback. |
| `EQProfile`, `EQBand`, `AudioModesSettings`, `ImmersiveAudioSetting`, `BoseAudioSourcesSnapshot`, `BosePairedDevice`, `BoseDeviceAddress`, `BmapResponse` | Pure model/codec types; many are unit-testable without hardware. |

### 2.4 Built-in self-tests and debug flags

The binary contains extensive command-line debug entry points, including:

```
--debug-panel-snapshot   --debug-panel-mode        --debug-panel-status
--debug-listening-mode   --debug-immersive         --debug-immersive-self-test
--debug-immersive-hardware                      --debug-audio-sources-self-test
--debug-ble-recovery                            --debug-nowplaying
--debug-eq-recommend     --debug-panel-mac-output  --debug-panel-sources
--debug-panel-license    --debug-launch-at-login   --debug-autoeq-state
--debug-panel-pending    --debug-panel-error
```

The self-test strings are effectively a specification of the safety rules the developer cared
about (see §3.4). This is a good practice to copy for our own test suite, without copying the
tests verbatim.

### 2.5 Things worth adopting vs. leaving behind

Adopt as design ideas:

- Pure protocol layer separated from CoreBluetooth.
- Explicit connection/reconnection state machine with pending UI states.
- Read-before-write and verify-after-write; preserve sibling bytes on partial updates.
- Capability detection per device instead of hard-coded model checks.
- Snapshot/self-test modes that do not require headphones.
- Idle disconnect and clean release of the BLE session when the panel closes/quits.

Do **not** carry over:

- Trial/licence code, Lemon Squeezy calls, old prefs migration, clock-rollback logic.
- Supabase relay endpoint, prompt/response formats, `ancbuddy_*` defaults keys, any keys.
- Sparkle public key/appcast, bundle ID, icons, screenshots, website copy, marketing claims.
- The "MediaRemote inside system Perl" helper. It depends on a private framework and an
  Apple-signed interpreter; it is fragile across macOS updates and awkward for a community app.
- Any attempt to bypass Bose authentication or licence checks.

---

## 3. Protocol analysis

### 3.1 BLE transport

ANCBuddy uses CoreBluetooth and the BMAP GATT service:

| Item | Value |
|---|---|
| Service | `0000FEBE-0000-1000-8000-00805F9B34FB` |
| Secure characteristic | `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8` (read/write/notify; requires encrypted link) |
| Unsecure characteristic | `D417C028-9818-4354-99D1-2AC09D074591` |
| Segmentation | Each BLE write/notification = 1 header byte + up to 19 packet bytes. Header: `(last_segment_index << 4) | current_segment_index`; a single-segment packet has header `0x00`. |

Community findings agree with what the ANCBuddy bundle contains:

- On macOS, the secure characteristic works when the headphones are already bonded via Classic
  Bluetooth; requests written there are answered by notifications on that characteristic.
- At least one tester found writing to the unsecure characteristic fails with an unknown ATT
  error on QC Ultra 2. ANCBuddy references both UUIDs, so it presumably prefers the secure
  characteristic and falls back to the other when present/usable.
- LE is independent of the Classic RFCOMM control channel: it works while a phone or another
  process holds RFCOMM, and it does not bring up the Mac's audio link by itself.

ANCBuddy's connection sequence (from symbols and strings):

1. `connect()`: wait for Bluetooth powered-on, then try the CoreBluetooth cached peripheral by
   UUID, then `retrieveConnectedPeripherals`, then scan. It scans for the BMAP service first;
   if needed it falls back to a broad scan and matches Bose manufacturer data.
2. Connect, discover services, discover characteristics. It discovers the FEBE service and
   characteristics, enables notifications, then runs `handshake()`.
3. `handshake()` sends short initial packets, sleeps briefly, drains the receive buffer and
   parses FBlockInfo responses into `availableFBlocks`.
4. `probeFBlocks()` queries FBlockInfo (`fn=0x01 op=GET`) per block and records which blocks
   answer. This is how features are capability-gated.
5. Requests are written with CoreBluetooth `.withoutResponse`; notifications accumulate in a
   buffer protected by a condition variable; `recv(timeout:)` returns a packet or times out.

Exact handshake bytes and the full FBlock probe list were not reconstructed in this study; they
are a Phase 0 verification item and are not required to get started, because existing open
source LE implementations connect and transact without a special handshake beyond subscribing
to notifications.

### 3.2 BMAP packet format

```
byte 0: function block ID
byte 1: function ID
byte 2: (device_id << 6) | (port << 4) | operator
byte 3: payload length (0..255)
byte 4..: payload
```

Operators: `SET=0`, `GET=1`, `SETGET=2`, `STATUS=3`, `ERROR=4`, `START=5`, `RESULT=6`,
`PROCESSING=7`. `device_id`/`port` are normally 0. Error payload byte 0: 1 Length, 2 Checksum,
3 FBlockNotSupported, 4 FuncNotSupported, 5 OpNotSupported (often auth), 6 InvalidData,
7 DataUnavailable, 8 Runtime, 9 Timeout, 10 InvalidState, 12 Busy, 255 block-specific.

Important semantics from the community protocol notes:

- A `GET` is answered with `STATUS`. A `SETGET` writes and returns the stored value; the client
  must compare the echo with the request because some writes are acknowledged but ignored.
- A `START` may finish with `RESULT`, may answer only `PROCESSING` (e.g. host connect/disconnect,
  which must then be polled via `4.5`), or may stream a series of `STATUS` packets (e.g. `31.1`
  mode listing). Unsolicited `STATUS` pushes for the same function can interleave and must not
  be mistaken for the answer to the current request.
- Blocks 1 (`Settings`), 31 (`AudioModes`), and several START operations are usable without
  authentication via GET/SETGET/START. Plain SET is auth-gated; an unauthenticated client should
  simply never use SET. ANCBuddy likewise does not implement Bose cloud authentication.

Blocks relevant to this app: `0` ProductInfo, `1` Settings, `2` Status, `4` DeviceManagement,
`5` AudioManagement, `7` Control, `9` Notification, `31` AudioModes. Note that the community
uses decimal block/function notation (`31.3`); ANCBuddy's logs do too (`[31.10]` = block 0x1F
function 0x0A). In packet dumps the same address is `1F 0A`.

### 3.3 Verified/known operations

The following table combines ANCBuddy evidence with community-verified protocol notes. Status
column: **A** = observed in ANCBuddy binary/strings/self-tests, **C** = documented and verified by
existing open-source projects on real hardware, **V** = verify on target model/firmware.

| Addr (dec / hex) | Op | Payload / behaviour | Notes |
|---|---|---|---|
| `0.3` (`00.03`) | GET | `[product_id_hi, product_id_lo, variant]` | V; used for capability/model detection. Gen1 `0x4066`, Gen2 `0x4082`, Earbuds 2 `0x4062`. |
| `1.7` (`01.07`) | GET | `[min, max, current, band]` repeated (signed values) | C/A. Bands 0 bass, 1 mid, 2 treble; −10…+10. |
| `1.7` (`01.07`) | SETGET | `[value, band]` | C/A. ANCBuddy `setEQ` writes each band and reads back. |
| `2.2` (`02.02`) | GET | `[percent, minutes_hi, minutes_lo, component]` repeated | C/A. Earbuds components: 1 right, 2 left, 3 case, 4 combined (per bosectl notes). |
| `4.1` (`04.01`) | START | `[0x00, addr0..addr5]` connect a remembered host | C. Answers PROCESSING; poll `4.5` for linked bit. |
| `4.2` (`04.02`) | START | `[addr0..addr5]` disconnect a host | C. Answers PROCESSING. |
| `4.4` (`04.04`) | GET | `[?, addr0..addr5, …]` remembered host list (6-byte addresses) | C. Order is not stable; key by address. |
| `4.5` (`04.05`) | GET | payload `[addr0..addr5]` → `[addr, status, ?, ?, name…]` | C. `status & 0x01` = linked now. ANCBuddy also parses flags and names here. |
| `4.8` (`04.08`) | GET / START | GET `[state]`; START `[1]` enter pairing, `[0]` cancel | C/A. START returns PROCESSING then RESULT `[state,1]`. ANCBuddy has both set and read-back paths. |
| `4.12` (`04.0C`) | START | `[0x82, addr0..addr5]` route audio to a host | A/C with caveat. Confirmed on some units via `5.1`; at least one firmware (Ultra 2, 10.12.12) answers FuncNotSupported. Treat as optional; fall back to `4.1`/`4.2` or report unsupported. |
| `5.1` (`05.01`) | GET | `[supported_hi, supported_lo, type, data…]`; type 0 none, 1 BT (6-byte addr follows), 2 aux | C/A. Used for active source confirmation. Some payloads may contain more than one address; parse whole addresses. |
| `5.3` (`05.03`) | GET / START | GET supported-action mask; START `[action]` | C; optional media keys, not in ANCBuddy scene. |
| `5.15` (`05.0F`) | GET / SETGET | `[0/1/2]` Immersive Audio: 0 off, 1 room/Still, 2 head/Motion (Gen 1 path) | C/A. Gen1 QC Ultra. ANCBuddy sends `00 05 0F 01 00` for GET and validates the five-byte tuple for SETGET. |
| `7.4` (`07.04`) | START | `[0x00]` power off | C; optional, not needed for parity. |
| `31.3` (`1F.03`) | GET | `[mode_index]`; `0xFF` means no saved mode / live-modified setting | C/A. ANCBuddy treats `0xFF` as modified Immersion and queries Immersive Audio to resolve it. |
| `31.3` (`1F.03`) | START | `[mode_index, announce]`; `announce` 0/1 voice prompt | C/A. RESULT `[mode_index]`. 0 Quiet, 1 Aware, 2 Immersion, 3 Cinema, 4–10 custom slots. |
| `31.6` (`1F.06`) | GET | payload `[index]` → 48-byte mode record (name at offset 6, cnc at 42, autoCNC 43, spatial 44, wind 46, anc 47) | C. Presets 0–3, custom 4–10. Useful for custom-mode support later. |
| `31.1` (`1F.01`) | START | streams `31.6` STATUS records for every slot | C with caveat: requires authentication on Gen1 per `egno/cans`; ANCBuddy reads modes differently. Avoid depending on it. |
| `31.10` (`1F.0A`) | GET | `[cnc, autoCNC, spatial, windBlock, anc]` live settings | A/C. ANCBuddy GET packet: `00 1F 0A 01 00`. Spatial 0 off, 1 Still/room, 2 Motion/head. |
| `31.10` (`1F.0A`) | SETGET | same five-byte tuple, read-modify-write | A. **Hazard:** writing this register while a preset is active can detach the mode and leave ANC off (per `NightMachinery/bosectl`). ANCBuddy mitigates with guards: only when Immersion active, refuses if autoCNC active, preserves CNC/wind/ANC bytes, verifies read-back, no fallback. Treat as experimental/opt-in until proven safe on each firmware. |
| `9.2` (`09.02`) | SETGET | `[op, 4-byte big-endian block mask]` subscribe to pushes | C. Needed for live status / unprompted mode changes; optional for first MVP. |

### 3.4 ANCBuddy's safety and reconciliation rules (from self-test strings)

These are the non-obvious behaviours worth reproducing:

**Immersive Audio**

- Gen 2 path: GET `31.10`. The five-byte tuple is parsed as a unit; `spatial` is only changed by
  SETGET with the other four bytes preserved.
- Refuses to write if Auto-CNC (`autoCNC`) is active, because the live-settings write could be
  unsafe.
- Refuses the hardware write unless Immersion is already active.
- After SETGET, checks the reply and read-back; rejects if protected bytes changed; never falls
  back to a less safe path when unsupported or unconfirmed.
- Gen 1 path: GET/SETGET `5.15` with `[0/1/2]`; validates five-byte tuple; invalid/unknown
  spatial values are classified as unsupported rather than guessed.
- When `31.3` returns `0xFF`, does a read-only Immersive Audio query and resolves it as
  "Immersion (modified)" with Still or Motion; it never treats unknown mode indices as a
  confirmed preset.

**Listening modes**

- `getListeningMode()` reads `31.3` and tolerates interleaved/appended packets, retrying up to
  a few receives within ~3 s.
- `setMode(index)` sends `START [index, 0]`, waits ~4 s across multiple packets, and only
  reports success when the device's RESULT/STATUS confirms the requested index. The UI shows a
  pending mode and an error if unconfirmed.

**Audio sources**

- Read path is split into a "fast" pass (list + active route) and a "metadata" pass (names,
  flags) so the panel can paint quickly while names load.
- Reconciles three overlapping data sources: remembered list (`4.4`), per-device info (`4.5`,
  linked flag, friendly name, type), and active route (`5.1`).
- Never invents state: if playback/active route is not reported, it says so. If a command does
  not confirm, it tells the user no new command was sent or that state is still updating.
- Switch operation tries `4.12` route when supported, otherwise connect/disconnect (`4.1`/`4.2`),
  then confirms through `5.1`/`4.5`. It warns before connecting when two hosts are already
  linked (Bose may replace one).
- Pairing uses `4.8` START `[1]`, polls state with read-back, and cancels with `[0]`; handles
  "pairing mode not supported", "couldn't confirm pairing mode", and "cancel failed" separately.
- Mac audio recovery is separate from headphone routing: after switching the source to this Mac,
  the app looks for the Bose CoreAudio output and selects it; if macOS has not exposed it yet,
  it shows a separate audio-missing state and offers Bluetooth Settings.

**AI Auto-EQ** (implementation reference only; do not copy the service)

- Disabled by default. When enabled, the app listens to now-playing changes, debounces, asks its
  relay for a 3-band profile, caches by hashed track key, applies EQ through `1.7` SETGET, and
  restores standard EQ when switched off. It surfaces distinct errors for busy, rate-limited,
  unavailable, and trial-ended states.

### 3.5 Where ANCBuddy's own evidence is in the binary

Useful strings for future protocol work (public binary, already visible in `strings` output):

```
[BLE] scanning for BMAP service
[BLE] scanning broadly for Bose manufacturer data
[PROBE] Querying FBlock 0x… fn=0x01 op=GET...
Immersive Audio GET [31.10]
Immersive Audio GET [05.0F]
GET packet does not match 00 1F 0A 01 00
Gen-1 GET packet does not match 00 05 0F 01 00
SET_GET packet does not contain the preserved five-byte tuple
read-modify-write changed bytes other than spatial
Pairing Mode [04.08]
Connect Source [04.01]
Disconnect Source [04.02]
Route Source [04.12]
Source Confirmation [05.01]
Source Confirmation [04.04]
Audio Sources Metadata [04.05]
Audio Sources Metadata [04.14]
Audio Sources Fast Identity [04.05]
```

Interesting extra: `[4.14]` is used in the audio-sources metadata pass but is not documented in
the community protocol notes reviewed. That is a concrete item to investigate if we want exact
ANCBuddy parity for remembered-device metadata.

### 3.6 Unknowns / verification checklist

1. Exact BLE handshake bytes and FBlock probe order used by ANCBuddy; whether they are required
   for Gen 1 / Gen 2 / Earbuds 2 or only defensive.
2. Whether ANCBuddy uses the secure characteristic first, and how it handles a peripheral that
   only exposes the unsecure one.
3. `[4.14]` payload/response and its role in audio-source metadata.
4. Exact merge/reconciliation rules for `4.4` + `4.5` + `5.1` + `4.14` (connected bit, active
   flag, "this Mac" identification via `4.9`, privacy filtering of names).
5. Which models/firmwares accept `4.12` routing; fallback order and confirmation timing.
6. Gen 2 `31.10` write safety on current firmware; whether the Immersion-only + read-back +
   no-auto-CNC guards are sufficient across Gen 2 headphones and Earbuds 2.
7. Earbuds 2 battery component mapping and whether ANCBuddy shows per-bud/case battery or only
   one aggregate percentage.
8. Mac audio discovery details: CoreAudio UID patterns, fallback to Bluetooth Settings, handling
   of "Bose controls connected but audio output missing".
9. Reconnect/backoff timings and idle-disconnect policy in `BoseSessionManager`.
10. What subset of Now Playing (if any) is worth supporting without private APIs.

---

## 4. Existing open-source landscape (as of December 2026)

The community has already solved most of the protocol. A green-field rewrite would duplicate
work; the fastest and safest path is to stand on MIT-licensed code and add the missing native
app pieces.

| Project | Lang / licence | Transport | What it covers | Relevance / gaps |
|---|---|---|---|---|
| [`NightMachinery/bosectl`](https://github.com/NightMachinery/bosectl) | Swift, MIT | Classic RFCOMM + BLE (`LESession`) | Pure Swift BMAP core, packet model, segmentation, LE session, modes, EQ, settings, hosts (`4.4/4.5/4.1/4.2/5.1`), watch, CLI, protocol doc | Best protocol/transport base for a macOS app. CLI only; no SwiftUI; notes `4.12` unsupported on its firmware; no Immersive Still/Motion; no app UI. |
| [`egno/cans`](https://github.com/egno/cans) | Swift, MIT | Classic RFCOMM | Full menu-bar app: battery, modes, custom modes, Immersive, EQ + presets, paired devices, call-mode switch, This Mac Only, scripting (`cans://` + CLI), tests, bundle script | Best UI/feature reference. RFCOMM only (no BLE), macOS 14+, doesn't have ANCBuddy's BLE coexistence or exact audio-source panel. |
| [`sdevgill/bose-switcher`](https://github.com/sdevgill/bose-switcher) | Swift, MIT | Classic RFCOMM | Gen 2 host switching, playing-state detection, `4.12` routing + `4.1`/`4.2` fallback confirmation, shortcuts, CoreAudio output lookup | Strong reference for source switching and Mac audio device matching; macOS 27-only build, narrow feature set. |
| [`aaronsb/bosectl`](https://github.com/aaronsb/bosectl) | Python/Rust/C++, MIT | Classic RFCOMM | Protocol reference (`NOTES.md`), device catalog, CNC, EQ, modes, source/routing, cross-platform libraries | Authoritative protocol notes; not a macOS UI. |
| [`NerdySouth/bozo`](https://github.com/NerdySouth/bozo) | Rust, MIT | CoreBluetooth BLE | BLE BMAP codec + segmentation, daemon + TUI on macOS, CoreBluetooth permissions notes | Good BLE reference and protocol doc; Rust adds a second runtime; no GUI. |
| [`JimmyCalhoun/ANChor`](https://github.com/JimmyCalhoun/ANChor) | Swift, MIT | IOBluetooth RFCOMM | Minimal Swift menu-bar app for Earbuds: battery, Quiet/Aware, device discovery | Small UI reference; RFCOMM channel lockout issues, limited features. |
| [`MadEyez/quietrebellion`](https://github.com/MadEyez/quietrebellion) | Python/Rust/C++/Android/C#, MIT fork | RFCOMM/Classic | Android + Windows apps; modes incl. Cinema, CNC slider, EQ, spatial, multipoint, source switching | Useful for feature/protocol coverage in other UIs. |
| [`docentYT/Bose-QuietComfort-Ultra-Protocol`](https://github.com/docentYT/Bose-QuietComfort-Ultra-Protocol) | docs + Python, MIT | SPP/RFCOMM | Protocol PDF/notes for QC Ultra | Historical reference. |
| ANCBuddy | Swift, closed source | CoreBluetooth BLE | Modes, Immersive, audio sources, pairing, Mac audio recovery, AI Auto-EQ, licensing, updates | Product/UX and BLE workflow reference only; not a code source. |

Two protocol discrepancies to keep in mind while reusing notes:

- `4.12` routing is firmware-dependent: some sources say confirmed, `NightMachinery/bosectl`
  reports FuncNotSupported on QC Ultra 2 firmware 10.12.12, and ANCBuddy has explicit fallback
  states. Capability-detect at runtime.
- `31.10` writes are dangerous on presets. `bosectl` docs advise reading it, not writing it;
  ANCBuddy does guarded writes for Still/Motion. Implement guarded/opt-in.

---

## 5. Open-source implementation plan

### 5.1 Product definition

- Working name: e.g. **QuietControl** / **Bose QC Control** (pick a distinct name; no ANCBuddy or
  Bose branding in the product name/icon). Tagline: "Unofficial open-source Bose QC Ultra control
  for macOS."
- Licence: **MIT** (compatible with reusing MIT code from bosectl/cans/bozo with attribution).
- Platforms: macOS 14 Sonoma+ for v1 (Swift 6, modern SwiftUI `MenuBarExtra`); evaluate macOS 13
  if avoiding AppKit panel complexity is acceptable. macOS 12 support is possible with
  `NSPanel` + availability checks, but not worth the maintenance for a new project.
- Hardware target v1: QC Ultra Headphones Gen 1, Gen 2, QC Ultra Earbuds 2nd Gen. Treat other
  BMAP devices as "best effort / untested" behind a profile table.
- Principles: local-only by default, no account, no telemetry, no licence; all writes verified
  or reported as unconfirmed; feature-gate by observed capability.

### 5.2 Scope and releases

**v0.1 MVP — "Modes in the menu bar" (BLE only)**

- Connect over CoreBluetooth to the FEBE service, prefer secure characteristic, fall back where
  possible. Retrieve connected peripheral first, then scan with BMAP service filter, then broad
  Bose manufacturer-data scan (advertisement format documented by NightMachinery).
- Session manager: idle disconnect, single retry on failure, reconnect on unexpected
  disconnect, clean cancel on quit.
- Status: device name/model, battery (`2.2`), current listening mode (`31.3`), including
  `0xFF` unknown/modified handling.
- Actions: Quiet / Aware / Immersion (`31.3` START); pending + confirmation + error state.
- UI: menu-bar icon with battery %, native popover/panel with header, mode rows, status/footer
  (launch at login, quit, about).
- CLI debug target `bose-probe` for reading raw status / sending read-only probes; no writes in
  probe mode.
- Tests: pure core tests + virtual headphone. Bundle script produces an ad-hoc signed `.app`.

**v0.2 — "Immersive & sound"**

- Immersive Audio: Gen 1 via `5.15` GET/SETGET; Gen 2 via guarded `31.10` read-modify-write
  (only when Immersion active, refuse if autoCNC active, preserve sibling bytes, verify reply
  and read-back). Add a hidden/experimental flag if hardware testing shows firmware risk.
- Manual 3-band EQ via `1.7`, with presets (Flat, Bass+, Vocal, etc.), reset, and read-back.
- Launch at Login via `SMAppService` (skip the brittle AppleScript fallback unless supporting
  macOS 12).
- URL scheme (`quietcontrol://mode/quiet`, `.../eq/...`) and CLI commands to drive the running
  app (pattern from `egno/cans`).
- Local notifications for low battery (optional; follow `cans` pattern).

**v0.3 — "Sources & Mac audio"**

- Audio Sources panel:
  - Fast pass: `4.4` list + `5.1` active source; paint skeletons immediately.
  - Metadata pass: `4.5` per device for linked flag/name/type; resolve this Mac via `4.9`;
    handle duplicate names with numbering; respect privacy (don't render unknown/private).
  - Expressive states: Active / Connected / Remembered / No active source / Unreported;
    refresh, retry, cancel.
  - Switch to remembered device: try `4.12` route if supported; else/fallback connect `4.1`
    or disconnect `4.2` as appropriate; confirm through `5.1`/`4.5`; warn before replacing a
    connection when two hosts are linked; never silently disconnect a third device.
  - Pair New Device: `4.8` START `[1]`, wait/poll, `5.1`/`4.8` confirmation, Cancel Pairing
    (`[0]`), handle unsupported/unconfirmed states.
- Mac audio recovery: CoreAudio monitor lists output devices; recognize Bose output by name/UID
  patterns; if the Bose output is present, offer "Use this Mac" and switch default output; if
  missing, show "Mac audio unavailable" and a button to open Bluetooth Settings. Keep this
  separate from headphone routing.
- Earbuds battery components (right/left/case/combined) if verified.

**v0.4 — "Open-source extras" (differentiators)**

- Shortcuts / App Intents (or CLI + URL scheme if App Intents needs an Xcode project), global
  hotkeys (Carbon/KeyboardShortcuts) for Quiet/Aware/Immersion, and optional menu-bar click
  cycling.
- Custom modes (read `31.6` per slot; create/edit/delete custom slots; favorite set `31.8`).
  `cans` has already implemented much of this logic.
- Multiple connected headphones / choose device.
- Classic RFCOMM fallback (IOBluetooth) behind a setting, for Macs/firmware where LE is flaky;
  borrow from `NightMachinery/bosectl` Session + `egno/cans` RFCOMMTransport.
- Optional local "track-aware EQ": replace ANCBuddy's cloud AI with manual selection or a
  user-supplied provider key / local heuristic. Do not ship or call ANCBuddy's relay.
- Diagnostics export: redacted connection log + protocol trace, user-initiated only.

**Explicitly out of scope**

- Licensing, trials, paywalls, activation limits, clock rollback checks.
- ANCBuddy's relay, Supabase functions, DeepSeek integration, their keys/endpoints.
- Bose account, firmware updates, first-time setup, telemetry, analytics.
- MediaRemote private API hacks in the core app.
- Copying ANCBuddy's or Bose's assets, icons, copy, screenshots, or visual identity.

### 5.3 Architecture

```
┌──────────────────────────── BoseQCControl.app ────────────────────────────┐
│  SwiftUI MenuBarExtra / AppKit panel                                       │
│  AppModel (@MainActor, @Observable)  ←  user intents, derived UI state     │
└───────────────▲──────────────────────────────────────────────┬────────────┘
                │ state/events                                 │ commands
┌───────────────┴──────────────────────────────┐   ┌───────────▼────────────┐
│  HeadphoneSession (actor)                    │   │  MacAudioMonitor       │
│  - connect/reconnect/idle-disconnect         │   │  - CoreAudio outputs   │
│  - pending operation, optimistic state       │   │  - default switch      │
│  - capability cache per model/firmware       │   └────────────────────────┘
└───────────────▲──────────────────────────────┘
                │ async request/response, notifications
┌───────────────┴──────────────────────────────┐
│  BmapLink (actor)                            │
│  - request queue + response collector        │
│  - timeouts, multi-response, cancellation    │
│  - STATUS pushes → AsyncStream               │
└───────────────▲──────────────────────────────┘
                │ bytes / segments
┌───────────────┴──────────────────────────────┐   ┌────────────────────────┐
│  BmapBLE (CoreBluetooth)                     │   │  BmapRFCOMM (optional) │
│  - central, scan/retrieve, connect, notify   │   │  - IOBluetooth fallback│
└───────────────▲──────────────────────────────┘   └────────────────────────┘
                │ Packet / Data
┌───────────────┴────────────────────────────────────────────────────────────┐
│  BmapCore (pure Swift, no Bluetooth imports)                               │
│  Packet, Operator, Address, Response, Segmenter/Reassembler,               │
│  typed decoders/builders (Battery, Mode, Immersive, EQ, Host, Source, …)   │
└────────────────────────────────────────────────────────────────────────────┘
```

**Proposed package layout**

```
bose-qc-control/
├── Package.swift
├── Sources/
│   ├── BmapCore/              # pure Swift; zero CoreBluetooth/IOBluetooth imports
│   │   ├── Packet.swift       # header/op/length/encode/decode; multi-packet stream parser
│   │   ├── LESegments.swift   # split/reassemble 19-byte segments
│   │   ├── BmapClient.swift   # request builder, address, response types
│   │   ├── Decoders/          # Battery, Mode, Immersive, EQ, Host, Source, ProductID
│   │   └── Profiles/          # model profiles / capabilities
│   ├── BmapBLE/               # CoreBluetooth central, BmapLELink, request broker
│   ├── BmapRFCOMM/            # optional IOBluetooth transport (v0.4)
│   ├── MacAudio/              # CoreAudio output discovery + switching
│   └── BoseQCControl/         # app UI + AppModel + persistence + URL scheme + CLI driver
├── Tests/
│   ├── BmapCoreTests/         # fixtures, decoders, safety guards
│   ├── BmapBLETests/          # VirtualHeadphone, timeout/reconnect tests
│   └── AppModelTests/         # state transitions
├── Fixtures/                  # sanitized packet fixtures (JSON/hex + provenance notes)
├── scripts/bundle.sh          # build .app, Info.plist, ad-hoc or Developer ID sign
├── docs/BMAP.md, docs/ARCHITECTURE.md, docs/HARDWARE_TESTING.md
└── README.md, LICENSE, CONTRIBUTING.md, SECURITY.md, CODE_OF_CONDUCT.md
```

**Concurrency and request handling**

- One serial "wire" per link: write requests one at a time, never interleave multi-packet
  commands.
- Response collector matches `(block, function)` plus expected operators. First drain stale
  notifications before a request when state is uncertain. A command model describes whether it
  expects:
  - `.status` (GET),
  - `.statusAfterSetGet` with echo validation,
  - `.result` with optional `.processing` first (START mode switch, pairing),
  - `.processingOnlyThenPoll` (4.1/4.2),
  - `.statusStream` with quiet-window collection (31.1 or multi-record reads).
- Ignore unrelated packets but forward them to the notification stream; `31.3`/`31.10`/`5.1`
  pushes should update the UI without flicker.
- Every command gets a deadline and cancellation token. On cancel, restore optimistic UI state
  from the last confirmed snapshot.
- BLE link: `CBCentralManager` on a dedicated queue; delegate callbacks hop to the actor.
  Discover FEBE, pick secure char if available (note: retrieve-connected path and cached
  peripheral via `retrievePeripherals(withIdentifiers:)` keyed by a persisted UUID only for this
  app's own prefs). Enable notify, wait for the first notification-state callback before sending.
- Reconnect policy: 0s first retry (fresh link) once, then exponential backoff 1s, 2s, 4s… max
  15–30s while panel is open or connection was recently active; stop when user quits or Bluetooth
  is off. Idle disconnect 30–60s after panel closes and no pending operation, so the headphones'
  LE slot is free for other apps/hosts. Reconnect on panel open.

**Safety layer**

- Never send plain `SET`.
- `31.10` SETGET is only allowed through `ImmersiveAudioController`:
  preconditions: Immersive active (`31.3` reads 2, or 0xFF with Immersive read-back), `autoCNC`
  field == 0 (or write blocked), target is only spatial 0/1/2, original five-byte tuple read in
  the same transaction, sibling bytes copied exactly, echo equals requested tuple, and read-back
  shows protected bytes unchanged. Any failure surfaces an explicit UI error; no silent fallback.
- `4.12` routing is not available unless capability probe or device profile says so; otherwise
  compose `4.1`/`4.2` flows with explicit user consent when replacing a connection.
- Every UI-visible action has three states: pending, confirmed, failed/unconfirmed with reason.

### 5.4 UI specification (concise)

Menu bar item: custom monochrome headphones glyph + battery percentage (red under 20%) or
connected/disconnected indicator. Left click toggles a compact panel. Right click or footer menu:
About, Check for Updates, Quit. No Dock icon.

Panel (≈ 340 × variable height, rounded, system materials; avoid copying ANCBuddy's exact
layout/visual identity):

1. **Header** — device name (or "No headphones found"), model/connection state, battery pill.
   Disconnected state shows "Connect" / "Open Bluetooth Settings" / last error.
2. **Listening Mode** — three selectable rows with icon, name and one-line description:
   Quiet ("Full noise cancellation"), Aware ("Hear your surroundings"), Immersion ("Wider, more
   spacious sound"). Selection shows spinner while pending, checkmark when confirmed; error row
   with Retry on failure. If Immersive Audio is supported and Immersion is active/showing,
   show a small segmented Still | Motion control below.
3. **Sound** — 3-band EQ sliders/steppers −10…+10, presets menu, "Flat" reset; each apply shows
   confirmation. Values come from the last read, not assumptions.
4. **Audio Sources** (v0.3) — collapsible section:
   - "Playing on" active source with waveform indicator; "Other connected" rows; "Remembered"
     rows.
   - Each non-active remembered row has "Switch" (or Connect), disabled with explanation when
     unavailable. Pending row shows spinner; failures show inline reason.
   - "Pair New Device" → waiting state with explanation (put new device in Bluetooth settings
     and select headphones), Cancel Pairing button, timeout guidance.
   - "This Mac's audio" row: current output, "Use this Mac" button when Bose output exists,
     "Mac audio unavailable" + "Open Bluetooth Settings" otherwise.
   - Refresh button and last-updated/error messaging.
5. **Footer** — Launch at Login toggle, About/version, Check for Updates (if Sparkle),
   Contact/Report Issue link to repo, Quit. No licence UI.

Accessibility: labels, keyboard navigation, reduce-transparency support, readable contrast; test
with long device names and VoiceOver; all strings in a `Localizable.strings` catalogue.

### 5.5 Testing strategy

- **Core unit tests (no hardware)**:
  - packet encode/decode round-trip, malformed lengths, multi-packet stream parsing;
  - segment split/reassembly: 1, 19, 20, 40, 255-byte payloads, out-of-order/missing segments;
  - decoders/builders: battery, EQ, mode 31.3, mode config 31.6, live settings `31.10`,
    spatial `5.15`, host list/info, audio source, pairing state;
  - safety guard tests: `31.10` refused with autoCNC, refused when not in Immersion, sibling
    byte mutation rejected, echo mismatch rejected; `0xFF` resolution; invalid mode index rejected.
  - fixtures should note provenance ("captured on Gen 2 firmware X", "from public docs") and be
    sanitized of MAC addresses and device names.
- **Virtual headphone** (in-memory actor): scripted responder for any `(block, function)` with
  queued PROCESSING/RESULT/STATUS/ERROR, delay injection, duplicate/unsolicited notifications,
  disconnect at chosen step. Drive `HeadphoneSession` and `AppModel` tests: optimistic state
  rollback, retry, timeout, reconnect after one failure, idle disconnect.
- **Hardware smoke tests** (manual, documented checklist):
  - Gen 1, Gen 2, Earbuds 2 on current firmware (record firmware versions);
  - panel open/close, app quit with headphones left in a good state;
  - phone holds Bose app / RFCOMM busy, BLE still works;
  - sleep/wake, Bluetooth off/on, headphones off/on, out of range;
  - Immersive Still/Motion on each model; verify ANC not disabled after write;
  - audio source switching with 1 and 2 connected hosts; pairing enter/cancel; Mac output recovery;
  - fresh install TCC prompt; re-launch after reboot with Launch at Login.
- **CI**: GitHub Actions macOS runner: `swift test`, build app bundle, validate Info.plist with
  `plutil`, ad-hoc codesign verification. No Bluetooth hardware in CI. Optionally a
  `--self-test` mode in the app for protocol fixtures.
- **Optional later**: HCI snoop/ATT capture via PacketLogger or `btsnoop` for verification;
  protocol fuzzing of packet decoder; UI snapshot tests via a demo renderer.

### 5.6 Build, distribution, maintenance

- Build: SwiftPM for libraries/tests/CLI + `scripts/bundle.sh` to assemble `BoseQCControl.app`
  (Info.plist: `LSUIElement`, Bluetooth usage string, URL scheme, minimum system version,
  ad-hoc or Developer ID signing). Xcode project optional for App Intents/notarization.
- Distribution: GitHub Releases (universal DMG/ZIP), Homebrew Cask, optional Sparkle 2 with our
  own EdDSA key and appcast. If no Apple Developer account, document "Open Anyway" like Cans;
  with a Developer ID, sign + notarize + staple.
- Versioning: SemVer; changelog; release checklist with hardware matrix.
- Docs: README (features, screenshots, install, disclaimer), `docs/BMAP.md` (protocol reference
  with sources and verification status), `docs/ARCHITECTURE.md`, `docs/TESTING.md`,
  `CONTRIBUTING.md` (how to add a model profile, fixture format), `SECURITY.md` (local-only
  network policy: app makes no network calls unless user enables an optional feature).
- Community: label hardware reports (`hardware: gen1`, `hardware: gen2`, `hardware: earbuds2`),
  ask for firmware version + sanitized trace. Keep a "known firmware quirks" table.

---

## 6. Roadmap and estimates (solo developer)

| Phase | Estimate | Deliverables | Exit criteria |
|---|---|---|---|
| 0. Decide base & setup | 1–2 days | Clone/evaluate `NightMachinery/bosectl` (BMAP + LE) and `egno/cans` (UI); record licences/attribution; test healthy headphone hardware; probe tool verifies FEBE secure characteristic with a read-only `2.2` GET and `31.3` GET. | Real battery + mode read over BLE on Mac. |
| 1. Core protocol | 3–5 days | New repo, `BmapCore` package, codec, segmentation, decoders/builders, fixtures + unit tests. | `swift test` green on CI. |
| 2. BLE link + session | 3–5 days | `BmapBLE` central/link, request broker, reconnect/idle, `bose-probe` CLI, virtual headphone tests. | Read battery/mode from real device through our link; reconnect tests pass. |
| 3. MVP UI | 4–6 days | Menu-bar app, header, battery, Quiet/Aware/Immersion with pending/confirm/error, launch at login, bundle script, TCC onboarding. | Usable `.app` switches modes reliably; fresh-install test passes. |
| 4. Immersive + EQ | 4–6 days | Gen 1 `5.15` and guarded Gen 2 `31.10`; 3-band EQ + presets + reset; safety tests; CLI/URL scheme. | Still/Motion works on test hardware; ANC stays on; guard tests pass. |
| 5. Audio sources + Mac audio | 5–8 days | `4.4/4.5/5.1/4.9`, route/connect/disconnect/fallback, pairing, fast+metadata reads, CoreAudio recovery, earbuds battery; thorough hardware matrix. | Active/connected/remembered list accurate; switching and pairing confirmed; no unsafe disconnects. |
| 6. Polish + release | 2–4 days | Shortcuts/CLI, docs, screenshots, changelog, Homebrew cask, signing/notarization (if available), issue templates, v0.1/1.0 tag. | Public release + install instructions tested on a clean Mac. |

Total: roughly **4–6 weeks full-time** or **8–10 weeks part-time**, with buffer for firmware
quirks and hardware testing. The MVP (phases 0–3) should be achievable in about **2–2.5 weeks
full-time**. If reusing `egno/cans` UI and swapping in a BLE transport, phase 3 may shrink but
the integration/UI regression risk grows; if reusing `NightMachinery/bosectl` core+LE, phase 1–2
shrinks significantly.

---

## 7. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Firmware differences (`4.12` unsupported, `31.1` auth, `31.10` semantics) | Features fail or misbehave on some units | Runtime capability probing per device/firmware; profile table; graceful unsupported states; fallback paths; testers with each model. |
| Immersive write `31.10` leaves preset detached / ANC off | Bad user experience, safety concern | Only write via guarded controller; require Immersion active, no autoCNC, preserve sibling bytes, verify echo/read-back; expose as experimental if any doubt; prefer `5.15` on Gen 1 and custom-mode record edits where possible. |
| BLE characteristic / encryption issues; TCC prompts after rebuilds | Connection failures, permission confusion | Prefer secure char with explicit error if absent/unusable; stable bundle ID and local signing for dev builds; onboarding UI for Bluetooth permission; cached peripheral retrieval; document reset steps. |
| CoreBluetooth state caching / stale peripherals | Ghost connections, stuck "Connecting" | Fresh central/session on retry, cancel stale peripheral before reconnect, one retry, timeout every phase, drain stale notifications. |
| Classic RFCOMM/phone holds control channel | Older tools fail | Our BLE-first approach avoids this; optional RFCOMM fallback only as secondary. |
| MediaRemote private API / now-playing integration | Broken on macOS updates, App Store/notarization friction | Keep out of v1; optional ScriptingBridge/AppleScript for Music/Spotify or user-supplied metadata; no system-Perl hack. |
| Scope creep (custom modes, all Bose models, firmware, audio routing) | Never ships | Freeze v1 scope to ANCBuddy's local feature set; track extras in roadmap; model profiles for new devices via contributions. |
| Legal / trademark / licence | Takedown or community trust damage | Clean-room code; no ANCBuddy assets/copy/backend; own name/icon; non-affiliation disclaimer; preserve MIT notices for reused code; do not bypass Bose auth or ANCBuddy licensing; document provenance of protocol notes/fixtures. |
| Maintenance / bus factor | Protocol rot as macOS/Bose firmware changes | Pure core + simulator + fixtures + CI; clear docs; modular profiles; small release cadence; accept hardware reports. |

---

## 8. Legal and ethical guardrails

- ANCBuddy is proprietary (© Deniz Aytac) and its site explicitly says it is closed-source. Do
  not redistribute its binary, decompiled code, strings, icons, screenshots, website copy,
  backend endpoints/keys, or licence/trial logic. Use it only as a behavioural/protocol reference.
- Do not circumvent ANCBuddy's trial/licence checks, Lemon Squeezy validation, or Bose's
  authentication; our app will not need either.
- Reverse engineering for interoperability is a common and generally accepted practice, but
  rules vary by jurisdiction and may be constrained by EULAs or anti-circumvention law. If this
  will be a public project, keep a clean-room record: design from public protocol docs and your
  own hardware observations, avoid copying binary code, and consider legal advice if
  distributing in a commercial context.
- Use an original project name/icon and include: "Not affiliated with, endorsed by, or sponsored
  by Bose Corporation. Bose, QuietComfort, QC Ultra and related marks are trademarks of Bose
  Corporation, used only to describe compatibility." Likewise do not imply endorsement by ANCBuddy.
- Existing open-source code (bosectl, bozo, cans, bose-switcher, etc.) is MIT-licensed. Reusing
  or adapting it requires keeping copyright/licence notices and attributing the projects in the
  README/NOTICE. Protocol facts themselves are not copyrightable, but documents/README text and
  code are; do not copy prose or code verbatim without permission.
- Fixtures/captures must be sanitized (no real MAC addresses, serial numbers, device names,
  account info). Publish only your own captures or those with explicit permission.
- Privacy: no analytics/telemetry by default. If a future optional cloud EQ feature exists, make
  it opt-in, clearly disclosed, and independent of ANCBuddy's relay.

---

## 9. Decisions needed before starting

1. **Base code**: start from `NightMachinery/bosectl`'s Swift BMAP/LE package and write a new UI
   (recommended for clean architecture + BLE), or fork `egno/cans` and add BLE + audio-source
   features (faster UI, more integration work). Alternatively green-field using both as reference.
2. **Target hardware**: which QC models/firmwares do you own for testing? At minimum Gen 1 or
   Gen 2 + Earbuds 2 ideally. This determines how much of phase 4–5 can be verified immediately.
3. **Minimum macOS**: 14+ (recommended) vs 13 vs 12. Affects `MenuBarExtra`, `SMAppService`,
   glass APIs.
4. **AI Auto-EQ**: drop entirely (recommended for v1), replace with manual EQ presets, or build
   a local/BYO-key track-aware feature later. Never point at ANCBuddy's relay.
5. **Distribution/signing**: GitHub ad-hoc builds only, Homebrew Cask, or paid Developer ID +
   notarization + Sparkle updates.
6. **Project name + licence**: confirm MIT and a name that does not use "ANCBuddy" or imply Bose
   affiliation.
7. **Scope of audio-source features**: full parity (switching, pairing, Mac output recovery) vs
   panel-only listing first.

## 10. Suggested first steps (next session)

1. Pick a base and scaffold a new repo/package with `BmapCore` + tests; copy no ANCBuddy code.
2. Implement read-only LE probe (`FEBE` → secure char → notify → `2.2` GET, `31.3` GET,
   `0.3` GET) and confirm against physical headphones.
3. Add `31.3` START mode switching behind a CLI, then build the menu-bar MVP.
4. In parallel, write `docs/BMAP.md` with a source/verification column for each operation and
   the safety rules for `31.10`.
5. Only after MVP works: Immersive, EQ, sources/pairing, Mac audio recovery, then polish/release.

---

## Appendix A: useful references

- ANCBuddy product/site: <https://ancbuddy.com/> · changelog: <https://ancbuddy.com/changelog.html> · trust: <https://ancbuddy.com/trust.html>
- Public release repo: <https://github.com/denizaytac/ancbuddy-site>
- `NightMachinery/bosectl` (Swift, MIT): <https://github.com/NightMachinery/bosectl> (protocol doc: `docs/protocol.org`)
- `egno/cans` (Swift, MIT): <https://github.com/egno/cans>
- `sdevgill/bose-switcher` (Swift, MIT): <https://github.com/sdevgill/bose-switcher>
- `aaronsb/bosectl` (MIT): <https://github.com/aaronsb/bosectl> (`NOTES.md`)
- `NerdySouth/bozo` (Rust, MIT): <https://github.com/NerdySouth/bozo> (`docs/BMAP.md`)
- `JimmyCalhoun/ANChor` (Swift, MIT): <https://github.com/JimmyCalhoun/ANChor>
- `MadEyez/quietrebellion` (MIT fork): <https://github.com/MadEyez/quietrebellion>
- `docentYT/Bose-QuietComfort-Ultra-Protocol`: <https://github.com/docentYT/Bose-QuietComfort-Ultra-Protocol>

## Appendix B: evidence map for ANCBuddy binary claims

| Claim | How observed |
|---|---|
| Uses CoreBluetooth BLE service FEBE | `CoreBluetooth` linked; UUID string `0000febe-…`; symbols `centralManager`, `CBPeripheralDelegate` methods; string `[BLE] scanning for BMAP service` |
| Characteristic UUIDs | Strings `d417c028-9818-4354-99d1-2ac09d074591`, `c65b8f2f-aee2-4c89-b758-bc4892d6f2d8` |
| Modes via 31.3 START | `setMode` disassembly calls `makeBmap` with fblock `0x1f`, function `3`, op `5`, payload `[mode, 0]`; string `00 1F 0A 01 00` for 31.10 GET |
| Immersive Gen 1 via 5.15 | Strings `GET packet does not match 00 05 0F 01 00`, `Gen-1 GET packet does not match 00 05 0F 01 00`, symbol `ImmersiveAudioProtocolPath` |
| Immersive Gen 2 via 31.10 | Strings `Immersive Audio GET [31.10]`, `GET packet does not match 00 1F 0A 01 00`, symbol `AudioModesSettings` |
| Audio source operations | Strings `Pairing Mode [04.08]`, `Connect Source [04.01]`, `Disconnect Source [04.02]`, `Route Source [04.12]`, `Source Confirmation [05.01]`, `Audio Sources Metadata [04.05]`, `Audio Sources Metadata [04.14]` |
| CoreAudio recovery | `CoreAudio` linked; symbol `MacAudioOutputMonitor`; strings "Bose audio found. Switching macOS output", "Bose controls are connected, but its Mac audio output did not appear." |
| Now Playing helper | `Resources/adapter.pl`, `ANCNowPlayingAdapter.framework`, strings `[NowPlaying] Starting MediaRemote adapter (perl host)` |
| Licensing / trial | Symbols `LicenseManager`, `LicenseStatus`, `LicenseError`; strings with Lemon Squeezy API URL, trial/clock strings, 3-Mac limit |
| Sparkle | `Info.plist` SUFeedURL/SUPublicEDKey, framework |
| Debug self-tests | Strings listed in §2.4 and §3.4 |

---

## 11. Competitive differentiation vs. `egno/cans` and ANCBuddy

`egno/cans` is already broad (custom modes, EQ presets, multiple pairs, call mode, scripting via
CLI/URL, on-device UI) but it is **RFCOMM-only**, has **no native App Intents / widgets /
global hotkeys**, **no per-app context rules** beyond microphone-triggered call mode, and
**no track-aware EQ**. ANCBuddy is narrower on settings but owns the **BLE coexistence** story,
**Audio Sources panel**, **Mac audio recovery**, and **cloud AI Auto-EQ**.

The strongest way to compete with ANCBuddy is therefore not to clone its panel. It is to make
the app **automate the decisions instead of asking the user to click**:

### 11.1 Flagship: Rules / Context Profiles ("set it once, never open the panel")

A local rules engine that changes listening mode, Immersive setting and EQ based on context:

- Meeting/call detected (microphone in use by Zoom/Teams/Meet/FaceTime, debounced like Cans's
  `CallDetector`) → Aware (or a "Calls" profile), restore previous mode afterwards.
- Music app frontmost/playing → Quiet + "Bass" EQ preset; Podcasts → custom "Voice" mode/EQ.
- Focus filter (Work → Quiet, Sleep → Aware/Quiet) where macOS APIs expose Focus status.
- Headphones connect or Mac audio output switches to Bose → apply a default profile.
- Manual changes always win and cancel a rule's pending restore.
- Rules editor: triggers, conditions (app, mic, Focus, frontmost, audio output), actions
  (mode, Immersive, EQ preset, volume), priority, enable per rule, dry-run/log.

Why it matters: ANCBuddy's pitch is "keep everyday controls off your phone"; rules go further —
"never touch the panel." Cans only automates one case (mic → chosen mode → restore), and
ANCBuddy has no automation at all.

### 11.2 Private local Smart EQ (counter to ANCBuddy's cloud AI Auto-EQ)

- Read now-playing metadata from the headphones themselves over BMAP `5.6` (Cans already reads
  title/genre/track number this way), optionally supplemented by AppleScript/ScriptingBridge for
  Music/Spotify. No private MediaRemote framework, no Perl host, no artist/title sent to a relay.
- Pick or interpolate a 3-band EQ profile locally via user-defined mappings (genre/artist/app/
  playlist → preset), a small local heuristic, or an optional user-supplied API key. Cache
  locally, expose presets, and restore standard EQ when disabled.
- Sell it as "Smart EQ, offline and private" versus ANCBuddy's server-side relay. This directly
  neutralizes ANCBuddy's headline AI feature while avoiding its privacy, network and cost
  weaknesses.

### 11.3 Baseline that must ship to compete with ANCBuddy

- **BLE-first transport with RFCOMM fallback** (`FEBE`, secure characteristic first). Cans lacks
  BLE; ANCBuddy has BLE but not a Classic fallback. BLE lets the Mac coexist with the Bose phone
  app and avoids waking/rerouting the Mac audio link just to read state.
- **Audio Sources panel + pairing + Mac audio recovery** (ANCBuddy 2.2's strongest feature):
  active/connected/remembered sources, switch with `4.12`/`4.1`/`4.2` fallback, start/cancel
  pairing `4.8`, and CoreAudio default-output recovery. This closes ANCBuddy's remaining gap vs
  Cans and should be in v0.3.

### 11.4 Native macOS automation surface (neither app has this)

- Native **App Intents / Shortcuts actions**: Set Mode, Cycle Mode, Set EQ Preset, Set Immersive,
  Get Battery, Run Rule.
- **WidgetKit** widget (battery + mode), **Control Center** control (macOS version permitting),
  **global hotkeys**, and **menu bar right-click quick actions**.
- URL scheme + CLI + Raycast/Alfred/Stream Deck recipes. Cans offers CLI/URL only and notes it
  has no native App Intents; ANCBuddy has no scripting surface at all.

### 11.5 Suggested headline positioning

> "The open-source Bose QC Ultra controller for Mac that runs on BLE, works alongside the Bose
> app, and switches modes automatically for meetings, music and Focus — with private, on-device
> Smart EQ."

MVP cut that already differentiates: BLE connection + modes/battery + Rules (call → Aware, music
→ Quiet + EQ) + native Shortcuts actions. Add the Audio Sources panel and custom modes after
that.
