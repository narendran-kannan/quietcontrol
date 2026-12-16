---
id: QC-22
title: "[M6] Native automation surface: App Intents, Shortcuts, global hotkeys, and widget"
labels: ["type:feature", "area:ui", "area:infra", "priority:p2"]
milestone: "M6 - Automation & Differentiators (v0.4)"
depends_on: ["QC-13", "QC-14", "QC-15"]
---
## Goal

Make QuietControl a first-class macOS automation citizen: native Shortcuts/App Intents actions,
global hotkeys, and a widget, none of which `egno/cans` (CLI/URL only) or ANCBuddy (none) provide.

## Context

- `egno/cans` README explicitly says it has no native Shortcuts actions of its own because App
  Intents metadata needs an Xcode build; it relies on CLI/URL via Run Shell Script/Open URLs. We can
  do better, or at minimum ship first-class URLs/CLI plus App Intents if bundling metadata in
  SwiftPM is workable.
- App Intents (macOS 14+): `AppIntent` types with `AppShortcutsProvider`:
  - `SetListeningModeIntent(mode: Quiet|Aware|Immersion)` — performs confirmed mode switch via
    shared app model/service and returns dialog/result;
  - `CycleListeningModeIntent(direction/next)` — cycles through Quiet→Aware→Immersion based on
    confirmed current mode;
  - `SetImmersiveIntent(setting: Still|Motion)` (only when supported/active);
  - `SetEQPresetIntent(preset name)`;
  - `GetBatteryIntent` returning percentage/device name;
  - `EnableRuleIntent/DisableRuleIntent` or `RunRuleIntent` referencing rules ({{QC-21}});
  - optional `GetCurrentModeIntent`.
  - Note: App Intents in a menu-bar-only SwiftPM-built app may require an Xcode project or
    `appintentsmetadataprocessor` step in bundle script; spike this and document the build approach.
    If metadata extraction is impossible with SwiftPM alone, add minimal Xcode project or generate
    metadata via xcrun tool; do not drop the feature silently.
- Global hotkeys: register system-wide shortcuts for Quiet/Aware/Immersion (and maybe cycle), e.g.
  Carbon `RegisterEventHotKey` (no Accessibility permission required, like bose-switcher) or a small
  package; avoid adding heavy dependencies. Configurable in Settings, conflict-aware, disabled by
  default? Provide sensible defaults optional (e.g. ⌥⌘1/2/3) with clear UI; allow clearing.
- WidgetKit widget (macOS 14+): small/medium widget showing device name, battery %, current mode,
  quick buttons? Widget buttons need App Intents; timeline refreshes when app state changes using
  shared App Group container or reload policy. For non-App-Store distribution, App Groups still
  work if signed? Entitlements required; otherwise use shared Application Support file in app group
  container? Verify feasibility with ad-hoc signing; if App Group entitlement needs developer team,
  gate widget to signed builds or use a file-based snapshot with `reloadTimelines` and read from
  shared path not sandboxed (non-sandboxed app + widget extension has its own container). Spike and
  document; keep widget optional if entitlements block local builds.
- Optional Control Center control (macOS 26 Control Widget) only if straightforward; do not block.
- URL scheme already exists ({{QC-13}}); extend as actions are added.

## Scope

- [ ] App Intents + App Shortcuts provider for the actions above, using the same validated
      confirmed flows as UI (no bypassing pending/confirmation rules).
- [ ] Shortcuts app verification: actions appear in Shortcuts, run when app running or launch it as
      needed, return useful results/errors.
- [ ] Global hotkey manager + Settings UI (record/clear shortcuts, conflict errors, enable toggle).
- [ ] WidgetKit extension target + shared snapshot model + timeline reload triggers; small/medium
      layouts (battery, mode, device, deep link to panel); graceful "not connected" state.
- [ ] Deep links used by widgets/intents to open panel as needed.
- [ ] Tests: intent parameter validation (out-of-range/unsupported returns error), cycle logic from
      each confirmed mode (and unknown/modified state), hotkey manager pure state/conflict logic,
      widget snapshot encoding/decoding. Manual Shortcuts/widget verification documented.
- [ ] CI/bundle script builds all targets and includes widget extension + metadata if applicable.

## Acceptance criteria

- [ ] Shortcuts shows QuietControl actions and they switch modes / read battery end-to-end on a
      real Mac.
- [ ] Global hotkeys trigger confirmed mode switches from any app; configurable and don't conflict
      silently.
- [ ] Widget renders current mode+battery and updates after changes; handles disconnected state.
- [ ] Build instructions cover any Xcode/entitlement requirement; CI remains green.

## Out of scope

iOS companion app, Apple Watch app, Siri voice-only complex flows beyond App Shortcuts phrases,
menu bar replacement, Control Center if not feasible on target SDK.
