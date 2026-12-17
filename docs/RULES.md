# Context rules engine (QC-21)

QuietControl ships a local, event-driven rules engine that applies listening mode,
Immersive Audio Still/Motion, and EQ presets from context and restores the user's
previous state when the context ends. Rules are stored locally as JSON; there are no
network calls, no shell/script actions, no cloud sync, and no private APIs.

## Rule model

Each rule (`ContextRule`, `Sources/QuietControl/RuleModel.swift`) has:

- `id: UUID`, `name` (trimmed, 1…64 chars), `enabled`, `priority` (integer, normalized).
- `triggers`: one or more `ContextTrigger` values (OR matching):
  - `microphoneInUse` — any CoreAudio input device is running (see debounce below).
  - `frontmostApp(bundleIDs:names:)` — matches the current frontmost app by
    case-insensitive bundle ID or app name.
  - `headphonesConnected` — the headphone session is ready/connected.
  - `boseAudioOutput` — the existing MacAudio snapshot reports a matched Bose
    candidate as the current macOS default output (`isUsingBoseOutput`).
  - `focus` — Focus status; **gated off by default** (see Focus limitations).
  - Unknown future trigger kinds decode defensively as `.unknown` and fail validation
    so the store drops them with a recorded error instead of crashing.
- `conditions.appBundleIDFilter` — optional frontmost-app bundle ID filter (AND with
  triggers). Schema v1 supports this in the model/engine; the rule editor does not yet
  expose an app-filter control. Time/day windows are deferred and not represented in
  schema v1.
- `actions` (optional per-field; `nil` means that action is disabled):
  - `listeningMode`: `quiet` / `aware` / `immersion`.
  - `immersive`: `still` / `motion`, valid only together with the `immersion` mode
    action (`immersiveRequiresImmersion` validation).
  - `eqPreset`: built-in preset id (`flat`, `bassPlus`, `vocal`, `podcast`, `bright`)
    or a custom preset UUID.
- `restoreOnEnd`: when true, fields changed by the rule are restored to their previous
  confirmed values when the rule is no longer active; when false, changes are
  persistent and clear any pending restore baseline for those fields.

Validation (`validationError(customPresetIDs:)`) rejects empty/long names, missing
triggers, app triggers with no bundle ID or name, unknown triggers, no actions, unknown
modes/targets, Immersive without Immersion, invalid built-in presets, and missing
custom presets on editor save. Unknown enum wire values decode defensively.

### Built-in templates

`RuleTemplate` provides editable rules created from the Rules sheet:

- **Meeting → Aware** (`microphoneInUse` → Aware, restore on end).
- **Music → Quiet + Bass+** (`frontmostApp` for `com.apple.Music`/`com.spotify.client` or
  names Music/Spotify → Quiet + built-in `bassPlus`, restore on end).
- **Podcasts → Quiet + Vocal** (`com.apple.podcasts`/Overcast/VLC or names → Quiet +
  `vocal`, restore on end).
- **On connect → Quiet** (`headphonesConnected` → Quiet, `restoreOnEnd: false`).

Templates are ordinary rules and can be edited, reordered, disabled, or deleted.

## Persistence and schema

- Production file: `Application Support/QuietControl/rules.json`.
- Format: `{ "schemaVersion": 1, "rules": [ ContextRule... ] }`, sorted/pretty JSON,
  written atomically through an injected `RuleStoring` (`FileRuleStore` production,
  `InMemoryRuleStore` for explicit test `AppModel` initialization so tests never touch
  real user files).
- Missing file → empty rule list, no error.
- Corrupt JSON, wrong top-level shape, missing `rules`, or a future schema version →
  empty list plus a recorded error surfaced in the Rules sheet/log. Schema v1 has a
  migration placeholder in `FileRuleStore.load()` before future versions migrate.
- Partially invalid files: valid entries load; invalid/duplicate-ID entries are dropped
  and counted with a recorded `"Ignored N invalid rule entry/entries"` notice.
- Priorities are normalized to unique contiguous `1...n` on load and save. Ordering:
  ascending numeric priority (lower number = higher priority), then original array
  order for ties, then UUID string as a final deterministic tie-break. The Rules sheet
  Move Up/Down buttons reorder rules and persist the normalized priorities.

