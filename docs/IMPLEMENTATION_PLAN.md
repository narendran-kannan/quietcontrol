# QuietControl implementation plan

- Status: Active
- Date: 2026-12-16
- Related: [Analysis and plan](ANALYSIS_AND_PLAN.md), [ADR 0001](adr/0001-base-stack-and-licensing.md)
- Backlog: GitHub Issues + Milestones M0–M7; offline mirror in `docs/issues/`

## 1. Goal

Ship a native, MIT-licensed macOS menu-bar app for Bose QC Ultra headphones and earbuds that:

1. Matches ANCBuddy's local features: BLE control that coexists with the Bose app, listening
   modes, Immersive Still/Motion, EQ, audio-source management, pairing, and Mac audio recovery.
2. Beats ANCBuddy where it is weak: context-aware rules, private/on-device Smart EQ, native
   Shortcuts/hotkeys/widgets, RFCOMM fallback, no licence, no telemetry, open source.
3. Closes `egno/cans`'s main gaps: BLE-first transport, native automation surface, per-app
   context rules beyond call mode, and local track-aware EQ.

Non-goals: Bose account/firmware updates, trying to be a general Bluetooth manager, copying
ANCBuddy or Bose assets/branding/backends, licence or trial logic, cloud AI relay.

## 2. Architecture

```
UI (SwiftUI MenuBarExtra)
        │ intents / state
AppModel (@MainActor, @Observable)
        │
HeadphoneSession (actor, BmapSession) ── MacAudioMonitor
  lifecycle, reconnect, idle release,       CoreAudio outputs / default switch
  capability snapshot (transport-agnostic)
        │
BmapLink (actor)
  single-flight requests, response collection, timeouts, notifications
        │
BmapTransport protocol
  ├── BmapBLELink (CoreBluetooth, FEBE service)      ← default
  └── BmapRFCOMMLink (IOBluetooth, optional fallback) ← v0.4 / QC-24
        │
BmapCore (pure Swift, no Bluetooth imports)
  Packet, Operator, Address, BmapResponse, PacketStreamParser,
  LESegmentation, decoders/builders, validation/safety helpers
```

### Module rules

| Module | May import | Owns |
|---|---|---|
| `BmapCore` | Foundation only | BMAP packet codec, stream parser, LE segment codec, typed decoders/builders, model profiles, pure validation/safety helpers |
| `BmapLink` | Foundation, `BmapCore` (no Bluetooth imports) | Single-flight request broker, response expectations/matching, timeouts/quiet windows, unsolicited event stream, trace hook |
| `BmapSession` | Foundation, `os` logging, `BmapCore`, `BmapLink` (no Bluetooth imports) | `HeadphoneSession` lifecycle state machine, reconnect/backoff, idle disconnect, read-only capability snapshot, injectable connection factory/logger |
| `VirtualHeadphone` | Foundation, `BmapCore`, `BmapLink` (no Bluetooth imports) | Deterministic in-memory BMAP headphone simulator: device state/responders, fault injection/scripts, virtual clock, wire traffic log; test-only library |
| `BmapBLE` | CoreBluetooth, `BmapCore` | Central manager, discovery, characteristic selection, notify stream, write path, adapter to `HeadphoneConnectionFactory` (M3) |
| `BmapRFCOMM` | IOBluetooth, Foundation, `BmapCore` (no CoreBluetooth/`BmapBLE`) | Optional Classic serial-port transport behind `BmapTransport` (QC-24) |
| `MacAudio` | CoreAudio, Foundation, `BmapCore` (no Bluetooth imports) | Output/input device discovery, Bose UID/name matching, default output switching, Mac audio recovery; mic-in-use detection for rules remains QC-21 |
| `QuietControl` | SwiftUI, AppKit, all above | App UI, `AppModel` (mirrors `HeadphoneSession` snapshot/stream), rules engine, presets, persistence, URL/CLI/Intents |
| `QuietControlProbe` | `BmapBLE`, `BmapCore` | Read-only hardware probe CLI (QC-02), refactored onto `BmapBLELink` (QC-06) |

No network client code is added unless an optional user-initiated feature is explicitly
approved in a new ADR (none planned for v1).

## 3. Transport and protocol invariants

- **BMAP header:** `[block, function, flags, length, payload]`; `flags = (device<<6)|(port<<4)|op`.
- **Operators:** `SET=0 GET=1 SETGET=2 STATUS=3 ERROR=4 START=5 RESULT=6 PROCESSING=7`. We never
  send plain `SET` (auth-gated and unnecessary).
