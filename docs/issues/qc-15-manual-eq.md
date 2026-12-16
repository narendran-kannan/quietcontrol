---
id: QC-15
title: "[M4] Manual 3-band EQ with presets, reset, and read-back"
labels: ["type:feature", "area:ui", "area:core", "priority:p1"]
milestone: "M4 - Immersive Audio & EQ (v0.2)"
depends_on: ["QC-12"]
---
## Goal

Let users read and adjust the headphones' 3-band equalizer (Bass / Mid / Treble), apply built-in or
custom presets, and reset to flat — with every write verified.

## Context

- Settings `1.7` GET (`01 07 01 00`) → STATUS with three 4-byte groups per band:
  `[min, max, current, bandId]` (signed 8-bit values). Band IDs: 0 Bass, 1 Mid, 2 Treble. Range on
  QC Ultra is −10…+10, but always respect the min/max reported by the device.
- SETGET `1.7` payload `[value, bandId]` (packet `01 07 02 02 <value> <band>`); echo returns
  updated profile. Values are signed two's complement; validate/clamp to device-reported min/max
  and reject out-of-range inputs.
- After a write check the echo (or read back `1.7`) matches the requested value; if ack is ignored
  or mismatch, report unconfirmed and keep/revert UI accordingly. Serialize writes (single-flight
  broker handles this, but avoid firing three parallel SETGETs in one frame; apply bands
  sequentially or batch with confirmed read-back).
- Built-in presets: Flat (0,0,0), Bass+ (e.g. +4, +1, +2), Vocal (e.g. 0, +3, +1), Podcast
  (e.g. −2, +3, 0), Bright (e.g. 0, +1, +4). Exact numbers are product choices; keep in a single
  editable table and allow custom user presets stored locally (name + values) with delete.
- ANCBuddy exposes EQ mainly through its AI Auto-EQ profiles; manual EQ is the foundation for
  {{QC-23}} local Smart EQ and {{QC-21}} rules actions.

## Scope

- [ ] `EQController` / AppModel methods: `refreshEQ()`, `setBand(_ band, value)`, `setPreset(_)`
      (applies non-matching bands, verifies), `resetFlat()`, `saveCustomPreset`, `deleteCustomPreset`.
      Handle unsupported EQ (error 4) gracefully (hide or show unavailable).
- [ ] UI section "Sound": three band controls (slider + numeric value, −10…+10 from device range)
      with apply-on-release/debounce so we don't spam writes; pending state; presets menu/pills;
      custom preset creation (simple name prompt/sheet); "Flat" reset; error/unconfirmed row with
      Retry; value display reflects last confirmed hardware read, not the dragged value, while
      pending (show intended value subtly).
- [ ] Persistence: custom presets in UserDefaults/JSON in Application Support (local only, no
      network); default preset on first launch is whatever headphones report; don't auto-apply a
      preset on connect unless rules ({{QC-21}}) request it.
- [ ] Tests: signed decode (including negative values like 0xF6), malformed groups, min/max clamp,
      preset diffing, sequential apply + read-back, ignored-write mismatch → unconfirmed, reset,
      custom preset persistence. VirtualHeadphone state for EQ.
- [ ] Hardware verify: read current values, change one band, confirm via read-back and audible
      check; reset flat; quit/relaunch shows device values.

## Acceptance criteria

- [ ] UI never shows an unconfirmed EQ value as stored; failed writes show a clear error and keep
      last confirmed values.
- [ ] Presets apply through verified per-band writes; custom presets persist locally.
- [ ] No network calls; no extra dependencies required.
- [ ] Tests cover negative values, clamping, read-back mismatch, unsupported device.

## Out of scope

Track-aware Smart EQ ({{QC-23}}), EQ automation rules ({{QC-21}}), >3-band or system-wide DSP EQ.