## Evaluation, priority, and preemption

`RuleEngine` (`Sources/QuietControl/RuleEngine.swift`) is a `@MainActor`, event-driven
service owned by `AppModel`. It has no polling loop; context events schedule a single
coalesced evaluation task (rapid/repeated events are deduped while an evaluation is in
flight).

- A rule matches when it is enabled, passes its conditions, and **any** of its triggers
  matches the current context.
- Matching rules are evaluated in normalized order (lowest `priority` value wins). Only
  one rule is active/applied at a time.
- Transitioning to a new winner captures restore baselines only for fields that rule
  actually changes (see below). Fields owned by a preempted rule that the new winner
  does **not** target are restored to their pre-rule baseline while the new winner is
  active; when the higher-priority context ends, remaining matching contexts are
  re-evaluated and the next rule re-applies its actions.
- No rule matches → all pending restore baselines are restored in `mode`,
  `immersive`, `eq` order and manual-override state clears.
- Rule disabled/deleted while active → ownership drops, affected fields restore (if
  not manually overridden) or the next matching rule applies. Editing an active rule's
  definition re-evaluates it; re-enabling a disabled rule clears manual overrides so the
  next trigger applies normally.
- All actions go through normal confirmed `AppModel` paths (`31.3` mode START, guarded
  Immersive `5.15`/`31.10`, verified `1.7` EQ preset/band apply). The engine never
  bypasses pending/confirmation/validation and never writes while the headphone session
  is not ready or its initial mode/EQ refresh is incomplete.
- Already-confirmed equal targets are skipped with no write.
- Action failures (unsupported, rejection, timeout, disconnect, busy, missing custom
  preset, not-in-Immersion) set per-rule status `.failed(reason)` and log once; the
  same trigger episode does not retry in a loop. Ending and retriggering the context
  (or editing the rule) starts a new attempt. `notReady` is retried once the session
  becomes ready and the initial refresh finishes.

### Restore baselines

- A baseline is captured per field (`mode`, `immersive`, `eq`) the first time a
  `restoreOnEnd` rule actually changes that field, from the last **confirmed** state
  (fresh preset mode, fresh confirmed EQ bands, effective Still/Motion). If a baseline
  already exists for the field it is kept so the original pre-rule state is restored
  after overlapping rules end.
- A rule with `restoreOnEnd: false` clears any baseline for fields it targets and never
  restores them on end.
- Limitations: non-preset modes (Cinema/custom/live-modified) cannot be restored
  through the preset START path, so no mode baseline is captured when the previous mode
  is not Quiet/Aware/Immersion. Immersive Off/unsupported is not restorable as
  Still/Motion; EQ restore requires a fresh confirmed profile. These are reported
  honestly in status/activity rather than guessed.

### Manual override semantics

- Manual user changes from panel controls, URL (`quietcontrol://mode/...`, including
  CLI `quietcontrol mode ...` which opens the same URL), and any future automation
  surface that calls `AppModel`'s normal page methods mark the affected fields as
  manually overridden. Mode changes override both `mode` and `immersive`; EQ
  band/preset/reset/retry overrides `eq`; Immersive Still/Motion overrides `immersive`.
- A manual override immediately clears the pending restore baseline for the field and
  prevents engine re-application of that field while any rule context remains matched.
  Manual choice always wins; rule actions still run for other non-overridden fields.
- When all matching triggers end, manual override flags clear. An explicit rule
  disable/re-enable also clears them, so the next trigger applies normally. A manual
  change made while no rule is active does not block future triggers.
- Rule-applied actions use internal `AppModel` paths that never mark manual override.

## Status and activity log

- Per-rule status: `inactive`, `active`, `applying`, or `failed(reason)` with localized
  reason (notReady, busy, unsupported, rejected, timeout, disconnected, invalidRule,
  unknownPreset, notInImmersion, failed).
- In-memory activity log ring buffer (newest first in UI, max 60 entries) records
  timestamps, context events, rule apply/restore/failure/skip, manual overrides, and
  dry-run tests. It is redacted: frontmost-app events log only the bundle ID (never app
  names, paths, device names, or addresses); rule names are user-authored local labels.
  Activity is cleared by the Clear button or `AppModel.clearRuleActivity()`.

