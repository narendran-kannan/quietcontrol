---
id: QC-12
title: "[M3] Listening modes: Quiet/Aware/Immersion with pending, confirmation, and error states"
labels: ["type:feature", "area:ui", "area:core", "priority:p0", "hardware-needed"]
milestone: "M3 - MVP Menu-Bar App (v0.1)"
depends_on: ["QC-11"]
---
## Goal

Deliver the core user workflow: read the current listening mode and switch between Quiet, Aware,
and Immersion from the menu bar, with honest pending/confirmed/error feedback.

## Context

- Query: `31.3` GET (`1F 03 01 00`) → STATUS `[mode_index]` (0 Quiet, 1 Aware, 2 Immersion, 3 Cinema,
  4–10 custom slots, `0xFF` = no active saved mode / live-modified).
- Switch: `31.3` START (`1F 03 05 02 <index> <announce>`) with `announce = 0` by default (silent
  switching; voice prompt setting later). Response: optional `PROCESSING`, then `RESULT [index]`
  and/or later `STATUS [index]`; only treat as confirmed when the returned index equals the
  requested index (or a fresh GET confirms it? Use response confirmation first).
- ANCBuddy waits up to ~4 s across multiple receives for the mode confirmation and reports an
  unconfirmed state when it doesn't arrive. `0xFF` is not a preset and must not highlight a preset
  row. Full `0xFF` resolution arrives with Immersive support in {{QC-14}}; here show a neutral
  "Modified / not saved" state.
- `31.1` full mode listing may require auth on some models — do not use it.
- Labels: Quiet — "Full noise cancellation"; Aware — "Hear your surroundings"; Immersion — "Wider,
  more spacious sound". Use SF Symbols, not ANCBuddy assets.

## Scope

- [ ] `ListeningModeController` (or AppModel methods) using `BmapLink`:
  - `refreshMode()` → GET 31.3, handle timeout/error/unknown index;
  - `selectMode(_ index: Int)` → validate 0/1/2, send START, collect up to timeout for matching
    RESULT/STATUS; on timeout, optionally one read-only GET check before declaring unconfirmed;
    handle ERROR codes; ignore interleaved unrelated STATUS; guard against concurrent switches
    (disable rows while pending; newest user intent? keep simple: ignore taps while pending).
- [ ] UI section "Listening Mode": three rows with icon, title, description, selected/confirmed
  checkmark, pending spinner on target row, error row with Retry/Cancel; neutral "Modified" banner
  for `0xFF` or unknown mode index (text: "Current mode was changed on the headphones").
- [ ] On failure: do not leave the failed target highlighted as confirmed; restore previous
  confirmed row + show error text (e.g. "Couldn't confirm the mode switch. Try again.").
- [ ] Update state from unsolicited `31.3` STATUS pushes (if notification subscription implemented;
  otherwise on panel open/refresh) — UI still works via explicit refresh.
- [ ] Optional: keyboard shortcuts in panel (`1/2/3`)? Not required; later hotkeys in {{QC-22}}.
- [ ] Tests (VirtualHeadphone): confirmed switch updates selection; delayed RESULT with PROCESSING;
  timeout → unconfirmed + rollback; ERROR reply; mismatched index result; interleaved unrelated
  STATUS; rapid double-tap only sends one START; `0xFF` initial read shows modified state.

## Acceptance criteria

- [ ] On real hardware, Quiet/Aware/Immersion switch reliably and the UI reflects confirmation, not
      optimism.
- [ ] Never marks a mode as confirmed without a matching index (or successful fresh GET).
- [ ] `0xFF` handled without falsely highlighting Quiet/Aware/Immersion.
- [ ] Concurrent taps cannot produce overlapping mode commands.

## Out of scope

Immersive Still/Motion subcontrol ({{QC-14}}), custom mode creation, voice prompt toggle, Cinema
dedicated UI (can be reconsidered later; index 3 must not be broken).
