---
id: QC-14
title: "[M4] Immersive Audio Still/Motion with guarded Gen 2 writes and mode 0xFF resolution"
labels: ["type:feature", "area:core", "area:ui", "area:protocol", "risk:high", "hardware-needed", "priority:p1"]
milestone: "M4 - Immersive Audio & EQ (v0.2)"
depends_on: ["QC-12"]
---
## Goal

Support Immersive Audio (Still / Motion, with Off represented by non-Immersion modes) on compatible
devices, with the same safety discipline ANCBuddy shows: read-modify-write, preserved sibling bytes,
echo and read-back verification, and no unsafe fallback.

## Context

Read `docs/ANALYSIS_AND_PLAN.md` §3.3–§3.5 carefully. Two hardware paths exist:

- **Gen 1 (e.g. QC Ultra Headphones Gen 1):** SpatialAudio `5.15` (`05 0F`).
  GET packet on wire: `00 05 0F 01 00` (segment header + `05 0F 01 00`). Response is a spatial tuple
  whose spatial value is 0 Off, 1 Still/room, 2 Motion/head. SETGET via `5.15`. Validated against
  the five-byte tuple; reject empty/short/unknown values as unsupported, not guessed.
- **Gen 2 (e.g. QC Ultra Headphones Gen 2, QC Ultra Earbuds 2):** live settings `31.10` (`1F 0A`).
  GET: `1F 0A 01 00` → STATUS payload `[cnc, autoCNC, spatial, windBlock, anc]`; spatial 0 off,
  1 room/Still, 2 head/Motion. SETGET same five bytes.

Safety rules (ANCBuddy self-tests + NightMachinery/bosectl warnings):

- Writing `31.10` while a preset is active can detach the mode (`31.3` becomes `0xFF`) and leave ANC
  off. ANCBuddy only writes when Immersion is active, refuses when `autoCNC` is active, preserves
  CNC/wind/ANC bytes, uses read-modify-write, verifies the SETGET reply and read-back, and never
  falls back to an unsafe path. Our default path should mirror that and stay behind a per-device
  capability profile / feature flag until hardware-verified for a model+firmware combination.
- If `31.3` returns `0xFF`, do a **read-only** Immersive read: `5.15` (Gen 1) or `31.10` (Gen 2) to
  determine whether the live-modified state is Immersion with Still/Motion; do not write.
- Show Still/Motion only when Immersion is the active effective mode (or resolved from `0xFF`) and
  the device supports the path. The UI can show an "Immersive Audio unavailable / experimental"
  state rather than guessing.
- Note: on Gen 1, `5.15` SETGET write unverified by some community projects; mark hardware-verify
  needed. On Gen 2, verify ANC stays on and `31.3` isn't left at `0xFF` unless that was the actual
  state; record results.

## Scope

- [ ] Capability/profile logic in `HeadphoneSession` (extend QC-08 snapshot): choose
      `.spatialAudio5_15` or `.audioModesSettings31_10` based on product ID + safe probes/config
      table; allow debug override via env/default? Keep documented for hardware tests only.
- [ ] `ImmersiveAudioController` with:
  - `read()` per path returning setting + raw hardware state;
  - `resolveCurrentMode()` combining `31.3` + read-only Immersive read, mapping `0xFF` to
    `.immersionModified(Still|Motion)` when applicable;
  - `set(_ target: .still | .motion)`:
    - requires effective mode Immersion (read fresh `31.3` + resolve; refuse otherwise);
    - Gen 2: read `31.10` tuple, validate via guards from {{QC-05}} (autoCNC == 0, target spatial
      1/2, sibling bytes preserved), send SETGET, verify echo, then read back and verify protected
      bytes unchanged; if any check fails, return typed error, no fallback write;
    - Gen 1: read `5.15` hardware state, send validated SETGET, verify reply/read-back.
- [ ] UI: Still | Motion segmented control appears under Listening Mode only when Immersion is the
      effective/current mode and capability exists; pending spinner, confirmed styling, error text
      ("Change rejected. Try again.", "Couldn't confirm immersive audio", "Immersive Audio
      unavailable"); `0xFF` "Modified — Immersive (Still/Motion)" banner merged with {{QC-12}}.
- [ ] Update mode UI when hardware controls (or phone) change mode: on refresh/push, re-resolve
      `0xFF` read-only; don't keep stale highlights.
- [ ] Tests (VirtualHeadphone + unit):
  - Gen 2 guard refusals: autoCNC active, wrong mode, spatial invalid, sibling mutation, echo
    mismatch, read-back changed protected byte, empty/short payload, error response;
  - Gen 1 valid/invalid tuples; Off/unsupported classification;
  - `0xFF` + Gen1 Still/Motion resolves to modified Immersion; unknown values not treated as
    confirmed;
  - UI tests for visibility only in Immersion, pending/error/rollback.
- [ ] Hardware verification notes in `docs/hardware-notes.md` / PR: test on each available device;
      confirm ANC state before/after and report firmware versions. If Gen 2 write cannot be verified
      safe on a device, gate that path off for that profile rather than shipping risky default.

## Acceptance criteria

- [ ] On supported, verified hardware Still/Motion can be changed while Immersion is active and the
      change is confirmed; ANC is not left off and `31.3` is not unexpectedly broken.
- [ ] All guard tests pass; write is impossible through any public API without passing guards.
- [ ] `0xFF` resolution is read-only and never mistakes an unknown state for a preset.
- [ ] Unsupported models/firmware show a clear disabled/unavailable state and send no writes.

## Out of scope

`31.6` custom-mode editing, overriding safety flags, Cinema mode, changing `cnc/wind/anc`.
