---
id: QC-11
title: "[M3] Header status: device identity, battery, and connection state"
labels: ["type:feature", "area:ui", "area:ble", "priority:p0"]
milestone: "M3 - MVP Menu-Bar App (v0.1)"
depends_on: ["QC-10"]
---
## Goal

Make the panel header and menu-bar label reflect real, confirmed headphone state: device identity,
battery, connection/progress/error states, with refresh and retry.

## Context

- Battery: `2.2` GET → one or more 4-byte records `[percent, minutes_hi, minutes_lo, component]`;
  `0xFF` percent means unknown, `0xFFFF` minutes means unknown. Headphones normally have one record;
  earbuds have per-component records (handled fully in {{QC-20}}, show sensible aggregate here).
- Device identity: product ID `0.3`, firmware `0.5`, advertised name optional. User-facing device
  name in this app: prefer headphones-reported Bluetooth/device name if available later; for now
  `"QC Ultra Headphones"`-style label from product ID with a generic fallback and allow rename in
  prefs/UI? Keep initial display simple and honest.
- Low battery styling: red/accent at ≤20% (Cans uses this), optional local notification at 20% and
  10% maybe later; don't add noise by default.
- Refresh triggers: panel opens, session becomes ready, after reconnect, user presses refresh, and
  optionally `STATUS` pushes if subscribed (2.2 pushes arrive when battery changes). Request on
  open is enough for MVP.

## Scope

- [ ] `BatteryStatus` UI model derived from session/decoder (levels/components, charging if known).
- [ ] Header view: device name/title + model subtitle, battery pill/percentage (colour ≤20%),
      connection status ("Connected", "Connecting…", "Reconnecting (attempt n)", "Headphones not
      found", "Bluetooth unavailable", error reason), last updated time on hover/accessibility.
- [ ] Actions in states: Connect (idle/no device), Retry (failed), Cancel while connecting?,
      Open Bluetooth Settings (permission/off); use session methods.
- [ ] Menu-bar label: template icon with optional battery percentage (show when ready, hide when
      unknown/off); red styling not possible on template images — use text color/attributed title
      or warning glyph (document choice). Update as state changes.
- [ ] Refresh on panel open: `AppModel.panelOpened()` calls session activate + refresh battery/mode
      (mode handled in {{QC-12}}); debounce rapid open/close.
- [ ] Request timeout/error handling: keep last known battery but mark stale ("Battery unavailable"
      vs old value with timestamp); never show 0% for unknown.
- [ ] Tests with VirtualHeadphone + AppModel: ready→battery shown; unknown battery → "—" not 0%;
      ≤20% styling; disconnect → stale/unavailable state; retry works; battery push updates if
      supported.

## Acceptance criteria

- [ ] Real hardware: panel shows correct device label and battery; menu-bar shows battery when
      connected; turning headphones off shows reconnecting/failed and recovers when back on.
- [ ] Unknown values never masquerade as real percentages.
- [ ] AppModel tests cover state transitions; no direct CoreBluetooth access from views.

## Out of scope

Per-component earbud UI ({{QC-20}}), charging state ({{QC-20}}), low-battery notifications (later).
