---
id: QC-06
title: "[M2] BmapBLE: central manager, discovery, characteristic selection, notify setup"
labels: ["type:feature", "area:ble", "priority:p0", "hardware-needed"]
milestone: "M2 - BLE Transport & Session"
depends_on: ["QC-02", "QC-03", "QC-04"]
---
## Goal

Turn the QC-02 spike into the production CoreBluetooth transport layer: find the right headphones,
connect with timeouts/cancellation, choose the BMAP characteristic, and expose a clean async
`BmapTransport` for the request broker.

## Context

- Service `FEBE`; prefer secure `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8`, fallback to unsecure
  `D417C028-9818-4354-99D1-2AC09D074591` only if it is present and usable. Record which one was
  selected in diagnostics.
- Discovery order observed in ANCBuddy: retrieve cached peripheral by identifier → retrieve connected
  peripherals with FEBE → scan filtered by FEBE → broad scan matching Bose manufacturer data
  (company ID `0x009E`) and/or name. Custom-renamed headphones must still be discoverable via
  FEBE/manufacturer data.
- Writes use `.withoutResponse`; notifications must be enabled and confirmed before the link is
  reported ready.
- TCC: Bluetooth permission belongs to the app bundle; unbundled/dev runs may need terminal
  permission. Provide actionable errors for `.poweredOff`, `.unauthorized`, `.unsupported`.

## Scope

- [ ] `BmapTransport` protocol in `BmapCore` (or `BmapBLE` shared interface): `send(_ bytes: [UInt8]) async throws`,
      `notifications: AsyncStream<[UInt8]>`, `close() async`; transport reports raw segment bytes or
      reassembled packet bytes? Decide and document — recommended: `BmapBLELink` owns segment
      split/reassembly and emits reassembled packet **stream bytes** to the broker, so broker works
      identically over RFCOMM.
- [ ] `BmapBLECentral` / `BmapBLELink`:
  - dedicated CoreBluetooth queue; delegate callbacks bridged to async continuations/streams;
  - `connect(prefer: UUID?, timeout: Duration) async throws -> BmapBLELink`;
  - state handling, scan lifecycle (stop scan on success/failure/cancel), connect timeout, cancel
    in-flight connection cleanly;
  - service/characteristic discovery, characteristic selection (pure function unit-tested),
    `setNotifyValue(true)` + confirmation wait, optional RSSI/name capture;
  - write path: split via `LESegmenter`, one `.withoutResponse` write per segment in order; bubble
    errors; no writes after close;
  - explicit `close()` that removes delegate/cancels peripheral and finishes the notification stream
    exactly once;
  - typed `BLEError` with user-facing recovery hints.
- [ ] Capability/identity capture: advertised name (if any), peripheral identifier, characteristic
      used, RSSI (optional). Do not rely on advertised name for model detection.
- [ ] Reuse/adapt any code from `NightMachinery/bosectl` `LESession.swift` per ADR 0001; record
      attribution in `THIRD_PARTY_NOTICES.md` if copied/adapted. (Its polling loop can be replaced
      with a cleaner continuation design.)
- [ ] Unit tests for pure logical parts (selection logic, errors, state reduction) and a hardware
      smoke path via `quietcontrol-probe` using `BmapBLELink`.

## Acceptance criteria

- [ ] `quietcontrol-probe` is refactored to use `BmapBLELink` and still passes its read-only checks
      on real hardware (attach output to PR, sanitized).
- [ ] Correct handling when Bluetooth is off/unauthorized; no hang on timeout/cancel; no crash when
      headphones disappear mid-connect.
- [ ] Notifications are never missed between "ready" and first request (subscribe before ready).
- [ ] `BmapBLE` does not know about BMAP request matching/decoders.

## Out of scope

Request matching/timeouts ({{QC-07}}), reconnection policy ({{QC-08}}), RFCOMM ({{QC-24}}), UI.
