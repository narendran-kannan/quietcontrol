# BMAP protocol reference

Maintained reference for the subset of Bose BMAP used by QuietControl, plus
related protocol facts that are implemented, probed, or deliberately avoided.
It is grounded in the Swift sources under `Sources/BmapCore` and
`Sources/BmapSession`, the sanitized hardware smoking log in
[`hardware-notes.md`](hardware-notes.md), and the research snapshot in
[`ANALYSIS_AND_PLAN.md`](ANALYSIS_AND_PLAN.md) §3.

Nothing in this document is a claim of vendor documentation. Where a fact has
only been exercised in the `VirtualHeadphone` simulator or checked against
synthetic fixtures, it is labelled **simulated/fixture**; where it was observed
on real hardware it names the device and firmware. The only live-tested
hardware so far is:

- **QuietComfort Ultra Headphones (Gen 1)** — product ID `0x4066`
  (`16486`), variant `0x01`, firmware `1.6.7+g6ebabd2`, on macOS 27.

Gen 2 headphones (`0x4082`) and QC Ultra Earbuds 2 (`0x4062`) are defined in the
capability matrix but remain **hardware-unverified**. Do not present simulated
results as hardware verification.

## Notation and wire format

- **Address notation:** docs, logs and `BmapAddress.description` use **decimal**
  `block.function` (for example `31.3`). The wire bytes are **hexadecimal**
  (`1F 03`), shown by `BmapAddress.wireDescription`. Never mix the two in one
  address; `14` decimal is `0E` hex and `31` decimal is `1F` hex.
