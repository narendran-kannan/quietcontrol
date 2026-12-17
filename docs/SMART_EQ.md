# Local Smart EQ (QC-23)

QuietControl's Smart EQ is an optional, fully local, deterministic 3-band EQ preset
selector driven by the headphones' own BMAP `5.6` now-playing metadata and explicit
user-authored mappings. It is **off by default** and is implemented without cloud
services, LLM/relay calls, accounts, network permissions, private media frameworks,
Perl helpers, or Apple Events.

## Privacy statement

- **Local only.** Now-playing metadata is read over the existing local BLE/BMAP
  connection from the headphones. It never leaves the Mac.
- **No network.** Smart EQ has no network client, telemetry, analytics, LLM, or
  relay. There is no `URLSession`, `Network` import, MediaRemote access, ANCBuddy
  relay, `/usr/bin/perl` host, or ScriptingBridge/AppleScript provider in v1.
- **No raw metadata persistence or logging by default.** Titles, artists, albums,
  and genres are kept only in memory as the current track for the panel and are
  never written to disk or logged. `NowPlayingTrack.description` and
  `SmartEQStatus.description` are redacted. The only persisted Smart EQ file is
  `Application Support/QuietControl/smart-eq.json`, which contains the enabled
  toggle, the selected fallback preset reference, and user-defined mapping
  rules/labels/keywords (no track data).
- **In-memory dedupe key.** The per-track dedupe key is a local FNV-1a fingerprint
  (`np1-…`) of normalized title/artist/album/track number; it is used only in
  memory to avoid re-applying the same track and is not persisted. It is not a
  cryptographic hash.
- **No new permissions.** No microphone capture, audio recording, MediaRemote
  entitlement, or Apple Events permission is requested. The optional supplemental
  local-music-app provider mentioned in the issue spec is intentionally not
  implemented in v1 because the BMAP path is the primary local source.

## Protocol: BMAP `5.6` now-playing enumeration

- **Address/builder:** `5.6` (`BmapRequests.nowPlayingAddress`) with
  `BmapRequests.startNowPlaying()` = `START 5.6 [0]`. A read-only GET title helper
  (`getNowPlayingTitle()`) exists for diagnostics but is not used by the app.
- **Read path:** `HeadphoneSession.readNowPlaying()` wraps a single serialized
  `withLink` operation calling `NowPlayingReader` over `BmapLink`. It sends one
  `START 5.6 [0]` and collects `STATUS` records via
  `.statusStream(quietWindow:stopAfter:timeout:)`:
  - `SessionConfiguration.nowPlayingReadTimeout` default **4 s** (overall bound),
  - `nowPlayingQuietWindow` default **120 ms** (completes after the last record),
  - `nowPlayingMaxAttributes` default **32** (`stopAfter` cap against unbounded
    streams).
  All values are injectable for tests. The reader issues no EQ or other writes.
- **Decoding:** `BmapCore/NowPlaying.swift` decodes the documented simulator
  approximation: one `STATUS` per attribute with payload
  `[attributeID, value bytes...]`. Attribute IDs: `0` title, `1` artist
  (probable/unverified), `2` album (probable/unverified), `3` track number,
  `4` total tracks, `6` genre. Text values are UTF-8 and cut at the first NUL,
  trimmed; numeric fields are ASCII decimal strings. Decoding is defensive:
  empty/short payloads, invalid UTF-8, NUL-only text, invalid/overflowing
  numerics are counted malformed and skipped; unknown attribute IDs are ignored
  and reported; duplicate IDs keep the last valid value (the first duplicate is
  counted); long values are tolerated without force unwraps. A track requires a
  non-empty title; otherwise the result has `track == nil` (no active track).
  Raw values are retained only in memory (`rawAttributes`).
- **Empty/unsupported/errors:** `ERROR Runtime` on START is treated as "nothing
  playing" (`track == nil`, no failure), matching the documented possible device
  behavior. Silence with no records times out (`NowPlayingFailure.timeout`);
  `FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported` map to `.unsupported`;
  timeout/malformed/device/protocol errors map to typed `NowPlayingFailure` with
  no crash, no retry loop, and the session stays ready on timeout/error.
  Disconnect/cancellation/shutdown/generation guards are typed; a session not
  ready returns `.notReady`.
