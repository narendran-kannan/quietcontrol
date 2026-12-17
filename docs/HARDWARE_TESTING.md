# Hardware testing guide

Repeatable manual test matrix and checklist for QuietControl. Automated tests
(`swift test` / `VirtualHeadphone`) cover protocol logic and state machines, but
they do not replace testing on real headphones, macOS Bluetooth/CoreAudio, and
TCC permission behavior.

The sanitized history of live runs is the evidence log in
[`hardware-notes.md`](hardware-notes.md). Record new results there (or in a
hardware-report issue) with date, model, firmware, macOS version, transport and
sanitized observations. Never include real MAC addresses, serial numbers,
personal device names, UUIDs, host names, or track metadata.

## Current hardware coverage

Only **QuietComfort Ultra Headphones (Gen 1)**, product ID `0x4066`, variant
`0x01`, firmware `1.6.7+g6ebabd2`, has been tested on real hardware (macOS 27,
Apple Silicon). Gen 2 headphones (`0x4082`) and QC Ultra Earbuds 2 (`0x4062`)
are implemented from profiles/simulator/fixtures and are **hardware-unverified**.

| Test area | Gen 1 `0x4066` / `1.6.7+g6ebabd2` | Gen 2 `0x4082` / unknown | Earbuds 2 `0x4062` / unknown |
|---|---|---|---|
| Identity (`0.3`/`0.5`), battery (`2.2`), mode read (`31.3`) | Verified live (BLE + Classic RFCOMM) | Pending | Pending |
| Connect/reconnect, sleep/wake, TCC, quit cleanup | Connect, reconnect after power-off, TCC-pending timeout, clean quit verified; full Bluetooth off/on + sleep/wake still worth repeating per firmware | Pending | Pending |
| Quiet/Aware/Immersion switch + confirmation | Verified live (panel, CLI, URL, hotkey, RFCOMM) | Pending | Pending |
| Immersive Still/Motion | Verified live via `5.15` (including `31.3` → `0xFF` detach); `31.10` GET `FuncNotSupported`; physical ANC/audio measurement not performed | Pending (writes disabled by default; needs explicit guarded-write verification before enabling) | Pending (writes disabled by default) |
| Manual EQ read/write/presets/custom persistence | Verified live (updated 12-byte SETGET reply, signed values, custom presets, reset) | Pending | Pending |
| Audio Sources read (`5.1`, `4.9`, `4.4`, `4.5`, `4.14`) | `5.1`/`4.9` verified live; `4.4`/`4.5` timed out; `4.14` returned `[00]` informational only | Pending | Pending |
| Audio source switching (`4.12` / `4.1` / `4.2`) | `4.12` returns `ERROR 04` (`FuncNotSupported`) live; no remembered host/UI switch target available; success/fallback paths simulated only | Pending | Pending |
| Pairing start/cancel (`4.8`) | Start/cancel/read-back verified live; `RESULT [00 07]` cancel fix verified; completing new-device pairing and two-host pairing not exercised | Pending | Pending |
| Mac audio (CoreAudio) | Enumeration, missing-output UI, default-output switch/read-back, Open Bluetooth Settings verified live; Bose output was not exposed and renamed-output false negative found (see notes) | Pending | Pending |
| Earbuds battery components (`2.2`) / charging (`2.5`) | Headphones single battery + `2.5` `[00]` on battery verified; earbuds grouped UI unverified | Pending | Pending |
| Rules engine | Frontmost-app rule apply/restore/manual override verified live; mic/Focus/audio-route triggers not live-exercised | Pending | Pending |
| Smart EQ (`5.6`) | Off-by-default/unavailable path verified live (`GET` `ERROR 05`; `START` `PROCESSING` → `ERROR 06` `InvalidData`); raw metadata decode/apply/fallback simulated only | Pending | Pending |
| Native automation (`#22`) | Global hotkeys live-verified in smoke; Shortcuts metadata/discovery and widget gallery remain unverified (need Xcode/GUI) | N/A | N/A |
| RFCOMM fallback | Off-by-default, explicit Classic connect/read/write, corrupt-settings recovery, held-channel timeout/no retry verified live; automatic BLE-failure fallback and cross-host phone/Bose-app busy copy pending | Pending | Pending |

