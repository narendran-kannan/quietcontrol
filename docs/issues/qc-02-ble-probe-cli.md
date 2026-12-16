---
id: QC-02
title: "[M0] Read-only BLE probe CLI and first hardware baseline"
labels: ["type:task", "area:ble", "area:protocol", "hardware-needed", "priority:p0"]
milestone: "M0 - Foundations"
depends_on: ["QC-01"]
---
## Goal

Prove the BLE path on real headphones with a read-only CLI probe, and capture the first sanitized
hardware notes/fixtures for later tests. This is the technical de-risking spike for {{QC-06}}.

## Context

- ANCBuddy uses CoreBluetooth + BMAP GATT service `0000FEBE-0000-1000-8000-00805F9B34FB`, preferring
  secure characteristic `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8` (unsecure alternative
  `D417C028-9818-4354-99D1-2AC09D074591`). See `docs/ANALYSIS_AND_PLAN.md` §3.1.
- BLE writes/notifications carry one segment each: 1 header byte `(last<<4)|index` + up to 19
  packet bytes. A packet that fits in one segment has header `0x00`. Do not add a second leading
  `0x00` to the BMAP packet itself.
- BMAP packet: `[block, function, flags, length, payload...]`; GET = op 1, STATUS = op 3, ERROR = 4.
- Community notes: secure characteristic works when the Mac is already Classic-bonded; unsecure
  writes may fail with an ATT error. Record which one actually works.

## Scope

- [ ] Add `quietcontrol-probe` executable using CoreBluetooth directly for now (later reusable by
  `BmapBLE`). CLI options: `--timeout`, `--trace`, `--characteristic secure|unsecure|auto`,
  `--service <uuid>` optional.
- [ ] Flow: retrieve connected peripherals with service FEBE first; else scan for FEBE; else broad
  scan matching Bose manufacturer data (company `0x009E`) or Bose-ish name. Connect, discover
  FEBE + characteristics, enable notifications, wait for notification-state confirmation.
- [ ] Send **read-only** GETs and print raw hex + decoded fields:
  - `0.3` product ID (`[hi, lo, variant]`),
  - `0.5` firmware string (if present),
  - `2.2` battery records,
  - `31.3` current mode (note `0xFF`).
- [ ] Any second request must drain/wait for notifications correctly; tolerate unrelated packets
  and multi-packet notification data (implement minimal local reassembly/parsing or a temporary
  helper; final codec comes in {{QC-03}}/{{QC-04}}).
- [ ] Create `docs/hardware-notes.md` from a template: date, model, product ID, firmware, Mac/macOS,
  characteristic used, timings, raw request/response pairs (sanitized: no real MAC/serial/device
  name), quirks. Add sanitized fixtures under `Fixtures/ble/` with provenance header.
- [ ] No write/START commands in this tool at all. Refuse unknown args.

## Acceptance criteria

- [ ] On at least one physical QC Ultra device, the probe prints correct product ID, battery
      percentage, and mode over BLE.
- [ ] Trace shows which characteristic was selected and the exact packet bytes.
- [ ] Works when the Bose phone app / RFCOMM holder is active on another host (document result).
- [ ] Hardware notes and at least battery + mode GET response fixtures are committed sanitized.
- [ ] Code structure can be lifted into `BmapBLE` / `BmapCore` without a rewrite (note what moved
      in the PR).

## If hardware is unavailable

Implement against a local fake/simulator, mark the issue `blocked` with exactly what needs to be
run, and leave the acceptance checkboxes for the hardware run open.

## Out of scope

Writes, mode switching, Immersive, EQ, UI, RFCOMM.
