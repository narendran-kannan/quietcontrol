---
id: QC-07
title: "[M2] BmapLink: single-flight request broker, response collection, notifications, timeouts"
labels: ["type:feature", "area:ble", "area:core", "priority:p0"]
milestone: "M2 - BLE Transport & Session"
depends_on: ["QC-06"]
---
## Goal

Build the command layer between transports and `HeadphoneSession`: serialize requests, match
responses by `(block, function)` and expected operator, collect multi-response/quiet-window
results, handle unsolicited `STATUS` pushes, and enforce timeouts/cancellation.

## Context

This is where most BMAP bugs live. Protocol semantics from `docs/ANALYSIS_AND_PLAN.md` §3.2 and
community notes:

- `GET → STATUS`. `SETGET → STATUS` whose payload must be compared with the request (echo may be
  ignored by firmware). `START → RESULT` (possibly after `PROCESSING`), `PROCESSING`-only (then
  poll another function, e.g. host connect/disconnect), or a stream of `STATUS` records ending in a
  quiet period (listings/enumerations).
- An unsolicited `STATUS` push for the same function may arrive while a START/GET is pending and is
  **not** the answer.
- A single notification stream may contain multiple BMAP packets; `PacketStreamParser` handles that.
- ANCBuddy's approach: drain stale notifications before a request when state is uncertain, read
  with multi-slice timeouts (~3–4 s), and only report success when the expected confirmation
  matches. We want that behaviour with clearer structure.

## Scope

- [ ] `BmapLink` actor taking a `BmapTransport`. Public API sketch:
  - `func request(_ packet: Packet, expecting: ResponseExpectation, timeout: Duration) async throws -> BmapResponse`
  - `func collect(_ packets: [Packet], ... )` or specialized helpers for streams;
  - `var events: AsyncStream<BmapEvent>` for unsolicited packets/connection loss;
  - single-flight queue: one request in flight, others await their turn; cancellation of queued or
    active request supported.
- [ ] `ResponseExpectation` enum/struct with modes:
  - `.status` (GET),
  - `.setGet(echo: [UInt8])` (verify echo; mismatch → typed `unconfirmed` error),
  - `.result` (accept optional `PROCESSING`, final `RESULT`),
  - `.processingOrResult` (accept either; for commands where PROCESSING only is normal),
  - `.statusStream(quietWindow: Duration, stopAfter: Int?)` (collect consecutive STATUS records until
    quiet; for enumerations/listing),
  - plus optional `payloadMatches` filter.
- [ ] Matching: block/function/operator; ERROR replies mapped to typed errors (auth-required,
      unsupported, invalid data, runtime, timeout, etc.). Unrelated packets forwarded to `events`
      and not dropped; matching logic is unit-tested.
- [ ] Stale-data handling: optional drain before request (`drainBefore`) implemented without losing
      packets that arrive during the drain (route them to events).
- [ ] No blocking sleeps: async deadlines, `Task.sleep` only for quiet-window/deadline scheduling;
      timings injectable via clock/sleeper protocol for deterministic tests.
- [ ] Structured logging hook (`BmapTraceEvent`: outgoing/incoming hex, address, tag, elapsed ms)
      with payload redaction policy left to callers; no default file logging.
- [ ] Tests with a fake transport/VirtualHeadphone ({{QC-09}}): GET→STATUS, error response, setGet
      echo match/mismatch, START processing→result, processing-only, statusStream quiet window,
      unsolicited status interleaved, timeout, cancellation, two queued requests, disconnect mid-
      request, malformed packets.

## Acceptance criteria

- [ ] All listed scenarios covered by deterministic tests; test clock means no flaky sleeps.
- [ ] A timed-out/cancelled request never consumes a later request's response.
- [ ] Unsolicited STATUS events update listeners without confusing pending requests.
- [ ] Public API documented with semantics of each expectation mode.

## Out of scope

Connection lifecycle/reconnect ({{QC-08}}), capability policy ({{QC-08}}/{{QC-14}}), UI.
