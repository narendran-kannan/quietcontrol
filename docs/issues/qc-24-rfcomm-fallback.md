---
id: QC-24
title: "[M6] Optional RFCOMM fallback transport behind a setting"
labels: ["type:feature", "area:ble", "area:core", "priority:p2", "hardware-needed"]
milestone: "M6 - Automation & Differentiators (v0.4)"
depends_on: ["QC-08"]
---
## Goal

Add an opt-in Classic Bluetooth RFCOMM transport as a fallback when BLE is unavailable or blocked,
making QuietControl strictly more flexible than ANCBuddy (BLE-only) while preserving BLE-first
behaviour and never silently taking over the Mac's audio link.

## Context

- BMAP also runs over Bluetooth Classic SPP/RFCOMM: same BMAP packets, no BLE segment header.
  Community findings:
  - QC Ultra channel 2 is the control channel (`NightMachinery/bosectl` discovers the SPP service
    UUID `0x1101` channel via `IOBluetoothDevice.services`, falling back to known channel 2;
    `egno/cans` `RFCOMMTransport.swift` and `bose-switcher` are MIT Swift references).
  - Opening RFCOMM can bring up the Classic baseband link, wake headphones, and hand them the Mac's
    audio; ANCBuddy avoids this by using BLE. So RFCOMM must be **opt-in** ("Allow Classic fallback")
    and only used if BLE fails or user explicitly chooses Classic in diagnostics.
  - Only one RFCOMM client at a time across hosts; while phone/Bose app holds it, open fails after
    ~5 s with `kIOReturnError`/similar. First write sometimes fails with `kIOReturnUnderrun` —
    retry safe (nothing sent) a few times with small delays.
  - Raw framing: write packet bytes directly (`[block,function,flags,length,payload]`); read stream
    may deliver partial/multiple packets → feed `PacketStreamParser` directly. No segmentation.
- Naming/placement: new module `BmapRFCOMM` (IOBluetooth) implementing `BmapTransport`; pure logic
  (fallback selection, retry policy, framing) testable; IOBluetooth wrapper hardware-tested.

## Scope

- [ ] `BmapRFCOMMLink`: find paired Bose device (by persisted address/name, or IOBluetooth paired
      devices with SPP service; match target from BLE UUID if known), resolve channel (SDP serial
      port record, fallback 2), open RFCOMM channel, background read loop delivering bytes into
      notification stream, write with retry for underrun, close cleanly, error mapping
      (busy/refused/timeout/not paired).
- [ ] `BmapTransport` conformance: no BLE segmentation; packet bytes straight through; same stream
      semantics as BLE link so `BmapLink`/`HeadphoneSession` work unchanged (test with fake).
- [ ] Transport selection policy: BLE default; if BLE connect fails and fallback enabled in settings
      (default off? recommended: prefer BLE, fallback allowed when enabled), try RFCOMM only on
      explicit user permission/primary failure with clear message; user setting "Connection:
      Prefer Bluetooth LE / Allow Classic fallback" in Settings/diagnostics; never open RFCOMM just
      to poll when idle unless configured.
- [ ] UI: diagnostics/connection preference toggle with explanation of trade-offs; error copy when
      Classic channel busy ("Quit Bose app/other tool or use BLE"); no auto-connect audio surprises.
- [ ] Tests: fallback policy truth table; underrun retry schedule with fake clock; packet stream
      with partial/multiple packets; fake transport round-trip through `BmapLink`; connection-busy
      error mapping. Hardware verify: RFCOMM probe read battery/mode, mode switch, coexist/refusal
      message when another client holds channel.
- [ ] Attribution: if adapting code from `egno/cans` RFCOMMTransport or `NightMachinery/bosectl`
      Session.swift / `bose-switcher`, record in `THIRD_PARTY_NOTICES.md`; prefer original
      implementation guided by references.

## Acceptance criteria

- [ ] With fallback disabled/off, no RFCOMM/IOBluetooth connection attempt is made by default.
- [ ] With fallback enabled and BLE unavailable, the app connects over RFCOMM, reads battery/mode,
      switches modes, and reports clear errors when the channel is busy.
- [ ] Same session/request-broker code works over both transports (no duplicated protocol logic).
- [ ] Tests cover policy, retry, framing, and busy/refused scenarios.

## Out of scope

Replacing BLE as default, auto-connecting Bluetooth audio for polling, USB HID, BlueZ/Linux
support, RFCOMM-specific workarounds beyond retry/error messaging.
