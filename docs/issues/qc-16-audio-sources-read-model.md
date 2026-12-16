---
id: QC-16
title: "[M5] Audio Sources read model: fast and metadata passes with reconciliation"
labels: ["type:feature", "area:core", "area:protocol", "priority:p1", "hardware-needed"]
milestone: "M5 - Audio Sources & Mac Audio (v0.3)"
depends_on: ["QC-07", "QC-08"]
---
## Goal

Read and reconcile the headphones' audio-source state into a reliable snapshot for the UI: which
source is playing, which others are connected, and which devices are remembered — without blocking
first paint on slow metadata.

## Context

Protocol facts from community notes and ANCBuddy logs (`docs/ANALYSIS_AND_PLAN.md` §3.3–§3.5):

- `4.4` GET: remembered host list: `[?, addr×6, addr×6, ...]`. Order is unstable between reads —
  key by normalized address, never by index.
- `5.1` GET: active/streaming source: `[mask_hi, mask_lo, type, addr×6...]`. Type 0 none, 1 Bluetooth
  (one or more addresses may follow; parse whole 6-byte addresses), 2 auxiliary. On some firmware
  byte 2 is read as a count of addresses; handle both defensively.
- `4.5` GET with payload `addr×6`: `[addr, status, ?, ?, name...]`. `status & 0x01` = linked now;
  other bits not fully decoded (do not invent meaning). Name may be empty / non-Bose / privacy-
  sensitive; handle UTF-8/NULs safely.
- `4.9` GET: local (this Mac's) Bluetooth address — identifies "This Mac" in the list.
- `4.14`: ANCBuddy logs reference `Audio Sources Metadata [04.14]`; payload/role unknown. Investigate
  read-only on hardware if useful for names/types, otherwise don't depend on it. Document findings
  in `docs/BMAP.md`/hardware notes.
- Active playing state may also come from `5.1` address only; where playback reporting is missing
  show "Active stream not reported" / "No active source" as appropriate rather than guessing.
- ANCBuddy splits reads: fast pass (4.4 list + 5.1 route) to paint immediately, then metadata pass
  (4.5 names/flags) — see its log labels. We should do the same: state snapshot with `.loading` /
  `.loaded` metadata per host.

## Scope

- [ ] `AudioSourceSnapshot` model: `remembered: [RememberedHost]`, `activeAddress: DeviceAddress?`,
      `auxiliaryActive: Bool`, `thisMacAddress: DeviceAddress?`, `activeReported: Bool`,
      `lastUpdated: Date`; each host: address, name (optional), isConnected (linked bit), isActive,
      isThisMac, isMetadataLoaded, flags raw, maybe `kind` (phone/computer/headphones) heuristic only
      if derived from documented data + tests (ANCBuddy does classify some names; keep heuristic
      conservative and optional).
- [ ] `AudioSourcesReader` using `BmapLink`:
  - fast pass: 4.4 + 5.1 (+ 4.9 cached/once) with per-request timeouts; produce snapshot with
    partial failure indicators (e.g. host list failed vs active source failed).
  - metadata pass: 4.5 for each address with bounded concurrency? Keep sequential to respect
    single-flight; run in background, publish updates per host as they arrive; cancel when panel
    closes or refresh supersedes; avoid stale writes after cancel.
  - Handle unsupported errors (FuncNotSupported) gracefully (e.g. 4.9 missing → thisMac unknown).
- [ ] Privacy: filter or mark private/unnamed entries per ANCBuddy semantics? At minimum do not log
      real names/addresses; UI displays names to the user locally only. Tests use fake addresses.
- [ ] VirtualHeadphone state/responders for 4.4/4.5/4.9/5.1 and tests: stable order by address despite
      shuffled 4.4; linked bit; active BT + aux/none; multiple addresses in 5.1; empty names; 4.14
      unknown ignored; cancellation during metadata pass; partial request failure; this-Mac match.
- [ ] Optional: investigate `4.14` read-only via probe on hardware; record request/response or "no
      response" in hardware notes; do not ship a dependency on it unless verified.

## Acceptance criteria

- [ ] Snapshot accurately distinguishes active, connected (linked), remembered, and this-Mac.
- [ ] UI can paint using fast pass before metadata finishes; metadata updates merge without
      reordering/losing selection state.
- [ ] All decoding is defensive against malformed/short payloads; no force unwraps; tests green.
- [ ] No writes in this issue.

## Out of scope

Switching/routing UI and commands ({{QC-17}}), pairing ({{QC-18}}), Mac audio routing ({{QC-19}}).