## Safe testing rules

1. **Ask before touching live controls.** On a shared or personal device, get
   consent before switching modes, writing EQ/Immersive settings, changing the
   Mac default audio output, entering pairing mode, or waking headphones.
2. **Start from a known safe state.** Before testing, note the current mode and
   EQ; restore **Quiet** and **Flat** (`0 / 0 / 0`) EQ when finished unless the
   test explicitly changes them. Reconnect the original Mac audio output if you
   changed it.
3. **Use a test device / test host where possible.** Pairing tests may drop
   another connected host; two-host switching tests can disconnect a phone or
   tablet. Do not test on someone else's paired device without permission.
4. **Do not use RFCOMM while the Bose phone app or another tool is expected to
   own the control channel** unless the test is specifically the busy/held
   channel case. Fallback is off by default; leave it off after testing.
5. **Never send plain `SET`, unvalidated `31.10` writes, or raw commands outside
   the app/probe.** The probe is GET-only (`--probe-4-14` is read-only and
   informational). All app writes go through the confirmed paths documented in
   [`BMAP.md`](BMAP.md).
6. **Clean up temporary state.** Tests may create local JSON files under
   `~/Library/Application Support/QuietControl/` (`rules.json`,
   `smart-eq.json`, `hotkeys.json`, `connection.json`,
   `custom-eq-presets.json`, `widget-snapshot.json`). Remove test rules,
   presets/mappings, temporary settings, and temporary snapshots; verify no
   test rule or hotkey remains before quitting. If the app had no prior state,
   deleting the test files restores defaults.
7. **Never fabricate results or screenshots.** If a step was not run (for
   example no second host, no Gen 2 hardware, no Xcode), write "not tested" or
   "simulated only" in the report.

## Checklist per model + firmware

Record for every run: date, QuietControl commit/version, model, product ID +
variant, firmware (`0.5`), Mac model/architecture, macOS build, transport
(BLE characteristic role or RFCOMM channel/source), and whether the Bose phone
app/another BMAP tool was active. Repeat the matrix for each model/firmware;
attach sanitized evidence only.

### 1. Preflight and permissions

- [ ] Fresh/ad-hoc bundle launch: menu-bar item appears (no Dock icon/window),
      no Bluetooth TCC prompt until the first connect/panel action.
- [ ] Grant Bluetooth when prompted (system TCC prompt for the app bundle).
- [ ] Deny path: app shows an honest Bluetooth-permission/onboarding state, no
      crash/hang; granting later after quitting/relaunching works (macOS may
      cache a denied TCC decision).
- [ ] First-connect while the TCC prompt is unanswered times out gracefully
      and retries/reconnects without a hang.
- [ ] `quietcontrol-probe --timeout 15 --trace` (or `--timeout 10 --trace`)
      discovers FEBE, selects the characteristic, confirms notifications and
      reads `0.3`, `0.5`, `2.2`, `31.3`. Record discovery path, timings and
      quiet/secure role; do not record MACs/serials.

### 2. Connect, reconnect, sleep/wake, Bluetooth state

- [ ] Connect from panel/header; header shows model, firmware, battery,
      confirmed mode and `Connected`.
- [ ] Power headphones off while connected: session shows reconnecting/error
      state, keeps stale data marked stale, then reconnects when headphones
      return and refreshes battery/mode.
- [ ] Sleep/wake Mac or headphones and panel open/close cycles: reconnect
      behaves honestly; no ghost `Connected` state, no endless spinner.
- [ ] Turn Mac Bluetooth off/on while app running: unavailable state with
      guidance/settings button; retry/reconnect after turning it on.
