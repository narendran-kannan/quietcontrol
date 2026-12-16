---
id: QC-05
title: "[M1] BmapCore: typed decoders, request builders, fixtures, and validation"
labels: ["type:feature", "area:core", "area:protocol", "priority:p0"]
milestone: "M1 - BMAP Core"
depends_on: ["QC-03", "QC-04"]
---
## Goal

Turn raw BMAP payloads into typed, tested Swift values and provide validated request builders for
every operation QuietControl needs, including pure safety validators for the risky Immersive
Settings write.

## Context

Protocol table and evidence: `docs/ANALYSIS_AND_PLAN.md` §3.3–§3.5. Relevant operations:

| Op | Address | Wire / payload | Notes |
|---|---|---|---|
| Product ID | `0.3` GET | `[id_hi, id_lo, variant]` | `0x4066` Gen1, `0x4082` Gen2, `0x4062` Earbuds 2 |
| Firmware | `0.5` GET | ASCII | display/diagnostics |
| Battery | `2.2` GET | repeated `[pct, minutes_hi, minutes_lo, component]` | `0xFFFF` minutes unknown; `0xFF` pct unknown |
| Mode current | `31.3` GET / START | GET → `[index]`; START `[index, announce]` | `0xFF` = live-modified/unknown |
| Mode config | `31.6` GET | `[index]` → 48-byte record | name offset 6 (32 bytes), cnc 42, autoCNC 43, spatial 44, wind 46, anc 47 |
| Live settings | `31.10` GET/SETGET | `[cnc, autoCNC, spatial, windBlock, anc]` | spatial 0/1/2; **guarded writes only** |
| Spatial Gen1 | `5.15` GET/SETGET | `[spatial]` | 0 off, 1 Still/room, 2 Motion/head |
| EQ | `1.7` GET / SETGET | GET → `[min,max,current,band]`×3; SETGET `[value, band]` | signed −10…+10, bands 0/1/2 |
| Hosts | `4.4` GET | `[?, addr×6 ...]` | order unstable |
| Host info | `4.5` GET | req `[addr×6]` → `[addr, status, ?, ?, name...]` | `status & 1` linked |
| Local address | `4.9` GET | address of this Mac | this-Mac detection |
| Active source | `5.1` GET | `[mask_hi, mask_lo, type, addr×6 ...]` | type 0 none, 1 BT, 2 aux |
| Connect host | `4.1` START | `[0x00, addr×6]` | PROCESSING-only → poll 4.5 |
| Disconnect host | `4.2` START | `[addr×6]` | PROCESSING-only |
| Route source | `4.12` START | `[0x82, addr×6]` | may return FuncNotSupported; capability-gated |
| Pairing | `4.8` GET / START | START `[1]` / `[0]` | GET → state |
| Now playing | `5.6` START | enumeration of STATUS records | optional Smart EQ ({{QC-23}}) |
| Charging | `2.5` GET/STATUS | `[0/1]` | optional |

## Scope

- [ ] Request builders (validated, no raw byte arrays leaking into UI code): GET for each read op;
      START mode; SETGET EQ band; START pairing on/off; START host connect/disconnect/route;
      SETGET spatial 5.15; SETGET live settings 31.10 (only constructible through validator or with
      an `unsafe`-named API); GET host info with 6-byte address.
- [ ] Typed decoders: `ProductID`, `FirmwareVersion`, `BatteryReading` list, `ListeningModeState`
      (known preset index / modified `0xFF` / unknown), `ModeConfig`, `AudioModesSettings` (with
      `spatial`, `autoCNC`, sibling bytes preserved via `replacingSpatial`), `SpatialAudioSetting`,
      `EQProfile`/`EQBandLevel`, `HostList`, `HostInfo`, `AudioSource`, `PairingState`.
- [ ] Validation helpers for ranges/enums (mode 0–10 or explicit, EQ −10…+10, spatial 0–2,
      MAC 6 bytes) returning typed errors; no trapping on invalid device data.
- [ ] Immersive safety validators (pure, unit-tested):
  - `AudioModesSettingsWriteGuard` refuses when `original.autoCNC != 0`, when new tuple differs in
    any non-spatial field, when target spatial not 0/1/2, or when write is not in Immersion context
    (pass an `immersionActive: Bool` or equivalent).
  - Gen 1 validator accepts only a 5-byte spatial tuple with spatial 0/1/2.
- [ ] Fixtures folder with provenance convention: `Fixtures/<source>/<name>.json` or `.hex` with a
      header/sidecar noting source (public docs / sanitized own capture / upstream MIT fixture),
      model, firmware, date. Tests load fixtures and assert decodes.
- [ ] Tests for signed EQ bytes, multi-component battery, mode `0xFF`, truncated/malformed payloads,
      unknown spatial values classified unsupported (not guessed), guard refusal cases.

## Acceptance criteria

- [ ] Every decoder rejects short/malformed data with a typed error; fuzz-ish loop over random
      inputs never crashes.
- [ ] Guard tests cover all refusal conditions listed above and pass.
- [ ] Fixture provenance file(s) committed; no real MACs/serials/names in fixtures.
- [ ] `BmapCore` stays Foundation-only.

## Out of scope

Multi-response START collection ({{QC-07}}), hardware verification of unverified payloads, UI.
