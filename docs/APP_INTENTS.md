# Native automation surface (QC-22)

This document covers the App Intents / App Shortcuts actions, global hotkeys,
WidgetKit extension, shared widget snapshot, and deep links added by QC-22. It
records what is implemented and unit-tested with the Command Line Tools toolchain
and what still requires full Xcode, GUI interaction, or real hardware.

## Build and verification status on this machine

- Toolchain: full **Xcode 27.3** is installed and selected
  (`/Applications/Xcode.app/Contents/Developer`), and the Command Line Tools
  SwiftPM path (`swift build`, `swift test`, `swift build -c release`,
  `./scripts/bundle.sh --no-sign`) remains supported.
- **Xcode project added:** `QuietControl.xcodeproj` (shared scheme `QuietControl`)
  contains the macOS app target `QuietControl` (bundle id
  `io.github.narendran-kannan.quietcontrol`) and WidgetKit extension target
  `QuietControlWidget` (`io.github.narendran-kannan.quietcontrol.widget`). Both
  link the local Swift package's library products; the CLI, probe, and tests
  remain SwiftPM-only.
- **App Intents metadata is now generated and verified with Xcode:**
  `xcodebuild -project QuietControl.xcodeproj -scheme QuietControl -configuration Debug -derivedDataPath build/xcode build`
  succeeds and writes `Contents/Resources/Metadata.appintents/` with
  10 discoverable actions and nine App Shortcut phrases. `SetEQPresetIntent` is
  present as a Shortcuts action but excluded from `AppShortcutsProvider` phrases
  because App Shortcut phrase interpolation only accepts `AppEnum`/`AppEntity`
  parameters and its `preset` parameter is a free-form built-in/custom name.
- **Unsigned archive smoke verified:** a Release build and
  `xcodebuild archive ... CODE_SIGNING_ALLOWED=NO` succeed, embedding
  `Metadata.appintents`, `PrivacyInfo.xcprivacy`, the asset-catalog icon, and
  `Contents/PlugIns/QuietControlWidget.appex`. A *signed* App Store/Developer ID
  archive still needs an active paid Apple Developer Program membership and
  provisioning profiles.
- **CLT-only bundle path:** SwiftPM still does not run
  `ExtractAppIntentsMetadata`, and `scripts/bundle.sh` keeps working without
  Xcode (logging honestly that metadata is not embedded). Use the Xcode project
  for App Intents/Shortcuts/App Store builds.
- **Still pending GUI/hardware smoke:** live Shortcuts app discovery and
  execution, hotkey registration/triggers, widget-gallery install and timeline
  updates, signed sandbox/App Group behavior, and real Bluetooth hardware runs
  were not exercised in this non-interactive session. Unit tests use fake
  registrars/sessions/stores.

## App Intents actions (macOS 14+)

All intents live in `Sources/QuietControl/AppIntents.swift` and delegate to
`AutomationController` (`Sources/QuietControl/AutomationController.swift`) with
`AppModel` as the production `AutomationBackend`
(`Sources/QuietControl/AppModel+Automation.swift`). Controller methods loop no
Bluetooth or UI state directly; mutations call the normal validated/confirmed
`AppModel` flows and throw typed `AutomationActionError`s. Success dialogs are
only returned after the confirmed backend state matches the request.