## Context providers and debounce

- **Microphone in use (`MacAudio/MicrophoneActivity.swift`):** read-only CoreAudio HAL
  inspection of input-capable devices (`kAudioDevicePropertyDeviceIsRunning` on input
  scope when available, falling back to `kAudioDevicePropertyDeviceIsRunningSomewhere`).
  No recording, audio capture, or microphone TCC permission is requested; creating the
  provider performs no CoreAudio calls. Change observation uses property listener blocks
  on the system/device objects and is cleared on stop/deinit. `MicrophoneActivityMonitor`
  debounces with injectable `MacAudioClock` and configuration defaults: **1.5 s start
  delay** (quick mic probes ignored) and **3 s end delay** (brief gaps ignored). It is
  event-driven with one cancellable timer task, not a polling loop, and starts only
  while an enabled rule has a `microphoneInUse` trigger, stopping when none remain.
  Enumeration/property failures are caught as typed `MacAudioFailure` and leave the
  monitor inactive without crashing.
- **Frontmost app (`QuietControl/RuleProviders.swift`):** `NSWorkspace.shared`
  `frontmostApplication` + `didActivateApplicationNotification` on the main queue,
  mapping only bundle ID and localized app name. QuietControl's own activation is
  ignored so opening the panel does not end a music-app rule. Started only while an
  enabled rule uses an app trigger or app-filter condition; stopped otherwise. The
  editor's optional app picker uses `NSWorkspace.runningApplications` regular apps
  (injectable fake in tests).
- **Headphones connected / audio route:** reused from existing `AppModel` session state
  (`headphonesConnected` equals session ready) and `MacAudio` status snapshots
  (`boseAudioOutput` equals `isUsingBoseOutput`). No duplicate CoreAudio enumeration
  loop is added; MacAudio refreshes run on the existing panel-open/debounce/status/
  source-switch/recovery paths. While the panel is closed the existing MacAudio
  observation is stopped (unchanged QC-19 behavior), so a route-change trigger updates
  on the next MacAudio refresh (for example next panel open or URL status refresh).
- **Focus (gated):** `GatedFocusMonitor` reports `.unsupported` by default. macOS Focus
  status via `INFocusStatusCenter` requires additional Focus-status authorization and
  the `NSFocusStatusUsageDescription` Info.plist key; this release does not prompt for
  that new permission and does not use private APIs. Focus trigger options are disabled
  in the editor with an explanation, loaded Focus rules are valid but never match while
  unsupported, and the injectable provider protocol lets tests/future releases enable
  Focus context without changing engine semantics.

## Rule editor and test button

- The Rules sheet is opened from the panel footer (`rules.button`) and keeps the
  340×620 panel/footer unchanged; the sheet (`rules.panel`, 430×560, scrollable) lists
  templates, rules with enable toggle/priority/status/edit/test/delete, and the activity
  log with Clear. All draft/editor state lives in `AppModel` (no view-local `@State`,
  matching the CLT build constraint). All controls are localized (`L10n` +
  `en.lproj/Localizable.strings`), SF Symbols only, with accessibility
  labels/values/hints/identifiers (`rules.row.<id>`, `rules.toggle.<id>`,
  `rules.status.<id>`, `rules.priorityUp.<id>`, `rules.priorityDown.<id>`,
  `rules.edit.<id>`, `rules.testButton.<id>`, `rules.delete.<id>`,
  `rules.template.meeting/music/podcasts/connect`, `rules.addButton`,
  `rules.editor.nameField`, `rules.editor.triggerPicker`,
  `rules.editor.bundleIDField`, `rules.editor.appNameField`,
  `rules.editor.pickRunningApp`, `rules.editor.modePicker`,
  `rules.editor.immersivePicker`, `rules.editor.eqPicker`,
  `rules.editor.restoreToggle`, `rules.editor.enabledToggle`,
  `rules.editor.saveButton`, `rules.editor.cancelButton`, `rules.testButton`,
  `rules.editor.error`, `rules.activityLog`, `rules.clearActivityButton`, etc.).
