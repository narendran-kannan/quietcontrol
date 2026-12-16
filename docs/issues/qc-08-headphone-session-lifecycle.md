---
id: QC-08
title: "[M2] HeadphoneSession: lifecycle state machine, reconnect, idle disconnect, capability probing"
labels: ["type:feature", "area:ble", "area:core", "priority:p0", "hardware-needed"]
milestone: "M2 - BLE Transport & Session"
depends_on: ["QC-07"]
---
## Goal

Own the connection lifecycle above `BmapLink`: connecting, ready, automatic recovery after drops,
idle release, clean shutdown, and per-device capability detection used to feature-gate UI.

## Context

- ANCBuddy's `BoseSessionManager` serialises connections, retries once with a fresh connection
  after interruption, discards stale connections, and releases the control session cleanly on quit
  (see `docs/ANALYSIS_AND_PLAN.md` §2.3, §3.4).
- BLE sessions should not be held indefinitely when the panel is closed; releasing the link frees
  the headphones' LE slot for other tools. (Exact idle timeout is configurable; start at 45 s.)
- Capabilities differ by model/firmware: Immersive Gen 1 uses `5.15`; Gen 2 uses `31.10`; `4.12`
  routing is supported on some firmware only (FuncNotSupported elsewhere). Do not hard-code by
  model name alone; combine product ID + read/probe results, and allow per-device overrides later.

## Scope

- [ ] `SessionState` enum (e.g. `idle`, `connecting`, `ready(DeviceInfo)`, `reconnecting(attempt:)`,
      `unavailable(reason)`, `failed(reason)`), all transitions tested; publish via async stream /
      `@Observable` bridge (decide boundary; core session stays UI-independent).
- [ ] Connection policy:
  - on start: connect with timeout; on success read identity/capabilities;
  - on unexpected drop: one immediate fresh retry, then exponential backoff (e.g. 1s, 2s, 4s, 8s,
    max 30s) while "active" (panel open, operation pending, or recently active); stop when idle or
    user quits or Bluetooth unavailable;
  - `disconnectNow()` cancels discovery/connect/backoff and closes link; no further attempts;
  - idle disconnect timer (default 45 s, injectable) after no activity; any operation/panel open
    resets; closing releases link cleanly (and later transport closes peripheral).
- [ ] Capability snapshot: product ID (0.3), firmware (0.5), characteristic used, supported
      features computed from product ID + safe reads/probes:
  - listening modes, Immersive path `.spatialAudio5_15` vs `.audioModesSettings31_10` vs `.none`,
  - audio sources support, pairing support, earbuds battery components, `4.12` routing (unknown
    until attempted or via profile override).
  - Keep probing **read-only** and minimal at connect; never write during capability detection.
- [ ] Request convenience methods (or separate `HeadphoneController`) for battery, mode, etc.?
      Decide separation: session owns transport/lifecycle; typed operations may live in a
      `HeadphoneClient` built on `BmapLink` and share the state. Do not bloat the state machine.
- [ ] Integration with AppModel: expose `state`, `deviceInfo`, `capabilities`, `lastError`, and
      methods `activate()`, `deactivate()`, `retryNow()`.
- [ ] Logging of lifecycle transitions (subsystem/category) for hardware reports; redact identifiers.
- [ ] Tests: scripted drop at each phase, retry count/timing with fake clock, idle disconnect
      cancels in-flight, quit cleanly closes, Bluetooth off stops retries, capability matrix per
      product ID/path, no overlapping connections.

## Acceptance criteria

- [ ] Real hardware: connect, read identity/battery/mode, simulate drop (toggle Bluetooth/headphones
      off) and auto-recover after they return; quitting while connected leaves no stuck session.
- [ ] Virtual tests cover all listed scenarios deterministically.
- [ ] No unbounded retry loop; no connection attempt after `disconnectNow()`.
- [ ] Capability snapshot drives Immersive path selection used in {{QC-14}}.

## Out of scope

UI presentation ({{QC-10}}–{{QC-12}}), audio sources logic ({{QC-16}}), RFCOMM transport ({{QC-24}}).