| Intent | Parameter | Behaviour / typed failures |
|---|---|---|
| `SetListeningModeIntent` | `mode: Quiet\|Aware\|Immersion` | Activates the session and waits up to 8 s for ready, then runs `AppModel.selectListeningMode`. Success requires fresh confirmed mode matching the preset; mismatches/timeouts/failures throw (`modeUnconfirmed`, `modeSwitchFailed`, `notReady`, `appQuitting`). |
| `CycleListeningModeIntent` | none | Quiet → Aware → Immersion → Quiet from the confirmed current mode. Refreshes a stale mode first; unknown/cinema/custom/modified `0xFF` returns `currentModeNotCyclable` (never guessed). |
| `SetImmersiveIntent` | `setting: Still\|Motion` | Requires a ready supported device with writes enabled and confirmed effective Immersion; otherwise `immersiveUnsupported` / `immersiveWritesDisabled` / `immersiveNotInImmersion`. Calls `AppModel.setImmersive` and verifies the confirmed target. |
| `SetEQPresetIntent` | `preset: String` | Resolves a built-in preset by raw id or localized name (Flat, Bass+, Vocal, Podcast, Bright) or a custom preset by name/UUID (case-insensitive, trimmed). Unknown/empty names are typed errors listing available presets. Applies via `AppModel.setEQPreset` and verifies the confirmed profile; unsupported/not-ready/failed/unconfirmed are typed errors. |
| `GetBatteryIntent` | none | Refreshes battery through the confirmed model; returns device name + aggregate percentage, or honest “level is unknown” / “Battery unavailable: reason”; disconnected/not-ready throws. |
| `GetCurrentModeIntent` | none | Refreshes if stale, then reports Quiet/Aware/Immersion/Cinema/Custom N/Modified/Unknown (N), or `Current listening mode is unknown.` when no confirmed mode exists. |
| `EnableRuleIntent` / `DisableRuleIntent` | `rule: String` | Resolves a saved rule (#21) by UUID or trimmed case-insensitive name; ambiguous duplicate names, empty, missing, and store-save failures are typed errors. Persists via normal rule store. |
| `RunRuleIntent` | `rule: String` | Requires a saved, enabled, valid rule and ready device, then runs its actions now through `RuleEngine.runRuleNow(id:)` using the normal confirmed mode/immersive/EQ delegate paths (no baselines captured, no overlapping evaluation); disabled/invalid/not-ready/busy/failed are typed errors. |
| `ShowPanelIntent` | none | Sends the same panel show request used by `quietcontrol://status` (pending show is flushed once the status-item presenter exists). |

`QuietControlShortcuts` (`AppShortcutsProvider`) declares phrases for nine
actions. `SetEQPresetIntent` is deliberately not listed there because App
Shortcut phrase interpolation only supports `AppEnum`/`AppEntity` parameters and
its `preset` parameter must accept both built-in names and user-saved custom
presets; it remains available as a Shortcuts action through App Intents
metadata. Parameter enums (`IntentListeningMode`, `IntentImmersiveSetting`) map
directly onto the existing app/session values.

### Unit-test coverage vs untested runtime

`Tests/QuietControlTests/AutomationControllerTests.swift` exercises the pure
controller with `FakeAutomationBackend` and integration with `AppModel` +
`FakeSession`: mode mapping/confirmation/failure rollback, cycle from every
confirmed preset and non-preset/unknown/0xFF modes, stale refresh, immersive
capability refusals, EQ built-in/custom/unknown resolution and unconfirmed apply,
battery known/unknown/unavailable/disconnected formatting, current-mode honesty,
rule resolution/enable/disable/run validation, and `ShowPanel`. The App Intents
`perform()` methods themselves and the AppShortcuts metadata/runtime are thin
adapters and are not executed by unit tests; they need the Xcode-built app and
Shortcuts app smoke described below.

## App Intents metadata / Xcode build

`appintentsmetadataprocessor` is shipped with full Xcode, not the Command Line
Tools. Xcode's `ExtractAppIntentsMetadata` build phase (build setting
`EXTRACT_APP_INTENTS_METADATA = YES` on the app target) scans the app binary's
App Intents conformances and emits `Contents/Resources/Metadata.appintents`,
which Shortcuts uses to index actions. SwiftPM does not run this phase.

The repository now contains the Xcode project:

- App target: `QuietControl` (`Sources/QuietControl`, 40 Swift files, linked
  package products `BmapCore`, `BmapLink`, `BmapSession`, `BmapBLE`,
  `BmapRFCOMM`, `MacAudio`, `QuietControlAutomation`).
