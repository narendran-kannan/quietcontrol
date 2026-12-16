---
id: QC-03
title: "[M1] BmapCore: packet codec, response parsing, and multi-packet stream parser"
labels: ["type:feature", "area:core", "area:protocol", "priority:p0"]
milestone: "M1 - BMAP Core"
depends_on: ["QC-01"]
---
## Goal

Implement the pure-Swift BMAP packet model and a robust parser that turns notification byte
streams into individual packets without losing or merging packets.

## Context

- `BmapCore` has Foundation only — no CoreBluetooth/IOBluetooth imports.
- Packet layout: `[block, function, flags, length, payload...]`; `flags = (device<<6)|(port<<4)|operator`.
- Operators: `set=0, get=1, setGet=2, status=3, error=4, start=5, result=6, processing=7`.
- Address is `(block: UInt8, function: UInt8)`, with debug formatting `"31.3"` (decimal) and wire
  formatting `1F 03` (hex). Document both and avoid mixing them in APIs/logs.
- Error payload byte 0: 1 Length, 2 Checksum, 3 FBlockNotSupp, 4 FuncNotSupp, 5 OpNotSupp,
  6 InvalidData, 7 DataUnavailable, 8 Runtime, 9 Timeout, 10 InvalidState, 11 DeviceNotFound,
  12 Busy, 255 FblockSpecific. Unknown codes must decode losslessly, not crash.

## Scope

- [ ] `Packet` value type (`Equatable, Sendable, Hashable`): block, function, device, port,
      operator, payload `[UInt8]`; `encoded() -> [UInt8]` with length validation (≤255);
      `init?(decoding:)` that rejects truncated/oversized packets.
- [ ] `Operator` enum with unknown raw values preserved or lossless error (decide and document).
- [ ] `BmapErrorCode` mapping and `BmapResponse` type (request address, operator, payload,
      decoded error when operator is `.error`).
- [ ] `PacketStreamParser`: append received bytes, emit zero or more complete packets, retain
      partial packet across feeds, reject/record malformed length with a recoverable error.
      Must handle multiple packets in one notification and one packet split across notifications.
- [ ] Header/byte utility helpers (`hexString`, debug description, address parsing/formatting).
- [ ] Unit tests: golden encodings for GET battery (`02 02 01 00`), GET mode (`1F 03 01 00`),
      START mode (`1F 03 05 02 02 00`), 0-length GET, max-length payload, malformed/truncated
      headers, multiple concatenated packets, byte-by-byte feeding, unknown operators/errors.

## Acceptance criteria

- [ ] All tests pass; no force unwraps on untrusted input; parser never loops infinitely on junk.
- [ ] Public API documented with doc comments, including decimal-vs-hex address notation.
- [ ] No Bluetooth imports in `BmapCore`.
- [ ] Fixtures/tests use bytes from public protocol docs; real captures from {{QC-02}} included if
      available.

## Out of scope

BLE segmentation ({{QC-04}}), typed decoders/commands ({{QC-05}}), transport, timeouts/matching.
