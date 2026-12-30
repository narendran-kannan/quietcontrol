# Architecture and test harness

## Documentation map

- [`BMAP.md`](BMAP.md) — maintained BMAP packet/transport/operation reference,
  verification status/evidence, capability matrix, and safety caveats.
- [`HARDWARE_TESTING.md`](HARDWARE_TESTING.md) and
  [`hardware-notes.md`](hardware-notes.md) — test matrix/checklist, safe
  testing rules, log collection/sanitization, and the sanitized live evidence
  log.
- [`../PRIVACY.md`](../PRIVACY.md), [`../SECURITY.md`](../SECURITY.md), and
  [`../CONTRIBUTING.md`](../CONTRIBUTING.md) — local storage inventory,
  vulnerability reporting/local-only network policy, and contributor workflow.
- [`RELEASING.md`](RELEASING.md), [`VERIFYING_RELEASES.md`](VERIFYING_RELEASES.md),
  [`../CHANGELOG.md`](../CHANGELOG.md), and
  [`adr/0002-omit-sparkle-for-v1.md`](adr/0002-omit-sparkle-for-v1.md) — release
  checklist/packaging/signing-credential rules, artifact verification, draft
  changelog/hardware limitations, and the v1 Sparkle-omission decision.

## Module boundaries

```
QuietControl (SwiftUI views + AppModel + AppKit status item/popover +
               App Intents, Carbon hotkeys, WidgetKit reload hook)
  ├── QuietControlAutomation (Foundation-only URL grammar, CLI parser/driver, build identity,
  │     │                      widget snapshot model/store/presentation helpers)
  │     └── QuietControlCLI executable (`quietcontrol` product) → /usr/bin/open -g
  └── QuietControlWidget executable (WidgetKit + SwiftUI extension, links QuietControlAutomation)
  ├── BmapSession (HeadphoneSession lifecycle, reconnect, idle, capabilities)
  │     └── BmapLink (single-flight request broker, events, timeouts)
  │           └── BmapTransport (raw BMAP packet bytes in both directions)
  │                 ├── BmapBLE (CoreBluetooth, FEBE service)        ← default
  │                 ├── BmapRFCOMM (IOBluetooth, opt-in Classic fallback, QC-24)
  │                 └── VirtualHeadphone (Foundation-only in-memory simulator)
  └── MacAudio (CoreAudio HAL outputs, Bose matching, default switch, recovery)
        └── BmapCore (DeviceAddress only; no Bluetooth APIs)
BmapCore (packet codec, LE segments, typed decoders/builders, safety guards)
```

`BmapCore`, `BmapLink`, `BmapSession`, `VirtualHeadphone`,
`QuietControlAutomation`, and `QuietControlCLI` must not import CoreBluetooth or
IOBluetooth; `BmapBLE` owns CoreBluetooth only and `BmapRFCOMM` owns IOBluetooth
only (each must not import the other transport module). `QuietControlAutomation`/`QuietControlCLI` are Foundation-only (no
SwiftUI/AppKit/WidgetKit/AppIntents/Carbon/ServiceManagement). `QuietControlWidget`
may import SwiftUI/WidgetKit and the Foundation-only `QuietControlAutomation`, but
must not import Bluetooth/CoreAudio/AppKit/ServiceManagement. App Intents,
Carbon hotkeys, and WidgetKit reload hooks live only in the `QuietControl` app
target. `ServiceManagement` is imported only by
`Sources/QuietControl/LaunchAtLogin.swift`. `MacAudio` is CoreAudio + Foundation +
`BmapCore` only; it must not import CoreBluetooth/IOBluetooth/BmapBLE/BmapLink/
BmapSession/SwiftUI/AppKit, and Foundation-only modules must not import
CoreAudio/MacAudio. `QuietControl` views/AppModel use the `MacAudio` abstraction
without importing CoreAudio directly. Source guard tests and the CI grep enforce
these boundaries. `VirtualHeadphone` is a **library target/product** (not
test code) so `BmapLinkTests`, `BmapSessionTests`, `BmapBLETests`, and app/UI
model tests can import it.

Because default macOS APFS is case-insensitive, SwiftPM cannot keep `QuietControl`
and `quietcontrol` product outputs in one build directory. The app's SwiftPM
product is `QuietControlApp` (target/module stays `QuietControl`); the bundle
script copies it to `QuietControl.app/Contents/MacOS/QuietControl`. The lowercase
`quietcontrol` CLI is installed in `QuietControl.app/Contents/Helpers/quietcontrol`
(a separate directory because the two names collide as files on case-insensitive
APFS).

## Header status and battery (QC-11/QC-20)

- **Read model:** `BatteryStatus` (`BmapSession/BatteryStatus.swift`) wraps decoded
  `BatteryRecord`s via `BatterySnapshot` (`BmapCore/BatterySnapshot.swift`), preserves every
  per-component level (`percent == nil` for `0xFF`, `minutesRemaining == nil` for `0xFFFF`),
  and carries freshness metadata (`lastUpdated`, `isStale`, `failure`) plus `charging:
  BatteryChargingStatus` (`.unknown`, `.onBattery`, `.cableConnected`, `.unsupported`;
  `isCharging: Bool?` remains a compatibility view). `isLow` is true for a known percentage
  `<= 20` (`21` and unknown are not low); a real `0%` is distinct from unknown.
  **Aggregate rule for the header (QC-20):** prefer a known `combined` (`4`) record; else
  the lower known right (`1`)/left (`2`) bud level (a lone known bud is the single-value
  fallback; ties prefer right); else a known legacy/primary (`0`) single/headphones
  record; otherwise unknown (`nil`) and never `0%`. The charging `case` (`3`) and unknown
  component IDs are never used as the aggregate. `remainingMinutes` follows the
  representative aggregate record.
- **Read/push transport:** `HeadphoneSession.readBattery()` runs a read-only `2.2` GET
  expecting `.status` via `withLink(_:)` with `SessionConfiguration.batteryTimeout`
  (default 4 s), decodes `BatteryRecord.decode`, and tags the result with the link's
  monotonic `connectionGeneration` (also in `SessionSnapshot`). `batteryUpdates` surfaces
  only valid `2.2` `STATUS` packets received on the current ready link; unrelated
  addresses/operators, malformed payloads, and events from an old link ID/generation are
  ignored. QC-20 adds `readChargingState(timeout:)`: read-only `2.5` GET expecting STATUS
  `[0/1]` via `withLink` bounded by `SessionConfiguration.chargingReadTimeout` (default
  4 s), returning `ChargingReadResult` (typed `ChargingState`, `isUnsupported`, mapped
  `BatteryFailure?`, generation). Unsupported firmware (ERROR 3/4/5) and
  malformed/timeout/fault outcomes return `state == nil` and leave the session ready;
  not-ready/stale reads throw `SessionError.notReady`; shutdown/disconnect/link/
  generation guards apply. No writes are constructed by `2.2`/`2.5` paths, and
  unsolicited `2.5` pushes are intentionally not consumed (charging is fetched via
  bounded GETs). This is typed plumbing for future `HeadphoneClient` operations.
- **App refresh/debounce/staleness:** `AppModel` refreshes `2.2` on session ready
  (including reconnect), panel open (short 200 ms debounce on an injectable `BmapClock`,
  cancelled on panel close), the header Refresh action, and battery pushes. Overlapping
  refreshes coalesce to one in-flight read plus at most one follow-up; results are applied
  only if they match the current ready connection generation, product ID, and update
  serial, so stale/out-of-order responses and old-generation pushes cannot overwrite
  newer state. Timeout/error while ready keeps the last known value and timestamp but
  marks it stale with a `BatteryFailure`; disconnect/reconnecting/failed/unavailable/idle
  marks the retained reading stale (never fresh) and clears retained charging state so an
  old link's cable state is not shown fresh after reconnect. Changing product ID clears
  the old reading + charging until new reads succeed. QC-20 `refreshCharging()` reads
  `2.5` on ready/reconnect, the shared panel-open debounce, header Refresh
  (`refreshBatteryAndCharging()`), URL status refresh, and after battery pushes,
  coalescing one in-flight read plus at most one follow-up (no periodic polling). A
  failed/unsupported read omits the indicator silently and never marks the battery stale;
  generation/product/serial guards ignore stale charging results.
- **Header UI/actions:** `DeviceHeaderPresentation` + `HeaderView` show device name/model,
  explicit status copy for every state (`Connected`, `Connecting…`,
  `Reconnecting (attempt n)`, `Headphones not found`, `Bluetooth unavailable`, failure
  reason), battery pill (`80%`, `—` for unknown, dimmed old value + `Battery unavailable`
  caption when stale) with semantic `.red` styling only for a fresh reading `<= 20%`, and
  a refresh action with help/VoiceOver freshness and low-battery copy. Actions are
  state-specific in the header: Connect (idle), Cancel (connecting/reconnecting), Retry
  (failed/unavailable), Open Bluetooth Settings (off/unauthorized), Refresh + Disconnect
  (ready). `OnboardingCardView` is informational so actions are not duplicated; the QC-10
  identifiers `onboarding.retryButton` / `onboarding.openBluetoothSettingsButton` are
  retained on the header retry/settings buttons. For earbuds (`0x4062` capability or
  generic multi-record component IDs 1/2/3/unknown), `HeaderView` additionally shows a
  compact localized Right / Left / Case pill row (`—` unknown/missing, red per component
  when fresh `<= 20%`) and a charging indicator when fresh/known (“Cable connected” or “On
  battery” with tooltip/accessibility noting no charge rate); headphones keep the single
  battery pill unchanged. Views never import CoreBluetooth/BmapBLE.
- **Menu-bar label:** `MenuBarPresentation` maps ready + fresh + known battery to
  the template headphones glyph plus percentage text; unknown, stale, failure, or
  not-ready states hide the percentage. Because template `NSStatusItem` images cannot be
  tinted red reliably, a fresh low reading (`<= 20%`) adds the template warning glyph
  `exclamationmark.triangle` beside the headphones glyph instead of faking red tinting.
  For earbuds the percentage is always the `BatterySnapshot` aggregate (combined/lower of
  buds; never the case). `MenuBarLabelView` reads the observable `AppModel`, so it updates
  with state/battery changes; evaluating it performs no CoreBluetooth work.

## Earbuds battery components and charging (QC-20)

- **Grouped snapshot (`BmapCore`):** `BatterySnapshot`/`BatteryComponentLevel` group `2.2`
  records by component ID (0 primary/legacy/headphones, 1 right, 2 left, 3 case, 4
  combined), not wire order; `components` are canonical sorted unique IDs, duplicate
  records after the first are counted in `duplicateComponentIDs`, and unknown IDs are
  preserved as `component N` but ignored for the aggregate. `aggregatePercent`/
  `aggregateMinutesRemaining`/`aggregateComponent` implement combined → lower right/left
  (lone known bud fallback; tie prefers right) → primary → unknown; case is never the
  aggregate. Equality compares grouped canonical state (wire order is retained in
  `records` for diagnostics but ignored for equality). Payload decode rejects malformed/
  short payloads through `BatteryRecord.decode` (`invalidLength`/`valueOutOfRange`).
  `ChargingState` `2.5` decoding maps `1` → cable connected, `0` → on battery (with
  `isCableConnected`/`isOnBattery`; legacy `isCharging` alias) and shows accurate copy
  (“Cable connected”/“On battery”) without inventing charging rate.
- **Session/AppModel/UI:** `HeadphoneSession.readChargingState` and
  `ChargingReadResult` implement the read-only `2.5` path; `BatteryStatus` exposes
  per-component accessors (`right`/`left`/`chargingCase`/`combined`), unknown markers,
  `isLow` per component, and `charging: BatteryChargingStatus`. `AppModel` keeps grouped
  components/aggregate/charging in `battery`, preserves charging across `2.2` refreshes/
  pushes unless the product/generation changes, and hides charging on stale/not-ready
  states. `BatteryPresentation`/`DeviceHeaderPresentation` derive component pills and
  charging copy only for component-capable devices; headphones' presentation equality is
  unchanged even when a `2.5` read is known. `L10n`/`Localizable.strings` include all
  component/charging copy. Identifiers: existing `header.battery` remains on the aggregate
  pill (`BatteryPresentation.aggregateAccessibilityIdentifier == "battery.aggregate"`),
  plus `battery.components`, `battery.component.right/left/case` (and numeric IDs),
  `battery.charging`, `battery.cableConnected`, and `battery.onBattery`.
- **VirtualHeadphone/tests:** `VirtualCapabilities.chargingSupported` (default true; false
  returns `FuncNotSupported` for `2.5`) and `pushChargingChange(_:after:)` supplement
  existing `isCharging`, scripts/faults, and grouped battery records. Tests:
  `BatterySnapshotTests`, `VirtualHeadphoneBatteryChargingTests`,
  `BatteryChargingSessionTests`, `BatteryChargingAppModelTests`,
  `BatteryChargingPresentationTests`, and updated `BatteryAndHeaderPresentationTests`/
  `AppStringsTests` cover grouped/shuffled/duplicate/unknown/case-only/legacy payloads,
  charging 0/1/malformed/unsupported, fault/timeout/readiness/session guards, read-only
  wire assertions, AppModel ready/panel/push/stale/reconnect/product-change/low-battery
  states, and UI copy/identifiers with headphones unchanged.
- **Hardware status:** implementation verified with unit tests and VirtualHeadphone
  fixtures only; no QC Ultra Earbuds 2 hardware was available. Real earbuds component
  values/case/combined UI, `2.5` charging behavior, and Gen 1 headphones unchanged/`2.5`
  behavior remain for orchestrator hardware smoke; no live verification is claimed here.

## Immersive Audio (QC-14)

- **Capability/write profile:** `DeviceCapabilities` carries `immersivePath`
  (`5.15` Gen 1 / `31.10` Gen 2+Earbuds 2 / `.none`), `immersiveWriteProfile`
  (`.none`, `.spatialAudio5_15`, `.audioModesSettings31_10`),
  `immersiveWritesEnabled` (per-profile gate), and derived
  `supportsImmersiveWrites`/`supportsImmersiveRead`. Base policy:
  `0x4066` Gen 1 has guarded `5.15` writes enabled by default so hardware
  verification can exercise the path (still marked hardware-needed);
  `0x4082` Gen 2 and `0x4062` Earbuds 2 have `31.10` writes **disabled by
  default** because guarded `31.10` writes are unverified on available hardware
  (read-only resolution/display remains allowed); unknown products are
  `.none`/read-only. `DeviceCapabilityOverride(immersiveWritesEnabled:)` (and
  `immersiveWriteProfile`/`immersivePath`) is the documented test/future
  hardware-verification override; a profile/path mismatch never enables writes.
  `HeadphoneSession.snapshot().capabilities` exposes this typed profile so the
  app/UI never hard-codes product IDs.
- **Controller/transport:** `ImmersiveAudio.swift` defines typed
  `ImmersiveSpatialTarget` (Still/Motion only; Off/unsupported are not
  constructible), `ImmersiveAudioFailure` (capability/path/writes-disabled,
  not-in-Immersion, autoCNC, invalid target/payload/spatial, echo/read-back/
  protected-field/mode-changed, device/protocol/timeout/disconnected/notReady/
  busy/cancelled; maps `BmapLinkError`/`BmapDecodeError`/guard errors at the
  session boundary), `ImmersiveAudioReadResult`, `ImmersiveModeResolution`,
  `ImmersiveAudioSetResult`, `ImmersiveAudioStatus`, and
  `ImmersiveAudioController`. `HeadphoneSession` wraps controller sequences in a
  single serialized `withLink` closure (`withLink` closures are FIFO-gated so
  another request cannot interleave between mode check, Immersive read, SETGET,
  read-back, and post-write mode check).
