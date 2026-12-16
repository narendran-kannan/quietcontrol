---
id: QC-20
title: "[M5] Earbuds battery components and charging status"
labels: ["type:feature", "area:ui", "area:core", "priority:p2", "hardware-needed"]
milestone: "M5 - Audio Sources & Mac Audio (v0.3)"
depends_on: ["QC-11"]
---
## Goal

Show accurate battery details for QC Ultra Earbuds 2nd Gen (left, right, case, combined) and
charging-cable state, while keeping the single battery display for headphones.

## Context

- Battery `2.2` GET returns multiple 4-byte records `[percent, minutes_hi, minutes_lo, component]`:
  - component 1 = right, 2 = left, 3 = case, 4 = combined buds (per bosectl notes on `edith`).
  - `percent = 0xFF` unknown; `minutes = 0xFFFF` unknown.
  - Generic/aggregate value uses component 4 when valid, else lower of left/right when both present;
    if only one record/one-byte legacy format, show that single value as today.
  - Some records may be in different order; identify by component id, not position.
- Charging: Status `2.5` (`02 05`) GET/STATUS `[0/1]` indicates charging cable connected (not
  necessarily actively charging). It may be pushed on change; can read periodically/panel open, or
  subscribe. Display "Charging" / "Cable connected"? Use accurate copy: "Cable connected" vs
  "On battery"; don't claim charging percentage rate. Treat `2.5` value 1 as cable connected; check
  hardware behavior before final copy.
- Headphones (single component/record) keep existing simple battery pill; earbuds show right/left/
  case indicators (e.g., three compact pills in header or expandable detail). Low battery thresholds
  (≤20%) apply per component where meaningful; combined controls menu-bar value.
- Earbuds 2nd Gen product ID `0x4062`; other earbuds models may share layout (e.g. `0x4072`),
  treat unknown multi-record devices generically by component ids; firmware verify.

## Scope

- [ ] Extend battery model/decoder (or add earbuds summary type) in `BmapCore`/app layer:
      `BatterySnapshot` grouping by component; select aggregate; expose per-component levels &
      unknown markers; decode 2.5 charging state (typed).
- [ ] Read charging state on ready/panel open and after battery pushes (minimal polling; avoid
      chatty loops). If 2.5 unsupported, omit charging indicator silently.
- [ ] UI: for earbuds, header/menu-bar uses aggregate %; detail row/pill shows R / L / Case with
      unknown "—" and charging cable indicator when known; tooltips/accessibility names; long names
      fit. For headphones, unchanged single battery.
- [ ] Menu-bar label uses aggregate/combined; never shows case battery as headphone battery.
- [ ] Tests: fixtures for earbuds 2 (4 records, shuffled order, missing component 4 fallback to
      min(left,right), unknown 0xFF, case-only, legacy single record), headphones single record,
      charging 0/1/unsupported; UI/model tests for aggregate and labels.
- [ ] Hardware verify on QC Ultra Earbuds 2 if available; if not, mark hardware verification pending
      and rely on fixtures documented from public protocol notes.

## Acceptance criteria

- [ ] Earbuds display correct right/left/case (and aggregate) values with unknown handled honestly.
- [ ] Headphones behavior unchanged; aggregate selection never uses case as main battery.
- [ ] Charging state shown only when decoded/confirmed; unsupported devices unaffected.
- [ ] No new writes (read-only issue).

## Out of scope

Battery history graphs/notifications, charging-time estimation, case firmware info, earbuds-specific
fit tests.