- **Wire-format caveat (unverified on hardware):** the real `5.6` payload layout
  is not hardware-verified. The `[attributeID, value…]` / ASCII-decimal numeric
  representation is the simulator's documented approximation; title id `0`,
  track number `3`, total tracks `4`, and genre `6` follow community evidence
  (`egno/cans`), while artist `1` and album `2` are best-effort/probable. Treat
  metadata as varying by source and firmware. Hardware smoke must capture the raw
  Gen 1 `0x4066` firmware `1.6.7+g6ebabd2` `5.6` GET/START responses and adjust
  the decoder if the real layout differs.

## Mapping model and deterministic evaluation

`Sources/QuietControl/SmartEQModel.swift` defines the local rule model:

- Each `SmartEQMappingRule` has an `id` (UUID), optional user-facing `label`,
  `enabled` flag, normalized `priority`, one match `field`, normalized `keyword`,
  and an EQ preset reference:
  - `.builtIn(id)` — resolves built-in raw ids (`flat`, `bassPlus`, `vocal`,
    `podcast`, `bright`) and display names (`Flat`, `Bass+`, `Vocal`, …)
    case-insensitively;
  - `.custom(id:name:)` — resolves custom presets from QC-15 by UUID, falling
    back to case-insensitive name if the UUID is absent/changed.
- **Match fields:** `appBundleID` (exact case-insensitive normalized bundle ID),
  `genre`, `title`, and `artist` (normalized substring keyword match). Keyword
  and haystack matching folds case, diacritics, and width and collapses whitespace.
  Album is not a match field in v1. Track data must exist for a rule to match.
- **Precedence:** enabled rules are evaluated in ascending numeric `priority`
  (lower number = higher priority), then declaration order, with UUID string as a
  deterministic final tie-break; priorities normalize to contiguous `1...n` on
  load/save and editor up/down reorder. The **first matching rule wins**; there is
  no implicit field precedence (a title rule at priority 1 beats a genre rule at
  priority 2 regardless of field). Disabled rules are skipped. A first matching
  rule whose preset is missing reports `presetUnavailable` (error row) instead of
  silently falling through to a lower-priority rule.
- **No hidden defaults.** Smart EQ enables with only the user's saved mappings.
  The mappings sheet offers an explicit **Add Suggested Rules** button
  (`SmartEQDefaultMappings`) with editable example genre/title mappings; nothing
  is auto-added on enable or first launch.
- **App bundle metadata limitation:** BMAP `5.6` AVRCP metadata does not provide a
  Mac app bundle ID, so `appBundleID` rules can be stored/edited/tested through
  the engine but will not match in the v1 BMAP-only app (`smartEQAppBundleID()`
  is nil). No Apple Events/MediaRemote provider is added; this is documented
  rather than guessed.

Example mappings (JSON shape written to `smart-eq.json`):

```json
{
  "schemaVersion": 1,
  "enabled": false,
  "fallbackPreset": { "kind": "builtIn", "id": "flat" },
  "mappings": [
    {
      "id": "…uuid…",
      "label": "Jazz",
      "enabled": true,
      "priority": 1,
      "field": "genre",
      "keyword": "jazz",
      "preset": { "kind": "builtIn", "id": "vocal" }
    },
    {
      "id": "…uuid…",
      "label": "My rock rule",
      "enabled": true,
      "priority": 2,
      "field": "title",
      "keyword": "rock",
      "preset": { "kind": "custom", "id": "…uuid…", "name": "Warm" }
    }
  ]
}
```

## Smart EQ controller semantics

`Sources/QuietControl/SmartEQController.swift` owns the `@Observable` configuration,
in-memory status, debounce/poll tasks, and mapping editor draft:

