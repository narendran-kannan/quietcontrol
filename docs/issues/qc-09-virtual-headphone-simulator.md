---
id: QC-09
title: "[M2] VirtualHeadphone simulator and session test suite"
labels: ["type:test", "area:core", "area:ble", "priority:p0"]
milestone: "M2 - BLE Transport & Session"
depends_on: ["QC-07"]
---
## Goal

Build an in-memory BMAP headphone simulator that implements protocol semantics well enough to test
`BmapLink`, `BmapTransport` consumers, `HeadphoneSession`, and later UI/app models without hardware.

## Context

- Hardware is not available in CI and only some contributors have each model. A good simulator is
  also documentation of expected protocol behaviour.
- Simulator must be able to model: multi-packet replies, unsolicited STATUS pushes, PROCESSING →
  RESULT, PROCESSING-only, status streams, errors, delay/timeouts, duplicate packets, disconnects.
- Keep it deterministic: injected clock/sleeper, seeded randomness if any.

## Scope

- [ ] `VirtualHeadphone` actor implementing `BmapTransport` (or a lower `VirtualWire` that produces
      BLE-segmented chunks when testing reassembly) with state:
  - product ID, firmware, battery records, current mode (incl. `0xFF`), modes/config,
  - EQ levels, Immersive settings (Gen1 / Gen2 paths selectable), capabilities,
  - remembered hosts (address, name, linked, playing), active source, pairing state,
  - charging state.
- [ ] Default protocol responders:
  - GET → STATUS with correct payload;
  - SETGET → apply + STATUS echo (option to simulate ignored write: echo old value);
  - START mode → optional PROCESSING then RESULT [new index];
  - host connect/disconnect → PROCESSING only, update linked state after configurable delay;
  - 4.12 route → RESULT/STATUS or ERROR FuncNotSupported depending on config;
  - 31.10 / 5.15 GET/SETGET with safety-feature configuration;
  - 4.4/4.5/4.9/5.1 queries; 4.8 pairing; 5.6 now-playing records.
- [ ] Fault injection per operation/address: delay, error code, drop connection, unsolicited push,
      duplicate response, malformed payload, silence. Script API to enqueue custom responses.
- [ ] Test helpers: `FakeClock`, `advance(by:)`; assertions on wire traffic log; reset.
- [ ] Tests (or extend test suite) for broker/session scenarios in {{QC-07}}/{{QC-08}}:
  timeouts, queued requests, cancellation, reconnect backoff, idle disconnect, pending rollback.
- [ ] Add `docs/ARCHITECTURE.md` section or `Fixtures/README.md` describing how to add a scenario.

## Acceptance criteria

- [ ] Deterministic tests run in milliseconds with no real sleeps (or virtual clock only).
- [ ] Simulator supports every operation listed for QC-07/QC-08/QC-12/QC-14/QC-15 read models.
- [ ] An example test in `BmapBLETests` exercises the full `BmapLink` ↔ `VirtualHeadphone` loop.
- [ ] Extending it for audio sources/pairing/rules later requires only adding state/responders, not
      rewriting the harness.

## Out of scope

Testing real CoreBluetooth callbacks (covered by hardware smoke), UI snapshot rendering.