- **Test rule is a safe dry-run:** the editor Test button and row Test button compute
  whether the rule matches the current context and what actions it would plan, append a
  dry-run entry to the activity log, and send no headphone writes or status changes.
  `RuleEngine.simulate(_:)` / `AppModel.simulateRuleContext(_:)` feed simulated context
  events through the normal evaluation path for tests and future automation; matching
  rules still apply only through the confirmed `AppModel` paths.
- `RuleEngine.start()/stop()` manage monitor lifecycle and cancellation; `AppModel`
  stops the engine on shutdown/quit and exposes `RuleEngine.delegate`/`onChange` hooks
  for future automation surfaces (#22).

## Limitations and deferred scope

- **App playing detection is not available without private APIs.** The Music/Podcasts
  triggers fire on the **frontmost app** (bundle ID/name), not on whether audio is
  actually playing; a paused Music window is still frontmost. Now-playing metadata /
  Smart EQ belongs to QC-23. No per-app audio capture is used.
- **Focus triggers are gated off by default** (see above); no entitlements/private APIs
  are added.
- **Microphone HAL behavior:** input-device running state is a best-effort CoreAudio
  signal; input-scope `DeviceIsRunning` is preferred, falling back to
  `DeviceIsRunningSomewhere` where unsupported, which can count output playback on a
  combo input device on some systems. Notifications are event-driven and debounced;
  no guarantee is made for hardware/driver quirks. Reading HAL properties does not
  record audio or request microphone permission.
- **Restore limitations:** only Quiet/Aware/Immersion preset modes, confirmed EQ
  profiles, and Still/Motion Immersive targets are restorable (see above).
- **Mac audio route triggers** reuse existing MacAudio refresh/events; while the panel
  is closed MacAudio observation is stopped, so route changes update on the next
  refresh.
- **Conditions/time windows:** schema v1 stores optional app bundle-ID filter
  conditions and evaluates them; the editor does not expose condition editing and
  time/day windows are deferred (not in schema v1).
- **Editor trigger count:** engine/model support multiple triggers with OR semantics;
  the v1 editor edits a single trigger (saving an edited rule replaces its trigger list
  with the selected trigger).
- **Export/import and cloud sync** are intentionally not implemented in v1.
- **Out of scope:** arbitrary shell scripts/actions, source-switching automation, iOS
  Focus automations, network calls, third-party dependencies, QC-22 automation surface,
  QC-23 Smart EQ.

## Tests

- `Tests/QuietControlTests/RulesModelStoreTests.swift`: Codable round-trip and unknown
  enum fallbacks, structural validation, templates, priority normalization/tie-break,
  editor draft, missing/corrupt/unsupported/partial file-store recovery, persistence
  across re-init, default path, in-memory store.
- `Tests/QuietControlTests/RulesAppModelTests.swift`: injected-store load and priority
  normalization, CRUD/toggle/edit/delete/reorder persistence, save-failure rollback,
  editor validation/app picker/dry-run/clear, monitor start/stop by enabled triggers,
  no-rules/disabled no-write behavior.
- `Tests/QuietControlTests/RuleEngineTests.swift`: meeting debounce start/end and
  restore, manual mode override, Music app Quiet+Bass+ and restore, overlapping
  meeting/music priority + preemption + re-evaluation, priority reorder, disable/delete/
  re-enable restore, repeated-event dedupe, not-ready skip/retry, unsupported EQ failure
  no-loop, action rejection no-infinite-retry, connect rule, Bose output via
  `refreshMacAudio`, Focus gating, manual EQ/URL overrides, dry-run log, activity
  redaction/ring buffer, engine start/stop cleanup.
- `Tests/MacAudioTests/MicrophoneActivityTests.swift`: 1.5 s start/3 s end debounce,
  quick-probe ignore, gap extension, listener cleanup, provider failure graceful,
  read-only CoreAudio provider smoke.
- `Tests/QuietControlTests/RulesPresentationTests.swift`: list/status/activity/editor
  copy, identifiers, templates, redaction, localized catalog keys.
- Hardware/GUI smoke (panel Rules sheet CRUD/templates/editor/test button, live mic/app
  trigger, real Gen 1 headphone mode/EQ/Immersive confirmation) remains for the
  orchestrator; this implementation is verified with deterministic fake
  providers/FakeSession/unit tests only.