- **Byte notation:** all hex dumps are space-separated uppercase bytes. The
  leading BLE segment byte is written separately (see [BLE transport](#ble-transport)).
- **Address parse helpers:** `BmapAddress(parsing:)` parses decimal `31.3`;
  `BmapAddress(wireHex:)` parses `"1F 03"`/`"1f03"`.

Every BMAP packet is:

```
offset  size  meaning
0       1     block (function block ID)
1       1     function ID
2       1     flags = (device << 6) | (port << 4) | operator
3       1     payload length (0...255)
4..     N     payload
```

- Maximum payload length is 255 bytes; a complete packet is at most 259 bytes.
- `device` and `port` are 2-bit fields (`0...3`), normally `0`; `BmapPacket`
  masks incoming values to 2 bits.
- The low nibble of `flags` is the operator (`0...7` defined). Operators
  `8...15` are preserved when decoding but rejected when encoding a known
  request; unknown error codes are preserved losslessly.

### Operators

| Value | Name | Role and request/response expectation |
|---:|---|---|
| 0 | `SET` | Auth-gated write. **QuietControl never sends plain `SET`**; `BmapLink` rejects it with `.invalidRequest`. |
| 1 | `GET` | Read; answered by `STATUS` (or `ERROR`). |
| 2 | `SETGET` | Write-and-return/reply; answered by `STATUS` (usually an echo, but see `1.7` below). |
| 3 | `STATUS` | Device state reply; also used for unsolicited pushes. |
| 4 | `ERROR` | Failure; payload byte 0 is an error code (table below). |
| 5 | `START` | Action/command; answered by `PROCESSING` and/or `RESULT`, sometimes `STATUS` stream or `ERROR`. |
| 6 | `RESULT` | Terminal result of a `START`. |
| 7 | `PROCESSING` | Interim acknowledgement of a `START`; may precede `RESULT`, a `STATUS` stream, or an eventual `ERROR`. |

### Error codes (`ERROR` payload byte 0)

`BmapErrorCode` preserves unknown values and any extra bytes. Mapping to
`BmapProtocolErrorKind` is stable in `Sources/BmapLink/BmapLinkError.swift`.

| Code | Name | Notes |
|---:|---|---|
| 1 | `Length` | Payload/length format problem. |
| 2 | `Checksum` | Checksum failure. |
| 3 | `FBlockNotSupported` | Block not supported by this product/firmware. |
| 4 | `FuncNotSupported` | Function not supported (e.g. `4.12` route and `31.10` on Gen 1). |
| 5 | `OpNotSupported` | Operation not supported; firmware also commonly returns this for auth-gated operations because BMAP has no separate auth-required code. Observed on Gen 1 `5.6` GET. |
| 6 | `InvalidData` | Invalid/unsupported request data; observed on Gen 1 `5.6` START with no AVRCP metadata. |
| 7 | `DataUnavailable` | Data not currently available. |
| 8 | `Runtime` | Runtime failure; `5.6` empty/"nothing playing" mapping is documented by the simulator. |
| 9 | `Timeout` | Device-side timeout. |
| 10 | `InvalidState` | State does not allow the operation. |
| 11 | `DeviceNotFound` | Target/device not found. |
| 12 | `Busy` | Device busy. |
| 255 | `FblockSpecific` | Block-specific detail; inspect `extraBytes` on `BmapResponseError`. |
| other | `Unknown(n)` | Preserved; never traps. |

### Request/response matching

`BmapLink` (`Sources/BmapLink`) is the single-flight request broker shared by
both transports. It serialises requests over one wire, matches responses by
`(block, function)` plus the expectation, and forwards unrelated packets to
`events`:

- `GET → STATUS` (`.status`), with optional payload filter.
- `SETGET → STATUS`: `.setGet(echo:)` requires byte-for-byte echo;
  `.setGetStatus` accepts the `STATUS` payload for caller validation (used by
  `1.7` because Gen 1 returns the updated 12-byte EQ profile). Matching-address
  `ERROR` still fails both forms.
- `START → RESULT` (`.result`), tolerance of interim `PROCESSING`; a same-address
  `STATUS` push is forwarded and never mistaken for the result.
- `.resultOrStatus` for `4.12` (RESULT or STATUS, whichever arrives first).
- `.processingOrResult` for `4.1`/`4.2` acknowledgement (PROCESSING is normal, then
  poll `4.5`/`5.1`).
- `.statusStream(quietWindow:stopAfter:)` for `5.6` (collects consecutive STATUS
  records; tolerates interim `PROCESSING` without counting it or resetting the
  quiet window; completes on `stopAfter` records or quiet window; overall timeout
  bounds the whole collection).
- A matching-address `ERROR` fails the pending request. Malformed/empty error
  payloads are typed failures.
- Optional `drainBefore` waits the configured drain window (`50 ms` default) and
  routes stale packets to `events` before sending. Same-address unsolicited
  `STATUS` pushes arriving after the send cannot be distinguished from a GET
  reply by the wire format alone; callers use payload filters or separate
  addresses when this matters.

Session defaults (`Sources/BmapSession/SessionConfiguration.swift`): connect
timeout 10 s, read probes 4 s, mode switch 4 s + 1 s single read-back,
reconnect immediate retry then 1 s/2 s/4 s/8 s/16 s/30 s cap, idle release 45 s.
Per-operation timeouts are listed in the operation notes below.

`BmapLink` does **not** log or persist packets by default. Tracing is an
opt-in closure; `BmapTraceEvent.redactingPayload()` replaces payload bytes.
Raw traces must be sanitized before sharing (see
[`HARDWARE_TESTING.md`](HARDWARE_TESTING.md)).

## Transport overview

### BLE transport (default)

- **Service:** FEBE `0000FEBE-0000-1000-8000-00805F9B34FB`.
- **Characteristics:**
  - secure: `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8` (requires an encrypted/bonded link)
  - unsecure fallback: `D417C028-9818-4354-99D1-2AC09D074591`
- **Selection:** a candidate must support notify + write-without-response.
  `auto` ranks secure first and falls back to unsecure only if the secure
  characteristic is missing/unusable or notifications cannot be enabled; the
  selected role/UUID is captured in diagnostics. `quietcontrol-probe` can force
  `secure` or `unsecure`. Gen 1 live runs selected the secure characteristic;
  the unsecure path has not been exercised live.
- **Discovery order** (`Sources/BmapBLE/BmapBLECentral.swift`):
  1. cached/known peripheral by preferred UUID if supplied;
  2. already-connected peripherals advertising FEBE;
  3. scan filtered by the FEBE service UUID;
  4. broad scan matched by Bose manufacturer data (company ID `0x009E`,
     little-endian on air) or Bose-like advertised/peripheral name.
  Model detection never uses the advertised name; identity comes only from
  `0.3`/`0.5`.
- **Connection setup:** connect, discover FEBE, discover characteristics, choose
  a candidate, enable notifications, wait for notification confirmation, then
  allow the first request. Creating `BmapBLECentral` does not create a
  `CBCentralManager`; Bluetooth permission is only requested on the first
  connect. One attempt owns serialized state; timeout/cancel cleans up exactly
  once.
- **Writes:** `CBPeripheral.writeValue(..., type: .withoutResponse)` per segment.
  Notifications on the selected characteristic are reassembled before parsing.

### LE segmentation/reassembly

Each BLE write/notification chunk is one framing byte plus up to **19** raw
BMAP packet bytes:

```
header = (lastSegmentIndex << 4) | currentSegmentIndex
```

- Single-segment packet: header `0x00`.
- A 40-byte packet has three segments with headers `0x20`, `0x21`, `0x22`.
- Four-bit fields limit a sequence to 16 segments = 304 packet bytes; the BMAP
  maximum of 259 bytes is 14 segments, so valid BMAP packets always fit.
- The transport must **not** prepend a second `0x00` framing byte; the header
  belongs only to the BLE chunk. `BmapCore` packet bytes remain raw
  `[block, function, flags, length, payload]`.
- `LESegmentReassembler` buffers out-of-order segments (bounded to 16 segments /
  304 bytes) and recovers with typed errors for empty, oversized, out-of-range,
  inconsistent-last-index, duplicate, or missing segments. A new index-0 segment
  while a partial packet is active restarts with the new packet after reporting
  the missing segment.
- `PacketStreamParser` parses concatenated/malformed raw packet runs with
  forward progress and resync; malformed lengths/packets produce error events
  instead of trapping.
- Inbound notification fragments that are not a complete reassembled packet are
  dropped/ignored rather than crashing. Live Gen 1 `0.3`/`0.5`/`2.2`/`31.3`
  replies all fit in one segment; multi-segment reassembly is covered by unit
  tests with a fake transport.

### Classic RFCOMM fallback (optional, off by default)

Implemented by `Sources/BmapRFCOMM` with `IOBluetooth`, behind the
`ConnectionSettings` opt-in (`connection.json`, default `false`). BLE stays the
default; RFCOMM is attempted only after a non-cancellation BLE connection failure
when fallback is enabled, or via the explicit **Connect via Classic** action.
Opening RFCOMM can bring up the Classic baseband/audio link, wake headphones,
and fails while another host/process (for example the Bose phone app) holds the
control channel.

- **Discovery/resolution:** paired Classic devices are looked up in order:
  persisted address → persisted name → paired SPP device (`0x1101`) that looks
  Bose-like → any paired SPP device → Bose-like paired device; otherwise
  `.notPaired`. The RFCOMM channel comes from the SDP serial-port service
  (`0x1101`) when it yields a channel in `1...30`; otherwise the documented
  fallback **channel 2** is used. Gen 1 live SDP exposed SPP `0x1101` on channel
  2.
- **Framing:** raw BMAP packet bytes are written unchanged with **no LE
  segmentation**; inbound RFCOMM byte chunks go through `PacketStreamParser`
  (partial/multiple packets and resync). Events and link diagnostics use
  `transport=rfcomm`, channel and discovery/channel-source provenance
  (`sdp` or `fallback-2`). No BLE advertised-name/peripheral identifier is
  carried for RFCOMM.
- **Open/close:** `openRFCOMMChannelAsync` with an explicit timeout (default
  `6 s`, capped by the caller). On Gen 1 the open completes in ~100–240 ms when
  free. A local holder produced our 6 s open timeout rather than
  `kIOReturnError`. **Important live finding:** do not call `setDelegate(self)`
  inside `rfcommChannelOpenComplete`; IOBluetooth treats delegate reassignment
  on an open channel as another open completion, recursing hundreds of
  thousands of times and closing the channel. The opener installs the delegate
  once and teardown calls `setDelegate(nil)`.
- **Single client:** `RFCOMMClientGate` allows one RFCOMM client at a time.
  Classic failure is terminal for that attempt with no automatic retry loop;
  busy/refused/not-paired/channel-unavailable/timeout map to typed copy.
  `kIOReturnError` after ≥3 s on open maps to `.channelBusy`; short errors map
  to `.connectionRefused`. The held-channel live smoke observed our open timeout;
  the cross-host `kIOReturnError` → busy path remains unit-tested pending a
  phone/Bose-app holder smoke.
- **Write retry:** only `kIOReturnUnderrun` is retried (per `writeSync` contract
  nothing was sent); default delays 50/100/200 ms, at most 4 attempts. Other
  write errors fail immediately.
- **Hardware status:** Gen 1 live verified off-by-default (zero RFCOMM
  attempts), explicit Classic connect over channel 2, product/battery/mode reads,
  mode switch and restore over RFCOMM, corrupt `connection.json` recovery, and
  a held-channel open timeout with no retry loop. Automatic BLE-failure fallback
  and cross-host phone/Bose-app busy copy remain unverified live.

## Listening-mode values (`31.3`)

| Raw byte | Meaning |
|---:|---|
| `0x00` | Quiet (saved preset) |
| `0x01` | Aware (saved preset) |
| `0x02` | Immersion (saved preset) |
| `0x03` | Cinema (saved preset, read-only in this app) |
| `0x04...0x0A` | Custom slots (read-only in this app) |
| `0xFF` | Live-modified / no saved preset; **never sent in START** |
| other | Unknown; surfaced honestly, never guessed |

`BmapValidation` accepts only `0...10` for `31.3` START / `31.6` GET and only
`0`/`1` for the `announce` byte. A fresh `31.3` GET is required for confirmed
state; timeouts may do one bounded read-back GET and never retry writes.
`0xFF` is resolved read-only for Immersive Audio only when `5.15`/`31.10`
read-back yields a supported Still/Motion; otherwise the UI shows the generic
modified banner with no preset highlighted.

## Operation reference

Only operations actually referenced by the code, request builders, simulator,
or research/hardware notes are listed. See `Sources/BmapCore/BmapRequests.swift`
for builders and `Sources/VirtualHeadphone` for simulator responders.

| Address (dec / wire) | Op | Request payload | Response / shape | Verification status | Evidence / tests | Safety notes |
|---|---|---|---|---|---|---|
| `0.3` / `00 03` | GET | empty | `STATUS` `[id_hi, id_lo, variant]` (3 bytes) | **Hardware-verified Gen 1**: `0x4066`, variant `0x01` | hardware-notes 2026-12-16/17; `Fixtures/ble/*product-id*`; `BmapCoreTests` `ProbeProtocolTests` | Model identity source; never infer from advertised name. |
| `0.5` / `00 05` | GET | empty | `STATUS` ASCII/UTF-8 firmware, optional NUL terminator | **Hardware-verified Gen 1**: `1.6.7+g6ebabd2` | hardware-notes 2026-12-16/17; `Fixtures/ble/*firmware*` | Firmware string includes build suffix. Capability resolver accepts it but currently keys on product ID only. |
| `1.7` / `01 07` | GET | empty | `STATUS` 12 bytes = `[min, max, current, band] × 3`, signed bytes `-10...+10`, bands 0 bass / 1 mid / 2 treble | **Hardware-verified Gen 1** (Flat initial, signed values, reset) | hardware-notes #15; `Fixtures/core/eq-profile-signed.json`; `EQControl.swift`; `EQSessionTests`/`EQAppModelTests` | Reject empty/short/duplicate-band/out-of-range; preserve device min/max. |
| `1.7` / `01 07` | SETGET | `[signed_value, band]` (e.g. `[04 00]` for Bass +4; `-10` = `F6`) | **Gen 1 hardware returns updated 12-byte EQ profile**, not just `[value, band]` (e.g. Bass +4 → `F6 0A 04 00 F6 0A 00 01 F6 0A 00 02`). Two-byte exact echo is also accepted. | **Hardware-verified Gen 1**: sequential preset apply, single band, negative value, Reset Flat; read-back + sibling check | hardware-notes #15; `EQControl.swift`; `ResponseExpectation.setGetStatus`; `EQAppModelTests`/`EQSessionTests` | Must validate updated profile (target + unchanged siblings) or exact echo, then independent `1.7` GET read-back. Never send plain SET; no clamping at session layer; stop on first failure. |
| `2.2` / `02 02` | GET | empty | `STATUS` records of 4 bytes each: `[percent, minutes_hi, minutes_lo, component]` | **Hardware-verified Gen 1**: single primary component 0 (e.g. 60% then 40%/50% on later runs), minutes `FFFF` unknown. Multi-component right/left/case/combined is **simulated/fixture only** (Earbuds 2 unverified). | hardware-notes 2026-12-16, #20, #24; `Fixtures/ble/*battery*`, `Fixtures/core/battery-multi.json`; `BatterySnapshotTests`/`BatteryChargingSessionTests` | `FF` percent = unknown, `FFFF` minutes = unknown; component 0 primary/headphones, 1 right, 2 left, 3 case, 4 combined, unknown preserved. Aggregate never uses case; unknown never becomes `0%`. Unsolicited `2.2` STATUS pushes accepted only from current ready link/generation. |
| `2.5` / `02 05` | GET | empty | `STATUS` 1 byte: `00` on battery, `01` charging cable connected | **Hardware-verified Gen 1**: `STATUS [00]` = on battery. Earbuds/`01` unverified live. | hardware-notes #20; `Fixtures/core/charging.json`; `BatteryChargingSessionTests` | `01` means cable connected, not measured charge rate. Read-only; empty/multi-byte/other values malformed. Unsupported codes 3/4/5 map to unsupported. |
| `4.1` / `04 01` | START | `[00, addr×6]` connect a remembered host | Typically `PROCESSING` only, then poll `4.5` linked bit / `5.1` active source; errors typed | **Simulated/fixture only**; live Gen 1 had no remembered-host target (`4.4`/`4.5` timed out) | `BmapRequests.startHostConnect`; `AudioSourceSwitching.swift`; `VirtualHeadphone`; `AudioSourceSwitchingSessionTests`/`AudioSourcesSwitchAppModelTests` | Only sent as explicit user-consented switch (after fresh read-only snapshot); 4 s ack timeout, up to 15 s connect/takeover polling, no silent disconnect. |
| `4.2` / `04 02` | START | `[addr×6]` disconnect a host | Typically `PROCESSING` only; poll/confirm via `5.1`/`4.5` | **Simulated/fixture only** | `BmapRequests.startHostDisconnect`; `AudioSourceSwitching.swift`; VirtualHeadphone tests | Only sent after explicit `.disconnectHost(exactHost)` consent when `4.12` routing is unsupported; stale/mismatched consent sends nothing. Never silent. |
| `4.4` / `04 04` | GET | empty | `STATUS` optional header byte + NUL/6-byte addresses (e.g. `[01 addr1 addr2]`) | **Gen 1 live timed out** (no incoming packet, 4 s/8 s probes, empty or `[00]` payload). Decoder/simulated multi-host path simulated/fixture only. | hardware-notes #16/#17; `Fixtures/core/host-list.json`; `BmapDecoders.HostList`; `AudioSourcesSessionTests`/`VirtualHeadphoneAudioSourcesReadModelTests` | Read-only. Canonicalize/dedupe/sort addresses; preserve raw order; reject partial trailing address. Do not guess hosts when timed out. |
| `4.5` / `04 05` | GET | `[addr×6]` | `STATUS` `[addr×6, status, byte7, byte8, name...]` (min 9 bytes; bit 0 of status = linked) | **Gen 1 live timed out** with active address (8 s timeout). Decoder/simulated metadata pass simulated/fixture only. | hardware-notes #16; `Fixtures/core/host-info.json`; `BmapDecoders.HostInfo`; `AudioSourcesSessionTests` | Name is display-only and privacy-sensitive; NUL/empty/invalid UTF-8 → nil; other status bits not invented. `isLinked = status & 0x01`. |
| `4.8` / `04 08` | GET | empty | `STATUS` `[phase]` (1 byte; 0 idle, 1 pairing; other unknown) | **Hardware-verified Gen 1**: idle `[00]`, pairing `[01]`, read-back after cancel `[00]`. | hardware-notes #18; `Fixtures/core/pairing-state.json`; `Pairing.swift`; `PairingSessionTests`/`PairingAppModelTests` | Read-only polling bounded by confirm timeout; malformed/empty/>2 bytes rejected. |
| `4.8` / `04 08` | START | `[01]` enter pairing; `[00]` cancel | `PROCESSING` then `RESULT [state, confirmation]`; Gen 1 live: start `RESULT [01 01]`; cancel while pairing `RESULT [00 07]` (vendor byte 7); cancel while idle `RESULT [00 01]`. GET read-back confirms. | **Hardware-verified Gen 1** start/cancel-with-readback (after fix); simulated for PROCESSING-only/error cases | hardware-notes #18; `BmapRequests.setPairing`; `Pairing.swift`; `PairingSessionTests` | RESULT confirms only matching phase + confirmation `1` (or 1-byte `[state]`). Non-1 non-zero confirmation (e.g. `07`) is confirmed via bounded read-only `4.8` GET read-back; zero/mismatch/failed read-back → typed unconfirmed. No other register written. Error 3/4/5 marks unsupported for generation. Disconnect/quit does not send extra cancel. |
| `4.9` / `04 09` | GET | empty | `STATUS` exactly 6-byte local Bluetooth address | **Hardware-verified Gen 1**: 6-byte STATUS in ~48 ms | hardware-notes #16; `BmapDecoders.LocalAddress`; `AudioSourcesSessionTests` | Cached per connection generation; used locally for This-Mac matching / CoreAudio UID matching. Malformed/unsupported cached as unavailable without guessing. |
| `4.12` / `04 0C` | START | `[82, addr×6]` route audio to host | Gen 1 live: `ERROR [04]` (`FuncNotSupported`). Simulator supports `RESULT [..]` 7 bytes ending target, `STATUS` 8 bytes last 6 target, or error 3/4/5. | **Hardware-verified Gen 1 = unsupported**. Success path simulated/fixture only. | hardware-notes #17 (controlled probe); `AudioSourceSwitching.swift`; `ResponseExpectation.resultOrStatus`; `VirtualHeadphone` tests | Capability-gated per connection generation; errors 3/4/5 mark routing unsupported and reset on reconnect. Never retries unsupported `4.12`; fallback to `4.1`/`4.2` with explicit consent. Confirmation requires fresh `5.1` activeAddress == target within 5 s. |
| `4.14` / `04 0E` | GET | empty | Gen 1 live: 1-byte `STATUS [00]` (~60 ms). Semantics unknown. | **Probe-only**; not decoded or used by app/session/reader. | hardware-notes #16; `BmapRequests.getAudioSourcesMetadataReadOnlyProbe`; `quietcontrol-probe --probe-4-14` | Informational only; no payload meaning assumed; app never sends it. Do not depend on it. |
| `5.1` / `05 01` | GET | empty | `STATUS` `[supported_hi, supported_lo, type, addr×6...]`; type 0 none, 1 Bluetooth, 2 auxiliary; count-style firmware heuristic accepted | **Hardware-verified Gen 1**: 9-byte payload with type 1 + one address in ~43 ms. Multi-address/count-style simulated/fixture only. | hardware-notes #16; `Fixtures/core/active-source.json`; `BmapDecoders.AudioSource`; `VirtualHeadphoneAudioSourceTests` | First complete Bluetooth address = deterministic `activeAddress`; `activeReported` false for unknown/address-less so UI says unreported; reject partial trailing addresses. Read-only. |
| `5.6` / `05 06` | GET | empty (diagnostic helper) | Gen 1 live: `ERROR [05]` (`OpNotSupported`). Simulator returns title attribute for the synthetic layout. | **Hardware-verified Gen 1 error**; app does not use GET. | hardware-notes #23; `BmapRequests.getNowPlayingTitle` | Diagnostic/unused builder; do not rely on GET. |
| `5.6` / `05 06` | START | `[00]` (documented enumeration request; `[]` and `[01]` were also probed) | Live Gen 1: `PROCESSING` (~56–89 ms) then ~1.5–2.5 s later `ERROR [06]` (`InvalidData`), no `STATUS` records; same for `[00]`, `[]`, `[01]`. Simulator produces `STATUS` attribute stream `[id, value...]`. | **Wire attribute layout unverified**; live Gen 1 maps to "Now playing unavailable" (non-retryable). | hardware-notes #23; `SMART_EQ.md`; `NowPlayingReader`/`NowPlayingDecoder`; `NowPlayingDecoderTests`/`NowPlayingSessionTests` | Requires title id `0` for a track; attributes: 0 title, 1 artist (probable), 2 album (probable), 3 track number, 4 total, 6 genre. No metadata writes; no retry loop; raw metadata kept in memory only, redacted in descriptions/logs. `ERROR Runtime` maps to no track. |
| `5.15` / `05 0F` | GET | empty | `STATUS` 1 byte spatial: `00` off, `01` Still/room, `02` Motion/head | **Hardware-verified Gen 1**: spatial read-back `0`/`1`/`2`, including after writes and mode change. Unsupported values preserved. | hardware-notes #14; `Fixtures/core/spatial-gen1.json`; `Gen1SpatialValidator`; `ImmersiveAudioSessionTests` | Strict 1-byte payload 0/1/2; read-only resolution; no guess for unknown. |
| `5.15` / `05 0F` | SETGET | 5 wire bytes `[05 0F 02 01 spatial]` (e.g. Still `05 0F 02 01 01`, Motion `05 0F 02 01 02`) | Gen 1 live: reply confirms spatial; read-back `5.15`; mode may detach to `31.3 = 0xFF` | **Hardware-verified Gen 1**: Still write, Motion write from modified, mode change away (no write) on firmware `1.6.7+g6ebabd2` | hardware-notes #14; `BmapRequests.setGetSpatialGen1`; `Gen1SpatialValidator`; `ImmersiveAudio.swift`; `ImmersiveAudioSessionTests` | Writes only when Immersion is confirmed active, typed Still/Motion, five-byte packet validator passes, echo + read-back confirm target, post-write mode check passes. On Gen 1, detaching `31.3` to `0xFF` with confirmed spatial is accepted as modified Immersion; Gen 2 remains strict (`31.3` must stay `2`). No fallback/retry write; concurrent sets rejected busy. No sibling/ANC fields in `5.15`; physical ANC/audio measurement not verified. |
| `31.3` / `1F 03` | GET | empty | `STATUS` 1-byte mode index (table above) | **Hardware-verified Gen 1**: Quiet `00`, Aware `01`, Immersion `02`, and `FF` observed after Still write. | hardware-notes 2026-12-16, #12, #14; `Fixtures/ble/*mode*`, `Fixtures/core/listening-mode-live-modified.json`; `ListeningModeSessionTests` | Strict 1-byte decode; `FF`/unknown/Cinema/custom handled without highlighting a preset. |
| `31.3` / `1F 03` | START | `[mode_index, announce]`; mode 0...10, announce 0/1 | `PROCESSING` tolerated, then `RESULT [mode_index]`; timeout → one bounded read-back GET | **Hardware-verified Gen 1**: Quiet/Aware/Immersion switches and read-back (BLE and RFCOMM) | hardware-notes #12, #24; `BmapRequests.startMode`; `HeadphoneSession.selectMode`; `ListeningModeSessionTests`/`ListeningModeAppModelTests` | Never send `0xFF` or invalid index; single-flight; no optimistic success; matching RESULT or one read-back confirms; mismatched/unconfirmed rolls back to prior confirmed mode. |
| `31.6` / `1F 06` | GET | `[index]` 0...10 | `STATUS` 48-byte mode record: name offset 6 length 32, `cnc` 42, `autoCNC` 43, `spatial` 44 (reserved 45), `wind` 46, `anc` 47 | **Hardware-unverified**: Gen 1 live `31.6` GETs timed out (hardware-notes #14). Decoder/simulator/fixture only; app does not use it for custom modes. | hardware-notes #14; `Fixtures/core/mode-config-custom.json`; `ModeConfig`; `RequestBuilderTests`/`TypedDecoderTests` | Read-only builder; 48-byte exact decode; unknown bytes preserved; not wired into UI. |
| `31.10` / `1F 0A` | GET | empty | `STATUS` 5-byte tuple `[cnc, autoCNC, spatial, windBlock, anc]` | **Hardware-verified Gen 1 = unsupported**: `ERROR` `FuncNotSupported`. Gen 2/Earbuds 2 unverified. | hardware-notes #14; `Fixtures/core/live-settings-gen2.json`; `AudioModesSettings`; `ImmersiveAudioSessionTests` | Read-only resolution allowed where path supported; unsupported/unknown values never guessed. |
| `31.10` / `1F 0A` | SETGET | 5-byte tuple, read-modify-write preserving `cnc`, `autoCNC`, `windBlock`, `anc` and changing only spatial | `STATUS` echo/read-back + post-write `31.3`; Gen 2 strict, Gen 1 path not supported | **Simulated/fixture only** (writes **disabled by default** for Gen 2/Earbuds; guarded builder only) | `AudioModesSettingsWriteGuard`; `ImmersiveSafety.swift`; `ImmersiveAudioSessionTests`; `VirtualHeadphone` safety scenarios | **Hazard:** writing while a preset is active can detach the mode (`31.3 → FF`) and leave ANC off. Guard requires Immersion active, `autoCNC == 0`, only spatial changes, target 0/1/2, verified echo + read-back + protected siblings unchanged, post-write mode check, no silent fallback; `unsafeSetGetLiveSettings` exists only for explicit unsafe tests/overrides and must not be used by production. |

### Battery grouping details (`2.2`)

`BatterySnapshot` groups records by component ID (never wire order), keeps
canonical component order, counts duplicate component IDs (first wins), and
selects the aggregate as: known combined `4` → lower known right `1`/left `2`
(lone known bud used; tie prefers right) → known primary `0` → unknown. Case
`3` and unknown IDs never contribute to the aggregate. `percent == 0xFF` is
unknown (`nil`), never `0%`; `minutes == 0xFFFF` is unknown. Headphones use the
single primary record; the grouped Right/Left/Case UI and charging indicator are
for `0x4062` and generic multi-record devices and remain hardware-unverified.

### Ambiguous/edge notes

- **`4.4`/`4.5` timeouts on Gen 1:** the live firmware answered `5.1`/`4.9` but
  never answered `4.4` or `4.5` (with empty payload or `[00]` probe). The app
  reports partial failure and guesses no hosts or switching targets.
- **`4.14`:** only a 1-byte `[00]` STATUS was observed; semantics unknown. It
  is intentionally probe-only and does not appear in production request flows.
- **`5.6`:** the simulator's `[attributeID, value...]` layout (UTF-8 text,
  ASCII-decimal numeric fields; title id 0, track 3, total 4, genre 6 from
  community notes; artist 1 and album 2 probable) is an approximation. Real
  Gen 1 firmware returned `PROCESSING` then `InvalidData` for the tested
  payloads. Update this document and the decoder if real records are captured.
- **`31.10` vs `5.15`:** Gen 1 uses `5.15` spatial; Gen 2/Earbuds use guarded
  `31.10` live settings. Gen 1 answered `31.10` GET with `FuncNotSupported`.
- **`31.1` auth caveat:** community notes report `31.1` mode listing requires
  authentication on Gen 1 (for example from `egno/cans`); QuietControl does not
  implement `31.1`, authentication, or Bose cloud sign-in. Use `31.3` GET and
  `31.6` read-only probing instead.
- **Mode `0xFF`:** means live-modified/unknown, not a saved preset. It is
  reported honestly and never sent in START. In Immersive Audio, `0xFF` is
  resolved read-only via `5.15`/`31.10` when possible and displayed as
  "Modified — Immersive (Still/Motion)" only if a supported spatial value is
  confirmed.

### Referenced but intentionally unimplemented/unsafe operations

| Address | Source | Why not used |
|---|---|---|
| `31.1` / `1F 01` | Community notes (`docs/ANALYSIS_AND_PLAN.md` §3.3) | Mode listing with `31.6` STATUS stream; reported auth-gated on Gen 1. Not implemented; avoid depending on it. |
| `9.2` / `09 02` | Community notes (push subscription) | Optional SETGET `[op, 4-byte mask]` for pushes; not implemented. QuietControl consumes unsolicited `STATUS` pushes for `2.2`/`31.3`/`4.8`/`31.10`/`5.15`/`5.1` on the ready link where observed, but does not subscribe via `9.2`. |
| `7.4` / `07 04` | Community notes (power off) | Not implemented; never power off a user's headphones from the app. |
| `5.3` / `05 03` | Community notes (media actions) | Not implemented; out of scope. |
| Plain `SET` (operator 0) | Protocol analysis | Auth-gated and unnecessary; `BmapLink` refuses to send it. |

## Device/firmware capability matrix

`DeviceCapabilityResolver` (`Sources/BmapSession/DeviceCapabilities.swift`) keys
the base matrix on the read-only `0.3` product ID (with firmware passed through
for future firmware-specific gates) and applies optional per-product overrides.
Unknown products are conservative: no listening modes, no audio sources, no
pairing, `.none` Immersive path, no configuration writes.

| Capability / feature | Gen 1 Headphones `0x4066` | Gen 2 Headphones `0x4082` | QC Ultra Earbuds 2 `0x4062` | Unknown product |
|---|---|---|---|---|
| Product identity | **HW-verified** `0x4066` variant `0x01`, firmware `1.6.7+g6ebabd2`; live on macOS 27 (BLE + Classic RFCOMM) | Profile only (fixture `product-id-gen2.json`), no hardware | Profile only, no hardware | Conservative unknown; no writes |
| Listening modes (`31.3`) | **HW-verified** Quiet/Aware/Immersion GET/START/read-back; `0xFF` observed after Still write | Implemented; **simulated only** | Implemented; **simulated only** | Disabled (`listeningModesSupported = false`) |
| Immersive path | `5.15` spatial (`spatialAudio5_15`), writes **enabled** (guarded) | `31.10` live settings (`audioModesSettings31_10`), writes **disabled by default**; read-only resolution allowed | `31.10` live settings, writes **disabled by default**; read-only resolution allowed | `.none`; writes disabled |
| Immersive (Still/Motion) | **HW-verified** `5.15` GET/SETGET Still & Motion, mode detach to `0xFF` accepted only after read-back; `31.10` GET `FuncNotSupported` | `31.10` guarded read-modify-write/refusal paths **simulated only**; `31.6` GET timed out on Gen 1 firmware | `31.10` guarded paths **simulated only**; `31.6` GET timed out on Gen 1 firmware | Unsupported |
| Manual 3-band EQ (`1.7`) | **HW-verified** GET/write (updated-profile reply), presets, reset, custom preset persistence | Implemented; **simulated only** | Implemented; **simulated only** | Not gated by capability today; EQ GET on unknown would be handled via typed failures; treat as unsupported/best effort only after verification |
| Battery (`2.2`) | **HW-verified** single primary record (minutes `FFFF` unknown) | Implemented; **simulated only** | Multi-component Right/Left/Case/Combined aggregate **simulated/fixture only**; hardware unverified | Read path available; aggregate unknown partial risks handled defensively |
| Charging (`2.5`) | **HW-verified** GET `[00]` on battery; headphones UI keeps single pill | Implemented; **simulated only** | Implemented; **simulated only** (per-bud/case/charging UI unverified) | Unsupported handled typed |
| Audio Sources read (`4.4`/`4.5`/`4.9`/`5.1`) | **HW-verified**: `5.1` active source and `4.9` local address work; **`4.4`/`4.5` GETs time out**; `4.14` `[00]` informational only | Implemented; **simulated only** | Implemented; **simulated only** | Disabled (`audioSourcesSupported = false`) |
| Source switching (`4.12` + `4.1`/`4.2` fallback) | **HW-verified unsupported**: `4.12` returns `ERROR 04` (`FuncNotSupported`); capability marked unsupported per connection; **success/fallback paths simulated only** (no remembered host on Gen 1) | Implemented; **simulated only** | Implemented; **simulated only** | Disabled |
| Pairing (`4.8`) | **HW-verified** idle GET, start/cancel GET read-back, cancel `RESULT [00 07]` handled via read-back; completing a new-device pairing/2-host pairing unverified | Implemented; **simulated only** | Implemented; **simulated only** | Disabled |
| Mac audio (CoreAudio) | **HW-verified** output enumeration, missing-output UI, default-output switch/read-back, Open Bluetooth Settings; **Bose Bluetooth output not exposed on test Mac** and renamed-output UID/name false-negative documented in hardware-notes #19/#20 | Same app path; hardware unverified | Same app path; hardware unverified | N/A |
| Rules engine (`#21`) | **HW-verified** frontmost-app rule apply/restore/manual override on Gen 1; microphone/Focus/audio-route triggers simulated/fake-provider only | Same app path; hardware unverified | Same app path; hardware unverified | Same app path; hardware unverified |
| Local Smart EQ (`5.6`) | **HW-verified unavailable path**: GET `ERROR 05`, START `PROCESSING` then `ERROR 06` `InvalidData`; UI shows "Now playing unavailable" and no writes. Raw metadata decode/mapped apply/fallback remain **simulated only**. | Implemented; **simulated only** | Implemented; **simulated only** | Same unavailable handling |
| Classic RFCOMM fallback | **HW-verified** opt-in off by default, explicit Classic connect via channel 2, reads/mode switch/restore over RFCOMM, corrupt settings recovery, held-channel timeout/no retry; automatic BLE-failure fallback and cross-host busy copy unit-tested pending smoke | Same app path; hardware unverified | Same app path; hardware unverified | Same app path; hardware unverified |
| Automation surface (`#22`) | Hotkeys live-verified on Gen 1 smoke; App Intents types compile/test but Shortcuts metadata/discovery and widget gallery **unverified without Xcode**; `widget-snapshot.json` fallback fix tested | Same app path | Same app path | Same app path |
| Network/telemetry | None by design; CI script and source guard forbid network APIs/endpoints (static GitHub links only opened in browser on user click) | Same | Same | Same |

Evidence references: `docs/hardware-notes.md` (dated 2026-12-16/17),
`Fixtures/ble/` (sanitized real Gen 1 captures),
`Fixtures/core/` (synthetic/marked-simulated payloads), and test targets listed
in [Tests](#tests-and-evidence).

## Sanitized examples and provenance

All captures below are from the sanitized Gen 1 hardware baseline
(`docs/hardware-notes.md`, `Fixtures/ble/`), except where marked synthetic.
No device name, serial number, or real Bluetooth address is included. Synthetic
addresses use the locally administered range `02:00:00:00:00:0N`.

### Gen 1 `0.3` product ID GET (hardware capture)

```
request packet:        00 03 01 00
BLE write segment:     00 00 03 01 00
BLE notify segment:    00 00 03 03 03 40 66 01
response packet:       00 03 03 03 40 66 01
payload:               40 66 01   -> product 0x4066, variant 0x01
```

### Gen 1 `0.5` firmware GET (hardware capture)

```
request packet:        00 05 01 00
BLE write segment:     00 00 05 01 00
BLE notify segment:    00 00 05 03 0E 31 2E 36 2E 37 2B 67 36 65 62 61 62 64 32
payload string:        1.6.7+g6ebabd2
```

### Gen 1 `2.2` battery GET (hardware capture)

```
request packet:        02 02 01 00
BLE write segment:     00 02 02 01 00
BLE notify segment:    00 02 02 03 04 3C FF FF 00
payload:               3C FF FF 00 -> 60%, remaining minutes unknown (0xFFFF), component 0
```

Later Gen 1 smoke runs recorded 50% and 40% (RFCOMM `[28 FF FF 00]`); the
RFCOMM hardware note writes `2.1` for that read, while the implemented battery
address is `2.2` — treat the `2.1` label as a note typo unless re-probed.

### Gen 1 `31.3` mode GET (hardware capture)

```
request packet:        1F 03 01 00
BLE write segment:     00 1F 03 01 00
BLE notify segment:    00 1F 03 03 01 00
payload:               00 -> Quiet (0)
```

### Gen 1 `1.7` EQ SETGET reply (sanitized hardware observation)

Request Bass +4: packet `01 07 02 02 04 00` (operator SETGET, payload
`[04 00]`). Observed reply payload (updated 12-byte profile, not `[04 00]`):

```
F6 0A 04 00   bass:   min -10, max 10, current +4, band 0
F6 0A 00 01   mid:    min -10, max 10, current  0, band 1
F6 0A 00 02   treble: min -10, max 10, current  0, band 2
```

The controller validates this reply (target band + unchanged siblings) and
then reads back `1.7`; it also accepts an exact two-byte `[value, band]` echo.

### Gen 1 `5.15` Immersive Still/Motion (hardware observation)

```
GET 5.15:      05 0F 01 00          -> STATUS payload [0..2]
SETGET Still:  05 0F 02 01 01       -> read-back [01], then 31.3 may become FF
SETGET Motion: 05 0F 02 01 02       -> read-back [02], then 31.3 returns 02
```

The `5.15` write is accepted only through the five-byte validator and guarded
flow; no sibling/ANC fields are in `5.15`.

### Gen 1 `4.8` pairing start/cancel (hardware observation)

```
GET 4.8 idle:            STATUS [00]
START 4.8 [01]:          PROCESSING -> RESULT [01 01]; GET read-back [01]
START 4.8 [00] (active): PROCESSING -> RESULT [00 07]; GET read-back [00]
START 4.8 [00] (idle):   RESULT [00 01]
```

Vendor confirmation byte `07` is confirmed with a bounded read-only `4.8` GET
read-back rather than accepted blindly.

### Gen 1 `4.12` route probe and `5.6` now-playing probe (hardware observation)

```
START 4.12 [82 <active addr x6>]  -> ERROR [04] FuncNotSupported (5.1 unchanged)
GET 5.6                           -> ERROR [05] OpNotSupported
START 5.6 [00] / [] / [01]        -> PROCESSING then ERROR [06] InvalidData (~1.5-2.5 s)
```

### Synthetic payload examples (fixtures, not hardware captures)

- `Fixtures/core/host-list.json`: `4.4` STATUS payload
  `01 02 00 00 00 00 01 02 00 00 00 00 02` with synthetic addresses
  `02:00:00:00:00:01`, `02:00:00:00:00:02`.
- `Fixtures/core/active-source.json`: `5.1` STATUS
  `00 01 01 02 00 00 00 00 01` → supported mask 1, type Bluetooth,
  active address `02:00:00:00:00:01`.
- `Fixtures/core/live-settings-gen2.json`: `31.10` STATUS
  `03 00 02 00 01` → `cnc=3, autoCNC=0, spatial=2 (Motion), windBlock=0, anc=1`
  — decoder test only; no write implied.
- `Fixtures/core/mode-config-custom.json`: synthetic 48-byte `31.6` record.

## Tests and evidence

| Area | Tests / fixtures |
|---|---|
| Packet codec, stream parser, LE segmentation/reassembly | `Tests/BmapCoreTests/PacketCodecTests.swift`, `LESegmentationTests.swift`, `BmapCoreTests.swift` |
| Request builders, validation, typed decoders, immutable fixtures | `Tests/BmapCoreTests/RequestBuilderTests.swift`, `TypedDecoderTests.swift`, `CoreFixtureTests.swift`, `SafetyValidatorTests.swift`, `ProbeProtocolTests.swift`, `BatterySnapshotTests.swift`, `AudioSourcesDecoderTests.swift` |
| Immersive safety (`31.10` guard, `5.15` validator, `0xFF`) | `Tests/BmapCoreTests/SafetyValidatorTests.swift`, `Tests/BmapSessionTests/ImmersiveAudioSessionTests.swift`, `Tests/QuietControlTests/ImmersiveAudioAppModelTests.swift` |
| BLE framing/central/characteristic selection | `Tests/BmapBLETests/BmapBLETests.swift`, `VirtualHeadphoneLoopTests.swift` |
| Link broker expectations/timeouts/streams/traces | `Tests/BmapLinkTests/BmapLinkTests.swift`, `VirtualHeadphoneLinkTests.swift` |
| Session lifecycle, reconnect, timeouts | `Tests/BmapSessionTests/BmapSessionTests.swift`, `ListeningModeSessionTests.swift`, `EQSessionTests.swift`, `AudioSourcesSessionTests.swift`, `AudioSourceSwitchingSessionTests.swift`, `PairingSessionTests.swift`, `BatterySessionTests.swift`, `BatteryChargingSessionTests.swift`, `NowPlayingSessionTests.swift`, `TransportSelectionSessionTests.swift` |
| VirtualHeadphone simulator and fault injection | `Tests/VirtualHeadphoneTests/*`, `Sources/VirtualHeadphone/*` |
| RFCOMM transport/resolution/retry/framing | `Tests/BmapRFCOMMTests/BmapRFCOMMTests.swift`, `Tests/BmapSessionTests/TransportSelectionSessionTests.swift` |
| App model/UI/presentation/source guards | `Tests/QuietControlTests/*` (including `QuietControlSourceGuardTests.swift` and `AppStringsTests.swift`) |
| Sanitized real Gen 1 fixtures | `Fixtures/ble/2026-12-16-qc-ultra-gen1-*.json` |
| Synthetic decoder fixtures | `Fixtures/core/*.json` (see `Fixtures/core/README.md`) |

Maintenance rule: when a new operation is implemented or a hardware capture is
obtained, update the operation table, capability matrix, sanitized example, and
evidence column together, and keep the provenance/sanitization policy in
[`HARDWARE_TESTING.md`](HARDWARE_TESTING.md) and
[`CONTRIBUTING.md`](../CONTRIBUTING.md).