- **BLE service:** `0000FEBE-0000-1000-8000-00805F9B34FB`; prefer secure characteristic
  `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8`, fall back to `D417C028-9818-4354-99D1-2AC09D074591`
  only if usable, and surface which was used in diagnostics.
- **BLE segmentation:** every write/notify chunk is 1 header byte + ≤19 packet bytes; header =
  `(last_index<<4)|index`. `BmapCore` splits/joins raw packets; the transport must not add a
  second `0x00` framing byte.
- **Request semantics:** `GET→STATUS`; `SETGET→STATUS` (echo compared with request);
  `START→RESULT` (possibly after `PROCESSING`), `PROCESSING`-only then poll (host connect /
  disconnect), or a `STATUS` stream with a quiet window (listing). Interleaved unsolicited
  `STATUS` pushes must not be taken as command replies.
- **Address notation:** docs use decimal `block.function` (`31.3`) matching ANCBuddy logs and
  community notes; wire bytes are hex (`1F 03`).
- **Unsafe writes:** `31.10` SETGET only through the guarded Immersive controller (QC-14):
  Immersion active, `autoCNC == 0`, preserve CNC/autoCNC/wind/ANC, echo + read-back must match,
  no silent fallback. `4.12` is treated as optional/experimental because some firmware returns
  `FuncNotSupported`; fall back to explicit `4.1`/`4.2` flows with user awareness.
- **State truth:** UI shows confirmed, pending, failed/unconfirmed, or unavailable. Never show
  an unconfirmed mode/route/setting as confirmed.

The full protocol reference and ANCBuddy evidence map live in
[ANALYSIS_AND_PLAN.md](ANALYSIS_AND_PLAN.md) §3 and Appendix B. `docs/BMAP.md` (QC-25) becomes the
maintained reference as facts are verified on hardware.

## 4. Workflow and definition of done

- One issue per branch/PR: `qc-<local-id>-<slug>` (e.g. `qc-03-packet-codec`), conventional commit
  messages, PR body links the issue and lists manual hardware checks.
- Every PR must pass `swift test` and the bundle build in CI. Hardware-dependent PRs state the
  model/firmware tested and attach sanitized traces if relevant.
- **Definition of done for every issue:**
  - Implementation matches the issue scope, no unrequested scope creep.
  - Unit tests for pure logic; VirtualHeadphone tests for session/UI state machines where relevant.
  - `swift test` green, no new warnings in project code.
  - Docs/changelog updated when behaviour, protocol knowledge, or user-visible copy changes.
  - Any reused/adapted MIT code is attributed in `THIRD_PARTY_NOTICES.md` and the PR.
  - No ANCBuddy assets, code, copy, endpoints, keys, or licence logic introduced.
- **Hardware-needed issues** are marked with label `hardware-needed`. If hardware is not
  available, finish code + simulated tests, comment what remains unverified, and open a
  `hardware-report` issue rather than claiming done.
- Keep `main` releasable at all times; features behind flags if incomplete.

## 5. Backlog by milestone

Local IDs `QC-01`…`QC-26` map 1:1 to GitHub issues (see `docs/ISSUE_MAP.md` after creation).
Each mirrored issue file has full scope, protocol notes, acceptance criteria and tests.

### M0 — Foundations

| ID | Issue | Depends on | Notes |
|---|---|---|---|
| QC-01 | Scaffold Swift package, app bundle script, and CI | — | Unblocks everything; blank menu-bar app must launch |
| QC-02 | Read-only BLE probe CLI + first hardware baseline | QC-01 | Proves FEBE path and records sanitized fixtures |

**Gate:** QC-02 prints real battery/mode/product ID read-only over BLE on at least one physical
headphone.

### M1 — BMAP Core (pure Swift)

| ID | Issue | Depends on |
|---|---|---|
| QC-03 | Packet codec, response parsing, multi-packet stream parser | QC-01 |
| QC-04 | LE segmentation and reassembly | QC-03 |
| QC-05 | Typed decoders/builders, fixtures, safety validators | QC-03, QC-04 |

**Gate:** all core decoders round-trip against fixtures; validation tests for `31.10` guards and
invalid inputs pass; no CoreBluetooth import in `BmapCore`.

### M2 — BLE transport and session

