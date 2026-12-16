---
id: QC-13
title: "[M3] Launch at Login, About, URL scheme, and CLI driver"
labels: ["type:feature", "area:ui", "area:infra", "priority:p1"]
milestone: "M3 - MVP Menu-Bar App (v0.1)"
depends_on: ["QC-12"]
---
## Goal

Finish the v0.1 user-facing shell: Launch at Login, a proper About section, and a scriptable
control surface via URL scheme + CLI that later App Intents/hotkeys/rules can build on.

## Context

- Launch at Login: `SMAppService.mainApp` (`register()` / `unregister()` / `status`) on macOS 13+.
  We target macOS 14+, so no System Events AppleScript fallback needed. Handle errors/approval state
  (`.requiresApproval`, `.notFound`) with clear text and a button to open Login Items settings if
  needed.
- URL scheme `quietcontrol://`:
  - `quietcontrol://mode/quiet`, `/aware`, `/immersion` (case-insensitive), optionally `?announce=1`;
  - `quietcontrol://status` (could open panel) and later `eq/<preset>`, `immersive/<still|motion>`,
    `rule/<id>/enable` added by later issues.
  - Unknown hosts/paths must be ignored with a log, not crash.
- CLI: convenience wrapper that sends URLs to the running app (`open -g`), so `quietcontrol mode
  aware` works from Terminal/Shortcuts/Raycast. If the app bundle binary is invoked with args,
  decide: separate small `quietcontrol` CLI target or same binary acting as CLI? Recommended:
  app bundle includes `Contents/MacOS/quietcontrol` symlink/wrapper or a documented shell function;
  keep architecture simple and testable. CLI should print helpful error and exit non-zero on bad
  args; status returning data is optional (URL-only status can't return values without IPC).
  Document limitations clearly.
- About: app name/version/build, link to repo/docs, MIT licence notice, independent/non-affiliation
  disclaimer, acknowledgements link to THIRD_PARTY_NOTICES.
- Footer in panel: Launch at Login toggle + state detail, About button, Quit. No purchase/trial UI.

## Scope

- [ ] `LaunchAtLoginManager` wrapper around `SMAppService` with observable state, error mapping,
      tests via protocol/fake (pure state mapping), and manual macOS check.
- [ ] URL scheme registration in Info.plist + handler in app (`onOpenURL` / `NSAppleEventManager`
      as appropriate for `MenuBarExtra`; ensure URL handling works when app is running or launched
      by URL). Route intents to AppModel (mode switch uses confirmed flow; deep link to panel for
      status).
- [ ] `quietcontrol` CLI target/script: `mode quiet|aware|immersion`, `show` (open panel), `--help`,
      `--version`; maybe `url <url>`; uses `open -g "quietcontrol://..."`; returns non-zero on
      invalid args. Provide install instructions (`ln -s .../quietcontrol /usr/local/bin`).
- [ ] About view/section as above.
- [ ] Footer UI wired up, with accessibility labels and keyboard access.
- [ ] Tests: URL parser unit tests (valid/invalid/repeated params/case); fake LaunchAtLogin state
      transitions; CLI argument parsing tests if CLI is Swift target (or bats/shell test).
- [ ] Manual verification: register/unregister survives logout/login; URL switches mode with panel
      closed; CLI from Terminal triggers the same.

## Acceptance criteria

- [ ] Launch at Login toggle reflects actual `SMAppService` state after restart and surfaces
      approval/error states.
- [ ] `open "quietcontrol://mode/aware"` selects Aware through the normal confirmed path and never
      bypasses safety/validation.
- [ ] CLI works from a clean shell per docs; invalid input exits non-zero without side effects.
- [ ] About/footer complete; no licence or trial UI anywhere.

## Out of scope

Native App Intents/Shortcuts metadata, global hotkeys, widgets ({{QC-22}}), rules ({{QC-21}}).