- **Off by default:** the toggle is persisted in `SmartEQConfiguration.enabled`
  (default `false`). When off, no now-playing reads or EQ writes occur.
- **Enable:** persists the toggle, clears in-memory track/dedupe state, reads the
  current track when the session is ready, and debounces evaluation by default
  **1.5 s** (`smartEQDebounce`, injectable clock). A track change while a debounce
  is pending cancels/supersedes the old timer; only the latest track is evaluated.
- **Dedupe:** the last handled track key (or a synthetic no-track key) is kept in
  memory; repeated reads of the same track do not schedule/re-apply. A distinct
  track key clears manual pause and re-evaluates. If a confirmed EQ profile already
  matches the target preset (clamped to the device range), no write is sent.
- **Apply path:** every write goes through `AppModel`'s verified EQ preset path
  (`1.7` GET → device-range/protocol validation → sequential `1.7` SETGET with
  echo/updated-profile check → read-back + sibling verification; preset values are
  clamped to the device-reported `min...max`). Smart EQ writes do not mark the
  rules manual override and never bypass echo/read-back, start/remain pending,
  write out-of-range values, or write when EQ/session is unsupported/not ready.
  Match applies use `.smartEQ(EQPreset)`; no-match uses the configured fallback.
- **Fallback:** `fallbackPreset` defaults to built-in **Flat** and is configurable
  in the Sound section picker (built-ins or custom presets). No match or no active
  track applies the fallback when EQ is ready/usable. If rules currently own EQ,
  Smart EQ pauses instead of fighting them. Disabling cancels auto/poll/debounce
  work, clears in-memory track state, and restores the configured fallback through
  the confirmed EQ path when the device is ready, EQ is usable, and no rule owns
  EQ; if the fallback is already confirmed equal, no write is sent.
- **Phases/status:** `off`, `idle`, `unavailable` ("Now playing unavailable"),
  `readingTrack`, `choosingProfile`, `applying`, `tuned`, `noMatchFallback`
  ("No match — using …"), `manualPaused` ("Auto paused until next track"),
  `rulesPaused` ("Paused by a rule"), and `error`. The current track is kept only
  in memory; UI copy is truncated to 48 characters (`…`) with the full
  "Now playing: …" string in accessibility.
- **Errors/retry:** metadata failures show a typed error row with Retry (re-reads
  now playing) and Dismiss; preset unavailable/fallback unavailable are
  non-retryable; EQ write failures show Retry (re-evaluates/applies the current
  track once) and Dismiss. The failed track key is remembered so repeated reads do
  not loop writes. Smart EQ failures are surfaced in the Smart EQ error row and
  are not duplicated in the manual EQ error row (the manual EQ status still
  reconciles/keeps confirmed truth).
- **Manual EQ override:** any manual EQ change (band slider, manual preset,
  Reset Flat) takes effect immediately, cancels pending Smart EQ debounce/read
  work, and sets `manualPaused` until a distinct next track arrives (or Smart EQ
  is disabled/re-enabled). The same track read while paused never overwrites the
  manual choice; the next new track re-evaluates mapping/fallback.
- **Rules engine precedence:** while the #21 rules engine owns EQ (an active rule
  with an EQ action, or a rule manual EQ override while a context is matched),
  Smart EQ pauses (`rulesPaused`) and does not write. When the rules engine
  releases EQ, Smart EQ refreshes/evaluates the current track again. Manual EQ
  pause still applies until the next track. Existing rules behavior/tests are
  unchanged and rules never mark Smart EQ manual pause.
- **Cancellation & polling:** in-flight now-playing reads, debounce timers, and
  poll timers are cancelled on panel close, disable, disconnect/shutdown, product
  change, and session loss; stale generation/epoch results are dropped. While
  Smart EQ is enabled, the panel is open, and the session is ready, a conservative
  8 s poll (`smartEQPollInterval`, injectable) refreshes current track metadata to
  detect track changes; there is no aggressive polling loop, and no polling occurs
  while disabled, closed, or not ready. Panel open and ready/reconnect also
  refresh once. A future pushed `5.6` notification can hook into the same refresh
  path; no unsolicited `5.6` push is assumed today.