- Widget extension target: `QuietControlWidget` (`Sources/QuietControlWidget`,
  linked `QuietControlAutomation`), embedded in the app's `Contents/PlugIns`.
- Resources: `packaging/appstore/Assets.xcassets` (`AppIcon`),
  `packaging/appstore/PrivacyInfo.xcprivacy` (app and widget),
  `Sources/QuietControl/Resources/en.lproj/Localizable.strings` copied into the
  main bundle (`L10n` uses `Bundle.module` only under `#if SWIFT_PACKAGE`).
- Info.plists: `packaging/appstore/QuietControl-Info.plist` and
  `QuietControlWidget-Info.plist` (marketing/build versions, Bluetooth usage
  string, `LSUIElement`, URL scheme, `ITSAppUsesNonExemptEncryption = NO`,
  `QuietControlAppGroup = $(QUIETCONTROL_APP_GROUP)`).
- Entitlements: Debug uses `*.debug.entitlements` (sandbox + Bluetooth for the
  app, sandbox for the widget, **no App Group**) so local ad-hoc
  "Sign to Run Locally" builds work without provisioning profiles; Release uses
  the App Store entitlement templates with the App Group and requires a signed
  team/profile. Both configurations are wired through the shared build setting
  `QUIETCONTROL_APP_GROUP` (default
  `group.io.github.narendran-kannan.quietcontrol`).

Local build and metadata verification commands:

```sh
# Debug app + widget with ad-hoc local signing and embedded metadata
xcodebuild -project QuietControl.xcodeproj -scheme QuietControl \
  -configuration Debug -derivedDataPath build/xcode build
ls build/xcode/Build/Products/Debug/QuietControl.app/Contents/Resources/Metadata.appintents

# Unsigned Release archive smoke (not submittable)
xcodebuild archive -project QuietControl.xcodeproj -scheme QuietControl \
  -configuration Release -derivedDataPath build/xcode \
  -archivePath build/xcode/QuietControl.xcarchive CODE_SIGNING_ALLOWED=NO
```

For a signed App Store/Developer ID archive later, select the paid team and
provisioning profiles (register the App Group and both bundle IDs first) and
override the local ad-hoc signing settings, e.g.
`xcodebuild archive ... DEVELOPMENT_TEAM=<TEAMID> CODE_SIGN_STYLE=Automatic`.
See [`APP_STORE.md`](APP_STORE.md) for the full App Store checklist.

`scripts/bundle.sh` keeps working without Xcode and logs whether
`appintentsmetadataprocessor` is available; it does not attempt a guessed manual
processor invocation because the CLI flags are toolchain/Xcode-specific.

## Global hotkeys

- **Implementation:** `Sources/QuietControl/Hotkeys.swift` contains the pure
  model (`HotkeyAction`, `HotkeyModifiers`, `HotkeyShortcut`,
  `HotkeyConfiguration`), local file store, registrar protocol/manager, and
  validation; `CarbonHotkeyRegistrar.swift` uses Carbon
  `RegisterEventHotKey` / `InstallEventHandler` / `UnregisterEventHotKey` /
  `RemoveEventHandler` (no Accessibility permission, no third-party dependency).
- **Defaults:** Quiet ⌥⌘1, Aware ⌥⌘2, Immersion ⌥⌘3, Cycle ⌥⌘0. Registration
  is **disabled by default** so QuietControl does not steal shortcuts silently;
  enabling the toggle registers the configured bindings. Every action can be
  recorded, cleared, or reset to defaults in the Hotkeys sheet opened from the
  panel footer (`footer.hotkeysButton`).
