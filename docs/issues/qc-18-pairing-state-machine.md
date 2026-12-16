---
id: QC-18
title: "[M5] Pairing start/cancel state machine and UI"
labels: ["type:feature", "area:ui", "area:core", "priority:p1", "hardware-needed"]
milestone: "M5 - Audio Sources & Mac Audio (v0.3)"
depends_on: ["QC-17"]
---
## Goal

Let the user put the headphones into Bluetooth pairing mode and cancel it from the panel, with
clear waiting/confirmation/error states and no false success.

## Context

- `4.8` DeviceManagement PairingMode:
  - GET returns current state (e.g. `[state]`; verify on hardware).
  - START `[0x01]` enters pairing mode (Bose may drop the second of two linked hosts to free a
    slot; this Mac generally remains linked). START `[0x00]` cancels.
  - Per community notes, START may answer PROCESSING then RESULT `[state, 1]`; ANCBuddy does
    read-back as well. Only report success when RESULT/STATUS or GET read-back confirms.
- ANCBuddy UX text (reference, don't copy verbatim): "Waiting for New Device", instructions to open
  Bluetooth settings on the new device and select the Bose headphones, "Waiting for confirmation
  from your headphones", canceling state, errors for unsupported pairing mode, rejected request,
  unconfirmed pairing, stop unable to confirm.
- Pairing is a transient mode; if headphones leave/disconnect mid-flow, report unavailable rather
  than pretending pairing is still active. Do not auto-cancel on panel close unless clearly told?
  Better: keep state machine alive while app runs; panel reopened shows current stage. If app
  quits, nothing more we can do (document).

## Scope

- [ ] `PairingController` state machine: `idle`, `starting`, `pairing(waiting for new device)`,
      `canceling`, `failed(reason)`, `unsupported`; writes via 4.8 START, confirm via RESULT/GET
      read-back; expose `start()`, `cancel()`, `refresh()`; cancellation/timeouts; prevent double
      start; stop on session disconnect.
- [ ] UI inside Audio Sources section: "Pair New Device" button → active state card with
      instructions, spinner, "Cancel Pairing" button; pending labels ("Starting…", "Stopping…");
      error text + Retry/Dismiss; unsupported state; keep panel usable.
- [ ] After pairing succeeds / new source appears: refresh sources snapshot (4.5/5.1) when
      notifications/relevant pushes arrive or via refresh; guidance to select headphones on new
      device; manage expectations that pair completion is driven by the new device/headphones.
- [ ] Tests (VirtualHeadphone): start → PROCESSING → RESULT success; start → PROCESSING only then
      GET read-back confirms; unconfirmed → error; cancel success/unconfirmed; unsupported error
      (FuncNotSupported); double-start ignored; disconnect during pairing; panel close/reopen keeps
      stage.
- [ ] Hardware verify on available models: enter pairing mode, observe states, cancel; confirm
      whether `4.8` works while two hosts linked and note behavior in hardware notes.

## Acceptance criteria

- [ ] Pairing start and cancel reflect confirmed headphone state; unconfirmed/rejected/unsupported
      cases each have distinct, actionable UI.
- [ ] No crashes or stuck spinners on timeout/disconnect; user can always cancel/retry/dismiss.
- [ ] Tests cover all listed transitions; no writes outside 4.8 pairing payloads [1]/[0].

## Out of scope

Managing arbitrary Bluetooth devices (scanning/pairing at macOS level), unpair/forget device,
firmware setup, changing multipoint settings.