| ID | Issue | Depends on |
|---|---|---|
| QC-06 | BmapBLE central, discovery, characteristic selection, notify setup | QC-02, QC-03, QC-04 |
| QC-07 | BmapLink single-flight request broker and notification stream | QC-06 |
| QC-08 | HeadphoneSession state machine, reconnect, idle disconnect, capabilities | QC-07 |
| QC-09 | VirtualHeadphone simulator and session test suite | QC-07 |

**Gate:** a read/write probe through `HeadphoneSession` works on physical hardware; simulator
suite covers timeout, error, multi-response, reconnect, idle disconnect, and rollback paths.

### M3 — MVP menu-bar app (v0.1)

| ID | Issue | Depends on |
|---|---|---|
| QC-10 | Menu-bar app shell, onboarding/permissions, panel chrome | QC-01, QC-08 |
| QC-11 | Header status: device identity, battery, connection state | QC-10 |
| QC-12 | Listening modes: Quiet/Aware/Immersion with pending/confirm/error | QC-11 |
| QC-13 | Launch at Login, About, URL scheme, CLI driver | QC-12 |

**Gate / v0.1.0:** fresh install → grant Bluetooth → see battery + mode → switch all three
modes with confirmation → quit cleanly. No writes without confirmation feedback.

### M4 — Immersive Audio and EQ (v0.2)

| ID | Issue | Depends on |
|---|---|---|
| QC-14 | Immersive Still/Motion (5.15 + guarded 31.10) and 0xFF resolution | QC-12 |
| QC-15 | Manual 3-band EQ, presets, reset | QC-12 |

**Gate / v0.2.0:** Immersive works on available Gen 1 / Gen 2 / Earbuds 2 without leaving ANC
off; EQ writes verify via read-back; guard tests pass.

### M5 — Audio Sources and Mac audio (v0.3)

| ID | Issue | Depends on |
|---|---|---|
| QC-16 | Audio Sources read model (fast + metadata pass, reconciliation) | QC-07, QC-08 |
| QC-17 | Audio Sources panel + switching with safe fallbacks | QC-16 |
| QC-18 | Pairing start/cancel state machine and UI | QC-17 |
| QC-19 | Mac audio output monitor and recovery flow | QC-17 |
| QC-20 | Earbuds battery components and charging status | QC-11 |

**Gate / v0.3.0:** active/connected/remembered sources are accurate; switching works using
`4.12` or `4.1`/`4.2` fallback with confirmation; pairing starts/cancels; Mac audio recovery
works when macOS exposes the Bose output; no unsafe silent disconnect.

### M6 — Automation and differentiators (v0.4 → v1.0)

| ID | Issue | Depends on |
|---|---|---|
| QC-21 | Rules engine: context profiles (mic/call, apps, audio route, Focus) | QC-13, QC-15, QC-19 |
| QC-22 | Native automation surface: App Intents, hotkeys, widget | QC-13, QC-14, QC-15 |
| QC-23 | Local Smart EQ from BMAP now-playing metadata | QC-15 |
| QC-24 | Optional RFCOMM fallback transport | QC-08 |

**Gate:** rules pass deterministic tests (meeting → Aware → restore; music → Quiet + Bass; manual
change wins); automation actions work from Shortcuts/hotkeys; Smart EQ is fully local with no
network calls; RFCOMM fallback is opt-in and doesn't change normal BLE behaviour.

### M7 — Docs, hardening, and v1.0

| ID | Issue | Depends on |
|---|---|---|
| QC-25 | Protocol, privacy, security, contributor, and hardware-testing docs | feature issues |
| QC-26 | v1.0 release: packaging, Homebrew, signing/notarization, optional Sparkle | QC-21…QC-25 |

**Gate / v1.0.0:** clean-Mac install instructions verified; CI green; privacy policy matches
actual network behaviour (none by default); hardware matrix completed for at least two supported
models; licences/provenance audited.

## 6. Dependency order (suggested one-by-one implementation)

```
QC-01 ──► QC-02 ──────────────────────────────┐
   │                                          │
   ├──► QC-03 ──► QC-04 ──► QC-05 ──► QC-06 ◄┘──► QC-07 ──► QC-08 ──► QC-10 ──► QC-11 ──► QC-12
   │                                                      │                              │
   │                                                      └──► QC-09                     ├──► QC-13 ──┐
   │                                                                                     ├──► QC-14 ──┤
   │                                                                                     └──► QC-15 ──┤
   │                                                                                                    │
   │                           QC-16 ──► QC-17 ──► QC-18 / QC-19 ──────────────────────────────────────┤
   │                                                                                                    │
   │                                                                                                    ├──► QC-21
   │                                                                                                    ├──► QC-22
   │                                                                                                    └──► QC-23
   │                           QC-20 (after QC-11)        QC-24 (after QC-08)
   └─────────────────────────────────────────────────────────────────────► QC-25 ──► QC-26
```