- **Conflicts/errors:** Shortcut validation rejects missing modifiers,
  Shift-only modifiers, unsupported modifier bits, and out-of-range key codes.
  Duplicate bindings are rejected with an inline error; OS registration failures
  (including `eventHotKeyExistsErr` → “already in use by another app or system
  shortcut”) are shown per action and in the summary instead of being ignored.
  Re-applying a configuration unregisters previous registrations first.
- **Persistence:** `Application Support/QuietControl/hotkeys.json`, atomic JSON
  with `schemaVersion: 1`. Missing files load defaults; corrupt, invalid, or
  version-mismatched files recover to disabled defaults and surface a store
  error. Explicit `AppModel` test initializers default to
  `InMemoryHotkeyConfigurationStore` + `NoopHotkeyRegistrar` so tests never read
  or write real files or register real hotkeys.
- **Actions:** Triggered hotkeys call the same `AutomationController` confirmed
  flows used by intents (session activation/wait if needed, normal
  `selectListeningMode`/cycle, no optimistic success). `shutdown()` and `quit()`
  call `HotkeyManager.unregisterAll()`; the Carbon registrar also removes its
  event handler.
- **Pending live smoke:** Carbon registration requires a GUI session and an
  orchestrator/user check that the shortcuts trigger confirmed switches from
  another app and that a deliberately conflicting shortcut surfaces an error.

## WidgetKit extension + shared snapshot

- **Snapshot model/store:** `Sources/QuietControlAutomation/WidgetSnapshot.swift`
  defines Foundation-only `WidgetSnapshotMode`, `WidgetSnapshot` (`schemaVersion
  = 1`, device display name, aggregate battery percentage or `nil`, connected
  flag, confirmed mode with quiet/aware/immersion/cinema/custom/liveModified
  (`0xFF`)/unknown/unavailable, timestamp), `FileWidgetSnapshotStore` (atomic
  JSON), `InMemoryWidgetSnapshotStore`, and pure
  `WidgetSnapshotPresentation` helpers for device/status/battery/mode text,
  accessibility label, and the `quietcontrol://status` deep link.
- **App publishing:** `AppModel` publishes the snapshot only when the confirmed
  content (connection, device name, fresh battery percentage, fresh confirmed
  mode) changes, then calls an injectable `WidgetReloading` hook whose production
  implementation calls `WidgetCenter.shared.reloadTimelines(ofKind:
  "QuietControlWidget")`. Published from the session-state mirror,
  battery/mode refreshes/pushes, and mode failure staleness; disconnect writes a
  not-connected snapshot with unavailable mode/battery. Explicit test
  initializers default to a no-op store/reloader; tests verify writes/reloads
  with fakes.
- **Shared path / entitlements:** Without a build-configured App Group key
  (`QuietControlAppGroup` in Info.plist), both app and widget use
  `~/Library/Application Support/QuietControl/widget-snapshot.json` and never
  call `containerURL` (avoiding the macOS 15+ "access data from other apps"
  prompt on ad-hoc builds). When the key is present (App Store/sandboxed builds
  from `bundle.sh --app-store` or the Xcode targets), `FileWidgetSnapshotStore`
  uses the container for that registered App Group ID; both the app and widget
  must carry the matching App Group entitlement. The snapshot file is written
  with `0600` permissions. A system-sandboxed widget extension cannot read the
  app's private container, so App Store builds must configure the group in both
  targets. Live widget-gallery registration and sandbox behavior remain
  orchestrator smoke items (see [`APP_STORE.md`](APP_STORE.md)).
- **Extension:** `Sources/QuietControlWidget/QuietControlWidget.swift` is a
  WidgetKit + SwiftUI extension target (`QuietControlWidget.appex`) built both
  by the SwiftPM bundle script and by the Xcode project. It uses `@main
  WidgetBundle`, `StaticConfiguration`, small/medium layouts (device, battery,
  mode, not-connected state), `.widgetURL(quietcontrol://status)`, and a
  timeline refresh policy. It has no widget buttons (those would require App
  Intents metadata in the extension); the whole widget deep-links to the panel.
  The Xcode target embeds it in the app's `Contents/PlugIns`; `scripts/bundle.sh`
  builds/signs the same appex for GitHub/Homebrew bundles and warns rather than
  embedding a broken extension if a toolchain cannot build it.

