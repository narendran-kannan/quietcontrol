---
id: QC-17
title: "[M5] Audio Sources panel and switching with safe fallbacks"
labels: ["type:feature", "area:ui", "area:core", "priority:p1", "hardware-needed"]
milestone: "M5 - Audio Sources & Mac Audio (v0.3)"
depends_on: ["QC-16"]
---
## Goal

Expose Audio Sources in the panel and let the user move playback between remembered/connected
devices safely: prefer the direct routing command where supported, fall back carefully, and confirm
with the headphones before reporting success.

## Context

Commands:

- `4.12` START payload `[0x82, addr×6]`: route audio to target / switch active multipoint device.
  Response handling per community notes: RESULT payload 7 bytes ending in address, or STATUS
  payload 8 bytes whose last 6 bytes are the routed address, or ERROR. **Caution:** at least one
  QC Ultra 2 firmware (10.12.12 per NightMachinery/bosectl) returns `FuncNotSupported` for `4.12`;
  ANCBuddy strings show "Source switching is not supported by this firmware" and fallback logic.
  `sdevgill/bose-switcher` uses 4.12 and confirms via `5.1`. Treat 4.12 as capability-gated/optional.
- `4.1` START `[0x00, addr×6]`: ask headphones to connect/page a host. Returns PROCESSING and
  nothing more; poll `4.5` until linked (up to ~15 s) and/or watch `5.1`. This may take time and
  headphones must be worn/available.
- `4.2` START `[addr×6]`: disconnect a host; PROCESSING. Never disconnect other devices silently.
  When two hosts are linked and user wants a third, Bose may replace one — show warning/consent
  rather than trying to force it.
- Confirmation: success = `5.1` active address equals target (for route/move) OR target `4.5`
  shows linked (for connect). For "switch audio" when target is already linked, attempt `4.12` if
  supported; if unsupported, explain that firmware can't move playback directly and offer the
  explicit fallback (disconnect the currently playing host only after confirmation, or connect target
  if not linked). Never silently drop a device.
- ANCBuddy behavior to mirror: clear pending stages, stop/cancel operation, "Couldn't confirm the
  source switch", "Streaming may have changed, but Bose did not confirm the active source", wait
  guidance ("Still waiting for X. Bose may finish connecting in the background.").

## Scope

- [ ] UI section "Audio Sources" (collapsible): active source row (waveform/playing indicator),
      other connected rows, remembered rows; labels for Active / Connected / Remembered / This Mac;
      duplicate names numbered; loading skeletons during fast pass; metadata refresh spinner;
      refresh button; last-updated or error text; unreported/unknown messaging.
- [ ] Row action (Switch / Connect) disabled where unavailable with explanation; pending spinner;
      stop/cancel action for long waits; error inline with Retry; do not block panel interactions.
- [ ] `AudioSourceSwitcher` state machine:
  - refresh fresh snapshot (or use recent enough), determine target state;
  - if target already active → no-op success;
  - if routing capability available/untested → send 4.12 and collect RESULT/STATUS; if ERROR
    FuncNotSupported/OpNotSupported → mark route unsupported for session and fall back;
  - confirm via `5.1` polling/read-back (bounded interval/timeout), plus `4.5` linked checks;
  - if target not linked → `4.1` connect flow with PROCESSING + polling 4.5/5.1;
  - fallback when routing unsupported and two hosts linked: present explicit user choice
    ("Disconnect <currently playing/other host> and switch to <target>?") before sending `4.2`;
    then connect/route target and confirm; if user declines/cancels, send nothing; if target already
    linked and Mac can take over via playback, say unsupported.
  - cancellation token; stop waiting stops only polling (document whether command already sent);
  - never leaves app thinking target active without `5.1` confirmation (or clearly says unconfirmed).
- [ ] Expose hooks for rules/Mac audio later: `switchSource(to:)`, snapshot publisher, operation
      events.
- [ ] Tests (VirtualHeadphone): route success via RESULT and via STATUS; 4.12 unsupported → fallback;
      connect flow PROCESSING-only success/timeout; decline disconnect sends no 4.2; confirm mismatch
      → unconfirmed; cancel stops polling; duplicate/permission/private names rendering; two-host
      warning logic.
- [ ] Hardware verify on available models: switch between this Mac + phone; record whether 4.12
      works and firmware. If no second host available, document.

## Acceptance criteria

- [ ] Active/connected/remembered list is clear and accurate, with unreported states honest.
- [ ] Switching uses 4.12 when supported, falls back safely when not, confirms via 5.1/4.5, and never
      disconnects a device without explicit user action/consent.
- [ ] Long operations are cancellable and give progress/guidance; no UI freeze.
- [ ] All state machine transitions covered by VirtualHeadphone tests.

## Out of scope

Pairing a new device ({{QC-18}}), selecting the Mac's audio output after source change ({{QC-19}}),
multipoint on/off setting, automatic source switching (later rules extension if any).