- [ ] Idle behavior: close panel and wait past the idle release (45 s); link is
      released. Reopen panel to reconnect.
- [ ] Cancel/Retry during connecting/reconnecting leaves no stuck operation.
- [ ] Quit path: footer Quit (or terminate) exits cleanly; logs show shutdown
      and session teardown; reconnecting immediately afterward via probe/app
      works. No `terminateLater` deadlock.

### 3. Bose phone app / other-host coexistence

- [ ] With headphones connected to the Mac over BLE and the Bose phone app
      active on a phone, verify BLE control still reads/switches modes. Record
      whether the phone holds Classic RFCOMM (RFCOMM is expected to fail busy
      while another host/app holds it).
- [ ] With Bose app/RFCOMM active on another host, enable **Allow Classic
      fallback** only for the busy test; confirm BLE remains primary and
      Classic fallback surfaces busy/refused/timeout copy without retry loops.
- [ ] Restore fallback off and disconnect any test Classic link afterward.

### 4. Listening modes and Immersive Audio

- [ ] Initial mode read matches independent probe (`31.3`); Quiet/Aware/
      Immersion row checkmark only on confirmed preset.
- [ ] Switch Quiet → Aware → Immersion → Quiet; each shows pending spinner
      then confirmed checkmark; independent probe matches `00`/`01`/`02`.
- [ ] Mode switch while disconnecting/not ready: action disabled or typed
      failure; no unconfirmed preset highlighted.
- [ ] `0xFF` live-modified state (may be triggered by Immersive Still/Motion on
      Gen 1): banner shown, no preset checkmark; Immersive control resolves
      read-only when possible, otherwise stays unresolved.
- [ ] Cinema/custom mode (if device exposes one): neutral current-mode note,
      no preset highlighted/guessed; `31.3` START never sends `0xFF`.
- [ ] Immersive Audio:
  - [ ] Gen 1: `5.15` GET reads spatial; switch Immersion on, set Still then
        Motion; read-back `5.15` matches and `31.3` may become `0xFF` (genuine
        Gen 1 behavior; panel resolves “Modified — Immersive”). Switch to
        Quiet/Aware: control hides and no `5.15` SETGET is sent; spatial reads
        `0` when off.
  - [ ] Gen 2/Earbuds 2: confirm writes are **disabled by default** and show
        unavailable/disabled control; only after a deliberate verified profile
        override (not for routine smoke) test guarded `31.10` read-modify-write,
        autoCNC refusal, sibling preservation, echo/read-back rejection and
        post-write mode check.
  - [ ] **ANC/Immersive caveat:** on Gen 1 only `5.15` spatial is writable;
        `31.6` mode-config GETs timed out on Gen 1 firmware, so independent ANC
        byte read/physical ANC measurement could not be verified. If you can
        measure ANC/audio or read ANC on your model/firmware, record it
        explicitly; otherwise state "read-back verified; ANC not independently
        measured".
  - [ ] `31.10` on Gen 1 expected `FuncNotSupported` (informational; no
        write attempted).

### 5. Manual 3-band EQ and custom presets

- [ ] `1.7` GET returns 12-byte profile; panel matches independent probe;
      Flat selected when all bands 0; no preset auto-written on connect.
- [ ] Apply a built-in preset (e.g. Bass+): sequential `1.7` SETGETs, confirm
      Gen 1 updated-profile reply (not only two-byte echo) is accepted and
      read-back/probe matches target with unchanged siblings.
- [ ] Move a single band slider (including a negative value): one SETGET on
      release; confirmed signed value shown; independent probe matches (e.g.
      `-3` = `FD`).
- [ ] Reset Flat: read-back `0/0/0`; Flat selected.
- [ ] Save a custom preset from confirmed values; relaunch; custom preset and
      selected profile persist; delete test preset(s) and reset Flat after.
- [ ] Failure/rollback path if feasible (disconnect mid-write or unsupported):
      error row with Retry/Cancel; no unconfirmed value shown as stored.