- **Read/resolve:** `readImmersive()` issues only `5.15`/`31.10` GET and strictly
  validates the payload (`5.15` exactly one byte 0/1/2 via
  `Gen1SpatialValidator.validate(payload:)`; `31.10` exactly five bytes via
  `AudioModesSettings(payload:)` with supported spatial; empty/short/unknown is a
  typed failure, never guessed). `resolveImmersiveMode()` runs one fresh
  read-only `31.3` GET plus, only for mode `2` or `0xFF`, one read-only
  Immersive GET; Quiet/Aware/Cinema/custom/unknown return the mode with no
  Immersive read. `0xFF` resolves to modified Immersion Still/Motion only when a
  supported path read yields Still/Motion; Off/unknown/unsupported/failure/
  missing path remain unresolved (never a confirmed preset). No SETGET/START is
  ever sent by read/resolve.
- **Guarded set:** `setImmersive(_:)` accepts only `.still`/`.motion` and runs
  everything in one serialized `withLink`: fresh `31.3` (plus read-only `0xFF`
  resolution), fresh Immersive read, guarded SETGET with exact echo, read-back
  verification, and post-write `31.3` verification. Refuses before any write
  unless capability path/profile writes are enabled, effective mode is
  Immersion (preset `2` or `0xFF` resolved Still/Motion), and (Gen 2)
  `autoCNC == 0`. Gen 2 builds the target only with
  `original.replacingSpatial(target)` and validates via
  `AudioModesSettingsWriteGuard`/`setGetRequest` (never
  `unsafeSetGetLiveSettings`), preserves all four sibling bytes, verifies the
  exact five-byte echo, then verifies read-back spatial == target and
  `cnc`/`autoCNC`/`windBlock`/`anc` exactly equal the pre-write tuple. Gen 1
  uses validated `BmapRequests.setGetSpatialGen1` (five-byte wire tuple),
  expects `[target]` echo, and verifies read-back `5.15 == target`. On real Gen 1
  hardware (firmware `1.6.7+g6ebabd2`), changing Still/Motion detaches preset
  Immersion `2` to `0xFF`; Gen 1 accepts that transition after read-back confirms
  Still/Motion (resolved as modified Immersion in the UI), while any other mode
  change is an error. Gen 2 requires `31.3` to remain `2` (unexpected detach to
  `0xFF`/other is an error). Starting from resolved `0xFF` accepts staying `0xFF`
  or becoming `2` only when Immersion stays effective with the verified target.
  Failures are typed with no fallback/retry write; concurrent set calls reject
  `.busy`.
