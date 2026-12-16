---
id: QC-23
title: "[M6] Local Smart EQ from BMAP now-playing metadata"
labels: ["type:feature", "area:rules", "area:core", "priority:p2"]
milestone: "M6 - Automation & Differentiators (v0.4)"
depends_on: ["QC-15"]
---
## Goal

Offer an optional, fully local track-aware EQ that picks a 3-band preset from what is playing —
ANCBuddy's AI Auto-EQ idea, but private, offline, deterministic for v1, and built on the headphones'
own BMAP now-playing data instead of a cloud relay/private MediaRemote hack.

## Context

- ANCBuddy sends artist/title/album to its Supabase relay and uses a MediaRemote-in-system-Perl
  helper to read track info; results cached by hashed track key. We will not copy or call that.
- BMAP AudioManagement `5.6`: `START` enumerates now-playing records as STATUS packets (one per
  attribute). `egno/cans` `Readouts.swift` decodes: title id 0, trackNumber 3, totalTracks 4,
  genre 6 (artist/album ids 1/2 probable but not hardware-verified in that code; test if possible).
  With no track, device may send no records or Runtime error.
- Public BMAP note: AVRCP metadata comes from the active source via the headphones, so no Mac
  microphone/MediaRemote permission is needed. Metadata availability depends on source/app
  (Bluetooth AVRCP support). Document that limitation.
- Smart EQ v1 (no generative AI): deterministic local mappings:
  - explicit user rules: app bundle id or genre/title/artist keyword → EQ preset;
  - defaults: genre/classical/jazz/etc. heuristics or simple app-based defaults only when user
    enables; no hidden magic. Could be "EQ Profiles" / "Auto EQ" naming.
  - optional later BYO API key/on-device model behind separate ADR; not in this issue.
- Behaviour: off by default. When enabled, on track change (debounced) determine preset via local
  rules; apply via EQ controller confirmed writes; show current track + selected preset in panel
  (truncate, no persistence of raw titles by default; keep only in-memory last track for UI/debug).
  When disabled or on a non-matching track: restore selected standard/flat preset (configurable
  fallback) via confirmed writes. Manual EQ change pauses auto until next track? Define: manual
  change takes effect, auto re-applies on next track; document.
- If metadata unavailable: do nothing, show "Now playing unavailable" if section opened, don't
  error-loop or poll aggressively; refresh on panel open/track-change events if pushed.

## Scope

- [ ] `NowPlayingReader` using BMAP 5.6 enumeration (status stream with quiet window) decoding
      title/genre/track/total and best-effort artist/album; cache per active session; cancelled on
      track change/panel close; unit tests with fixture records and empty/error responses.
- [ ] Optional supplemental metadata provider for local music apps (AppleScript/ScriptingBridge for
      Music/Spotify) only if user enables "Allow Apple Events" or similar; not required for v1 if
      BMAP metadata works. No MediaRemote private framework, no Perl host, no network.
- [ ] Local mapping engine: `SmartEQMapping` rules (matched by app bundle id if available, genre
      keyword, title/artist keyword) + ordered match → preset name (built-in or custom from
      {{QC-15}}); UI to add/edit/enable mappings; default mapping template optional; deterministic
      tests for priority/match.
- [ ] `SmartEQController`: enable toggle; on track change -> debounce -> evaluate mapping -> apply
      EQ via confirmed controller; handle no-match fallback preset; restore standard/flat on
      disable; per-track dedupe cache in memory; error handling (unconfirmed EQ write shown but no
      crash); manual override semantics; shows state/phase in panel (echoing ANCBuddy's "Reading
      current track"/"Choosing sound profile"/"Tuned for current track" states but with own copy).
- [ ] UI "Sound" section: Manual EQ and Smart EQ (toggle, matched preset, current track, reason/
      rule names, "no match", unavailable). Keep compact; no raw network or account UI.
- [ ] Tests: mapping precedence, genre keyword matching, fallback on no match, disable restores
      standard, unavailable metadata no-op, duplicate track no re-apply, manual override then next
      track re-applies, never writes out-of-range values, cancellation.
- [ ] Documentation: `docs/SMART_EQ.md` privacy statement (metadata stays local, no titles stored or
      transmitted), limitations (AVRCP support varies by source), mapping examples.

## Acceptance criteria

- [ ] Smart EQ is off by default, requires zero network access, and makes no network calls (CI grep +
      code review).
- [ ] With BMAP now-playing metadata available, changing tracks selects and applies a locally
      mapped preset via verified EQ writes; disabling restores configured fallback.
- [ ] Metadata is not persisted or logged by default; docs clearly state what is read locally.
- [ ] Tests cover mapping, restore, no-match, unavailable, and override semantics.

## Out of scope

Cloud/LLM EQ generation, ANCBuddy relay, MediaRemote private APIs, system-wide DSP/audio capture,
>3-band EQ, lyrics/album art UI.