## Deep links

Existing links are unchanged:

- `quietcontrol://mode/quiet|aware|immersion[?announce=1]`
- `quietcontrol://status` (also the widget/intent panel deep link)

QC-22 adds:

- `quietcontrol://cycle` — advances the confirmed mode Quiet → Aware →
  Immersion (or reports/logs an error for unknown/modified modes) through the
  same automation controller; empty/`/` path only, query ignored, extra path
  unknown. `quietcontrol url quietcontrol://cycle` is accepted by the CLI;
  `mode`/`show` behavior is unchanged. `quietcontrol://eq/...`,
  `quietcontrol://immersive/...`, and `quietcontrol://rule/...` remain
  recognized-but-unsupported namespaces as before.

## Tests added (all deterministic, no real hotkeys/widgets/Bluetooth)

- `Tests/QuietControlAutomationTests/WidgetSnapshotTests.swift`: snapshot
  mode raw/token/display mapping, Codable roundtrip/sanitization/schema
  rejection, file store missing/corrupt/version/clear, in-memory store,
  presentation states (missing/connected/disconnected/unknown battery), and
  cycle URL/CLI parsing.
- `Tests/QuietControlTests/AutomationControllerTests.swift`: App Intents
  controller/backend validation, confirmed mode switch and failure mapping,
  session activation/timeout/quit, cycle pure logic + controller, immersive
  availability/errors, EQ resolver/apply/unconfirmed/failure, battery and
  current-mode formatting, rules resolve/enable/disable/run, and `AppModel` +
  `FakeSession` integration confirming `selectMode` calls and no false success.
- `Tests/QuietControlTests/RuleRunAutomationTests.swift`: `RuleEngine.runRuleNow`
  applied/skipped/failed/disabled/missing/invalid/not-ready and AppModel backend
  rule enable/run integration.
- `Tests/QuietControlTests/HotkeysTests.swift`: shortcut validation/Carbon
  mask/display/Codable, configuration defaults/duplicates/conflicts/unknown
  keys, file store corrupt/invalid recovery, manager register/re-register/
  conflict/duplicate/disable/unregister/trigger lifecycle, presentation
  identifiers/strings, AppModel toggle/persistence/conflict/corrupt-store/quit
  cleanup and confirmed hotkey triggers.
- `Tests/QuietControlTests/WidgetSnapshotIntegrationTests.swift`: AppModel
  snapshot writes/reloads on ready/battery/mode push/modified/disconnect,
  dedupe, and write-failure handling.
- `Tests/QuietControlTests/AutomationStringsTests.swift` + source guard test:
  catalog coverage/non-empty copy and widget-target import boundaries.

## Remaining orchestrator / Xcode smoke

1. **Shortcuts live smoke (pending):** build/launch the Xcode app, open
   Shortcuts, confirm the ten QuietControl actions appear, and run each intent
   with the app running and launched on demand; verify dialogs/errors and
   confirmed state. Metadata extraction/contents are verified, but actual
   Shortcuts UI indexing has not been exercised in this non-interactive
   session.
2. **Hotkeys live smoke (pending):** launch the bundle, open the Hotkeys sheet,
   enable hotkeys, trigger Quiet/Aware/Immersion/Cycle from another app, test
   conflict/error display, recapture/clear/reset, persistence across relaunch,
   and cleanup on quit.
3. **Widget live smoke (pending):** add the widget from the macOS widget gallery,
   verify small/medium layouts, not-connected state, deep-link click opening the
   panel, and timeline updates after confirmed mode/battery changes; check
   sandbox/App Group behavior for the signed distribution build.