- [ ] Optional audible check: listen to a known EQ change (do not claim audible
      verification if only read-back was checked).

### 6. Audio Sources read/switching and pairing

- [ ] Read-only pass: panel shows active source from `5.1` and/or This-Mac
      from `4.9` when available; `4.4`/`4.5` timeouts (if observed) show
      partial-failure copy and no guessed hosts. Refresh disables while in
      flight and updates state.
- [ ] `4.14` only via explicit probe: record raw result as informational,
      never as app state; the app does not send `4.14`.
- [ ] Pair New Device: `4.8` GET idle `[00]`; Start sends `[01]`, shows waiting
      card after confirmation; GET read-back `[01]`; transient disconnect
      during entry reports honest unavailable/recovered state.
- [ ] Cancel Pairing: sends `[00]`; Gen 1 may answer `RESULT [00 07]`; app
      confirms via bounded `4.8` GET read-back `[00]` before returning to idle.
      Cancel while already idle is a no-op (or confirms via read-back).
- [ ] Complete pairing with a new device from that device's Bluetooth settings
      (where a second test device is available); record whether a connected
      host drops, and verify post-pairing source refresh behavior.
- [ ] Audio switching (requires remembered hosts / second linked host):
      - [ ] If `4.12` returns `FuncNotSupported` (observed on Gen 1), routing is
            marked unsupported for the connection and no retry loop occurs.
      - [ ] If supported on your firmware/hosts, test route success + fresh
            `5.1` confirmation, unsupported fallback with explicit consent
            (`4.2` disconnect / `4.1` connect polling), two-host warning,
            Stop Waiting/cancel, and read-only reconciliation.
      - [ ] Never silently disconnect a third host; declined consent sends
            nothing.

### 7. Mac audio enumeration, matching and recovery

- [ ] Open Audio Sources: current macOS default output name shown; no wrong
      device selected or claimed active.
- [ ] If a Bose Bluetooth output is exposed: verify high-confidence UID matching
      (`<headphone-Bluetooth-address>:output` WITH hyphens/uppercase) against
      the headphone Classic address, not merely `4.9` (which is this Mac's
      controller address). Test `Use This Mac`, automatic post-switch recovery
      for high-confidence match, and low-confidence renamed-device confirmation
      prompt (zero writes until confirmed).
- [ ] Missing-output state: guidance + **Open Bluetooth Settings** opens the
      Bluetooth pane; Retry/Refresh re-enumerates read-only.
- [ ] Default-output switching only occurs after explicit consent or
      high-confidence auto recovery; read-back confirms; restore the original
      default output afterward.
- [ ] Note the known false-negative: a renamed Bose output whose UID/name does
      not match the conservative rules can show "Mac audio unavailable" while
      actually being the default (safe, no wrong selection; record as a finding,
      not a pass for matching).

### 8. Earbuds battery and charging (hardware pending)

- [ ] `2.2` multi-component STATUS: Right / Left / Case / Combined aggregate
      decode matches panel; aggregate never uses case; `FF` shows `—`, never
      `0%`; low battery styling only for fresh known `<= 20%`.
- [ ] `2.5` charging GET `[0/1]`: `0` = "On battery"; `1` = "Cable connected"
      (not a charge-rate claim); unsupported/failed reads omit indicator without
      staling battery.
- [ ] Push battery/charging updates update freshness; not-connected state hides
      component rows; headphones keep the single battery pill.

### 9. Rules engine

- [ ] Rules sheet opens; templates/CRUD/edit/reorder/toggle/delete persist to
      `rules.json` and load after relaunch; invalid/corrupt file recovery error
      shown; priorities normalize.
- [ ] Test button is a dry-run (activity log entry, no headphone writes).
- [ ] Frontmost-app rule (e.g. test app bundle ID) applies confirmed mode/EQ
      when activated, logs bundle ID only (no app names/paths), restores on
      switch away, and manual panel/URL change overrides rule and clears
      restore baseline.
