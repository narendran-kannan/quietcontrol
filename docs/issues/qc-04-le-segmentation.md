---
id: QC-04
title: "[M1] BmapCore: LE segmentation and reassembly"
labels: ["type:feature", "area:core", "area:protocol", "priority:p0"]
milestone: "M1 - BMAP Core"
depends_on: ["QC-03"]
---
## Goal

Implement the BLE transport framing used by Bose's BMAP GATT service: splitting outbound packet
bytes into ≤20-byte writes and reassembling inbound notifications into complete packet byte runs.

## Context

- Each segment = 1 header byte + up to 19 packet bytes.
- Header: high nibble = index of the **last** segment (`maxIndex`), low nibble = index of **this**
  segment. Single-segment packet → `0x00`.
- The header byte belongs to the BLE chunk. `BmapCore` packet bytes are the raw BMAP packet; the
  transport must not prepend an extra `0x00` framing byte. (ANCBuddy's `00 1F 0A 01 00` is
  [header 0x00] + `1F 0A 01 00` on the wire.)
- A notification may contain several segments? No — each write/notification is one segment; a
  packet may require multiple notifications. A single notification could theoretically carry one
  segment only; still feed reassembled bytes into `PacketStreamParser` to handle concatenated
  packets from a stream.

## Scope

- [ ] `LESegmenter.split(_ packetBytes: [UInt8]) -> [[UInt8]]`: chunks of 19; header
      `(maxIndex << 4) | index`; single chunk → `[0x00] + bytes`; empty input handling defined.
- [ ] `LESegmentReassembler`: `mutating func feed(_ segment: [UInt8]) -> ReassemblyEvent`
      (need more / complete bytes / error). Handle: single segment, in-order multi-segment,
      out-of-order segments (buffer by index), duplicate segment, missing segment followed by new
      packet, inconsistent maxIndex, index > max, empty segment, trailing data.
- [ ] Define recovery: on malformed/inconsistent header, drop partial packet and return an error
      event without corrupting subsequent packets.
- [ ] Integration helper that pipes reassembled bytes through `PacketStreamParser` and yields
      packets; reject packets whose declared payload length exceeds reassembled data (parser's job).
- [ ] Tests: 0/1/5/18/19/20/38/39/40/255/256 packet lengths, exact chunk contents/headers,
      round-trip property, out-of-order, duplicates, missing, inconsistent headers, two packets back
      to back, interleaved error then valid packet.

## Acceptance criteria

- [ ] Round-trip tests pass for all lengths; segment count matches `ceil(len/19)` (empty → 1).
- [ ] Reassembler is robust to hostile/malformed input and bounded in memory (cap max segments).
- [ ] Documented in `docs/BMAP.md` draft or source doc comments with wire example:
      `-> 00 02 02 01 00`, `<- 00 02 02 03 04 32 ff ff 00`.

## Out of scope

CoreBluetooth writes/notifications ({{QC-06}}), request matching/timeouts ({{QC-07}}), typed
payload parsing ({{QC-05}}).
