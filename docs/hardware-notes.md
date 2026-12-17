# Hardware notes

Sanitized read-only probe results. Device names, MAC addresses, and serial numbers are
never recorded here.

## 2026-12-16 — QuietComfort Ultra Headphones (Gen 1), product ID 0x4066

- **Date:** 2026-12-16
- **Device:** QuietComfort Ultra Headphones (Gen 1); BMAP `0.3` product ID `0x4066`
  (`16486`), variant `0x01`
- **Firmware:** `1.6.7+g6ebabd2` (BMAP `0.5`, payload length 14 bytes)
- **Mac / macOS:** `Mac18,5`, macOS 27.0 (build 26A425), Swift 6.4, Xcode Command Line Tools
- **Probe:** `./.build/debug/quietcontrol-probe --timeout 10 --trace`
- **Service / characteristic:** FEBE `0000FEBE-0000-1000-8000-00805F9B34FB`; secure
  `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8` selected in `auto` mode, notifications enabled
  and confirmed. Both secure and unsecure characteristics were discovered; the unsecure
  fallback was not used.
- **Discovery path observed:**
  - First successful run: broad scan matched Bose manufacturer data (company `0x009E`).
  - Later runs: scan matched the FEBE service advertisement.
- **Timings (third run, trace timestamps):**
  - Bluetooth powered on: 52 ms
  - Peripheral found (FEBE service scan): 2773 ms
  - Connected: 3738 ms
  - Service discovered: 3882 ms
  - Notifications confirmed on secure characteristic: 3941 ms
  - Each GET response: ~60 ms (`0.3` at 4001 ms, `0.5` at 4061 ms, `2.2` at 4121 ms,
    `31.3` at 4181 ms)
  - Total process wall time: 4.75 s (an earlier successful run completed in 1.62 s; scan
    time varies)
- **Raw request/response pairs (sanitized):**
  - `0.3` GET: packet `00 03 01 00`; write segment `00 00 03 01 00`;
    notification `00 00 03 03 03 40 66 01`; response payload `40 66 01`
    -> product ID `0x4066`, variant `0x01`.
  - `0.5` GET: packet `00 05 01 00`; write segment `00 00 05 01 00`;
    notification `00 00 05 03 0E 31 2E 36 2E 37 2B 67 36 65 62 61 62 64 32`;
    payload ASCII `1.6.7+g6ebabd2`.
  - `2.2` GET: packet `02 02 01 00`; write segment `00 02 02 01 00`;
    notification `00 02 02 03 04 3C FF FF 00`; response payload `3C FF FF 00`
    -> 60%, remaining minutes `0xFFFF` (unknown), component 0 (primary).
  - `31.3` GET: packet `1F 03 01 00`; write segment `00 1F 03 01 00`;
    notification `00 1F 03 03 01 00`; response payload `00`
    -> mode 0 (`Quiet`).
- **Quirks / observations:**
  - The first invocation with `--timeout 5` failed with "Bluetooth state did not become
    available within 5.0s"; a retry with `--timeout 10` succeeded and later invocations
    were quick. Keep a generous timeout for the first run after granting Bluetooth
    permission.
  - Battery remaining-time field was `0xFFFF` (unknown) while percentage was reported.
  - Firmware string includes the build suffix `+g6ebabd2`.
  - All four responses fit in one BLE segment on this firmware; multi-segment
    reassembly is covered by unit tests with a fake transport.
  - Four sequential GETs in one session worked; stale/unsolicited notifications are
    drained before each request and unrelated packets are ignored.
- **Concurrent Classic + BLE test (same Mac, later on 2026-12-16):**
  - With the headphones actively connected to this Mac over Bluetooth Classic
    (`system_profiler SPBluetoothDataType` lists the device under connected devices,
    vendor `0x009E`, product `0x4066`, firmware `1.6.7`),
    `quietcontrol-probe --timeout 15 --trace` exited `0`.
  - FEBE discovered at 717 ms, connected at 1698 ms, secure notifications confirmed at
    1900 ms; all four GETs succeeded in sequence (about 60–90 ms each) with the same
    decoded values (product ID `0x4066`, firmware `1.6.7+g6ebabd2`, battery 60%,
    mode `0x00` Quiet). The Classic connection remained active when the probe finished.