- [ ] Microphone trigger with a real mic-using app/call: 1.5 s start debounce,
      3 s end debounce, restore on end; no microphone permission prompt or
      audio recording.
- [ ] Headphones-connected and Bose-audio-output triggers where available.
- [ ] Focus trigger: shown gated off/unsupported by default; no Focus
      permission prompt/private API; record if unsupported.
- [ ] Delete test rules and confirm empty rules state / cleanup.

### 10. Local Smart EQ and now-playing metadata

- [ ] Smart EQ is off by default; enabling does not write EQ by itself;
      mappings/fallback persist to `smart-eq.json`; no track metadata in file.
- [ ] Probe `5.6` (read-only): record GET and START payload/response. On Gen 1
      `1.6.7+g6ebabd2`, expect GET `OpNotSupported [05]` and START `PROCESSING`
      then `InvalidData [06]` with no records; app shows "Now playing
      unavailable", no error loop/writes, confirmed EQ unchanged.
- [ ] On firmware/source that emits real attributes: capture a sanitized shape
      (replace titles/artists/albums/genres with placeholders), verify decoder
      against real layout, track change debounce, mapped preset confirmed apply,
      no-match/fallback, manual EQ pause until next track, disable restore, and
      rules-EQ precedence. Never log/persist/screenshot raw track metadata.
- [ ] Confirm Smart EQ logs/files contain no raw title/artist/album/genre and no
      network calls.

### 11. Classic RFCOMM fallback (opt-in)

- [ ] Fresh launch with fallback off (default): `connection.json` absent or
      `classicFallbackEnabled: false`; no RFCOMM attempt in logs/probe; panel
      opens and connects over BLE.
- [ ] Enable **Allow Classic fallback**: `connection.json` persists `true`;
      active transport stays BLE until reconnect; no immediate RFCOMM open.
- [ ] Explicit **Connect via Classic** (requires paired Classic device): SDP
      `0x1101` resolves channel (Gen 1 observed channel 2), open succeeds,
      transport shows Classic RFCOMM, product/battery/mode read and mode
      switch/restore work over RFCOMM (no BLE segmentation).
- [ ] Held-channel busy test: with another local client/phone/Bose app holding
      the channel, explicit Classic fails with clear busy/timeout/refused copy,
      one attempt only, no automatic retry loop, Connect via Classic
      re-enabled. Record whether the OS reported timeout vs `kIOReturnError`/
      busy (cross-host busy mapping is still pending live confirmation).
- [ ] Automatic fallback: where BLE cannot connect (without disabling Bluetooth
      if possible), verify one BLE attempt followed by one Classic attempt;
      cancellation never falls back; BLE-first restored on later reconnect.
- [ ] Corrupt/invalid `connection.json`: recovers to off with visible store
      error and no Classic attempt.
- [ ] Restore fallback off, remove temporary `connection.json`/snapshot files,
      restore mode Quiet/EQ Flat.

### 12. Native automation surface (`#22`, status honest)

- [ ] Global hotkeys (disabled by default, defaults ⌥⌘1/2/3/0): enabling
      registers all configured shortcuts; triggering from another app performs
      confirmed quiet/aware/immersion/cycle; disable/quit unregisters; conflict
      and duplicate errors surface; persistence survives relaunch.
- [ ] App Intents/Shortcuts: CLT builds compile/test intent types but cannot
      embed `Metadata.appintents`; full Xcode build is required to embed it.
      Verify action discovery and each intent in Shortcuts only after the
      documented Xcode build ([APP_INTENTS.md](APP_INTENTS.md)). Otherwise mark
      "unverified (no Xcode)".
- [ ] Widget: bundle embeds the extension; add from widget gallery in a GUI
      session, verify small/medium layout, not-connected state, deep link
      `quietcontrol://status`, timeline reload after confirmed changes, and
      sandbox/App Group behavior. Ad-hoc fallback path is
      `Application Support/QuietControl/widget-snapshot.json`; do not claim
      Shortcuts/widget verification from CLT unit tests alone.

