---
id: QC-10
title: "[M3] Menu-bar app shell, onboarding, permissions, and panel chrome"
labels: ["type:feature", "area:ui", "priority:p0"]
milestone: "M3 - MVP Menu-Bar App (v0.1)"
depends_on: ["QC-01", "QC-08"]
---
## Goal

Create the real menu-bar app shell and onboarding/permission experience, with the panel structure
that later feature issues fill in. The app should feel native and clear even when Bluetooth or
headphones are unavailable.

## Context

- ANCBuddy uses AppKit `NSPanel` + SwiftUI; `egno/cans` uses SwiftUI `MenuBarExtra`. For a new
  macOS 14+ app, start with `MenuBarExtra` (`.window` style) and a SwiftUI panel; only drop to an
  AppKit `NSPanel` if click-outside/custom positioning/glass needs justify it. Record the decision
  in an ADR if changed.
- `LSUIElement=true`, no Dock icon. Menu-bar label: template headphones glyph + optional battery
  percentage/text later (QC-11) — template images adapt to light/dark menu bar.
- Onboarding states from CoreBluetooth / session: unknown/loading, powered off, unauthorized/denied
  (button "Open Bluetooth Settings" via `x-apple.systempreferences:com.apple.BluetoothSettings`),
  scanning/connecting, no headphones found, ready.
- Panel: ~340 pt wide, system materials, header, scrollable content, footer. Leave real sections as
  clearly-marked placeholders wired to AppModel, to be completed by {{QC-11}}–{{QC-15}}, {{QC-17}}.

## Scope

- [ ] Replace the QC-01 stub with `QuietControlApp`, `AppModel` skeleton (`@MainActor @Observable`),
  `MenuBarExtra` and a `PanelView` with:
  - header area (device/status placeholder bound to session state),
  - content container for sections (Listening Mode, Sound, Audio Sources placeholders),
  - footer (Launch at Login placeholder, About/version, Quit; repo/support link).
- [ ] Permission/state onboarding view: clear copy per state, retry button, Open Bluetooth Settings
  button; never show a blank panel.
- [ ] App lifecycle: creating/closing panel calls session activate/deactivate (idle disconnect
  policy from QC-08); Quit closes the session cleanly; app relaunch reveals panel/menu.
- [ ] Settings/About stub: version/build from Info.plist, short non-affiliation disclaimer, link to
  repo docs; no licence/trial/payment UI.
- [ ] Accessibility baseline: labels for icon buttons, keyboard focus order, Dynamic Type-friendly
  text, VoiceOver labels on sections; test with long device names.
- [ ] Localizable strings catalog (`Localizable.xcstrings` or `.strings`) with all visible copy.
- [ ] Bundle script updated with Info.plist fields needed by the UI (usage descriptions, URL scheme
  placeholder, version/build).

## Acceptance criteria

- [ ] Fresh launch shows menu-bar icon, no Dock icon/window; clicking opens the panel.
- [ ] Bluetooth off/denied flows show actionable guidance and buttons; granting permission and
      returning recovers without relaunch (or documents if CoreBluetooth requires relaunch).
- [ ] Panel opens/closes cleanly; session activate/deactivate hooks fire (verified by log/test).
- [ ] Build + bundle script + CI stay green.

## Out of scope

Actual battery/mode rendering and commands ({{QC-11}}, {{QC-12}}), audio sources/EQ/Immersive
sections, Launch at Login implementation ({{QC-13}}), custom glass/visual polish.