## Persistence and recovery

- Production file: `Application Support/QuietControl/smart-eq.json` (schema
  version `1`, pretty/sorted JSON, atomic write). Explicit test `AppModel`
  initializers default to `InMemorySmartEQStore`; production `AppModel()` uses
  `FileSmartEQStore.defaultStore()`.
- Missing/empty file → disabled default with Flat fallback and no error.
- Corrupt JSON, wrong top-level shape, missing/wrong `enabled`, or unsupported
  schema version → default configuration plus a recorded `storeError` surfaced in
  the mappings sheet and log.
- Partially invalid files: valid mapping entries load; invalid keyword/field/
  preset or duplicate-ID entries are dropped and counted in an error notice.
  Priorities normalize to `1...n`. Invalid fallback reference defaults to Flat
  with an error notice. Saves normalize priorities and roll back toggle/mapping
  edits on storage failure with `storeError`.
- Store tests verify no track metadata is written; the saved document contains
  only schema/enabled/fallback/mappings.

## UI (Sound section)

`SmartEQSectionView` is a compact subsection inside `SoundSectionView` under the
manual EQ controls (panel remains 340×620 scrollable with footer intact):

- Enable toggle (`smartEQ.toggle`, off by default, persisted; disabled/no-device
  copy explains the behavior and that no network is used).
- Status/phase text with spinner (`smartEQ.status`, `smartEQ.unavailable` for
  unavailable, `smartEQ.noMatch`, `smartEQ.manualPaused`, `smartEQ.rulesPaused`),
  privacy note.
- Current track line truncated (`smartEQ.track`, accessibility full), matched
  preset (`smartEQ.matchedPreset`), rule label/reason (`smartEQ.reason`), no-match
  fallback copy, manual/rule paused notes.
- Compact fallback preset `Picker` (`smartEQ.fallbackPicker`) with built-in/custom
  options; Check Now refresh button (`smartEQ.refreshButton`); mappings button
  (`smartEQ.mappingsButton`).
- Inline error row (`smartEQ.error`) with `smartEQ.errorMessage`, Retry
  (`smartEQ.retryButton`) and Dismiss (`smartEQ.dismissButton`) as appropriate.

`SmartEQMappingsView` is a 430×560 sheet (`smartEQ.mappingPanel`) opened from the
Sound section:

- Ordered rows: enable toggle, Up/Down priority, Edit, Delete, keyword/field
  detail, resolved preset name (or unavailable), state text; identifiers
  `smartEQ.mapping.row.<id>`, `smartEQ.mapping.toggle.<id>`,
  `smartEQ.mapping.preset.<id>`, `smartEQ.mapping.up.<id>`,
  `smartEQ.mapping.down.<id>`, `smartEQ.mapping.edit.<id>`,
  `smartEQ.mapping.delete.<id>`, `smartEQ.mapping.state.<id>`.
- Add Mapping (`smartEQ.mapping.addButton`), opt-in Add Suggested Rules
  (`smartEQ.mapping.defaultsButton`), Done (`smartEQ.mapping.closeButton`),
  store error (`smartEQ.mapping.storeError`), privacy note
  (`smartEQ.mapping.privacyNote`), subtitle (`smartEQ.mapping.subtitle`), empty
  copy (`smartEQ.mapping.empty`).
- Inline editor (`smartEQ.mapping.editor`): label field, Match by segmented field
  picker (App/Genre/Title/Artist), keyword field, preset menu (built-ins/custom),
  enabled toggle, validation error, Save/Cancel; identifiers
  `smartEQ.mapping.labelField`, `smartEQ.mapping.fieldPicker`,
  `smartEQ.mapping.keywordField`, `smartEQ.mapping.presetPicker`,
  `smartEQ.mapping.enabledToggle`, `smartEQ.mapping.saveButton`,
  `smartEQ.mapping.cancelButton`, `smartEQ.mapping.error`,
  `smartEQ.mapping.editor.field.<field>`, `smartEQ.mapping.editor.preset.<id>`.