- **Not exercised / deferred:**
  - Bose phone app / RFCOMM holder active on **another** host: the primary setup is a
    Classic connection to the Mac (verified above), and no phone/Bose-app setup was
    available. Documented as not tested and not blocking M0. Both Classic-attached and
    other-host scenarios are intended to be supported; optional RFCOMM fallback is
    tracked separately (QC-24 / issue #24).
  - Explicit `--characteristic unsecure` path (auto selected secure).
  - `31.3` returning `0xFF` live-modified mode (device reported Quiet, `0x00`).

## 2026-12-17 — App + BmapBLE/session/header hardware smoke (#6, #8, #11)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant `0x01`,
  firmware `1.6.7+g6ebabd2` (same device/firmware as 2026-12-16).
- **Probe via `BmapBLELink` (#6):** `quietcontrol-probe --timeout 15 --trace` exited 0;
  FEBE service scan found the peripheral in ~1.0 s, connected, selected secure
  `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8`, confirmed notifications before the first
  request, and read `0.3` product ID `0x4066`/variant `0x01`, `0.5` firmware
  `1.6.7+g6ebabd2`, `2.2` battery 60% (primary, remaining time unknown), and `31.3`
  mode `0x00` (Quiet). Repeated runs also succeeded with a 10 s timeout.
- **App bundle smoke (#8, #11):** Launched `build/QuietControl.app`, allowed the macOS
  Bluetooth prompt, and opened the menu-bar panel. The session reached `ready` in
  ~1.6 s (secure characteristic, service-scan discovery, RSSI ~-55 dBm).
  - Header displayed the headphones' custom advertised name, model subtitle
    `QuietComfort Ultra Headphones (Gen 1) · Firmware 1.6.7+g6ebabd2`, status
    `Connected`, and battery pill `60%` with a last-updated timestamp.
  - Menu-bar item showed the template headphones glyph + `60%`; its accessibility
    title was `Connected, battery 60%`.
  - Pressing **Refresh** issued a fresh `2.2` read and updated the timestamp from
    11:04 to 11:05 while keeping `60%`.
  - First connect attempt while the Bluetooth TCC prompt was unanswered timed out
    gracefully after 10 s and entered `reconnecting(attempt: 1)` with the panel
    showing `Battery unavailable` and Cancel; no crash or hang.
  - Powering the headphones off produced `link closed unexpectedly` →
    `reconnecting(attempt: 1)` → `ready` again ~2.4 s later once they were back,
    with the header battery refreshed. During the reconnect window the header showed
    the stale-state copy (`Battery unavailable`, last known 60% at 11:06 AM).
- **Quit path:** Pressing footer **Quit** while connected initially exposed an AppKit
  `terminateLater` deadlock (main actor blocked in `NSApp.terminate` while the reply
  was scheduled on the main actor). Fixed in `0604a4b`; retested from `Connected`:
  the process exited cleanly with logs `shutdown requested` → `state -> idle` →
  `session shut down`, and the probe connected successfully immediately afterward.
- **Not exercised:** Bluetooth-off/denied-app live toggle (covered by unit tests and
  the TCC-pending timeout above), low-battery visual styling on hardware, earbuds
  multi-component UI, physical battery-change push arrival, and RFCOMM fallback.

## 2026-12-17 — Listening-mode GUI smoke (#12)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, firmware
  `1.6.7+g6ebabd2`; battery 50% during this run.
- **Initial read:** panel connected and Listening Mode showed Quiet selected
  (checkmark), Aware and Immersion unselected; probe confirmed mode `0x00`.
- **Switching:** clicked Aware, Immersion, then Quiet from the panel. After each
  click the accessibility tree reported exactly the clicked row selected; a
  read-only probe immediately afterward confirmed the headphone mode changed to
  `0x01` (Aware), `0x02` (Immersion), then `0x00` (Quiet).
- **Layout fix:** the 60 pt scroll viewport in the old 220 pt MenuBarExtra window
  hid the Listening Mode section; `PanelView` now uses a fixed 340×500 panel with
  a 340 pt scroll area so the header, Listening Mode rows, and footer are visible
  together. Retested after the fix.
- **Not exercised on hardware:** device `0xFF` live-modified state, Cinema/custom
  modes, forced ERROR/unconfirmed rollback, pending spinner timing, and rapid
  double-tap (all covered by VirtualHeadphone/unit tests).

## 2026-12-17 — Launch at Login, URL/CLI, panel, and About GUI smoke (#13)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, firmware
  `1.6.7+g6ebabd2`; battery 50%.
- **Panel/About:** `build/QuietControl.app` launched with its AppKit status item
  (template headphones + fresh `50%` battery text). Clicking the item opened the
  NSPopover; header, Connected onboarding, Listening Mode rows, and the footer
  (real Launch at Login toggle/state, GitHub, version, About, Quit) were visible
  together in the 340×500 panel. The About sheet opened inside the popover with the
  disclaimer, MIT notice, repository/documentation links, and the new
  Acknowledgements link (`about.acknowledgementsButton`); Close dismissed it.
- **URL scheme / CLI:** With the panel closed and the app running,
  `quietcontrol mode aware` (bundled CLI) and `open quietcontrol://mode/IMMERSION`
  switched the headphones through the confirmed path; probes immediately afterward
  reported `0x01` Aware and `0x02` Immersion, and `quietcontrol://status` opened the
  panel showing the matching confirmed row. `quietcontrol://bogus` was ignored
  without crashing (mode unchanged). `quietcontrol mode cinema` and invalid `url`
  input printed errors and exited 2 without changing mode. Quitting the app and
  running `open quietcontrol://mode/aware` launched the app by URL, switched
  Quiet (`0x00`) → Aware (`0x01`) with no panel open, and a subsequent
  `quietcontrol://status` opened the panel with Aware selected. `quietcontrol show`
  opened the closed panel. Announce (`?announce=1`) was not exercised live.
- **Bundle CLI path fix:** the first bundle assembly placed `quietcontrol` and
  `QuietControl` in `Contents/MacOS`; on case-insensitive APFS the CLI overwrote
  the app executable (running the app printed CLI usage). Fixed by installing the
  CLI at `Contents/Helpers/quietcontrol` with an explicit app-vs-CLI inequality
  check in `scripts/bundle.sh`; CI and README updated and live smoke re-run against
  the rebuilt bundle.
- **Launch at Login (real `SMAppService`):** tested with a copy of the ad-hoc
  bundle in `/Applications` (removed afterward). Fresh status on macOS 27 was
  `.notFound`; after treating that as the normal pre-registration baseline, the
  footer showed Off with the toggle usable and an Open Login Items Settings
  button. Toggling on registered successfully (`SMAppService` status `.enabled`),
  the footer showed On, and it remained On after quitting and relaunching the app
  from `/Applications`. Toggling off unregistered successfully (`.notRegistered`,
  footer Off). `.requiresApproval`, the Open Login Items Settings action, and
  logout/reboot auto-launch were not exercised live (covered by unit tests for
  state mapping/error handling; `SMAppService` contract for login launch).

## 2026-12-17 — Immersive Audio Gen 1 `5.15` GUI smoke (#14)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant `0x01`,
  firmware `1.6.7+g6ebabd2`, battery 50%.
- **Read-only probes:** `5.15` GET returned a single spatial byte; `31.10` GET returned
  `FuncNotSupported` on Gen 1 (expected). `31.3` GET/pushes and the write used the
  existing BLE/session path. (`31.6` mode-config GETs timed out on this firmware, so
  the `ModeConfig` ANC byte was not independently readable.)
- **Immersion default:** Switching the panel from Aware to Immersion sent `31.3` START
  `[2, 0]`; the headphones reported mode `0x02` Immersion and `5.15` spatial `2`
  (Motion). The panel showed the Immersive Audio Still | Motion control with Motion
  confirmed and Still unselected.
- **Still write:** Clicking Still sent one validated `5.15` SETGET
  `[05 0F 02 01 01]`. Read-back `5.15` returned `1` (Still). On this firmware the
  write also detached the saved Immersion preset: `31.3` became `0xFF`
  (live-modified). The panel resolved it read-only as “Modified — Immersive (Still)”,
  with Still confirmed, no Quiet/Aware/Immersion preset checkmark, and no error.
  `ImmersiveAudioController` was adjusted to accept this observed Gen 1 transition
  only after the Still/Motion read-back is verified; Gen 2 remains strict (`31.3`
  must remain `2`).
- **Motion write:** Clicking Motion from the `0xFF` modified Immersion state sent one
  `5.15` SETGET `[05 0F 02 01 02]`; read-back was `2` (Motion) and `31.3` returned to
  `0x02` Immersion. The panel showed Immersion selected and Motion confirmed.
- **Mode change away:** Selecting Quiet sent `31.3` START `[0, 0]`; `31.3` and `5.15`
  reported `0x00` and spatial `0` (Off), and the Immersive Audio control was hidden;
  no `5.15` SETGET was sent.
- **ANC / safety notes:** On Gen 1 only `5.15` spatial is writable; `31.3` stayed an
  effective Immersion (preset `0x02` or `0xFF` resolved via read-only `5.15` to
  modified Immersion), and no sibling/ANC fields are carried by `5.15`. A physical
  ANC/audio measurement and an independent `ModeConfig` ANC read were not possible on
  this firmware; only the mode/spatial readback and write sequence were verified.
- **UI layout:** With the Immersive Audio banner/control visible, the previous 340×500
  panel clipped the control below the scroll fold; panel and popover height were
  increased to 620 so header, Listening Mode rows, merged modified banner,
  Still | Motion control, and footer are visible together.
- **Not exercised live:** Gen 2/Earbuds 2 guarded `31.10` writes (no Gen 2 hardware;
  default-gated off, covered by VirtualHeadphone tests including autoCNC refusal,
  sibling mutation, echo/read-back mismatch, mode-detach rejection), Gen 1 error/rollback
  paths on hardware, and `0xFF` + Off/unknown resolution.

## 2026-12-17 — Manual 3-band EQ Gen 1 GUI smoke (#15)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant `0x01`,
  firmware `1.6.7+g6ebabd2`. `1.7` GET returned `[min, max, current, band] × 3` with
  signed `-10...10` and initial values Bass 0 / Mid 0 / Treble 0 (Flat). Panel read
  matched the independent probe, showed Flat selected, and no preset was written on
  connect.
- **SETGET reply shape (fix):** On this firmware `1.7` SETGET responds with the updated
  12-byte EQ profile (`[F6 0A 04 00 F6 0A 00 01 F6 0A 00 02]` for Bass +4), not the
  two-byte `[value, band]` echo assumed in the first implementation. Applying Bass+
  initially changed Bass to +4 on the headphones but the controller reported
  “headphones did not echo the change” after the first band. `BmapLink` now supports
  `.setGetStatus` (returns the matching STATUS payload for caller validation, while
  ERROR still fails) and `EQController` accepts either the exact two-byte echo or the
  updated 12-byte profile only when it confirms the target and unchanged siblings, then
  still performs the independent read-back check. Reported error state truthfully kept
  the reconciled hardware values (Bass +4, Mid 0, Treble 0) instead of the unconfirmed
  preset.
- **Preset apply:** With the fix, applying Bass+ sent sequential SETGETs and confirmed
  Bass +4 / Mid +1 / Treble +2 by `1.7` read-back and independent probe; the panel showed
  Bass+ selected with signed values `+4 / +1 / +2`.
- **Individual band + negative value:** Dragging the Bass slider and releasing sent one
  SETGET for the target band; independent probe read Bass −3 (`0xFD`), Mid +1, Treble
  +2. The panel showed confirmed `−3` and no built-in preset selected.
- **Reset Flat:** Clicking Reset Flat confirmed Bass/Mid/Treble `0 / 0 / 0` on read-back
  and probe, and Flat selected.
- **Custom presets + relaunch:** Applied Bright (`0 / +1 / +4`), saved it as a custom
  preset from confirmed values; JSON was written under
  `Application Support/QuietControl/custom-eq-presets.json` and the custom pill appeared.
  After quitting and relaunching, the panel read Bass 0 / Mid +1 / Treble +4 with Bright
  selected and the custom preset still listed. A second unique custom preset (Deep
  Bass, +6/0/0, written with one slider drag) was reset then re-applied through its
  custom pill, confirmed by read-back/probe `+6/0/0` and selected as the active preset.
  Deleting both custom presets updated the list and store; the test presets were removed
  and the headphones were reset to Flat (verified `0/0/0`) before quitting.
- **Not exercised live:** write failure/rollback on hardware (reconciliation, retry,
  cancel, ignored-write/unconfirmed and unsupported paths covered by VirtualHeadphone
  tests), device-reported range narrower than −10…+10, and an audible listening check
  (read-back and independent `1.7` probes were used instead).

## 2026-12-17 — Audio Sources read model Gen 1 probe/smoke (#16)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant `0x01`,
  firmware `1.6.7+g6ebabd2` (sanitized; real host addresses/names omitted).
- **`5.1` active source (GET):** responded in ~43 ms with a 9-byte STATUS
  `[mask_hi, mask_lo, type, addr×6]` where type `1` decoded as Bluetooth with one
  complete active address and `activeReported == true`. The panel displayed
  “Playing on <address>” for the active source.
- **`4.9` local address (GET):** responded in ~48 ms with a 6-byte STATUS address;
  decoded by `LocalAddress` for This-Mac matching. With no remembered host list on this
  firmware no row could show the This-Mac badge live.
- **`4.4` remembered host list (GET):** timed out with no incoming packet (same with
  empty payload and `[00]` probe, 8 s timeout). The panel painted the rest of the
  section and showed “Couldn't load remembered sources.” as a partial failure; no hosts
  were guessed or synthesized.
- **`4.5` host metadata (GET `addr×6` for the active address):** timed out with no
  incoming packet (8 s timeout). Because `4.4` returned no hosts, the sequential
  metadata pass, per-host loading/loaded transitions, and This-Mac badge could not be
  observed on this firmware; they are covered by VirtualHeadphone tests
  (fast/metadata ordering, shuffled lists, multiple/aux/none `5.1`, cancellation,
  partial failures, malformed payloads).
- **`4.14` read-only probe (informational only):** GET with empty payload returned a
  1-byte STATUS `[00]` in ~60 ms. Semantics are unknown and not decoded or used by the
  app/session/reader.
- **Read-only verification:** independent read-only probe traced outgoing GET packets
  only (`4.4`, `5.1`, `4.5`, `4.9`, `4.14`) and the session/reader tests assert no
  SET/SETGET/START/route/connect/disconnect writes. Panel Refresh disabled the button
  while in flight, re-ran the fast pass, updated the timestamp, and kept the active
  source/partial host-list error; disconnecting/reconnecting behavior and metadata
  cancellation were not live-exercised beyond the refresh flow.

## 2026-12-17 — Audio Sources switching Gen 1 smoke + 4.12 probe (#17)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant `0x01`,
  firmware `1.6.7+g6ebabd2`.
- **Panel state with Gen 1 fast-pass limitation:** `4.4`/`4.5` still timed out, so no
  remembered-host rows or Switch/Connect actions were rendered. The Audio Sources
  section painted cleanly inside the 340×620 panel with the active-source summary
  (“Playing on <address>” from `5.1`), the partial-error row “Couldn't load remembered
  sources.”, and Refresh; no remembered devices were guessed and no START commands
  were sent by the UI.
- **Controlled `4.12` capability probe (explicit user consent):** After a fresh `5.1`
  GET confirmed one active Bluetooth source, sent one `4.12` START
  `[82 <active addr×6>]` (7-byte payload). The headphones replied in ~59 ms with
  `ERROR [04]` (`FuncNotSupported`). A follow-up `5.1` GET showed the same active
  address and source type unchanged. This matches the community note that some QC
  Ultra firmware rejects `4.12`; the switcher marks routing unsupported for the
  connection generation and never retries `4.12` until reconnect.
- **Not live-exercised:** Because `4.4`/`4.5` returned no remembered hosts on this
  firmware there was no UI switch target, so the `4.12` RESULT/STATUS success path,
  `4.1` connect polling, explicit-consent `4.2` disconnect fallback, two-host warning,
  Stop Waiting/cancellation, and post-failure reconciliation could not be exercised
  end-to-end on hardware. All of these transitions and wire-safety assertions (only
  read GETs plus validated START `4.12`/`4.1`/`4.2`, no silent disconnect, decline
  sends nothing) are covered by VirtualHeadphone/session/AppModel tests.

## 2026-12-17 — Pairing mode Gen 1 start/cancel smoke (#18)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant `0x01`,
  firmware `1.6.7+g6ebabd2` (sanitized; no host addresses/names).
- **4.8 GET idle:** Before pairing, `4.8` GET returned STATUS `[00]` (idle).
- **Start pairing:** Clicking “Pair New Device” sent `4.8` START `[01]`; a wire
  probe confirmed `4.8` GET returned STATUS `[01]` (pairing). The panel showed the
  Waiting for New Device card with instructions, spinner, disabled Pair button and
  enabled Cancel Pairing.
- **Transient disconnect during entry:** Entering pairing mode briefly dropped the
  app's BLE link; the panel reported “Headphones disconnected” (honest unavailable
  state, Retry disabled) rather than pretending pairing was active, then recovered
  once the link re-established and showed the pairing card again.
- **Cancel RESULT shape (fix):** Tracing a controlled start/cancel cycle showed Gen 1
  returns:
  - START `[01]` → PROCESSING then RESULT `[01 01]`; GET read-back `[01]` pairing.
  - START `[00]` while pairing → PROCESSING then RESULT `[00 07]` (vendor
    confirmation byte `7`, not `1`); GET read-back `[00]` idle.
  - START `[00]` while already idle returned RESULT `[00 01]`.
  The initial implementation rejected any confirmation byte other than `1`, so the UI
  showed “The headphones still report pairing mode active” after a real cancel even
  though the headphones were idle. `PairingController` now confirms non-zero vendor
  confirmation bytes other than `1` via bounded read-only `4.8` GET read-back before
  reporting success (byte `0`/mismatched phase/read-back failure still fail typed).
- **Retest after fix:** Started pairing from the panel again (Waiting for New Device
  shown after confirmation), then clicked Cancel Pairing: the panel showed “Stopping…”
  and returned to idle with Pair New Device enabled; independent probe confirmed
  `4.8` GET phase idle (`[00]`). No repeated STARTs were sent and no other registers
  were written by pairing.
- **Not live-exercised:** completing a pairing with a new device from the other
  device's Bluetooth settings, pairing while two hosts are linked (only the Mac
  connection was active during this smoke), unconfirmed/rejected/unsupported error
  paths on hardware, and post-pairing new-source discovery (Gen 1 `4.4`/`4.5` still
  timed out and `4.12` returned FuncNotSupported). These are covered by
  VirtualHeadphone/session/AppModel tests.

## 2026-12-17 — Mac audio output monitor/recovery CoreAudio smoke (#19)

- **Environment:** This Mac (Apple Silicon, macOS 27), CoreAudio HAL via
  `CoreAudioDeviceProvider`/`MacAudioMonitor`; sanitized output inventory omits
  unrelated device identifiers.
- **Enumeration (read-only):** Real CoreAudio output enumeration returned the
  expected output-capable devices, with default output “Mac mini Speakers”
  (`BuiltInSpeakerDevice`); monitor speakers, a display audio output, and a USB
  audio device were listed. No Bose Bluetooth output device was exposed by macOS
  during this smoke (Classic Bluetooth audio profile not present/active), so
  `boseCandidates` was empty and no non-Bose device was marked or auto-selected.
- **Missing-output UI:** The Audio Sources section showed “Mac audio: Mac mini
  Speakers”, “Mac audio unavailable”, the guidance to open Bluetooth Settings and
  connect the headphones for audio, Refresh, Retry, and the note that the active
  source wasn’t reported; Refresh/Retry re-ran read-only enumeration without
  changing the default output.
- **Default-output switching (temporary, explicit user consent):** Switching the
  default output from “Mac mini Speakers” to the DELL display output and then back
  succeeded via `MacAudioMonitor.setDefaultOutput` with read-back verification
  after each change; an independent CoreAudio probe confirmed the default was
  restored to “Mac mini Speakers”.
- **Open Bluetooth Settings:** Clicking the app’s Open Bluetooth Settings button
  opened System Settings directly to the Bluetooth pane (window title
  “Bluetooth”); System Settings was closed afterward.
- **Not live-exercised:** A present Bose Bluetooth output (no Bose output was
  exposed by macOS), UID `<BT-ADDR>:output` matching against a real Bose device,
  the Use this Mac / automatic post-source-switch recovery path and its
  polling/cancel flows, and name-only fallback against a real renamed device.
  These are covered by MacAudio/AppModel VirtualHeadphone/fake-provider tests.

## 2026-12-17 — Earbuds battery/charging smoke (#20, headphones only)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant `0x01`,
  firmware `1.6.7+g6ebabd2`. No QC Ultra Earbuds 2 (`0x4062`) hardware was available.
- **`2.2` battery (GET, read-only):** returned a single 4-byte legacy/primary record
  (`[percent, FF, FF, component 0]`) with 50% known and minutes unknown; grouped
  `BatterySnapshot` selected aggregate 50% from the primary record.
- **`2.5` charging (GET, read-only):** returned STATUS `[00]`; decoded as cable not
  connected / “On battery”. No writes were sent by battery/charging paths.
- **UI / menu bar:** Headphones kept the unchanged single battery display — header
  `Battery 50%, updated …` (no component pills or charging indicator) and menu-bar
  “Connected, battery 50%”. Battery/charging refresh completed without staling the
  single pill.
- **Not live-verified:** QC Ultra Earbuds 2 right/left/case/combined grouped values,
  unknown `0xFF` rendering, component pill layout, and earbuds charging push/copy
  (no earbuds hardware); covered by fixtures/VirtualHeadphone/AppModel/presentation
  tests and remains hardware-verification pending.
- **Incidental Mac audio finding (for #19 follow-up):** with the Gen 1 headphones
  connected for Classic audio, macOS exposed a default output named with the user’s
  custom headphone name and UID `<headphone-Bluetooth-address>:output` (the UID address
  matched the headphones’ Classic Bluetooth address from system Bluetooth info, not
  this Mac controller address returned by BMAP `4.9`). Because the output was renamed
  away from Bose keywords, neither the Mac-address UID rule nor the conservative Bose
  name heuristic matched, so the app showed “Mac audio unavailable” while the real
  default output was the headphones. No wrong device was selected (safe false
  negative). Matching the headphone’s advertised name / headphone address is a
  follow-up improvement outside #20.

## 2026-12-17 — Rules engine GUI/hardware smoke (#21)

- **Device/environment:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`,
  firmware `1.6.7+g6ebabd2`; macOS 27. No live microphone/meeting context was
  triggered during this smoke.
- **Rules UI:** Footer “Rules” opened the Rules sheet (templates Meeting/Music/
  Podcasts/On connect, empty state, Focus-gated note, running-app picker entry,
  mode/EQ pickers, name/bundle-ID fields, validation errors, enable/restore
  toggles, test button, activity log, delete). A custom app-trigger rule
  (“ChromeRule”, trigger Chrome bundle ID `com.google.Chrome`, action Aware,
  restore enabled) saved to `Application Support/QuietControl/rules.json` in the
  documented schema and loaded back in a fresh app process after relaunch. Test
  rule was dry-run only and logged “no matching trigger in current context”
  without headphone writes.
- **Live frontmost-app trigger + restore:** Activating Chrome fired the rule:
  the panel’s confirmed Listening Mode changed Quiet → Aware, rule status
  became Active, and the activity log recorded “Frontmost app:
  com.google.Chrome” and “ChromeRule applied: Mode: Aware”. Activating OpenCode
  ended the trigger: the panel returned to confirmed Quiet, rule status became
  Inactive, and the activity log recorded “ChromeRule restored Mode”.
- **Manual override:** With the rule active on Chrome, manually selecting Quiet
  in the panel logged “Manual override: Mode” (and Immersive Audio) and confirmed
  Quiet. Switching away to OpenCode ended the rule without reverting to Aware —
  the manual choice remained Quiet and the rule reverted to Inactive.
- **Footer layout fix (from smoke):** Adding the Rules button to the existing
  footer row squeezed/clipped GitHub/version/Rules/About/Quit labels in the
  340pt panel and the clipped Quit button did not fire. `PanelView` footer now
  puts GitHub/version on one row and Rules/About/Quit on a second row; labels
  render cleanly and footer Quit exits the app.
- **Cleanup:** Deleted the test rule through the Rules UI (rules.json returned to
  an empty rules list) and quit the app; no rules remain in user storage.
- **Not live-exercised:** microphone/meeting trigger, debounce timing, Focus
  trigger (gated off by design), Bose audio-output/headphones-connect rule
  triggers, app running-app picker selection, and rule action failure/unsupported
  paths; these are covered by fake-clock/VirtualHeadphone/FakeSession tests.

## 2026-12-17 — Automation surface GUI/hotkey smoke (#22)

- **Environment:** QuietControl ad-hoc bundled app on macOS 27, Gen 1 headphones
  (`0x4066`, firmware `1.6.7+g6ebabd2`) connected for hotkey switching; CLT-only
  toolchain (no `appintentsmetadataprocessor`/Xcode).
- **Hotkeys UI:** Footer “Hotkeys” opened the Global Hotkeys sheet with the
  disabled-by-default toggle, defaults `⌥⌘1/2/3/0`, Record/Clear controls, status
  summary, and Application Support/QuietControl/hotkeys.json persistence. Enabling
  registered all four shortcuts (“All configured global hotkeys are registered”,
  each row “Registered”).
- **Live global hotkeys:** With another app frontmost, synthetic ⌥⌘2 switched the
  headphones’ confirmed mode Quiet → Aware; ⌥⌘1 restored Quiet; ⌥⌘0 (cycle) moved
  Quiet → Aware. App logs recorded “Hotkey aware/quiet/cycle: Listening mode set
  to …”. Disabling unregistered all shortcuts and wrote `isEnabled: false`;
  quitting removed the temporary hotkey file. (System Events `keystroke` did not
  deliver the combo reliably; raw CGEvent keycodes with Option+Command modifiers
  did, confirming the Carbon registrar/handler path.)
- **Footer layout:** The new Hotkeys button fit alongside Rules/About/Quit on the
  second footer row without clipping.
- **App Intents/Shortcuts:** Types compile and unit tests pass, but this CLT-only
  machine has no `appintentsmetadataprocessor`; `bundle.sh` reports that
  `Metadata.appintents` is not embedded and docs/APP_INTENTS.md documents the
  Xcode steps. Shortcuts action discovery/execution was NOT verified here.
- **Widget extension & snapshot fix (from smoke):** The widget extension builds,
  is embedded/signed at `Contents/PlugIns/QuietControlWidget.appex`, and passes
  plist/codesign checks; the live widget gallery/timeline was not installed or
  verified. Smoke found `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`
  returns a non-nil, nonexistent, unwritable Group Containers path for this
  unentitled ad-hoc build, causing every widget snapshot save to fail with EPERM.
  `FileWidgetSnapshotStore.defaultURL` now only uses the group container when it
  is an existing writable directory or can be created; otherwise it falls back
  to `Application Support/QuietControl/widget-snapshot.json` (unit test added).
  After the fix the app wrote a valid disconnected-state snapshot there; a
  connected snapshot re-check was not run after the fix because the headphones
  went to sleep (connected/mode/battery snapshot encoding is covered by
  Automation/AppModel tests). Temporary hotkey/snapshot files were removed after
  smoke; no rules remain.

## 2026-12-17 — Smart EQ / now-playing Gen 1 probe + GUI smoke (#23)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant
  `0x01`, firmware `1.6.7+g6ebabd2`; macOS 27.
- **BMAP `5.6` raw probe (read-only enumeration; no EQ/settings writes):**
  - `5.6` GET returned `ERROR [05]` (`OpNotSupported`).
  - `5.6` START with payload `[00]`, `[]`, or `[01]` each answered
    `PROCESSING` (~56–89 ms) and then, after ~1.5–2.5 s, `ERROR [06]`
    (`InvalidData`). No `STATUS` attribute records were emitted (no track
    metadata/AVRCP metadata available from the active source during the probe).
    The documented/simulated attribute layout `[attributeID, value bytes...]`
    therefore remains unverified on real hardware.
- **Reader/UI fix from probe:** Real PROCESSING-before-stream replies made the
  original `.statusStream` expectation fail as an unexpected response, and the
  terminal `InvalidData` surfaced as a retryable error row. `BmapLink` now
  tolerates interim `PROCESSING` while collecting a `.statusStream` (without
  counting it or resetting the quiet window), and `NowPlayingFailure` maps
  `5.6` `InvalidData` to a non-retryable `.unavailable`. Smart EQ shows
  “Now playing unavailable” with no error row and does not loop or write.
  Unit tests added for both.
- **GUI smoke:** Sound showed the Smart EQ subsection off by default. Enabling
  it briefly showed “Reading current track…” then “Now playing unavailable”;
  confirmed EQ read-back remained Flat `0 / 0 / 0` with no errors or EQ writes.
  Smart EQ Mappings sheet opened with subtitle/privacy note, Add Mapping / Add
  Suggested Rules, and the ordered suggested genre/title mappings; creating the
  suggested rules persisted `smart-eq.json`; disabling Smart EQ persisted
  `enabled: false` and the app quit cleanly. Temporary Smart EQ/hotkey state was
  removed after smoke.
- **Not live-exercised:** Track metadata decode against real AVRCP records,
  track-change debounce, mapped-preset EQ apply, no-match fallback write,
  manual-pause until next track, disable fallback restore, and rules-EQ
  precedence on hardware (no metadata was emitted by this firmware/source);
  covered by VirtualHeadphone/FakeSession/AppModel tests.

## 2026-12-17 — Classic RFCOMM fallback Gen 1 smoke (#24)

- **Device:** QuietComfort Ultra Headphones (Gen 1), product `0x4066`, variant
  `0x01`, firmware `1.6.7+g6ebabd2`; macOS 27. Paired Classic device exposed SDP
  serial-port service `0x1101` on channel 2 (device name/address redacted; BLE
  and Classic share the same Bose identity).
- **Fallback off (default):** Connection sheet opened at 430×480 from the footer
  **Connection** button showing **Allow Classic fallback (RFCOMM)** Off, trade-off
  and persistence copy, Active transport **Bluetooth LE (default)**, Last fallback
  failure None, and **Connect via Classic** disabled. Launch/panel-open connected
  over BLE with no Classic/RFCOMM attempt (`connection.json` absent, session logs
  showed only BLE connect attempts). Enabling the toggle persisted
  `connection.json` (`classicFallbackEnabled: true`, `schemaVersion: 1`) without
  making an RFCOMM attempt; active transport stayed BLE until reconnect.
- **Live bug found + fixed (RFCOMM open callback recursion):** The first explicit
  Classic connect opened the channel (~100–240 ms) but then failed with
  `BMAP request 0.3 timed out after 4.0 seconds`. A standalone `IOBluetooth`
  probe showed `rfcommChannelOpenComplete` fired hundreds of thousands of times
  when the callback called `rfcommChannel.setDelegate(self)`; IOBluetooth treats
  delegate reassignment on an open RFCOMM channel as a new open completion.
  Re-entrant calls hit the `!won` teardown branch and closed the channel.
  `IOBluetoothChannel` now leaves the delegate installed by
  `openRFCOMMChannelAsync` alone and only adopts the channel object; teardown
  paths still call `setDelegate(nil)`. A source-level regression test was added.
- **Explicit Classic connect after fix:** **Connect via Classic** attached over
  RFCOMM (`transport=rfcomm channel=2 discovery=pairedSPP source=sdp`), read
  product ID `0x4066` variant `0x01`, battery `2.2` GET `[28 FF FF 00]` → 40%
  (shown in header/menu bar), mode `31.3` GET `[00]` → Quiet, and the panel
  showed **Active transport: Classic Bluetooth (RFCOMM)** with header Connected.
  Selected **Aware** (UI updated/read-back confirmed) and restored **Quiet**;
  both writes/reads completed over RFCOMM. A raw `BmapRFCOMMCentral` + `BmapLink`
  probe also read product ID, battery, and mode directly over RFCOMM.
- **Held-channel / failure copy:** With a helper process holding RFCOMM channel 2
  on the same Mac, **Connect via Classic** from the app waited 6 s (open timeout)
  then failed terminally with header detail “Couldn't connect over Classic
  Bluetooth”, header “Classic fallback failed: Classic connection timed out:
  open RFCOMM (6s)”, diagnostics Last fallback failure “Classic connection timed
  out: open RFCOMM (6s)”, and **Connect via Classic** re-enabled for manual
  retry. Session logs showed exactly one explicit RFCOMM attempt and no
  automatic retry loop. Note: this local-holder case produced our open timeout
  rather than `kIOReturnError`/busy; the `kIOReturnError` → busy/refused mapping
  remains covered by unit tests and needs a cross-host (phone/Bose app) holder
  for live confirmation.
- **Persistence/BLE-first after reconnect:** Relaunching with fallback still
  enabled connected over BLE (`connect attempt ble -> rfcomm`, linked via BLE)
  and diagnostics showed Active transport **Bluetooth LE (default)**. Replacing
  `connection.json` with invalid JSON and relaunching recovered to defaults Off
  with visible store error “Saved connection settings were unreadable and
  defaults were loaded: …”, Active transport BLE, Connect via Classic disabled.
- **Cleanup / state:** Headphones restored to Quiet (battery 40%, EQ Flat
  untouched); temporary `connection.json`/`widget-snapshot.json` removed; app
  quit cleanly.
- **Not live-exercised:** Automatic fallback triggered by an actual BLE connect
  failure (selection/policy and fake-factory BLE-failure → RFCOMM tests cover
  this; forcing live BLE failure without disabling Bluetooth was not possible),
  cross-host phone/Bose-app-held channel busy/refused copy, and not-paired
  copy. Opening Classic/RFCOMM here did not require changing Mac audio output;
  Classic baseband/audio side effects on other setups remain as documented.