- **App state/UI:** `AppModel.immersiveAudioStatus` mirrors path/writesEnabled,
  effective state (`.none`, `.presetImmersion(Off/Still/Motion)`,
  `.presetImmersionUnresolved`, `.modifiedImmersion(Still/Motion)`), freshness,
  pending target, set failure/retryability. It resolves read-only on
  ready/reconnect/panel open/mode refresh/mode switch success/mode push (stale
  generations/out-of-order results/product changes/disconnects are ignored or
  cleared), clears/hides on non-Immersion modes, and merges `0xFF` resolved
  Still/Motion into the Listening Mode banner (“Modified — Immersive
  (Still/Motion)”; preset rows stay unhighlighted). `ImmersiveAudioPresentation` +
  `ImmersiveAudioControlView` render a Still | Motion segmented control under
  Listening Mode only for effective Immersion (preset `2` or merged `0xFF`),
  disabled with localized “Immersive Audio unavailable” for gated/unsupported
  profiles (zero writes), pending spinner/disabled segments until confirmed
  read-back, inline Retry/Cancel error rows with spec copy (“Change rejected. Try
  again.”, “Couldn't confirm immersive audio”, “Immersive Audio unavailable”),
  and accessibility identifiers (`section.immersiveAudio`,
  `immersive.segment.still/motion`, `immersive.pending.still/motion`,
  `immersive.error`, `immersive.retryButton`, `immersive.cancelButton`,
  `immersive.modifiedBanner`, `immersive.unavailable`).
- **Tests:** `ImmersiveAudioSessionTests` cover capability/profile defaults and
  overrides; Gen 1 strict read valid/invalid/empty/short/unknown/error/timeout;
  read-only `resolve` matrix incl. `0xFF` Off/unknown/unsupported; Gen 1 exact
  SETGET bytes/read-back/mode checks; all refusal/echo/ignore/read-back/mode/
  protected-field/error/timeout failure paths with no fallback writes; Gen 2
  guarded tuple preservation (ANC/autoCNC/CNC/wind), default gating, override
  enabling, `0xFF` writes, single-flight, shutdown/disconnect. App/presentation
  tests cover live VirtualHeadphone flows, 0xFF merged banner, gated/unknown
  unavailable state, pending/rollback/Retry/Cancel, mode changes/pushes,
  reconnect/product/stale-generation guards, presentation visibility/pending/
  error/copy mapping, and new localized strings.

## Manual 3-band EQ (QC-15)

- **Controller/transport:** `BmapSession/EQControl.swift` defines typed
  `EQFailure` (notReady, disconnected, cancelled, timeout, busy, unsupported,
  invalid value/band, out-of-range with device min/max, malformed response,
  device/protocol/unexpected error, echo mismatch, read-back mismatch, sibling
  band changed, recursive `.partialApply(failedBand:applied:failure:)`, failed),
  `EQReadResult`, `EQBandWriteResult`, `EQApplyResult`, and `EQController`.
  `HeadphoneSession` adds `eqReadTimeout`/`eqWriteTimeout` (both default 4 s)
  to `SessionConfiguration` and wraps controller operations in one serialized
  `withLink` closure (the QC-14 FIFO gate prevents another request interleaving
  the initial GET, SETGET, and read-back GET). A single-flight EQ write token
  rejects concurrent `setEQBand`/`applyEQ` calls with `.busy`; results are
  guarded against shutdown, state/link replacement, and connection-generation
  changes. `BmapLinkError.protocolError` codes 4/5 (`FuncNotSupported`/
  `OpNotSupported`) and 3 (`FBlockNotSupported`) map to `.unsupported`;
  malformed/short/unknown/duplicate-band/out-of-range payloads map to
  `.malformedResponse`. Timeout/error leaves the session ready.
- **Read:** `readEQ()` issues only `1.7` GET (`01 07 01 00`) expecting `.status`
  and strictly decodes the 12-byte profile via `EQProfile(payload:)`,
  preserving device-reported signed `min`/`max`/`current` per Bass/Mid/Treble
  (including negative two's-complement values such as `0xF6 = −10`).
- **Verified band set:** `setEQBand(_:value:)` validates protocol −10…+10
  before any request, reads a fresh profile, validates against the
  device-reported `min...max`, rejects out-of-range values before any SETGET,
  and returns a zero-write no-op when current already equals the target. Else it
  sends `BmapRequests.setGetEQ(value:band:)` (`01 07 02 02 <signed> <band>`)
  and validates the STATUS reply: Gen 1 hardware returns the updated 12-byte EQ
  profile (which must confirm the target band and unchanged siblings), while
  some firmware/simulators echo the exact two-byte `[signed, band]`. Both are
  accepted only when they confirm the change. It then reads back `1.7` and
  requires the target band's `current` to equal the requested value and every
  sibling band's `current` unchanged. Any failure is typed with no
  fallback/retry write.
- **Preset/multi-band apply:** `applyEQ(targets:)` runs in one `withLink`
  closure: fresh read, upfront validation of every target against the device
  range, diff against confirmed current values, then sequential verified writes
  in Bass → Mid → Treble order only for differing bands (each with SETGET
  reply validation and read-back sibling verification). The first failure stops immediately and
  throws `.partialApply(failedBand:applied:failure:)` with the failed band and
  already-confirmed applied bands; remaining bands are never written.
- **Presets/persistence:** `QuietControl/EQPresets.swift` holds the single
  editable built-in table (`BuiltInEQPreset`): Flat `(0,0,0)`, Bass+
  `(+4,+1,+2)`, Vocal `(0,+3,+1)`, Podcast `(−2,+3,0)`, Bright `(0,+1,+4)`
  with stable ids and localized display names. `EQPresetLogic` clamps preset
  values to the fresh device-reported `min...max` (intersected with −10…+10)
  before diffing/applying, and matches the confirmed profile against clamped
  values so the active preset highlight is derived only from fresh confirmed
  state. `CustomEQPreset` validates trimmed non-empty names (max 32 chars),
  three integer values within ±10, and case-insensitive unique names (including
  built-in names). `CustomEQPresetStoring` is injected into `AppModel`;
  explicit test initializers default to `InMemoryCustomEQPresetStore`, while
  production `AppModel()` uses `FileCustomEQPresetStore` at
  `Application Support/QuietControl/custom-eq-presets.json` (JSON array of
  `{id,name,values}`). Missing file -> empty; corrupt JSON -> empty + recorded
  error; partially invalid/duplicate entries are dropped and counted while
  valid entries load. Saves/deletes update the observable list and store
  (storage failure rolls back). No network and no auto-apply on connect/first
  launch; saving uses only the last confirmed hardware values.
- **App state/UI:** `AppModel` owns `EQStatus` (confirmed `EQProfile`,
  `lastUpdated`, `isStale`, `isUnsupported`, read `failure`, `pendingTargets`,
  `pendingOperation`, `isApplying`, `setFailure`) plus `eqDraftValues` and
  `customEQPresets`, deriving `sound`/`eq` (`SoundPresentation`). EQ refreshes
  on ready/reconnect (tagged with generation) and on the shared 200 ms
  panel-open debounce after battery/mode, on explicit Refresh, and on Retry;
  stale/out-of-order reads and old generations are ignored; disconnect/
  reconnect/unavailable/failed/idle marks retained values stale; product change
  clears them; unsupported shows the disabled unavailable state and sends no
  writes. Slider drafts live in `AppModel` because CLT builds lack the SwiftUI
  macro plugin (no `@State` needed): drag updates the draft, release commits
  through `setEQBand`, and success/failure/no-op clears the draft back to the
  confirmed value. Pending targets show only subtle “Applying ……” text/spinner
  while the numeric display keeps the last confirmed signed value. On write
  failure `finishEQFailure` performs a read-only `1.7` reconciliation read to
  update confirmed values to hardware truth if possible (or keeps last
  confirmed values if the read fails), clears pending, and attaches
  `EQSetFailure` for a localized Retry/Cancel row. `SoundSectionView` (in the
  panel scroll below Listening Mode/Immersive) renders refresh/loading/
  unavailable/unsupported states, three disabled-until-confirmed band rows
  (`eq.band.*`, `eq.slider.*`, `eq.value.*`, `eq.pending.*`), step-1 sliders
  bounded by device min/max, built-in/custom preset pills with confirmed-only
  active checkmark and custom delete controls (`eq.preset.*`,
  `eq.preset.active.*`, `eq.preset.delete.*`), Reset Flat
  (`eq.resetFlatButton`), Save Preset sheet (`eq.savePresetButton`,
  `eq.presetNameField`, `eq.saveCustomPresetConfirm`, `eq.cancelCustomPreset`),
  and error row (`eq.error`, `eq.retryButton`, `eq.cancelButton`).
  `PlaceholderSection.defaults()` became empty when QC-16 replaced the final
  Audio Sources placeholder.
- **Tests:** `EQSessionTests` (19 tests) cover signed read/device range,
  malformed payload matrix, unsupported error 4/5/3 mapping, timeout/
  disconnect/shutdown/reconnect generation guards, exact signed SETGET wire
  bytes, device-range/protocol rejection with zero writes, no-op, ignored
  writes/echo override (one SETGET, no fallback), Gen 1 12-byte updated-profile
  SETGET replies accepted for signed values and rejected on wrong value/
  sibling change, read-back mismatch/sibling change scripts, device
  error/timeout, single-flight busy, preset diffing/
  order/wire count/all-matching zero writes, clamping/range rejection, and
  partial failure stopping remaining writes with context. `EQAppModelTests`
  (11 tests) cover ready/panel debounce, refresh/read failure/Retry/unsupported
  recovery, pending vs confirmed separation and overlap rejection, drafts,
  write failure reconciliation and error copy/Retry/Cancel/non-retryable,
  out-of-range rejection, preset clamping/active-after-confirm/reset,
  custom save/validation/delete/persistence/corrupt/partial loads/storage
  rollback, disconnect/reconnect/product-change/stale-generation guards, and a
  live VirtualHeadphone end-to-end set/preset/reset/ignored-write flow.
  `EQPresentationTests` (10 tests) cover the preset table/clamping/matching,
  signed formatting, band rows/ranges/pending, active preset rules, loading/
  unavailable/unsupported/error states, identifiers/copy, custom validation,
  and file-store round-trip/corruption recovery. `VirtualHeadphone` already had
  signed EQ state/responders (`eqMin`/`eqMax`/`eqLevels`, out-of-range
  `InvalidData`, ignored write/echo old value), so no simulator state changes
  were needed; tests use its faults and scripts.

## Audio Sources read model (QC-16)

- **Decoders (Foundation-only `BmapCore`):**
  - `HostList` (`4.4`) preserves the firmware header byte (any value), keeps wire
    order in `rawAddresses`, and exposes canonical `addresses` (deduplicated,
    sorted by raw six-byte address) so shuffled reads compare/merge stably. A
    trailing partial 6-byte record is rejected with `invalidLength`; empty/
    header-only payloads decode as empty lists.
  - `HostInfo` (`4.5`) decodes `[addr×6, status, reserved×2, name...]`, preserves
    `status`/`flags`/`reservedBytes` without inventing meaning beyond bit 0
    (`isLinked`), and decodes names strictly defensively to `String?`: bytes after
    the first NUL are ignored; empty/whitespace/NUL-only/invalid UTF-8 -> nil;
    `rawNameBytes`/`rawPayload` are retained. Hash/equality never include actual
    names in logs; `description` omits names/addresses for privacy.
  - `AudioSource` (`5.1`) parses `[mask_hi, mask_lo, typeByte, addr×6...]`.
    Documented types 0 none / 1 Bluetooth / 2 auxiliary are supported plus the
    firmware count-style quirk: type 2 with two complete addresses (or type >2
    equal to the complete address count) is interpreted as Bluetooth count-style
    (`interpretedAsAddressCount == true`, `rawTypeByte` preserved). Whole 6-byte
    addresses are parsed; misaligned trailing bytes throw `invalidLength`;
    `activeAddress` is the deterministic first Bluetooth address,
    `activeAddresses` keeps all parsed addresses, `auxiliaryActive` is true only
    for aux, and `activeReported` is false when the payload is unknown or BT has
    no address, so the UI shows “Active stream not reported” rather than
    guessing. `isNone` etc. remain convenience predicates.
  - `LocalAddress` (`4.9`) requires exactly six bytes. Unsupported/malformed
    `4.9` maps to an unknown `thisMacAddress` (`nil`), not a failure of the whole
    fast pass.
  - `4.14` is documented as unknown/unverified; `BmapRequests` exposes only a
    read-only probe helper (`getAudioSourcesMetadataReadOnlyProbe()`), the app
    never sends it, and the probe CLI has an optional `--probe-4-14` raw,
    informational read-only flag.
- **Reader/session:** `BmapSession/AudioSources.swift` defines
  `AudioSourcesFailure` (notReady, disconnected, cancelled, timeout, unsupported,
  malformedResponse, device/protocol/unexpected/failed), `HostMetadataState`
  (`.loading`, `.loaded`, `.failed`), `RememberedHost` (`address`, optional
  `name`, `isConnected`/`isConnectionKnown`, `isActive`, `isThisMac`, raw
  `flags`, metadata state), `AudioSourcesSnapshot` (`remembered`,
  `activeAddress`, `activeAddresses`, `auxiliaryActive`, `thisMacAddress`,
  `activeReported`, `lastUpdated`, plus separate `hostListFailure`,
  `activeSourceFailure`, `localAddressFailure`), and `AudioSourcesReader`.
  `readFast` issues only GETs expecting STATUS for `4.4` (list), `5.1` (active),
  and `4.9` (local, skipped when a cached entry for the connection generation
  exists); each request has `audioSourcesListTimeout` (default 4 s) and captures
  its failure independently so partial snapshots paint. Successful,
  unsupported, and malformed `4.9` results are cached scoped to the connection
  generation; transient failures are not sticky. Cancellation aborts the pass
  with `.cancelled` so callers never apply stale results.
  `readHostMetadata(address:)` issues one GET expecting STATUS for `4.5`
  (`audioSourcesMetadataTimeout` default 3 s), validates that the embedded host
  address matches the requested address, and maps decode/transport errors to
  `AudioSourcesFailure`. `HeadphoneSession.readAudioSourcesFast()` and
  `readHostMetadata(address:)` wrap the reader in a serialized `withLink`
  closure, tag results with `connectionGeneration`, clear the `4.9` cache when
  links detach/reconnect, stay ready on timeout/error, and reject stale
  shutdown/generation results. Only GET traffic is possible; no SET/SETGET/
  START/pairing/routing/4.14 requests are constructed by these APIs.
- **App state/UI:** `AudioSourcesStatus` holds the snapshot, app-side
  `lastUpdated`, `isStale`, whole-pass `failure`, and `metadataPassInProgress`.
  `AppModel` mirrors ready/reconnect and runs `refreshAudioSources()` after
  battery/mode/EQ on ready and the shared 200 ms panel-open debounce; explicit
  Refresh calls the same path. Each refresh supersedes/cancels the prior
  metadata task and increments an epoch/serial; metadata updates apply only when
  the ready product/generation/epoch/serial still match, so stale or cancelled
  result writes are dropped. The metadata task walks canonical snapshot
  addresses sequentially via `session.readHostMetadata`, merging each result
  (`updatingHostMetadata`) or failure (`markingHostMetadataFailed`) in place;
  order, `isActive`, and `isThisMac` are preserved and failed/unsupported hosts
  remain listed. Panel close cancels the metadata pass; disconnect/reconnect
  mark retained data stale; product change clears it; unsupported fast passes
  surface an unavailable state. No real names/addresses are logged.
  `AudioSourcesPresentation` + `AudioSourcesSectionView` render a read-only
  section below Sound (panel stays 340×620 and scrollable): fast rows with
  metadata loading per host, active/playing wave marker, connected/linked,
  remembered, This Mac, metadata failure/unsupported indicators, an honest
  active summary (`Playing on …`, `Playing on auxiliary input`, `No active
  source`, `Active stream not reported`), partial-failure issue rows, refreshed
  timestamp, stale/unsupported/error/unavailable copy, and an explicit Refresh
  button. No row actions/buttons exist yet (QC-17 owns switching/routing,
  QC-18 pairing). Accessibility identifiers include `section.audioSources`,
  `audioSources.refreshButton`, `audioSources.status`, `audioSources.active`,
  `audioSources.row.<address>`, `audioSources.activeBadge`,
  `audioSources.connected`, `audioSources.remembered`, `audioSources.thisMac`,
  `audioSources.metadataLoading`/per-row loading, `audioSources.metadataFailed*`,
  `audioSources.error.*`, `audioSources.empty`, and `audioSources.unavailable`.
  `PlaceholderSection.defaults()` is now empty, and existing placeholder tests
  assert no placeholders remain.
- **Tests:** `AudioSourcesDecoderTests` cover canonical shuffled/duplicate/
  malformed `4.4`, raw `4.5` flags/name edge cases, `5.1` types/count-style/
  malformed/active derivation, exact `4.9`, and `4.14` probe helper bytes.
  `VirtualHeadphoneAudioSourcesReadModelTests` cover shuffled responders, flags/
  NUL/invalid names, this-Mac, auxiliary/none/count-style, per-op unsupported
  flags, 4.14 rejection, faults/scripts/cancellation. `AudioSourcesSessionTests`
  cover fast-before-metadata, canonical order, 4.9 caching/reset on reconnect,
  partial failures, malformed/timeout/unsupported/cancelled metadata, shutdown/
  notReady, generation tags, read-only wire logs, and a direct reader test.
  `AudioSourcesAppModelTests` cover FakeSession streaming metadata/cancel/
  supersede/panel close/stale generation/product clear/refresh/partial/error/
  unsupported/disconnect and read-only assertions; `AudioSourcesPresentationTests`
  cover row badges/metadata summaries/identifiers/copy; `AppStringsTests` cover
  every new localized key. Existing live Immersive/Listening Mode tests were
  adjusted only to ignore QC-16's background read-only Audio Sources GETs in
  their write-count assertions, and one pre-existing EQ timeout test now waits
  for its SETGET to be on the wire before advancing the fake clock to avoid a
  timer race.

## Audio Sources switching (QC-17)

- **Models/controller:** `BmapSession/AudioSourceSwitching.swift` defines
  `AudioSourceSwitchFailure` (notReady, busy, cancelled, disconnected, timeout,
  route/connect/disconnect timeouts, host-list/active-source unavailable,
  target-not-remembered, connection-state-unknown, routing/device unsupported,
  `.unconfirmed`, malformed/device/protocol/unexpected/failed),
  `AudioSourceSwitchUnconfirmed` (`.activeSourceNotTarget(lastObserved:)`,
  `.hostNotLinked`), `AudioSourceSwitchConsent` (`.connectWithTwoHosts`,
  `.disconnectHost(DeviceAddress)`), `AudioSourceSwitchPrompt`
  (`.twoHostsWarning(target:linkedHosts:)`,
  `.disconnectFallback(host:target:)`), `AudioSourceSwitchProgress`
  (preparing/routing/connecting/disconnecting/waitingForLink/
  waitingForActiveSource/confirming), `AudioSourceSwitchOutcome`/
  `Confirmation`/`Completion`/`Result` (`completed`,
  `requiresConsent`, `unsupported(.firmwareCannotRoute)`),
  `AudioSourceSwitchOptions`, `AudioSourceSwitchControl` (thread-safe
  cancellation + generation routing capability), and
  `AudioSourceSwitchEvent`/`Kind` published through
  `HeadphoneSession.audioSourceSwitchEvents`. `AudioSourceSwitcher` is a
  Foundation-only state machine over `BmapLink`; `HeadphoneSession` wraps each
  operation in one serialized `withLink` closure with a single-flight token
  (`.busy`), guards results against shutdown/disconnect/link/generation/product
  changes, cancels the control flag on lifecycle teardown, and exposes
  `cancelAudioSourceSwitch()`.
- **Command and confirmation rules:** only three STARTs are constructed:
  `4.12` `[0x82, addr×6]`, `4.1` `[0x00, addr×6]`, and `4.2` `[addr×6]`.
  `HeadphoneSession.switchAudioSource(to:consent:knownSnapshot:)` first runs a
  fresh read-only `4.4`/`5.1`/`4.9` fast pass (`AudioSourcesReader.readFast`,
  reusing the per-connection local-address cache) and merges optional known
  metadata, then reads fresh `4.5` for the target. If `5.1`'s deterministic
  first/`activeAddress` already equals the target it returns `.completed(... outcome:
  .alreadyActive)` with zero writes; later addresses in a multi-address `5.1`
  payload do not suppress the switch. Host-list/active-source failures map to
  typed failures with no STARTs; a target absent from a successful `4.4` list
  fails `.targetNotRemembered`.
  - Linked target: `4.12` is attempted only when the connection-generation
    `routingCapability` is `.unknown`/`.supported`. `BmapLink` gains
    `.resultOrStatus` (tolerates PROCESSING, accepts RESULT or STATUS); the
    switcher validates RESULT as exactly 7 bytes ending in the target address
    and STATUS as exactly 8 bytes whose last six are the target address. ERROR
    codes 4/5/3 mark capability `.unsupported` for the generation; other
    errors/timeouts/unexpected payloads fail typed without fallback writes. A
    matching reply still requires a bounded `5.1` `activeAddress == target` poll
    (`audioSourceConfirmTimeout` default 5 s, `audioSourceSwitchPollInterval`
    default 500 ms); mismatch/timeout/5.1 failure maps to `.unconfirmed` and
    never applies an active highlight. A successful reply marks capability
    `.supported`. Capability overrides from `DeviceCapabilityOverride` seed the
    initial state and reset on reconnect/product change; `SessionSnapshot`
    carries `audioSourceRoutingCapability`.
  - Unlinked target: checks other remembered hosts' linked state (known
    metadata reused; unknown hosts read `4.5`), and if two other hosts are
    linked without `.connectWithTwoHosts` consent returns `.requiresConsent`
    with zero STARTs. Otherwise sends `4.1`, accepts PROCESSING/RESULT, and
    polls `4.5` linked and `5.1` active target every 500 ms up to
    `audioSourceConnectTimeout` (default 15 s). Success is `4.5` linked
    (`.hostLinkedReadback`) or `5.1` active target (`.activeSourceReadback`);
    expiry fails `.connectTimeout`. One `4.1` is sent per operation (no retry
    spam).
  - Routing-unsupported fallback: with a linked target and an active different
    host, the switcher returns `.requiresConsent(.disconnectFallback)` with no
    `4.2`; only an exact matching `.disconnectHost(host)` sends `4.2` to that
    host (PROCESSING/RESULT acknowledged) and then polls `5.1` for the target
    (using a fresh `4.5` check to send `4.1` only if the target is no longer
    linked) up to `audioSourceConnectTimeout`; mismatch/timeout is
    `.unconfirmed(.activeSourceNotTarget)`. With no active Bluetooth host it
    returns `.unsupported(.firmwareCannotRoute)` instead of dropping anything.
    If `4.5` could not determine target linked state and routing is unsupported,
    the operation fails `.connectionStateUnknown` without `4.1`/`4.2`.
  - Timeouts: `audioSourceRouteCommandTimeout` 4 s, `audioSourceCommandTimeout`
    4 s (4.1/4.2 ack), `audioSourceSwitchPollInterval` 500 ms,
    `audioSourceConfirmTimeout` 5 s (post-4.12 readback),
    `audioSourceConnectTimeout` 15 s (connect and post-disconnect takeover);
    all injectable via `SessionConfiguration`. Every request/poll is bounded
    and uses the session's injectable `BmapClock`.
  - Cancellation: caller task cancellation interrupts an in-flight `BmapLink`
    request/sleep; `cancelAudioSourceSwitch()` sets the per-operation flag so
    polling stops at the next check. Cancellation stops further requests but an
    already-sent START cannot be undone and may still complete on the
    headphones. AppModel / `HeadphoneSession` state guards drop stale results
    after shutdown/disconnect/product/generation changes.
- **App state/UI:** `AudioSourcesSwitchStatus.swift` holds pending target,
  progress, isSwitching, consent prompt, inline failure info (retryable), notice
  (`.stoppedWaiting`), and mirrored routing capability. `AppModel` starts a
  single inner switch task, consumes `audioSourceSwitchEvents` only for staged
  progress matching the current generation/target, applies completion snapshots
  only after session confirmation, then runs `refreshAudioSources()` as a
  read-only reconciliation pass after success/failure/cancel/unsupported.
  Prompt results store the prompt without writes; `cancelAudioSourceSwitchPrompt`
  clears it with zero traffic; `confirmAudioSourceSwitchPrompt` sends the exact
  consent token; `retryAudioSourceSwitch` re-runs with no old consent so any
  fallback/two-host prompt is shown again; `dismiss/cancelAudioSourceSwitchError`
  clears only the inline error. `stopWaitingForAudioSourceSwitch` cancels both
  the session control and the inner task and waits for the cancelled result.
  Disconnect/reconnect/product change/shutdown/quit cancel the task and clear
  switch state; panel close cancels the metadata pass but deliberately leaves a
  user-confirmed switch running (documented in code/UI).
  `AudioSourcesPresentation` now includes duplicate-name numbering
  (`audioSources.duplicateNameFormat`, first unnumbered then `(2)`, `(3)`…),
  row action presentations (Switch/Connect with disabled reasons for busy/
  unsupported/not-ready/stale/already-active/metadata-loading; unknown
  metadata-failed rows stay switchable via routing), pending spinner
  identifiers, separate switch progress text/Stop Waiting/Cancel action,
  explicit prompt presentation (message/detail/confirm/cancel identifiers;
  no default keyboard confirm), inline error presentation with Retry/Cancel,
  stopped-waiting notice, unsupported-routing note, and accessibility value
  summary integration. `AudioSourcesSectionView` renders these inline in the
  existing 340×620 scrollable panel with footer intact using SF Symbols only;
  no CoreBluetooth/BmapBLE imports were added. New identifiers include
  `audioSources.switch.action.<address>`,
  `audioSources.switch.spinner.<address>`,
  `audioSources.switch.spinner`, `audioSources.switch.progress`,
  `audioSources.switch.stopWaitingButton`, `audioSources.switch.cancelButton`,
  `audioSources.switch.retryButton`, `audioSources.switch.prompt`,
  `audioSources.switch.prompt.message/detail/confirmButton/cancelButton`,
  `audioSources.switch.error`, `audioSources.switch.notice`, and
  `audioSources.routing.unsupported`.
- **VirtualHeadphone extensions:** `VirtualRoute412Behavior` adds
  `.opNotSupported`/`.fblockNotSupported` (with `errorCode`);
  `VirtualResponderBehavior.autoActivateRemainingLinkedHostOnDisconnect`
  (default false) optionally promotes the remaining linked host to active on
  `4.2` disconnect to model multipoint takeover without changing historical
  fixtures. Existing 4.12 RESULT/STATUS and 4.1/4.2 PROCESSING/delay responders,
  faults, scripts, and wire log cover malformed/wrong-target/timeout/error
  route replies, delayed linked transitions, silent PROCESSING-only connects,
  cancellation traffic bounds, and consent wire-log assertions.
- **Tests:** `AudioSourceSwitchingSessionTests` cover configuration defaults,
  already-active zero-write no-op, route RESULT/STATUS confirmation,
  multi-address 5.1 deterministic matching, ERROR 4/5/3 capability marking and
  no-retry fallback, exact-host disconnect consent/decline/wrong-consent/4.2
  wire, route readback mismatch/timeout unconfirmed, malformed/wrong-target/
  device-error/route-timeout failures, unsupported-no-active-host result,
  connect PROCESSING-only immediate/delayed success, connect timeout/cancel
  bounded traffic, two-host consent gating, host-list/active/connection-state
  safe failures, target-not-remembered/unsupported session, single-flight,
  reconnect capability reset/override, shutdown/disconnect stale guards,
  progress events, privacy-safe failure/log descriptions, and whitelist wire
  assertions (only allowed GET/START, no SET/SETGET/4.8/4.14).
  `VirtualHeadphoneAudioSourceSwitchingTests` cover route error codes,
  `.resultOrStatus` with PROCESSING, opt-in takeover behavior, and
  scripted/fault state assertions. `AudioSourcesSwitchAppModelTests` cover
  pending stage/guidance/no optimistic active/confirmation reconciliation,
  unconfirmed error/Retry/Cancel, fallback prompt decline/confirm exact consent,
  two-host warning, Stop Waiting cancellation/reconciliation, firmware
  unsupported result, disabled-action explanations (loading/stale/not-ready/
  metadata failed), duplicate numbering, separate refresh/metadata spinners,
  panel-close behavior, and disconnect/product-change/shutdown cancellation.
  `AudioSourcesSwitchPresentationTests` cover actions/identifiers/pending
  spinner/duplicate numbering/routing note/progress/stop action/prompt/error
  copy; `AppStringsTests` validate every new localized key. Existing tests
  remain green (no expected-call adjustments were needed).
- **Known hardware limitation:** QC Ultra Headphones Gen 1 `0x4066` firmware
  `1.6.7+g6ebabd2` timed out on `4.4`/`4.5` in the QC-16 smoke while `5.1`/`4.9`
  worked. The switcher sends no STARTs when the fresh host list/active source
  is unavailable and reports typed failures; the UI keeps the active summary
  and partial-error copy without guessing hosts. `4.12` support on that
  firmware, `4.1`/`4.2` behavior, and end-to-end switching with a second host
  remain for orchestrator hardware smoke; no live Bluetooth/GUI verification
  is claimed by this issue implementation.

## Pairing mode (QC-18)

- **Models/controller:** `BmapSession/Pairing.swift` defines
  `PairingOperation` (start/cancel/refresh), `PairingCapability`
  (unknown/supported/unsupported), `PairingStage` (idle/starting/pairing/
  canceling/failed/unsupported), `PairingUnconfirmed` (startNotConfirmed/
  cancelNotConfirmed/unexpectedPhase/unexpectedConfirmation), `PairingFailure`
  (notReady, busy, cancelled, disconnected, timeout(operation), unsupported,
  rejected(detail), unconfirmed, malformedResponse, deviceError, protocolError,
  unexpectedResponse, failed), `PairingConfirmation`, `PairingOutcome`,
  `PairingOperationResult`, `PairingReadResult`, `PairingSourceRefreshTrigger`,
  `PairingEvent` (statusChanged/phaseChanged/confirmed/failed/cancelled/
  sourcesMayHaveChanged), and `PairingStatus` (stage, confirmedPhase,
  timestamps, failure/failedOperation, connectionGeneration, capability).
  `PairingController` is a Foundation-only actor over `BmapLink` owned by
  `HeadphoneSession`. It serializes all pairing work with an active handle and
  thread-safe cancellation marker, owns the `pairingEvents` stream, and resets
  state on each new ready generation (`resetForReady`) or marks active state
  unavailable on disconnect/shutdown (`markUnavailable`). `HeadphoneSession`
  mirrors the status into `pairingStatus`/`SessionSnapshot.pairingStatus` and
  exposes `startPairing()`, `cancelPairing()`, `readPairingState()`/
  `refreshPairingState()`, and `dismissPairingFailure()`.
- **Protocol/confirmation:** writes are constructed only via
  `BmapRequests.startPairing()`/`cancelPairing()` (`4.8` START `[0x01]`/[0x00]);
  reads use `BmapRequests.getPairingState()` (`4.8` GET expecting STATUS
  `[state]`). `BmapCore.PairingState` defensively decodes 1- or 2-byte payloads
  (empty/>2 malformed; phase bytes other than 0/1 preserved as `.unknown` and
  rejected without guessing). START uses `.result`
  (`pairingCommandTimeout` default 4 s). A RESULT is accepted directly only
  when the phase matches the requested phase and any confirmation byte is `1`;
  a one-byte `[state]` RESULT is accepted defensively. Real Gen 1 hardware
  answers cancel-while-pairing (`4.8` START `[00]`) with PROCESSING then
  RESULT `[00 07]`; non-zero vendor confirmation bytes other than `1` trigger
  the bounded `4.8` GET read-back path (never guessed as success), while a zero
  confirmation byte, mismatched phase, or failed read-back is
  `.unconfirmed(.unexpectedPhase/.unexpectedConfirmation/.startNotConfirmed/
  .cancelNotConfirmed)`. Malformed payload -> `.malformedResponse`, unknown
  phase -> `.unexpectedResponse`. On START timeout (PROCESSING-only firmware),
  the controller polls `4.8` GET every `pairingPollInterval` (default 500 ms) up to
  `pairingConfirmTimeout` (default 5 s) using `pairingReadTimeout` (default 4 s)
  as the per-request cap. Read-back confirms start on `.pairing` and cancel on
  `.idle`; sustained opposite phase -> `.unconfirmed(.startNotConfirmed/
  .cancelNotConfirmed(lastObserved:))`; no usable read-back -> `.timeout(operation)`;
  malformed-only read-back -> `.malformedResponse`. Device ERROR codes 4/5/3
  -> `.unsupported` and mark capability `.unsupported` for the generation;
  other ERROR codes -> `.rejected(detail)`. Device capabilities with
  `pairingSupported == false` reset directly to `.unsupported` and send no
  pairing traffic at all.
- **State semantics/single-flight:** double start while `.pairing` (or failed
  cancel with confirmed pairing) is a zero-write `.alreadyPairing` no-op;
  overlapping start/cancel/refresh while `.starting`/`.canceling` throws
  `.busy` before traffic; cancel while idle/unsupported/failed-without-pairing
  is a zero-write `.notPairing` no-op. Cancel from pairing sends `[0x00]` once.
  Unconfirmed/timeout cancel keeps `confirmedPhase` truthful (for example
  `.pairing`) and sets `failedOperation = .cancel`; Retry retries cancel.
  Dismiss clears the error to `.pairing` if confirmed phase is pairing else
  `.idle`. Disconnect/deactivate/shutdown cancels the active handle, clears
  `confirmedPhase`, and turns an active/pairing state into
  `.failed(.disconnected)`; reconnect resets to idle/unsupported from the
  product profile. Task cancellation stops further requests/polls and restores
  the last confirmed stage. Already-sent STARTs cannot be undone on the
  headphones; app quit/disconnect sends no extra `[00]` and reconnect resets
  truthfully.
- **Events/push/source hook:** `HeadphoneSession` validates unsolicited `4.8`
  STATUS pushes from the current ready link and applies valid idle/pairing
  phases when no operation owns the state machine (malformed/unknown/stale
  pushes ignored). `PairingEvent` emits `statusChanged` on every stage change,
  `phaseChanged`, `confirmed`, `failed`, `cancelled`, and
  `sourcesMayHaveChanged(.pairingModeStarted/.pairingModeEnded)` when confirmed
  phase transitions start/end pairing (including refresh/push transitions).
- **App/UI:** `AppModel` mirrors `pairingStatus` from snapshots/events with
  generation/product guards, enforces single-flight double-start guards,
  stores an inner pairing task token, cancels in-flight pairing work on
  disconnect/product change/shutdown/quit (not panel close), applies Retry to
  the failed operation (start/cancel/refresh), and calls `dismissPairingFailure`
  for Dismiss. Confirmed start/cancel and source-hook events trigger the
  existing read-only `refreshAudioSources()` without mutating
  `AudioSourceSwitchStatus` or its pending target/prompt. Panel close/reopen
  preserves the live pairing stage. `AudioSourcesPresentation` adds
  `pairingButton`, `pairingCard` (starting/waiting/stopping with status,
  instructions, detail, spinner, Cancel Pairing enable rules), `pairingError`
  (distinct unconfirmed/rejected/timeout/disconnected/malformed copy,
  Retry/Dismiss enable rules), and `pairingUnsupportedText`.
  `AudioSourcesSectionView` renders these inline in the scrollable 340×620
  panel below the sources rows with SF Symbols only and no Bluetooth imports.
  Identifiers: `audioSources.pairNewDeviceButton`, `pairing.disabledReason`,
  `pairing.card`, `pairing.status`, `pairing.instructions`, `pairing.detail`,
  `pairing.spinner`, `pairing.cancelButton`, `pairing.error`,
  `pairing.error.detail`, `pairing.retryButton`, `pairing.dismissButton`, and
  `pairing.unsupported`.
- **VirtualHeadphone extensions:** `VirtualResponderBehavior.pairingSendsResult`
  (default true; false emits PROCESSING/RESULT suppression while optionally
  updating state) and `pairingUpdatesState` (default true; false models an
  ignored START so read-back stays at the old phase) sit alongside existing
  `pairingSendsProcessing`, `pairingResultDelay`, `pairingState`,
  `capabilities.pairingSupported` (FuncNotSupported), scripts/faults, and
  `pushPairingChange(_:after:)` for unsolicited `4.8` STATUS pushes (updates
  state + emits `[state]`). Existing defaults/tests are unchanged.
- **Tests:** `VirtualHeadphonePairingTests` cover default GET/START/cancel
  PROCESSING+RESULT, PROCESSING-only state update/read-back, ignored
  PROCESSING-only, RESULT-only/delayed RESULT on VirtualClock, unsupported
  FuncNotSupported, custom scripts, and pairing pushes.
  `PairingSessionTests` cover timeout defaults, notReady/stay-ready-on-failure,
  start RESULT confirmation/events/hooks, PROCESSING-only read-back success,
  Gen 1 cancel RESULT `[00 07]` vendor confirmation confirmed via GET read-back
  (and failure when read-back still reports pairing), unconfirmed/timeout/
  mismatched/malformed/unknown results, capability-profile
  and device unsupported with no repeated writes, cancel RESULT/read-back,
  cancel unconfirmed/timeout/rejected truth + Retry/Dismiss, idle cancel and
  double-start no-ops, busy overlap rejection, task cancellation during
  start/read-back polling with no further traffic, disconnect during pairing/
  starting/canceling/deactivate/shutdown, read/refresh phase truth + hooks,
  malformed/unknown/timeout/unsupported refresh, reconnect reset, unsolicited
  pushes (valid/malformed/unknown), and strict wire policy (only identity GETs
  `0.3`/`0.5`, `4.8` GET, and `4.8` START `[01]`/`[00]`).
  `PairingAppModelTests` cover manual start/cancel pending labels/cards, double
  start ignored, panel close/reopen persistence, unsupported capability/device
  rejection, distinct failure copy/Retry/Dismiss (start and cancel operations),
  disconnect/reconnecting unavailable state without stuck spinner,
  product-change/generation stale guards, read-only source refresh after
  start/cancel/hook without disturbing a pending source switch, refresh phase
  triggers, and shutdown/quit. `PairingPresentationTests` and updated
  `AppStringsTests` cover all copy/identifiers/button enable rules.
- **Known hardware limitation:** QC Ultra Headphones Gen 1 `0x4066` firmware
  `1.6.7+g6ebabd2` has not had `4.8` probed live in the QC-16/QC-17 smokes;
  `4.4`/`4.5` GETs timed out and `4.12` returned FuncNotSupported there, so
  post-pairing source refreshes may show partial-failure copy. Hardware smoke
  (enter pairing mode, observe RESULT/GET state, cancel, linked-host behavior)
  remains for the orchestrator; no live Bluetooth verification is claimed.

## Mac audio output monitor and recovery (QC-19)

- **Module/models:** `Sources/MacAudio/` defines `MacAudio.version = "0.2.0"`,
  `AudioOutputDeviceID` (wrapper over CoreAudio device id), `AudioDeviceDescriptor`
  (id/name/uid/input+output channel counts; `isOutput` is output channels > 0),
  `BoseMatchKind` (`.uidExact` high confidence / `.nameHeuristic` low confidence),
  `BoseOutputMatch`, `AudioOutputDevice` (id, name, uid, isOutput,
  isBoseCandidate, boseMatchKind, isDefault), `MacAudioOutputSnapshot` (sorted
  outputs, defaultOutputID/defaultOutput, deterministic boseCandidates/preferred
  match, timestamp, `isUsingBoseOutput` only when CoreAudio says the default is
  a matched Bose candidate), `MacAudioFailure` (typed enumeration/read/switch
  OSStatus failures, deviceNotFound, notOutputDevice, readBackMismatch,
  missingBoseOutput, cancelled, busy, failed), and
  `AudioDeviceProviding`/`NoopAudioDeviceProvider`.
- **CoreAudio provider/monitor:** `CoreAudioDeviceProvider` enumerates via
  `kAudioHardwarePropertyDevices`, filters output-capable devices via output-scope
  `kAudioDevicePropertyStreamConfiguration` channels, reads CFString name
  (`kAudioObjectPropertyName` fallback `kAudioDevicePropertyDeviceNameCFString`)
  and UID (`kAudioDevicePropertyDeviceUID`) defensively with no force unwraps,
  and reads/sets the default output via
  `kAudioHardwarePropertyDefaultOutputDevice` with
  `AudioObjectGetPropertyData`/`AudioObjectSetPropertyData`.
  `kAudioHardwarePropertyDefaultSystemOutputDevice` is intentionally not written
  (alert/system-sound routing stays under the user's separate preference). No
  audio capture/microphone recording or special permissions; provider init is
  inert and no CoreAudio calls happen at app launch. Change observation uses
  CoreAudio property listener blocks on the system object for devices + default
  output on a private serial queue, with token-based removal and `deinit`
  cleanup; `MacAudioMonitor` wraps enumeration/snapshot/default get/set with
  read-back verification and starts/stops a single listener registration.
- **UID/name matching:** `BoseAudioOutputUID` formats/compares
  `<ADDR-WITH-HYPHENS-UPPERCASED>:output` from a BmapCore `DeviceAddress`, raw
  six bytes, or colon/hyphen/space/compact address strings (case-insensitive,
  leading zeros preserved, invalid inputs -> nil). `MacAudioOutputMatcher`:
  when a local Bluetooth address is known (cached from `4.9` `thisMacAddress`
  for the launch), only exact UID matches are Bose candidates (high confidence;
  renamed devices still match; no name fallback and no guessing). When unknown,
  only conservative Bose name terms (`bose`, `quietcomfort`, `quiet comfort`,
  `qc ultra`, `qc35`, `qc45`, `qc earbuds`, `soundlink`) on output-capable,
  non-built-in, non-`:input` descriptors are low-confidence candidates; a
  renamed device yields no candidate. Built-in speakers/mics and input-only
  devices are never matched; outputs are sorted by name/id and multiple
  candidates deterministically prefer confidence, then current default, then
  name/id.
- **Recovery:** `MacAudioRecoveryController` (`MacAudioClock` injectable
  monotonic clock; default poll 500 ms, timeout 8 s) polls for a candidate,
  checks Task cancellation before every enumeration/set/sleep, and invokes
  `setDefaultOutputDevice` only for a matched Bose candidate. Results are
  `.alreadyUsingBose` (zero writes), `.switched` (read-back verified),
  `.missingOutput` (bounded window expired), `.requiresConfirmation` (automatic
  trigger found only a low-confidence name match, zero writes), `.cancelled`,
  or `.failed(MacAudioFailure)` (enumeration/set/read-back mismatch typed).
  Explicit user action may switch the deterministic preferred low-confidence
  name candidate because its name is shown; automatic recovery switches only
  high-confidence `.uidExact` matches. Non-Bose outputs are never selected.
- **App state/actions:** `MacAudioStatus.swift` holds snapshot/timestamp/
  isRefreshing/isRecovering/trigger/recoveryResult/failure; `BmapMacAudioClock`
  adapts the existing injectable `BmapClock`. `AppModel` exposes
  `refreshMacAudio()`, `useThisMac()`, `recoverMacAudio()`, `retryMacAudio()`,
  and `cancelMacAudioRecovery()`. Explicit test initializers default to
  `NoopAudioDeviceProvider` + zero-wait recovery so existing/new tests never
  touch real CoreAudio or leave polling tasks; production `AppModel()` injects
  `CoreAudioDeviceProvider` + the 8 s default. Local address is cached from
  `AudioSourcesSnapshot.thisMacAddress` (and switch completion snapshots) for
  the launch. Mac audio refreshes on panel open and shared debounced panel
  refresh, URL `status`, app activation, after source-switch completion, after
  pairing source refreshes, and when the cached local address changes. Change
  observation starts on first use and stops on panel close/shutdown/quit;
  disconnect/reconnect/product change/shutdown/quit cancel in-flight recovery
  with token/serial guards, while panel close keeps the bounded recovery task
  alive (shown on reopen). Automatic recovery is started only in
  `handleAudioSourceSwitchResult(.completed)` when `target` equals this Mac's
  local address (from completion snapshot or cached `4.9`), runs in the
  background so switch completion is not delayed, and never runs on launch,
  connect/ready, panel open, other-host switches, or failed/declined/unsupported
  switches. `AppModel` exposes `macAudioStatus` and `audioSources.macAudio`.
- **UI:** `MacAudioPresentation` + `MacAudioRowView` inside
  `AudioSourcesSectionView` (340×620 scrollable panel unchanged) show observed
  default output (“Mac audio: `<name>`” / no output), Bose candidate/confidence
  (Matched by device ID/name), Use This Mac/Using This Mac, Mac audio
  unavailable + guidance + Open Bluetooth Settings (existing injectable
  `URLOpening` opening `x-apple.systempreferences:com.apple.BluetoothSettings`)
  + Retry + Refresh, recovery polling (“Looking for Mac audio…”) with Stop,
  stopped/name-confirmation/checking status, errors, and active-source note
  (not This Mac / active source unreported). All copy is localized in
  `en.lproj/Localizable.strings` via `L10n`; SF Symbols only; identifiers include
  `macAudio.row`, `macAudio.defaultOutput`, `macAudio.candidate`,
  `macAudio.matchConfidence`, `macAudio.useThisMacButton`,
  `macAudio.usingThisMac`, `macAudio.unavailable`, `macAudio.guidance`,
  `macAudio.openBluetoothSettingsButton`, `macAudio.refreshButton`,
  `macAudio.retryButton`, `macAudio.stopButton`, `macAudio.error`,
  `macAudio.note`, `macAudio.recoveryStatus`.
- **Tests/limits:** `MacAudioTests` cover address/UID formatting and matching
  confidence, renamed/built-in/non-output/multiple-candidate cases, monitor
  enumeration/default switching/read-back/errors/listener cleanup, bounded
  polling success/timeout/cancellation and never switching non-Bose, plus a safe
  read-only CoreAudio provider smoke and import-boundary guard. Shared
  `FakeAudioDeviceProvider` lives in `TestSupport.swift`; `MacAudioAppModelTests`
  cover refresh/useThisMac/missing/Retry/Open Bluetooth Settings, polling/
  cancellation, source-switch auto-recovery (only for This Mac; not other host/
  launch/failed/declined/unsupported), unknown-address name fallback requiring
  confirmation, provider/read-back errors, panel-close/disconnect/shutdown and
  product-change lifecycle guards, observation refresh/cleanup, and pairing
  source refresh. `MacAudioPresentationTests` + `AppStringsTests` cover all row
  states/identifiers/notes/localized keys; source guard tests keep CoreAudio
  isolated to `Sources/MacAudio`. No hardware verification is claimed: real
  CoreAudio output enumeration, actual Bose UID/name patterns/Classic audio
  profile availability, default switching/read-back, and GUI recovery behavior
  remain for orchestrator hardware smoke; issue #19 stays open.

## Listening modes (QC-12)

- **Read/push transport:** `HeadphoneSession.readMode()` runs a read-only `31.3` GET
  expecting `.status` via `withLink(_:)` with `SessionConfiguration.modeReadTimeout`
  (default 4 s), decodes one byte with `ListeningMode.decode` (preserving Quiet/Aware/
  Immersion, Cinema 3, custom 4–10, `0xFF` live-modified, and unknown indices), and tags
  the typed `ModeReadResult` with `connectionGeneration`. `modeUpdates` surfaces only
  valid 1-byte `31.3` `STATUS` packets from the current ready link; malformed payloads,
  unrelated addresses/operators, and stale link events are ignored; the stream finishes
  on `shutdown()`. All failures map to `ListeningModeFailure` so `BmapLinkError` never
  leaks into the app layer.
- **Switch flow:** `HeadphoneSession.selectMode(index:announce:timeout:)` accepts only
  presets `0/1/2` (rejects `3+`, custom, `0xFF` before sending), enforces a single-flight
  token (concurrent calls fail with `.modeSwitchInProgress` with no second START), and
  sends `31.3` START `[index, 0]` expecting `.result` with a one-byte `payloadMatches`
  filter equal to the requested index. Optional `PROCESSING` is tolerated; same-address
  `STATUS` pushes are forwarded to events by `BmapLink` and never confirm the command; a
  mismatched `RESULT` is rejected and waits until timeout; `ERROR` replies fail
  immediately with `.deviceError` and no read-back. The START waits up to
  `modeSwitchTimeout` (default 4 s, matching ANCBuddy's ~4 s window); on timeout
  (including after a rejected/mismatched RESULT) the session performs exactly one
  read-only `31.3` GET bounded by `modeConfirmReadTimeout` (default 1 s): a matching
  index confirms with `confirmedByFreshRead == true`, otherwise the switch fails with
  `.mismatchedMode` or the GET failure. The whole operation is bounded (~5 s worst case)
  and never retries writes. Results are guarded against shutdown, state change, link
  replacement, and generation changes.
- **App read model/state machine:** `ListeningModeStatus` tracks the last confirmed
  `mode`, `lastUpdated`, `isStale`, read `failure`, `pendingTarget`, `isSwitching`, and
  `switchFailure` (target + typed failure + retryable). `AppModel` auto-refreshes mode on
  ready/reconnect and product change, on panel open via the shared 200 ms debounce with
  battery refresh (one timer, cancelled on close), on explicit section Refresh, and from
  validated mode pushes. It uses the same generation/product-ID/serial staleness guards as
  battery: stale/out-of-order reads and old-generation pushes are ignored, and a product
  ID change clears the old mode. Taps set a pending target (never optimistic confirmation),
  disable rows while switching/refreshing/unavailable, and on failure restore the previous
  confirmed row and set an inline retryable error; disconnect/reconnecting/unavailable/
  failed/idle marks the mode stale/unavailable with no row highlighted. A matching push
  while a switch is pending may confirm the target (rows remain disabled until the
  session call returns); mismatched pushes while pending are ignored. `refreshMode()`
  coalesces single-flight with one queued follow-up and skips while a switch is pending.
- **UI section:** `ListeningModePresentation` + `ListeningModeSectionView` replace the
  old Listening Mode placeholder (Sound landed in QC-15 and Audio Sources in QC-16;
  no placeholders remain). The
  section title is “Listening Mode” with an accessible Refresh button, three rows with
  distinct SF Symbols (`speaker.slash.fill` Quiet / `ear` Aware / `waveform` Immersion),
  exact spec titles/descriptions, confirmed checkmark (`mode.checkmark.*`) or pending
  spinner (`mode.spinner.*`), row ids (`mode.row.quiet` etc.), and stable section id
  `section.listeningMode`. `0xFF`/unknown indices show the exact “Current mode was changed
  on the headphones” banner; Cinema/custom show a neutral “Current mode: …” note; neither
  highlights a preset. Read failures show an unavailable/error placeholder with Retry;
  switch failures show an inline error row (“Couldn't confirm the mode switch. Try
  again.” plus target/reason) with Retry (disabled when not ready/retryable) and Cancel.
  Views never import CoreBluetooth/BmapBLE; only GET `31.3` and START `31.3 [0/1/2, 0]`
  are issued (no `31.1`, no plain SET, no `31.10` writes).
- **Tests:** `ListeningModeSessionTests` cover read decoding/failures, each confirmed
  preset with wire-byte checks, PROCESSING/delayed RESULT, timeout + read-back match/
  mismatch/GET-timeout, mismatched RESULT, ERROR reply, interleaved pushes, invalid
  indices, concurrent rejection, disconnect staleness, and push filtering/shutdown.
  `ListeningModeAppModelTests` + `ListeningModePresentationTests` cover auto-refresh,
  pending/confirmed/rollback/error/retry/cancel, double-tap single START, modified/unknown/
  Cinema/custom banners, read failure + recover, disconnect/reconnect, product change,
  stale generation and push rules, panel debounce with battery, presentation states, and
  localized strings.

## Automation, Launch at Login, and panel controller (QC-13)

- **Shared automation module:** `Sources/QuietControlAutomation` is Foundation-only
  and compiled into both the app and the `quietcontrol` CLI. `ControlURLParser`
  parses `quietcontrol://` via `URLComponents` into typed results (`.mode`,
  `.status`, `.unsupported`, `.unknown`, `.malformed`). Scheme/host/mode matching
  is case-insensitive; the raw string is validated for malformed percent escapes
  before `URL(string:)` can normalize them. `mode` accepts one optional trailing
  slash and query `announce=1|0`; unknown query params are ignored, repeated
  `announce` must agree, and invalid/conflicting values reject the URL as
  malformed. `status` accepts empty path or `/` and ignores query; extra paths are
  unknown. `eq`, `immersive`, and `rule` hosts are `.unsupported`; wrong schemes,
  userinfo/port, unknown hosts/modes, and missing hosts never become commands.
  `ControlURLBuilder` round-trips `modeURL(_:announce:)` / `statusURL()`.
- **CLI parser/driver:** `CLIArgumentParser` is pure and returns `.help`,
  `.version`, `.action(CLICommand)`, or `.usageError` (exit 2). Commands: mode
  (case-insensitive, optional `--announce`), `show`, and `url <quietcontrol://...>`
  (accepts only mode/status intents; forwards the validated URL). `CLIDriver`
  prints help/version (build identity shared via `QuietControlBuild`) and invokes
  an injectable `OpenURLRunning`; `SystemOpenURLRunner` uses `Process` with
  `/usr/bin/open -g <url>`, waits for exit, and reports non-zero/open failures
  (exit 1 or `open`'s status). Tests use a fake runner; they never spawn `open`.
  URL-only `show`/`status` has no IPC return channel, so it cannot print battery
  or mode values.
- **App URL routing:** `AppDelegate` registers an `NSAppleEventManager`
  `kInternetEventClass`/`kAEGetURL` handler in `applicationWillFinishLaunching`
  (no `.onOpenURL`/`application(_:open:)` duplicate path), so URLs work on launch
  and while running, with the panel closed. `AppModel.handle(controlURL:)` (and
  string overload) routes validated intents and logs/ignores unsupported, unknown,
  and malformed URLs without session calls. Mode intents route through the same
  `ListeningModeStatus` pending/confirmed flow as taps and pass `announce` through
  `HeadphoneSessionControlling.selectMode(index:announce:)` to `31.3` START.
  `AppModel` keeps a single `PendingURLModeIntent` (latest wins) with a token:
  when idle/connecting/reconnecting it activates the session and waits until
  ready; when ready but an auto-refresh/switch is in flight it waits for the
  existing completion hook instead of dropping the intent. Invocation is
  single-flight through the existing `selectListeningMode` guard (no overlapping
  START); already-confirmed healthy preset is a no-op. Disconnect/cancel,
  ready→not-ready transitions, failed/unavailable states, and shutdown/quit clear
  the pending intent. Status intents call the injected panel presenter (pending
  until the controller installs it) and refresh battery/mode if ready.
- **Panel controller:** SwiftUI `MenuBarExtra` has no public programmatic-open API,
  so QC-13 replaces the scene with `MenuBarController` (AppKit `NSStatusItem` +
  `NSPopover` hosting SwiftUI `PanelView`). The status item renders the same pure
  `MenuBarPresentation` (template headphones glyph, low-battery warning glyph,
  fresh-known percentage only, accessibility label/title) and re-arms
  `withObservationTracking` on model changes. Popover delegate callbacks drive
  `panelDidAppear`/`panelDidDisappear` (same session hooks/debounce/idle policy),
  transient popover dismissal closes on outside click, and no Dock icon is created
  (`LSUIElement` + accessory activation policy). The AppDelegate termination
  contract (`.terminateCancel` then re-terminate after shutdown unless
  `isQuitting`) is preserved.
- **Launch at Login:** `LaunchAtLoginManager` is `@MainActor @Observable` over
  injectable `LaunchAtLoginServicing`; the production adapter maps
  `SMAppService.mainApp.status` (`.enabled`, `.notRegistered`,
  `.requiresApproval`, `.notFound`, `@unknown` → `.unknown`) and uses
  `SMAppService.openSystemSettingsLoginItems()`. `.notFound` is treated as the
  normal pre-registration baseline on macOS 26+ (shown as Off with the toggle
  usable so `register()` can transition to enabled/requiresApproval or surface
  an error); only `.unknown` is unavailable/disabled. Initializer only reads
  status (no auto-registration/prompt); explicit test `AppModel` initializers
  default to a no-op `.notRegistered` stub so tests never touch the real
  service. Register/unregister failures set localized error copy then re-read
  the service's actual status; `isBusy` disables the toggle during operations/
  unavailable states; `.requiresApproval`, `.notFound`, and errors show the
  Open Login Items Settings button;
  `refresh()` on activation and panel open picks up external changes and clears
  stale errors when status changed. Footer presentation is truthful (`isOn` only
  for `.enabled`) with localized state/error/help/accessibility copy and stable
  identifiers (`footer.launchAtLogin`, `footer.launchAtLoginState`,
  `footer.launchAtLoginError`, `footer.launchAtLoginOpenSettingsButton`).
- **About:** `AboutInfo` includes `acknowledgementsURL`
  (`THIRD_PARTY_NOTICES.md` on GitHub main); `AboutView` adds an Acknowledgements
  link button (`about.acknowledgementsButton`) alongside repo/docs while keeping
  the non-affiliation disclaimer, MIT notice, version/build, and Close. No
  licence/trial/purchase/update UI.
- **Tests:** `QuietControlAutomationTests` cover URL grammar (valid/case/query/
  repeated/invalid announce/unknown/unsupported/percent encoding/malformed),
  builder round-trips, CLI parsing/errors/help/version, fake-runner invocation,
  open failures/exit codes, and Foundation-only imports. `QuietControlTests`
  add Launch at Login state mapping/transitions/busy/errors/settings/activation/
  AppModel wiring and URL routing (ready pending/confirmed, announce, idle launch
  with in-flight refresh, reconnect, failure/disconnect clears, rapid latest-wins
  single-flight, status panel/refresh, invalid ignored) plus acknowledgements copy
  and URL. Existing 280 tests remain green.

## VirtualHeadphone

`VirtualHeadphone` is an actor implementing `BmapTransport`:

```swift
let clock = VirtualClock()
let headphone = VirtualHeadphone(clock: clock, state: .qcUltraGen1)
let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)
let reply = try await link.request(BmapRequests.getBattery(), expecting: .status)
```

### State and presets

`VirtualHeadphoneState` holds:

- identity: product ID (default Gen 1 `0x4066`; presets `.qcUltraGen1`,
  `.qcUltraGen2` `0x4082`, `.qcUltraEarbuds2` `0x4062`, and custom/unknown IDs),
  variant, firmware string;
- battery records (`percent == 0xFF` unknown, `minutesRemaining == nil` → `0xFFFF`),
  charging state;
- current mode (`0...10` or `0xFF` live-modified), 48-byte `31.6` mode configs;
- signed EQ min/max/current for 3 bands;
- Immersive settings: Gen 1 `5.15` spatial and Gen 2 `31.10` five-byte live
  settings plus safety quirks (`autoCNC` lives in the tuple; protected-field
  mutation on write, ignored writes, echo overrides, write errors, optional mode
  detach to `0xFF`, supported paths);
- capabilities (feature enable flags, Immersive paths, `4.12` style);
- remembered hosts (synthetic addresses via `VirtualAddress.synthetic`,
  names, linked/playing, optional `rawNameBytes` for NUL/empty/invalid-UTF-8
  `4.5` fixtures), local address (`4.9`), active source (`5.1`), pairing byte
  (`4.8`), synthetic now-playing records (`5.6`);
- capabilities include per-operation audio-sources switches
  (`hostListSupported`, `hostInfoSupported`, `localAddressSupported`,
  `activeSourceSupported`, all default true under master
  `audioSourcesSupported`) for unsupported-path tests, and `routing4_12`
  variants `.result`/`.status`/`.funcNotSupported`/`.opNotSupported`/
  `.fblockNotSupported`;
- responder behavior: PROCESSING toggles, host link update delay, pairing
  result delay (`pairingSendsResult`/`pairingUpdatesState` for QC-18
  read-back/unconfirmed scenarios), host-list header, ignored SETGET
  addresses, empty now-playing error mode, and opt-in
  `autoActivateRemainingLinkedHostOnDisconnect` for multipoint takeover tests.

All default addresses/names are synthetic (`02:00:00:00:00:0x`); never put real
MACs, serials, or device names in fixtures or tests.

`await headphone.currentState()` / `setState(_:)` / `updateState { ... }` read
and mutate state; focused setters exist for capabilities, behavior, and
Immersive configuration.

### Default responders

Every operation in the simulator parses incoming bytes with
`PacketStreamParser`/`BmapPacket` and emits raw BMAP packet bytes on
`notifications`:

| Address | Behavior |
|---|---|
| `0.3`, `0.5` | GET → STATUS product ID `[hi, lo, variant]` / firmware UTF-8 |
| `1.7` | GET → 12-byte signed EQ profile; SETGET `[signed, band]` applies and echoes updated profile in simulators (`[signed, band]` or full 12-byte profile are both accepted by the controller; Gen 1 hardware returns the full profile); ignored/out-of-range writes echo old value or ERROR InvalidData |
| `2.2`, `2.5` | GET → multi-component battery / charging byte (`2.5` `chargingSupported` capability; `pushChargingChange`) |
| `4.1`, `4.2` | START → PROCESSING only; host linked state updates after `hostConnectDisconnectDelay` (clock-driven) |
| `4.4`, `4.5`, `4.9` | GET → host list `[header, addr×6...]`, host info `[addr, status, reserved×2, name]`, local six-byte address; each gated by master `audioSourcesSupported` + its per-op capability flag; `4.14` is intentionally unknown (ERROR FuncNotSupported) |
| `4.8` | GET → `[state]`; START `[1]`/`[0]` → optional PROCESSING then RESULT `[state, 1]` (optional delay; `pairingSendsResult=false` / `pairingUpdatesState=false` model PROCESSING-only/ignored STARTs) |
| `4.12` | START `[0x82, addr×6]` → RESULT, STATUS, or ERROR FuncNotSupported/OpNotSupported/FBlockNotSupported per capability; success updates host/active source |
| `5.1` | GET → `[mask_hi, mask_lo, type, addr×6...]` |
| `5.6` | GET → title attribute STATUS; START → STATUS stream of attributes (see approximations) |
| `5.15` | Gen 1 GET/SETGET `[0/1/2]` with safety config |
| `31.3` | GET → `[mode]` incl. `0xFF`; START `[index, announce]` → optional PROCESSING then RESULT `[index]` |
| `31.6` | GET `[index]` → 48-byte `ModeConfig` payload |
| `31.10` | Gen 2 GET/SETGET five-byte tuple with safety config |

Unknown blocks return ERROR `FBlockNotSupported`; unknown functions in known
blocks return `FuncNotSupported`; wrong operators return `OpNotSupported`;
disabled capabilities return `FuncNotSupported`.

### Wire-layout approximations

Documented in code and intentionally centralized:

- **`5.6` now playing**: real attribute wire layout is not yet hardware-verified
  (QC-23). The simulator uses one STATUS per attribute with payload
  `[attributeID, UTF-8 value...]`, IDs 0 title, 1 artist, 2 album, 3
  trackNumber, 4 totalTracks, 6 genre; numeric fields are ASCII decimal.
  `VirtualNowPlayingRecord.decode(attributePayloads:)` mirrors it. Replace when
  hardware notes pin down the layout.
- **`4.12` route**: RESULT is 7 bytes `[0x00, addr×6]`; STATUS is 8 bytes
  `[0x00, 0x01, addr×6]` (QC-17 notes describe lengths/address suffix; leading
  placeholder bytes are synthetic).
- **`4.9` local address**: six-byte address payload (docs only say "address of
  this Mac").
- **`4.5` status**: only documented bit 0 (linked) is set; other bits stay zero.
  `playing` is simulator state reflected by `5.1`, not an invented bit.
  `rawNameBytes` lets tests emit NUL padding or invalid UTF-8 without inventing
  new wire fields.
- **`4.14` audio-sources metadata** is undocumented/unverified; the simulator
  rejects it like any unknown function in block 4, the app never sends it, and
  `quietcontrol-probe --probe-4-14` can send one optional read-only GET for raw
  hardware observation at the orchestrator's discretion.
- **Default `31.6` mode names/fields and `5.6` record content** are synthetic.

### Fault injection

Faults are queued per `VirtualOperationKey(address:op:)` (op `nil` = wildcard)
or globally, one-shot or persistent. Resolution order is: script →
specific one-shot → specific persistent → global one-shot → global persistent →
default responder.

```swift
await hp.injectFault(.error(.busy), for: BmapRequests.batteryAddress)
await hp.injectGlobalFault(.delay(.seconds(1)))
await hp.setPersistentFault(.silence, for: BmapRequests.firmwareAddress)
await hp.setGlobalPersistentFault(.dropConnection)
```

`VirtualFault` cases: `delay`, `error` (any `BmapErrorCode` + extra bytes),
`dropConnection`, `unsolicitedPush`, `duplicateResponse`, `malformedPayload`,
`malformedBytes`, `silence`, `ignoreWrite`. Non-terminal faults (`delay`,
`unsolicitedPush`, `duplicateResponse`, `ignoreWrite`) compose and continue;
the rest terminate the request. `dropConnection` finishes `notifications` and
makes later `send`s throw `VirtualHeadphoneError.closed`.

### Scripts and pushes

```swift
await hp.enqueueCustomResponse(
  for: BmapRequests.currentModeAddress, op: .start,
  packets: [processing, result], delay: .seconds(1))
await hp.enqueueScript([.rawBytes(junk), .packet(reply)], for: address)
await hp.enqueueCustomRawResponse(for: address, op: .get, byteRuns: [bytes])
await hp.scheduleUnsolicitedPush(statusPacket, after: .seconds(3))
await hp.push(statusPacket)              // immediate unsolicited push
await hp.pushModeChange(1)               // updates 31.3 state + pushes STATUS
await hp.pushPairingChange(1)            // updates 4.8 state + pushes STATUS
await hp.dropConnection()
await hp.clearScripts(); await hp.clearFaults(); await hp.clearWireLog(); await hp.reset()
```

Scripts take precedence over faults/default responders and run on the injected
clock. `reset()` restores initial state and clears log/scripts/faults/scheduled
work; a closed stream is terminal, so create a new simulator for a fresh link.

### VirtualClock and wire log

`VirtualClock` conforms to `BmapClock` and can be shared by `VirtualHeadphone`,
`BmapLink`, and `HeadphoneSession` (all accept any `BmapClock`). Sleeping tasks
suspend until `advance(by:)` passes their deadline; sleepers firing in one
advance are resumed in `(deadline, id)` order. No wall-clock sleeps are needed:

```swift
let task = Task { try await link.request(BmapRequests.getBattery(), expecting: .status) }
try await waitUntil("timer registered") { clock.hasSleeper(deadline: ...) }
clock.advance(by: .seconds(4))
```

Wire traffic assertions:

```swift
await hp.sentBytes()          // [[UInt8]] raw packets per send
await hp.sentPackets()        // [BmapPacket]
await hp.emittedBytes()       // [[UInt8]] raw notification runs
await hp.emittedPackets()     // [[BmapPacket]]
await hp.wireLog()            // [VirtualWireEvent] with direction, bytes, packets, timestampNanos
```

## Context rules engine (QC-21)

- **Module/files:** Rules stay in the app layer (`Sources/QuietControl/RuleModel.swift`,
  `RuleEngine.swift`, `RuleProviders.swift`, `RulesPresentation.swift`, `RulesView.swift`,
  plus `AppModel` integration); `MacAudio/MicrophoneActivity.swift` adds only CoreAudio +
  Foundation input-monitoring (no Bluetooth/protocol/UI imports). No network, private
  APIs, or third-party dependencies.
- **Model/persistence:** `ContextRule` (Codable `schemaVersion: 1` document) contains
  `id`, `name`, `enabled`, `priority`, `triggers` (microphone in use, frontmost app
  bundle IDs/names, headphones connected, Bose audio output, gated Focus, unknown
  defensive fallback), optional `conditions.appBundleIDFilter`, optional `actions`
  (`listeningMode`, `immersive`, `eqPreset` built-in/custom), and `restoreOnEnd`.
  Validation covers structural errors; unknown enums decode to `.unknown` and are
  dropped by the file store with a recorded error. `FileRuleStore` writes versioned
  JSON at `Application Support/QuietControl/rules.json` (atomic save; missing/corrupt/
  unsupported-version/partially-invalid recovery with dropped-entry counts; migration
  placeholder for future versions; priorities normalized to contiguous unique `1...n`
  with deterministic ordering). Explicit test `AppModel` initializers default to
  `InMemoryRuleStore`. Templates: meeting, music, podcasts, connect.
- **Engine:** `RuleEngine` is `@MainActor`, event-driven with one coalesced evaluation
  task (no busy polling; identical context events deduped). Matching enabled rules use
  OR triggers + optional app filter; lowest numeric priority wins with declaration/UUID
  tie-break. Only the winning rule is active; preemption restores fields owned by
  lower rules that the new winner does not target, and lower rules re-evaluate/re-apply
  when the higher context ends. Restore baselines are captured per field
  (`mode`/`immersive`/`eq`) from confirmed state only for fields a `restoreOnEnd` rule
  actually changes; non-restoring rules clear baselines. Manual changes via
  panel/URL/CLI-amplified `AppModel` paths mark overrides, clear pending restore for
  affected fields (mode also overrides immersive), and block re-application until
  matching triggers end or explicit re-enable. Actions call normal confirmed
  `AppModel` paths (mode selection with rule flag no-override and awaited immersive
  resolution for mode → Immersive, `setImmersive`, verified EQ preset/band apply) and
  skip when not ready or already equal. Failures set typed
  `RuleExecutionStatus.failed(reason)` and log once per episode (no retry loops);
  `notReady` retries once session/refresh readiness becomes true. Statuses and a
  redacted activity ring buffer (max 60, bundle IDs only for app context) are mirrored
  into observable `AppModel` properties via `onChange`; `delegate`/`simulate`/`dryRun`
  are hooks for tests and future automation (#22). `start()/stop()` manage monitor
  lifecycle/cancellation; shutdown/quit stops the engine.
- **Providers:** `MacAudio/MicrophoneActivity.swift` provides
  `MicrophoneActivityProviding`/`NoopMicrophoneActivityProvider`/`CoreAudioMicrophoneActivityProvider`
  (read-only HAL input-device running state: input-scope `DeviceIsRunning` preferred,
  fallback `DeviceIsRunningSomewhere`; property listener blocks cleaned up; no
  recording/permission) and `MicrophoneActivityMonitor` (injectable `MacAudioClock`,
  defaults 1.5 s start / 3 s end debounce, one cancellable timer task, graceful typed
  failures). `RuleProviders.swift` adds `NSWorkspaceFrontmostAppMonitor` (frontmost
  application + activation notification, ignores QuietControl itself, running-app
  picker, main-actor safe) and gated `GatedFocusMonitor` (unsupported by default; no
  Intents permission prompt/private API). Monitors start only while an enabled rule
  needs that context. Headphones connected/Bose output reuse existing AppModel
  session/MacAudio state updates (no duplicate CoreAudio enumeration loop; MacAudio
  observation remains panel-open-scoped per QC-19).
- **AppModel/UI:** observable rules store, status map, activity log, editor draft and
  running-app list live on `AppModel` (no view-local `@State`); CRUD/toggle/edit/
  delete/priority actions validate, normalize and persist atomically, rolling back
  in-memory state with `ruleStoreError` on save failure. `RulesView` sheet is opened
  from the footer `rules.button`; lists templates/rows/statuses, editor, dry-run Test
  buttons (log only, no writes), activity log + Clear, and keeps the 340×620 panel
  footer intact. All copy is in `L10n`/`en.lproj/Localizable.strings`; SF Symbols and
  accessibility identifiers follow `docs/RULES.md`. Views/AppModel import no
  CoreBluetooth/BmapBLE/CoreAudio; MacAudio remains CoreAudio+Foundation+BmapCore.
- **Tests:** `RulesModelStoreTests` (Codable/fallbacks/validation/templates/
  normalization/file-store recovery/persistence), `RulesAppModelTests` (store load/
  CRUD persistence/save failure/editor dry-run/monitor lifecycle/no-rule no-writes),
  `RuleEngineTests` (mic debounce meeting flow, manual override, music app, overlap
  priority/preemption/re-evaluation, reorder, disable/delete/re-enable, dedupe,
  not-ready, unsupported/rejected failure no-loops, connect, Bose output via
  `refreshMacAudio`, Focus gating, manual EQ/URL overrides, dry-run, redaction/ring
  buffer, start/stop cleanup), `MicrophoneActivityTests` (debounce/gap/failure/
  listener cleanup/read-only CoreAudio smoke), `RulesPresentationTests` (copy/
  identifiers/templates/editor/redaction/localized catalog). **Hardware/GUI smoke
  remains** for the orchestrator (Rules sheet CRUD/editor/test button, simulated/live
  mic and app triggers, Gen 1 headphones confirmed mode/EQ/Immersive flows); no live
  verification is claimed here.

## Native automation surface (QC-22)

- **App Intents/controller:** `AppIntents.swift` defines ten `AppIntent` types
  (set/cycle listening mode, set Immersive, set EQ preset, get battery, get current
  mode, enable/disable/run rule, show panel) and the `QuietControlShortcuts`
  `AppShortcutsProvider`. `AutomationController.swift` holds the testable logic:
  it ensures the session is ready (activating and waiting up to a configured
  timeout), calls `AutomationBackend` mutation methods, and reports success only
  when confirmed backend state matches (fresh confirmed mode, confirmed Immersive
  target, fresh matching EQ profile). `AppModel` conforms via
  `AppModel+Automation.swift` using the normal confirmed `selectListeningMode`,
  `setImmersive`, `setEQPreset`, battery/mode refresh, rule CRUD, and
  `RuleEngine.runRuleNow(id:)`; it never bypasses pending/confirmation/rollback.
  Pure helpers cover cycle (Quiet→Aware→Immersion→Quiet; unknown/cinema/custom/
  `0xFF` rejected), EQ name/UUID resolution, rule UUID/name resolution with
  duplicate ambiguity, and battery formatting. `RuleEngine.runRuleNow` applies a
  saved enabled valid rule immediately through the same delegate paths without
  capturing restore baselines and refuses overlapping evaluation. The intent
  `perform()` adapters and App Shortcuts metadata/runtime require Xcode/Shortcuts
  smoke; unit tests cover the controller, pure helpers, and AppModel+FakeSession
  integration.
- **Metadata limitation:** `AppIntents`/`AppShortcutsProvider` compile in
  SwiftPM/CLT against the macOS SDK, but the CLT toolchain lacks
  `appintentsmetadataprocessor` and SwiftPM does not run Xcode's
  `ExtractAppIntentsMetadata`/`APPINTENTS_METADATA` phase, so no
  `Metadata.appintents` is embedded and Shortcuts action discovery is not
  verified. `scripts/bundle.sh` detects the processor and logs the limitation;
  `docs/APP_INTENTS.md` has exact full-Xcode build/verification steps.
- **Global hotkeys:** `Hotkeys.swift` is the pure model/store/manager:
  `HotkeyAction` (quiet/aware/immersion/cycle), `HotkeyModifiers` (Carbon numeric
  masks as a Foundation OptionSet), validated `HotkeyShortcut` (key code 0...127,
  at least one Command/Option/Control modifier, display strings), versioned
  `HotkeyConfiguration` (disabled by default with ⌥⌘1/2/3/0 defaults, duplicate
  detection/conflict checks), `FileHotkeyConfigurationStore`
  (`Application Support/QuietControl/hotkeys.json`, atomic, corrupt/version/invalid
  recovery to disabled defaults with error), and `HotkeyManager` (register,
  re-register after unregistering, per-action conflict/OS failures preserved,
  duplicate rejection without silent drops, disable/quit cleanup). Production
  `CarbonHotkeyRegistrar` (`CarbonHotkeyRegistrar.swift`) installs a Carbon event
  handler and registers/unregisters `EventHotKeyRef`s, routing triggers through
  `AppModel.handleHotkeyAction` to the same confirmed automation controller. No
  Accessibility permission or third-party dependency is used. `HotkeysPresentation`/
  `HotkeysView` expose the sheet opened from the footer Hotkeys button (two-row
  footer layout preserved): enable toggle, per-action shortcut display, record via
  a local `NSEvent` key monitor, clear, reset defaults, summary, store/action
  errors, and accessibility identifiers. Explicit test `AppModel` initializers
  default to `InMemoryHotkeyConfigurationStore` + `NoopHotkeyRegistrar`; tests use
  a fake registrar and never register real hotkeys. Live hotkey smoke remains
  pending.
- **Widget snapshot/extension:** Foundation-only `WidgetSnapshot.swift` in
  `QuietControlAutomation` defines versioned `WidgetSnapshot` (`schemaVersion: 1`,
  device name, aggregate battery percent or nil, connected, `WidgetSnapshotMode`
  raw/token mapping including cinema/custom/liveModified/unknown/unavailable,
  timestamp), atomic `FileWidgetSnapshotStore` (Application Support path; App
  Group container only when `QuietControlAppGroup` is configured in Info.plist,
  with `0600` file permissions), `InMemoryWidgetSnapshotStore`, and pure
  `WidgetSnapshotPresentation` strings/accessibility/deep link
  (`quietcontrol://status`). `AppModel` dedupes by confirmed content (connection/
  device/fresh battery/fresh mode) and publishes on state mirroring, battery/mode
  refresh/push, and mode-failure staleness, calling an injectable
  `WidgetReloading` hook (production `WidgetCenter.shared.reloadTimelines(ofKind:
  "QuietControlWidget")`); explicit tests default to no-op store/reloader.
  `Sources/QuietControlWidget` is a WidgetKit + SwiftUI executable target with
  `@main WidgetBundle`, `StaticConfiguration`, small/medium layouts, not-connected
  state, and `.widgetURL(quietcontrol://status)`; it has no widget buttons.
  `bundle.sh` builds/signs/embeds `Contents/PlugIns/QuietControlWidget.appex`
  (bundle id `.widget`, `NSExtensionPointIdentifier =
  com.apple.widgetkit-extension`). GitHub/ad-hoc builds omit the App Group
  configuration and never query a group container; `--app-store` builds add the
  App Sandbox/Bluetooth/App Group entitlements and `QuietControlAppGroup` from
  `packaging/appstore/entitlements/`, and omit the CLI helper. Live widget-gallery
  and sandbox smoke remain pending (see [`APP_STORE.md`](APP_STORE.md)).
- **Deep links:** `QuietControlAutomation` adds `quietcontrol://cycle` (same
  empty/`/` path rules as status; query ignored) and `ControlURLBuilder.cycleURL()`;
  `AppModel` routes it asynchronously through the automation controller. Existing
  `mode`/`status` grammar, unsupported namespaces (`eq`/`immersive`/`rule`), and
  CLI behavior are unchanged; `quietcontrol url quietcontrol://cycle` is accepted.
- **Tests:** `QuietControlAutomationTests/WidgetSnapshotTests.swift` covers snapshot
  model/store/presentation and cycle URL/CLI; `QuietControlTests/
  AutomationControllerTests.swift` covers controller/backend validation,
  confirmed flows/errors, cycle, immersive, EQ, battery, current mode, rules,
  and AppModel+FakeSession integration; `RuleRunAutomationTests.swift` covers
  manual rule runs; `HotkeysTests.swift` covers model/validation/store/manager/
  presentation/AppModel integration; `WidgetSnapshotIntegrationTests.swift`
  covers AppModel snapshot writes/reloads/dedupe/write-failure;
  `AutomationStringsTests.swift` validates catalog copy, and source guard tests
  keep the widget target free of Bluetooth/CoreAudio/AppKit. Live App Intents
  metadata/Shortcuts, hotkey GUI/Carbon registration, and widget-gallery
  verification are explicitly left to orchestrator/Xcode smoke in
  `docs/APP_INTENTS.md`; none is claimed as verified here.

## Local Smart EQ and now-playing metadata (QC-23)

- **Now-playing reader/decoder (Foundation-only):** `BmapCore/NowPlaying.swift`
  defines `NowPlayingAttribute` (title `0`, artist `1` probable/unverified,
  album `2` probable/unverified, track `3`, total `4`, genre `6`),
  `NowPlayingTrack` (title/artist/album/genre/track/total/raw attribute bytes,
  stable in-memory FNV-1a `trackKey` from normalized title/artist/album/track
  number, redacted `description`), `NowPlayingDecodeResult`, and defensive
  `NowPlayingDecoder.decode(attributePayloads:)`. The documented/simulator
  approximation is one `STATUS` per attribute `[attributeID, value bytes...]`
  with UTF-8 text (cut at first NUL, trimmed) and ASCII-decimal numerics;
  empty/short/invalid-UTF-8/NUL-only/non-numeric payloads are counted malformed
  and skipped, unknown IDs ignored/reported, duplicate IDs keep the last valid
  value, long values tolerated without force unwraps, and a non-empty title is
  required for a track. `BmapRequests` adds `nowPlayingAddress = 5.6`,
  `startNowPlaying()` (`START 5.6 [0]`), and an unused read-only
  `getNowPlayingTitle()` probe.
- **Session reader:** `BmapSession/NowPlaying.swift` defines typed
  `NowPlayingFailure` (notReady/disconnected/cancelled/timeout/unsupported/
  malformedResponse/device/protocol/unexpected/failed with mapping/retry),
  `NowPlayingReadResult` (track optional, generation, attribute/malformed/
  unknown/duplicate diagnostics, didCollectAttributes), and
  `NowPlayingReader.read(using:)` sending one `START 5.6 [0]` via
  `BmapLink.collect(... .statusStream(quietWindow:stopAfter:))`. Device
  `ERROR Runtime` on START maps to successful empty result (`track == nil`)
  matching "nothing playing"; silence times out; func/op/block unsupported maps
  `.unsupported`; other errors map typed. `HeadphoneSession.readNowPlaying()`
  wraps it in `withLink`, adds `SessionConfiguration.nowPlayingReadTimeout`
  (default 4 s), `nowPlayingQuietWindow` (120 ms), and
  `nowPlayingMaxAttributes` (32 stopAfter), guards shutdown/link/generation,
  leaves the session ready on error, and constructs no writes other than the
  `5.6` START enumeration. Real `5.6` wire layout remains hardware-unverified
  and is documented in `docs/SMART_EQ.md`.
- **Mapping model/store (`QuietControl/SmartEQModel.swift`):**
  `SmartEQMappingRule` (id, optional label, enabled, normalized priority, one
  match field `appBundleID`/`genre`/`title`/`artist`, normalized keyword,
  `SmartEQPresetReference` built-in id/name or custom id/name) with
  validation (trimmed non-empty keyword ≤64, label ≤64, valid preset).
  `SmartEQNormalizer` folds case/diacritics/width/whitespace; substring matching
  for genre/title/artist and exact normalized bundle ID for app.
  `SmartEQMappingEvaluator` evaluates enabled rules by ascending priority,
  declaration order, then UUID string; first match wins, and a matching rule
  with a missing preset returns `.presetUnavailable` instead of falling through.
  `SmartEQConfiguration` (schema v1: enabled off by default, fallback preset
  default Flat, mappings) persists via injected `SmartEQStoring`;
  `FileSmartEQStore` writes atomic sorted JSON to
  `Application Support/QuietControl/smart-eq.json`, recovers missing/empty to
  defaults, corrupt/wrong-shape/future-version to default + `storeError`, and
  partial files by keeping valid entries, dropping/counting invalid or duplicate
  IDs, and normalizing priorities `1...n`. Explicit test `AppModel` initializers
  default to `InMemorySmartEQStore`. Opt-in `SmartEQDefaultMappings` supplies
  editable suggested genre/title rules only when the user taps the button; no
  hidden defaults are auto-applied. No track metadata is ever stored here.
- **Controller/AppModel integration (`SmartEQController.swift`,
  `SmartEQStatus.swift`, `AppModel.swift`/`AppModel+SmartEQ.swift`):**
  `@Observable @MainActor SmartEQController` owns config/status/editor draft and
  talks to `AppModel` through `SmartEQDelegate` hooks. Off by default: disabled
  never reads or writes. Enable persists, clears in-memory track/dedupe state,
  reads now playing when ready, debounces evaluation (1.5 s default, injectable
  `VirtualClock`), and supersedes pending debounce on new track change. Track
  dedupe uses the in-memory track key; repeated same-track reads do not
  re-apply, and confirmed-profile equality skips redundant writes. Apply goes
  through `AppModel.smartEQApplyPreset` → `.smartEQ(EQPreset)` on the existing
  verified EQ multi-band path (fresh read, clamped device range, SETGET echo/
  updated-profile validation, read-back/sibling checks, no manual-override mark,
  no bypass). No-match/no-track applies the configured fallback; disabling
  cancels read/debounce/poll tasks, clears in-memory track state, persists off,
  and restores the configured fallback via the confirmed path when ready/EQ
  usable/rules not owning EQ. Status phases: off/idle/unavailable/readingTrack/
  choosingProfile/applying/tuned/noMatchFallback/manualPaused/rulesPaused/error;
  errors are typed (metadata/presetUnavailable/fallbackUnavailable/EQ), shown in
  the Smart EQ row with Retry/Dismiss, no automatic loop, and Smart EQ EQ
  failures do not duplicate in the manual EQ row (manual EQ truth still
  reconciles). Manual EQ changes cancel pending auto work and pause Smart EQ
  until the next distinct track (`manualPaused`), without overwriting mid-track.
  #21 rules precedence: `RuleEngine.isEQControlledByRules` is true while an
  active rule targets EQ or a rule manual EQ override applies; `AppModel`
  observes rule status transitions, pauses Smart EQ (`rulesPaused`) while rules
  own EQ, and re-refreshes current track when rules release EQ. A conservative
  injectable 8 s poll runs only while enabled + panel open + ready, with
  cancellation on panel close/disable/lose-ready/product-change/shutdown and
  generation/epoch guards; no aggressive polling. Current track is UI-only
  in memory, truncated to 48 chars with full accessibility text; no raw title/
  artist/album/genre is persisted or logged (`SmartEQStatus.description` and
  `NowPlayingTrack.description` redact).
- **UI presentation/views (`SmartEQPresentation.swift`, `PanelView.swift`,
  `L10n.swift`):** `SmartEQPresentation` maps status/config/custom presets to
  toggle/help/privacy, phase status copy + spinner, unavailable/no-match/manual/
  rules paused identifiers (`smartEQ.toggle`, `smartEQ.status`,
  `smartEQ.unavailable`, `smartEQ.track`, `smartEQ.matchedPreset`,
  `smartEQ.reason`, `smartEQ.noMatch`, `smartEQ.manualPaused`,
  `smartEQ.rulesPaused`), fallback options, Check Now, Mappings action, and
  typed error row (`smartEQ.error`/`smartEQ.retryButton`/
  `smartEQ.dismissButton`). `SmartEQSectionView` sits under manual EQ in
  `SoundSectionView` (340×620 scrollable/footer preserved) with SF Symbols,
  fallback `Picker`, and sheet `SmartEQMappingsView` (`smartEQ.mappingPanel`):
  ordered rows (`smartEQ.mapping.row.<id>`, `toggle`, `preset`, `up`, `down`,
  `edit`, `delete`, `state`), add/defaults/close, store error/privacy/subtitle/
  empty, and inline editor (`smartEQ.mapping.editor`,
  `labelField`/`fieldPicker`/`keywordField`/`presetPicker`/`enabledToggle`/
  `saveButton`/`cancelButton`/`error` plus per-field/pre-set options). All copy
  is localized in `L10n` + `en.lproj/Localizable.strings`; no view-local `@State`,
  no Bluetooth/CoreAudio/network imports.
- **Tests:** `BmapCoreTests/NowPlayingDecoderTests` (builders, shuffled/
  malformed/NUL/UTF-8/long/duplicate/unknown/no-title, track key, redaction),
  `BmapSessionTests/NowPlayingSessionTests` (VirtualHeadphone START quiet
  stream, generation/wire policy/no EQ writes, Runtime/silence/unsupported,
  scripted hostile payloads, cancellation/disconnect/shutdown/timeout recovery),
  `QuietControlTests/SmartEQMappingTests` (priority/declaration precedence,
  field matching/normalization, built-in/custom preset id/name resolution,
  missing preset/no-match/template/validation/store round-trip/corrupt/partial
  recovery/default path), `SmartEQAppModelTests` (off-default no reads/writes,
  debounced mapped confirmed apply via FakeSession and real
  `HeadphoneSession`+`VirtualHeadphone` end-to-end, no-match/fallback/disable
  restore, unavailable/error/retry/no-loop, duplicate track, manual pause/next
  track, unsupported/not-ready skips, supersede/panel-close cancellation, rules
  precedence/resume, settings/mappings persistence/editor/validation/rollback,
  privacy logs/file), `SmartEQPresentationTests` (phases/identifiers/truncation/
  accessibility/matched preset+reason/no-match/fallback/unavailable/manual/rule
  paused/error mapping/mappings rows+editor/localized catalog keys), and
  `QuietControlSourceGuardTests` no-network/MediaRemote/AppleScript source scan.
  **Hardware smoke remains** for the orchestrator (raw `5.6` GET/START format/
  latency/no-track behavior on Gen 1 `0x4066` firmware `1.6.7+g6ebabd2`, AVRCP
  track changes, audible/read-back Smart EQ mapped preset apply, disable
  fallback restore, manual-pause-next-track); no hardware verification is
  claimed here and issue #23 remains open/blocked/hardware-needed.

## Optional Classic RFCOMM fallback (QC-24)

- **Module/ownership:** `BmapRFCOMM` (`Sources/BmapRFCOMM`) depends only on
  Foundation, `BmapCore`, and system `IOBluetooth`; it never imports
  CoreBluetooth/`BmapBLE`. `BmapBLE` remains CoreBluetooth-only and never
  imports IOBluetooth/`BmapRFCOMM`. Foundation modules (`BmapCore`, `BmapLink`,
  `BmapSession`, `VirtualHeadphone`, `QuietControlAutomation`,
  `QuietControlCLI`), `MacAudio`, and all app views/`AppModel`/presentation stay
  free of CoreBluetooth/IOBluetooth. Only the app wiring adapters
  (`BLEHeadphoneConnectionFactory.swift` imports `BmapBLE`;
  `ClassicHeadphoneConnectionFactory.swift` imports `BmapRFCOMM`) bridge the
  transport modules into `HeadphoneConnectionFactory`. Source guard tests and the
  CI grep enforce these boundaries, including "IOBluetooth only in BmapRFCOMM"
  and "CoreBluetooth only in BmapBLE".
- **Byte/framing contract:** `BmapRFCOMMLink` (alias `RFCOMMTransport`) conforms
  to `BmapTransport` with **no BLE LE segmentation** or extra framing byte:
  `send(_:)` writes raw BMAP packet bytes (`[block, function, flags, length,
  payload]`) unchanged; inbound RFCOMM byte chunks are fed through
  `PacketStreamParser`, which handles partial/multiple packets/resync, and each
  complete packet's encoded bytes are yielded on the unbounded
  `AsyncStream<[UInt8]>` notification stream. `close()`/remote channel close
  finish the stream exactly once, preserve the terminal error for later sends,
  and release the single-client gate. `LinkDiagnostics.transport` is
  `"rfcomm"` with channel/discovery provenance (`sdp` or `fallback-2`) and no
  BLE advertised-name/peripheral identifiers.
- **Pure/separable layers (unit-tested with no live Bluetooth):**
  - `RFCOMMDeviceCatalog` + `StandardRFCOMMChannelResolver` select a paired
    device by persisted address → persisted name → paired SPP service (`0x1101`)
    → Bose-like paired device; channel comes from the SDP serial-port record
    when valid (`1...30`), otherwise the documented fallback channel `2`.
    `RFCOMTargetHint.bleIdentifier` is retained as context because macOS exposes
    no public CoreBluetooth-UUID→Classic-address mapping; a persisted address/
    name is required to target a specific non-Bose/SDP device. Missing/no paired
    candidates map to `.notPaired`.
  - `RFCOMMChannelOpening`/`RFCOMMChannel` abstract open/write/byte-callback/
    close; `IOBluetoothRFCOMMChannelOpener`/`IOBluetoothChannel` implement async
    `openRFCOMMChannelAsync` with explicit timeout (default
    `BmapRFCOMM.defaultOpenTimeout = 6 s`, configurable; slightly longer than
    the ~5 s busy failure so `kIOReturnError` surfaces as busy), task
    cancellation cleanup, delegate read callbacks with early-byte buffering, and
    `writeSync` that maps `kIOReturnUnderrun` to the retryable `.underrun`.
    Live Gen 1 verification found that `rfcommChannelOpenComplete` must **not**
    call `setDelegate(self)`: IOBluetooth treats delegate reassignment on an
    open channel as another open completion and re-enters the callback
    recursively, flooding the run loop and closing the channel from the
    re-entrant failure branch. The open call already installs the delegate;
    only teardown paths clear it (`setDelegate(nil)`). A source-level
    regression test guards this.
  - `RFCOMMWritePolicy`/`RFCOMMWriteRetrier` retry only `.underrun` with a
    bounded default schedule `[50 ms, 100 ms, 200 ms]` (4 total attempts) using
    an injectable `RFCOOMSleeper`; other errors throw immediately with no retry.
  - `RFCOMMClientGate` enforces one RFCOMM client at a time (default shared
    gate) and releases on open failure or link close. `BmapRFCOMMCentral` is
    inert at construction (no IOBluetooth calls until `connect`), resolves and
    opens at most one channel per call, and caps the open timeout.
  - `RFCOMMErrorMapping` maps `IOReturn`s purely: timeout, busy/exclusive,
    underrun, not-open/closed, not-permitted/channel-unavailable, and generic
    open errors (`kIOReturnError` after ≥3 s → `.channelBusy`; short → refused).
    `RFCOMMError` carries busy/refused/timeout/not-paired/channel-unavailable/
    underrun/in-progress/disconnected/closed cases.
- **Transport selection/opt-in setting:** `HeadphoneSession` takes the existing
  primary `connectionFactory` plus an optional `classicConnectionFactory` and
  `classicFallbackEnabled` (default **false**). `TransportSelectionPolicy`
  truth table: disabled → `[.bluetoothLE]` always (explicit Classic ignored, zero
  IOBluetooth/RFCOMM attempts); enabled → `[.bluetoothLE, .classicRFCOMM]`
  (BLE first, one immediate RFCOMM attempt only after a non-cancellation BLE
  failure); enabled + explicit Classic → `[.classicRFCOMM]` only. There is no
  retry loop: Classic failures map to terminal `.failed(.classicFallback(...))`
  with `SessionSnapshot.lastFallbackFailure` and typed
  `SessionError.classicFallbackFailed`; the session stops automatic reconnects.
  `SessionSnapshot.transportKind` derives active `ble`/`rfcomm`/`unknown` from
  ready `DeviceInfo.diagnostics.transport`. The same `BmapLink` broker/session
  logic runs over both transports (verified through RFCOMM framing with
  `VirtualHeadphone`). No RFCOMM open occurs at launch or while idle; opening
  only follows a connect attempt after BLE failure or an explicit user action.
  Preference changes (`setClassicFallbackEnabled`, `connectViaClassic`) apply on
  the next activation/reconnect attempt (explicit Classic replaces an active
  link and is one-shot; later reconnects return to BLE-first), with existing
  generation/link/shutdown guards preserved. `ClassicHeadphoneConnectionFactory`
  is lazy like the BLE adapter (no `BmapRFCOMMCentral`/IOBluetooth work before
  `connect`) and maps `RFCOMMError` → typed `HeadphoneConnectionError` classic
  cases.
- **Settings/persistence and UI:** Connection preference persists locally as
  versioned JSON at `Application Support/QuietControl/connection.json`
  (`schemaVersion: 1`, `classicFallbackEnabled` default false); missing files
  default off without error; corrupt/empty/unsupported-version files recover to
  off with a visible store error. Explicit test `AppModel` initializers default
  to `InMemoryConnectionSettingsStore`; production `AppModel()` wires
  `FileConnectionSettingsStore` and passes the loaded preference into
  `HeadphoneSession`. Footer row 2 adds a compact **Connection** button
  (`connection.button`) opening a 430×480 `ConnectionSettingsView` sheet
  (`connection.sheet`) with: off-by-default **Allow Classic fallback (RFCOMM)**
  toggle (`connection.classicFallbackToggle`), trade-off explanation (may wake
  headphones / bring up Classic audio / fails while Bose app/phone/other tool
  holds the channel), persistence note, store error, diagnostics section
  (`connection.activeTransport` = Bluetooth LE default / Classic RFCOMM /
  unknown / no active connection; `connection.lastFallbackFailure`), explicit
  **Connect via Classic** action (`connection.connectViaClassicButton`,
  disabled unless fallback is enabled and not connecting), and Done
  (`connection.closeButton`). Failed Classic fallback surfaces clear localized
  copy in the header/onboarding card (`.classicFallback` kind) and diagnostics:
  busy copy tells the user to quit the Bose app/other tool or use Bluetooth LE;
  refused/not-paired/channel-unavailable/timeout/unavailable map to typed
  localized strings. All copy is in `L10n` + `en.lproj/Localizable.strings`;
  views/`AppModel`/presentation import no Bluetooth frameworks; no view-local
  `@State` macros; bundle app/CLI/widget layout unchanged (new module is linked
  into the app/CLI automatically).
- **Tests:** new `BmapRFCOMMTests` cover write retry schedule/bounds/no-retry
  with a recording fake sleeper, error mapping, device resolution
  (address/name/SPP/Bose/fallback channel 2/busy/not-paired/powered-off),
  raw-byte/no-segmentation framing, partial/multiple packet parsing, close
  semantics, single-client gate, and full `BmapLink` GET/SETGET/START/status-
  stream plus `HeadphoneSession` battery/mode/switch round-trips through a
  `VirtualHeadphone` RFCOMM bridge delivering byte-by-byte/split chunks.
  `BmapSessionTests/TransportSelectionSessionTests` cover the policy truth
  table, fallback-disabled zero attempts, BLE-first→RFCOMM success, typed busy/
  refused/not-paired terminal failures without retry loops, cancellation no
  fallback, explicit Classic RFCOMM-only, preference switch on next
  activation/reconnect, and generation guards. `QuietControlTests` cover
  settings store persistence/corrupt recovery, AppModel+real-session+fake-
  factory fallback disabled/enabled/explicit/busy-copy/no-loop flows,
  diagnostics mirroring, localized strings/identifiers/onboarding/header copy,
  and source guards/CI import rules.
- **Limitations / hardware status:** Implementation verified with unit tests,
  fake channels/factories, and VirtualHeadphone framing only. Real IOBluetooth
  open/channel resolution, first-write underrun retry, busy/refusal when the
  Bose app/phone holds the channel, battery/mode reads, mode switch over RFCOMM,
  fallback-off zero-attempt observation, and Classic audio/headphone-wake side
  effects are **not yet hardware-verified**; issue #24 remains open for
  orchestrator smoke. RFCOMM is intentionally opt-in; BLE remains the default
  and nothing is opened just to poll.

## Release packaging and verification (QC-26)

The release pipeline is intentionally layered around the existing SwiftPM/CLT
bundle, with no Xcode project, third-party dependencies, network code in the
app, or Sparkle:

- `scripts/bundle.sh` builds release products for the requested architecture
  (`native`, `arm64`, `x86_64`, or `universal` using per-arch `--triple` builds
  plus `lipo`), assembles the app/CLI/widget bundle layout, writes version/build
  and Info.plist metadata, strips Finder/AppleDouble copy leftovers, normalizes
  timestamps (`SOURCE_DATE_EPOCH`), signs ad-hoc or Developer ID with hardened
  runtime + timestamp, and verifies layout, architectures, and signature.
- `scripts/package-release.sh` verifies the bundle, creates the DMG (with
  `Applications` symlink, `LICENSE`, notices), ZIP (`ditto`), and
  `SHA256SUMS`; with a complete Developer ID + notary credential configuration
  it submits/staples via `notarytool`/`stapler` and checks `spctl`. Partial
  credential configuration fails; absent credentials skip notarization with an
  explicit non-misleading message.
- `scripts/verify-release.sh` verifies an artifact directory offline (checksum,
  ZIP extraction, read-only DMG mount/detach, plist, lipo, codesign, optional
  stapler/spctl).
- `.github/workflows/release.yml` builds/tests/packages on `v*` tags or
  `workflow_dispatch` dry-run, imports an optional temporary keychain/notary key
  from GitHub encrypted secrets (cleaned up with `always()`), and uses a
  separate `contents: write` publish job gated by the `release` environment.
- `.github/workflows/ci.yml` runs two parallel jobs: the native CLT
  build/test/bundle plus guard workflow (calling `scripts/check-imports.sh`,
  `scripts/check-no-network.sh`, and `scripts/lint-no-proprietary.sh`) and an
  Xcode project build + unsigned archive smoke job.
- Source-guard tests in `DocsAndNetworkGuardTests` also check that the release
  docs/scripts/workflow exist and retain the no-secret/no-network guardrails.
  The Homebrew Cask template lives under `packaging/homebrew/`; the optional
  personal tap (`narendran-kannan/homebrew-quietcontrol`) serves the published
  v1.0.0-rc.1 cask and the template remains placeholder-only for future
  releases. Managed/work Macs restricted to App Store and identified
  developers disable Gatekeeper overrides and block ad-hoc builds; becoming an
  identified developer requires paid Apple Developer Program membership with
  Developer ID signing and notarization (or App Store distribution). Audit
  follow-up and the Mac App Store preparation status live in
  [`APP_STORE.md`](APP_STORE.md); `bundle.sh --app-store` prepares the sandboxed
  layout, while an Xcode archive, signing certificates/profiles, and App Review
  remain outstanding.

## Adding a scenario or test

1. Pick a preset (`VirtualHeadphoneState.qcUltraGen1` / `qcUltraGen2` /
   `qcUltraEarbuds2`) or build a `VirtualHeadphoneState` with the exact state
   you need (battery/EQ/hosts/mode/immersive/capabilities/behavior).
2. For unit responder tests, use `VirtualHarness` in
   `Tests/VirtualHeadphoneTests/TestSupport.swift` (`VirtualClock` + simulator +
   `BmapLink` + event recorder) and assert decoded payloads via `BmapCore`.
3. For broker tests, instantiate `BmapLink` over `VirtualHeadphone` with a shared
   `VirtualClock` and inject faults/scripts; reuse `waitUntil`/`EventRecorder`
   from `Tests/BmapLinkTests/TestSupport.swift`.
4. For session tests, enqueue a `VirtualHeadphone` through
   `FakeConnectionFactory.enqueueSuccess` (reusing `SessionHarness`/`SessionFakeClock`)
   and drive drops, delays, and backoff with `clock.advance(by:)`.
5. The required full-loop example lives in
   `Tests/BmapBLETests/VirtualHeadphoneLoopTests.swift`.

Extending the simulator for new protocol areas (sources, pairing, rules, custom
modes) should add state fields plus responder cases in
`Sources/VirtualHeadphone/VirtualHeadphone.swift`; the transport, fault, script,
clock, and wire-log harness stays unchanged. QC-15 EQ tests rely on the
existing `1.7` responder plus `.error(.funcNotSupported/.opNotSupported/
.fblockNotSupported)`, `.malformedPayload`, `.silence`, `.dropConnection`,
`.ignoreWrite`, `ignoredWriteAddresses`, and scripted GET/SETGET responses to
exercise unsupported, malformed, timeout, ignored-write, read-back mismatch,
sibling-change, and partial-apply failures without adding EQ-specific
simulator state.