- All new copy is in `L10n.swift` and
  `Sources/QuietControl/Resources/en.lproj/Localizable.strings`; SF Symbols only;
  no view-local `@State` (draft state lives in `SmartEQController`/`AppModel`); no
  Bluetooth/CoreAudio/network imports in views.

## Limitations and hardware status

- **AVRCP/source variability:** `5.6` now-playing metadata comes from the active
  source via the headphones (AVRCP), so availability and field completeness vary
  by phone/source/app, Bluetooth AVRCP support, and firmware. Some sources provide
  only title; some provide no metadata or no records; some firmware may return a
  Runtime error when nothing is playing. The UI shows "Now playing unavailable"
  and falls back/no-ops rather than error-looping or polling aggressively.
- **No app bundle ID:** BMAP does not expose which Mac app is playing, so
  `appBundleID` mappings are dormant in v1 (no MediaRemote/Apple Events provider).
- **Unverified wire format:** real Gen 1 `5.6` GET/START layout, latency, no-track
  behavior, track-change updates, and artist/album IDs remain unverified on
  hardware. The decoder and simulator are defensive best-effort approximations;
  no live hardware verification is claimed by this implementation.
- **Background behavior:** automatic track-change polling only runs while the
  panel is open and the session is ready (the idle session policy otherwise
  releases the link when closed); reopening the panel refreshes the current track.
- **Hardware smoke still required (orchestrator):** probe `5.6` GET/START on
  Gen 1 `0x4066` firmware `1.6.7+g6ebabd2` for raw format/latency/no-track
  behavior; verify track changes/AVRCP metadata from real sources; enable Smart
  EQ with a mapped preset and confirm audible/read-back EQ change; test disable
  fallback restore and manual-pause-until-next-track; adjust the parser if the
  real `5.6` layout differs from the simulator approximation.

## Tests

- `Tests/BmapCoreTests/NowPlayingDecoderTests.swift`: request builder golden
  bytes; shuffled title/artist/album/track/total/genre decode; unknown/duplicate/
  malformed/short/NUL/invalid-UTF-8/long fixtures; no-title/empty results; stable
  normalized in-memory track key; redacted description.
- `Tests/BmapSessionTests/NowPlayingSessionTests.swift`: VirtualHeadphone `5.6`
  START quiet-window collection, generation tag and read-only wire policy; Runtime
  empty vs silence timeout vs unsupported capability; scripted hostile payloads;
  cancellation/disconnect/shutdown/timeout recovery guards; session stays ready.
- `Tests/QuietControlTests/SmartEQMappingTests.swift`: priority/declaration
  precedence, disabled skip, app/genre/title/artist normalization and
  case/diacritic matching, built-in/custom preset resolution by id/name, missing
  preset unavailable behavior, no-match/template rules, validation, InMemory and
  File store round-trip/corrupt/partial recovery/default path.
- `Tests/QuietControlTests/SmartEQAppModelTests.swift`: off by default/no reads/
  writes; enable + debounce mapped confirmed apply (FakeSession + real
  `HeadphoneSession`/`VirtualHeadphone` end-to-end); fallback/no-match/disable
  restore; unavailable/timeout typed status; duplicate same track no re-apply;
  manual EQ pause + next track resume; unconfirmed EQ failure/error/retry/no loop;
  unsupported/not-ready skip; debounce supersede/panel-close cancellation; rules
  EQ precedence/resume; settings/mappings/fallback persistence/validation/store
  rollback; privacy logs/file no raw metadata.
- `Tests/QuietControlTests/SmartEQPresentationTests.swift`: phases/copy/
  identifiers, track truncation vs full accessibility, matched preset/reason,
  no-match/fallback/custom fallback, error mapping/retry, mappings rows/editor
  controls, localized catalog keys.
- `Tests/QuietControlTests/QuietControlSourceGuardTests.swift`: no network/
  MediaRemote/AppleScript tokens in package code and Smart EQ files.