Order of execution (linear, respecting dependencies):

1. QC-01, QC-02
2. QC-03, QC-04, QC-05
3. QC-06, QC-07, QC-09, QC-08
4. QC-10, QC-11, QC-12, QC-13  → tag v0.1.0 alpha
5. QC-14, QC-15 → v0.2.0
6. QC-16, QC-17, QC-18, QC-19, QC-20 → v0.3.0
7. QC-21, QC-22, QC-23, QC-24 → v0.4.0
8. QC-25, QC-26 → v1.0.0

QC-25 (docs) is rolling: write `docs/BMAP.md` entries as protocol facts are verified from QC-02
onward rather than leaving all documentation to the end.

## 7. Testing and hardware strategy

- **Pure unit tests** (`BmapCoreTests`): codec, segmentation, decoders/builders, validation and
  safety guards, fixtures with provenance headers.
- **Simulator tests** (`VirtualHeadphoneTests`, plus `BmapLinkTests`/`BmapSessionTests`/
  `BmapBLETests` integration): `VirtualHeadphone` default responders, scripted custom responses,
  delayed/duplicate/unsolicited packets, errors, disconnects, virtual-clock timing, wire log;
  `BmapLink`/`HeadphoneSession` state transitions and the required `BmapLink` ↔ simulator loop.
- **App model tests**: pending/confirm/error/rollback, rule evaluation with fake clock/providers,
  Smart EQ mapping.
- **Hardware smoke checklist** (`docs/HARDWARE_TESTING.md`, QC-25): for each model/firmware:
  connect, modes, Immersive, EQ, sources, pairing, Mac audio recovery, sleep/wake, Bluetooth
  off/on, Bose app active on phone, app quit state. Record sanitized results in hardware reports.
- **CI:** macOS runner, `swift test`, bundle build, plist validation, codesign verification.
  Hardware tests are manual with a clear PR checklist.

## 8. Release plan

| Version | Contents | Release criteria |
|---|---|---|
| v0.1.0 alpha | QC-01…QC-13 | Modes/battery/reconnect reliable on at least one model |
| v0.2.0 beta | + QC-14, QC-15 | Immersive + EQ verified; no safety failures |
| v0.3.0 beta | + QC-16…QC-20 | Sources/pairing/Mac audio verified on two models |
| v0.4.0 beta | + QC-21…QC-24 | Rules + automation + local Smart EQ verified |
| v1.0.0 | + QC-25, QC-26 | Clean-install docs, audit, hardware matrix, Homebrew/signing |

Distribution: GitHub Releases (DMG/ZIP, universal), Homebrew Cask, optional Developer ID +
notarization + Sparkle 2 with our own EdDSA key/appcast. No ANCBuddy/Lemon Squeezy/Supabase
integration.

## 9. Effort and critical path

- Critical path: QC-01 → QC-03 → QC-04 → QC-06 → QC-07 → QC-08 → QC-10 → QC-11 → QC-12 → QC-14 → QC-21 → QC-25 → QC-26.
- MVP (v0.1) ≈ 2–2.5 weeks full-time; full local parity + automation ≈ 5–7 weeks full-time
  (8–12 weeks part-time), dominated by hardware verification of audio sources, Immersive, and
  rules edge cases.
- Biggest schedule risks: QC-14 (Immersive `31.10` safety across firmware), QC-17/18 (`4.12`
  availability and pairing quirks), QC-21 (context detection false positives), notarization if
  no Developer ID.

## 10. Open decisions (track in issues)

- **Test hardware inventory** — needed to close `hardware-needed` issues QC-02, QC-06, QC-08,
  QC-12, QC-14, QC-16, QC-17, QC-18, QC-20, QC-24. Add results to hardware reports.
- **Distribution signing** — decide before QC-26: ad-hoc only vs Developer ID + notarization +
  Sparkle. Static bundle ID `io.github.narendran-kannan.quietcontrol` initially.
- **Smart EQ scope** — start with deterministic local mapping (app/genre → preset) and skip
  generative AI for v1; optional BYO-key later only with an explicit privacy ADR.
- **RFCOMM fallback** — keep opt-in; evaluate demand after v0.3 stability data.