## Collecting logs and traces

QuietControl writes no log files of its own. Session and URL logs go to macOS
unified logging under subsystem
`io.github.narendran-kannan.quietcontrol` (categories include `session` and
`url`). The probe prints its `--trace` output to stdout; `BmapLink` tracing is
opt-in and not persisted by the app.

Collecting unified logs on macOS:

```sh
# Recent log (add --info --debug for debug-level entries)
log show --last 15m --info --debug --style compact \
  --predicate 'subsystem == "io.github.narendran-kannan.quietcontrol"'

# Live stream while reproducing
log stream --level debug --style compact \
  --predicate 'subsystem == "io.github.narendran-kannan.quietcontrol"'
```

Useful trace capture (read-only probe; never sends writes):

```sh
./.build/debug/quietcontrol-probe --timeout 15 --trace
./.build/debug/quietcontrol-probe --timeout 15 --probe-4-14 --trace
```

Unified logs are redacted by `SessionLogRedaction` for UUID-shaped and
MAC-shaped runs (`<redacted-uuid>`, `<redacted-mac>`), and structural logs omit
peripheral identifiers/advertised names. That is defence in depth, not a
guarantee: always review and manually sanitize before posting.

## Sanitizing evidence

Before attaching logs, traces, screenshots, JSON files, or hardware reports:

- **Remove or replace:** real Bluetooth MAC addresses, serial numbers, device
  names (including custom headphone/phone/other-host names), macOS host/computer
  names, BLE peripheral UUIDs, Wi-Fi/account identifiers, and any track metadata
  (title, artist, album, genre, lyrics, album art).
- **Replace with placeholders:** use `<redacted-mac>`, `<redacted-serial>`,
  `<device-name>`, `<redacted-uuid>`, `<host>`; for protocol examples only use
  synthetic locally administered addresses `02:00:00:00:00:0N` and synthetic
  names such as `Synthetic Phone`.
- **Screenshot crops:** crop or blur menu-bar/header device names, Audio Sources
  host names/addresses, Smart EQ current-track lines and mapping keywords that
  contain personal track names, and any notification banners.
- **JSON/traces:** `rules.json`, `smart-eq.json`, `hotkeys.json`,
  `connection.json`, `custom-eq-presets.json`, `widget-snapshot.json` may
  contain your labels/names; paste sanitized snippets only. Remember
  `widget-snapshot.json` stores the headphone display name.
- **Do not include secrets/keys** (there are no app keys, but avoid unrelated
  environment/config output).

## Filing a hardware report

Use the repository's **Hardware report** issue template
(`.github/ISSUE_TEMPLATE/hardware-report.md`) or add an entry to
[`hardware-notes.md`](hardware-notes.md) via PR:

1. Title as `[Hardware] <model> / firmware <version>`.
2. State model, product ID/variant (`0.3`), firmware (`0.5`), Mac model/arch,
   macOS version/build, QuietControl commit/version, transport (BLE role or
   RFCOMM channel/source), and whether the Bose app/other BMAP tool was active.
3. Fill the feature matrix with honest results: works / unconfirmed / fails /
   not tested, including exact error codes and observed payload shapes where
   safe. Clearly mark simulated-only or unverified features.
4. Attach only sanitized log/trace excerpts and note the sanitization steps.
5. For failures, include steps to reproduce, expected vs actual, whether the
   session stayed ready, and any headphone state left behind.
6. For `hardware-needed` issues, note what remains unverified; do not close an
   issue based on simulator tests alone.
7. Reference the run date and evidence in `docs/hardware-notes.md` when a
   maintainer records the result.

Use GitHub Security Advisories for security-sensitive reports instead of a
public issue (see [`SECURITY.md`](../SECURITY.md)).
