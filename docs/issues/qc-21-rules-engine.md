---
id: QC-21
title: "[M6] Rules engine: context profiles for calls, apps, audio route, and Focus"
labels: ["type:feature", "area:rules", "area:ui", "priority:p1"]
milestone: "M6 - Automation & Differentiators (v0.4)"
depends_on: ["QC-13", "QC-15", "QC-19"]
---
## Goal

Ship QuietControl's flagship differentiator: a local rules engine that applies listening mode,
Immersive setting, and EQ preset automatically from context — and restores the user's previous
state when the context ends. Neither `egno/cans` (only call mode) nor ANCBuddy (manual only) has
this.

## Context

- Example rules:
  - **Meeting / call:** microphone in use (Zoom, Teams, Meet, FaceTime, Slack huddles, any app) →
    switch to Aware (or chosen mode); on end restore previous mode unless the user changed it.
  - **Music:** Apple Music/Spotify active or playing → Quiet + "Bass" EQ preset; on end restore
    previous mode/EQ.
  - **Podcasts/Audiobooks:** Podcasts/VLC/Overcast → custom Voice EQ preset (once custom modes exist
    or via Aware/Quiet + Vocal preset).
  - **Focus (if API permits):** Work → Quiet; Sleep/Do Not Disturb → Quiet or Aware.
  - **Headphones connect / Mac audio output becomes Bose:** apply a default profile on connect.
- Trigger sources on macOS:
  - Microphone in use: CoreAudio device/IO state or `kAudioDevicePropertyDeviceIsRunningSomewhere`
    for input devices (see `egno/cans` `CallModeSwitch.swift` `CallDetector` for a proven debounce
    design: 1.5 s start delay, 3 s end delay to ignore mic probes and brief gaps). Reuse ideas, not
    copied code unless attributed.
  - Frontmost app: `NSWorkspace.shared.frontmostApplication` + `NSWorkspace.didActivateApplicationNotification`.
  - App audio playing is harder without private APIs; prefer frontmost-app trigger + headphone
    now-playing state (`5.6`) or explicit user selection. Document limitations.
  - Audio output/device: reuse `MacAudio` ({{QC-19}}); headphones connected: session state.
  - Focus status: check `INFocusStatusCenter` / Intents availability on macOS 14+; if
    permission/entitlement is required or unreliable, gate the trigger off and document. Do not use
    private APIs.
- Restore semantics (critical):
  - When a rule fires, remember the previous confirmed mode (and EQ) if it changed it; on trigger
    end restore only if the user hasn't manually changed the setting in the meantime (their manual
    choice wins and cancels pending restore).
  - Only one "active context" owns the restore slot, or use a priority stack with documented order;
    overlapping triggers (meeting during music) resolve deterministically via priority (e.g. call >
    Focus > app > connect). If higher-priority rule ends, re-evaluate remaining context and apply.
  - Never apply rules while session not ready; skip if target already equals current confirmed
    state; failed/unsupported actions show in rule log, don't crash or loop.
  - Manual changes from panel/URL/CLI/toolbar mark manual override; clear pending restore for the
    affected field(s). If user explicitly re-enables rule, next trigger applies normally.
- Performance/battery: event-driven (no busy polling); debounce; rules evaluation cheap; log ring
  buffer in memory (redacted); optional local only.

## Scope

- [ ] Codable rule model: id, name, enabled, priority, triggers (call/mic, app bundle ids/names,
      headphones connected, audio output, Focus if available), conditions (optional app filter,
      time/day optional or defer), actions (mode index or name, immersive still/motion, EQ preset
      name/custom, maybe enabled/disabled per action), restoreOnEnd.
- [ ] Rule engine (`RuleEngine` actor or @MainActor service) with injectable clock and event
      providers (`ContextEventProvider` protocol):
  - events: micInUseChanged(Bool), frontmostAppChanged(bundleId?), headphonesConnected(Bool),
    audioOutputChanged(device info), focusChanged(if supported), manualOverrides;
  - evaluation loop: compute matching rules; choose highest priority; apply action diff via
    `AppModel`/controllers using normal confirmed command paths; on change, restore previous when
    appropriate; handle rule disable/delete while active (restore if owned? define: disabling rule
    restores if it changed state and user hasn't overridden);
  - status per rule: inactive/active/applying/failed; recent events log (in-memory, sanitized).
- [ ] Providers: `MicrophoneActivityMonitor` (CoreAudio, debounced, tests via fake), `FrontmostAppMonitor`
      (NSWorkspace), `FocusMonitor` (best-effort/optional), connect/output events from existing
      services.
- [ ] UI "Rules" section/tab in panel or settings window: list with enable toggles, priority
      up/down, add/edit/delete; templates for Meeting → Aware, Music → Quiet + Bass+, On connect →
      Quiet; app picker (running apps + bundle id text field); mode/EQ preset pickers; "Test rule"
      (dry-run/log without waiting for trigger? or simulate context), rule activity log.
- [ ] Persistence v1: JSON in Application Support (local only); migration placeholder; export/
      import optional if easy.
- [ ] Tests with fake clock/providers: meeting starts → Aware, ends → restore; user changes mode
      during meeting → end does not revert; music + meeting overlap priority resolution; rule
      disabled while active; repeated events debounce; session not ready skips safely; action
      failure logs and doesn't hang engine; manual override clears pending restore.
- [ ] Documentation: `docs/RULES.md` (triggers, priority, restore semantics, limitations).

## Acceptance criteria

- [ ] Meeting → Aware → restore, Music → Quiet + Bass, and connect default rules work end-to-end on
      real hardware (or simulated if hardware absent for a trigger) with tests covering semantics.
- [ ] Manual user choices always win over rule restore; overlapping rules behave deterministically.
- [ ] No network calls; rules stored locally; no private APIs.
- [ ] Rule engine does not block UI; events handled off main where needed and UI updates on main.

## Out of scope

Cloud sync/rule marketplace, arbitrary shell scripts/actions, per-app system audio capture, Focus
automations on iOS, source switching automation (could be future extension).
