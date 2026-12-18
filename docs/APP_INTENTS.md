# Native automation surface (QC-22)

This document covers the App Intents / App Shortcuts actions, global hotkeys,
WidgetKit extension, shared widget snapshot, and deep links added by QC-22. It
records what is implemented and unit-tested with the Command Line Tools toolchain
and what still requires full Xcode, GUI interaction, or real hardware.

## Build and verification status on this machine

- Toolchain: Swift 6.4 + Command Line Tools only (no full Xcode / `xcodebuild`).
- `swift build`, `swift test`, `swift build -c release`, and
  `./scripts/bundle.sh --no-sign` succeed.
- The App Intents types and `AppShortcutsProvider` compile in the app target
  against the macOS SDK's `AppIntents` framework.
- The WidgetKit extension target (`QuietControlWidget`) compiles and links with
  SwiftPM/CLT, and `bundle.sh` embeds it at
  `QuietControl.app/Contents/PlugIns/QuietControlWidget.appex` (ad-hoc signed,
  Info.plist `NSExtensionPointIdentifier = com.apple.widgetkit-extension`,
  bundle id `io.github.narendran-kannan.quietcontrol.widget`).
- **App Intents metadata is not embedded in CLT-only builds.**
  `xcrun --find appintentsmetadataprocessor` fails because the processor is not
  part of the Command Line Tools, and SwiftPM does not run Xcode's
  `ExtractAppIntentsMetadata` / `APPINTENTS_METADATA` build phase. No
  `Metadata.appintents` file is produced by `swift build`; the bundle script
  checks for the processor and logs this limitation instead of fabricating
  metadata. Consequently Shortcuts action discovery is **not verified** and is
  not claimed here.
- No live hotkeys, Shortcuts runs, widget-gallery installs, or Bluetooth
  commands were exercised in this non-interactive session. Unit tests use fake
  registrars/sessions/stores; no real hotkeys are registered and no real
  Bluetooth is touched.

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

`QuietControlShortcuts` (`AppShortcutsProvider`) declares phrases for all ten
actions. Parameter enums (`IntentListeningMode`, `IntentImmersiveSetting`) map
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

## App Intents metadata / Xcode build steps

`appintentsmetadataprocessor` is shipped with full Xcode, not the Command Line
Tools. Xcode's `ExtractAppIntentsMetadata` build phase (build setting
`EXTRACT_APP_INTENTS_METADATA` / `APPINTENTS_METADATA`) scans the app binary's
App Intents conformances and emits `Metadata.appintents`, which Shortcuts uses
to index actions. SwiftPM does not run this phase.

To build an Xcode app with metadata once full Xcode is available:

1. Install Xcode (macOS 14+ SDK), select it, and verify the tool:
   ```sh
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   xcode-select -p
   xcrun --find appintentsmetadataprocessor
   xcrun appintentsmetadataprocessor --help   # inspect the installed tool's flags
   ```
2. Create an Xcode macOS App target named `QuietControl` (bundle id
   `io.github.narendran-kannan.quietcontrol`, deployment target 14.0,
   `LSUIElement = YES`, URL scheme `quietcontrol`, Bluetooth usage strings —
   matching the `Info.plist` generated by `scripts/bundle.sh`). Add the repo as
   a local Swift package and link its library products (`BmapCore`, `BmapLink`,
   `BmapSession`, `BmapBLE`, `MacAudio`, `QuietControlAutomation`), then include
   the `Sources/QuietControl` sources and `Resources/en.lproj/Localizable.strings`
   in that target. Keep `EXTRACT_APP_INTENTS_METADATA = YES` (default when the
   target links `AppIntents`).
3. Add the widget extension target from `Sources/QuietControlWidget` if desired
   (bundle id `io.github.narendran-kannan.quietcontrol.widget`, extension point
   `com.apple.widgetkit-extension`, embeds into the app's `Contents/PlugIns`;
   `NSExtension` dict matches the one written by `bundle.sh`). For App Group
   snapshot sharing, register an App Group (for example
   `group.io.github.narendran-kannan.quietcontrol`, or a team-prefixed ID such as
   `TEAMID1234.io.github.narendran-kannan.quietcontrol`), add the App Groups
   capability to both targets, set `QUIETCONTROL_APP_GROUP` to the same value,
   and sign both with the same team. `bundle.sh --app-store` does this from
   `packaging/appstore/entitlements/` and writes `QuietControlAppGroup` into both
   Info.plists; unentitled/GitHub builds omit that key.
4. Build/archive with Xcode or:
   ```sh
   xcodebuild -project QuietControl.xcodeproj -scheme QuietControl \
     -configuration Release -derivedDataPath build/xcode build
   ```
5. Verify the metadata extraction log and the produced `Metadata.appintents`
   inside the built `.app` bundle (conventionally `Contents/Resources/`); launch
   the app, open Shortcuts, search for QuietControl, and run each action. Grant
   Bluetooth permission when prompted. For signed distribution builds, embed the
   widget extension and re-check `codesign --verify --deep --strict`.

`scripts/bundle.sh` keeps working without Xcode and logs whether
`appintentsmetadataprocessor` is available; it does not attempt a guessed manual
processor invocation because the CLI flags are toolchain/Xcode-specific and the
tool is absent from CLT.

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
  SwiftPM executable target using `WidgetKit` + `SwiftUI` with `@main
  WidgetBundle`, `StaticConfiguration`, small/medium layouts (device, battery,
  mode, not-connected state), `.widgetURL(quietcontrol://status)`, and a
  timeline refresh policy. It has no widget buttons (those would require App
  Intents metadata in the extension); the whole widget deep-links to the panel.
  `scripts/bundle.sh` builds the release product and embeds/signs
  `Contents/PlugIns/QuietControlWidget.appex`; if a future toolchain cannot
  build it, the script warns and skips the appex rather than embedding a broken
  extension.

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

1. Build with full Xcode per above, confirm `Metadata.appintents`/Shortcuts
   action discovery, run each intent in Shortcuts with the app running and
   launched-on-demand, verify dialogs/errors and confirmed state.
2. Launch the bundle, open the Hotkeys sheet, enable hotkeys, trigger
   Quiet/Aware/Immersion/Cycle from another app, test conflict/error display,
   recapture/clear/reset, persistence across relaunch, and cleanup on quit.
3. Add the widget from the macOS widget gallery, verify small/medium layouts,
   not-connected state, deep-link click opening the panel, and timeline
   updates after confirmed mode/battery changes; check sandbox/App Group
   behavior for the signed distribution build.
