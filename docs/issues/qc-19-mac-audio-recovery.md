---
id: QC-19
title: "[M5] Mac audio output monitor and recovery flow"
labels: ["type:feature", "area:mac-audio", "area:ui", "priority:p1"]
milestone: "M5 - Audio Sources & Mac Audio (v0.3)"
depends_on: ["QC-17"]
---
## Goal

Help the Mac's audio output follow the headphones: show whether a Bose output device exists and
whether it is the current default, let the user switch to it, and recover clearly when macOS hasn't
exposed it yet after a source switch.

## Context

- Headphone source switching (BMAP) and macOS audio routing are separate layers. After switching
  the active source to this Mac, macOS may keep using other speakers or may not have created the
  Bose output device yet. ANCBuddy shows "Bose audio found. Switching macOS output" vs "Bose controls
  are connected, but its Mac audio output did not appear." and offers Bluetooth Settings recovery.
- `sdevgill/bose-switcher` derives the CoreAudio output UID from the Bluetooth address:
  `<ADDR-WITH-HYPHENS-UPPERCASED>:output` and checks `kAudioHardwarePropertyDeviceForUID`/alive.
  It also falls back to matching output device names (e.g., containing "Bose"/"QuietComfort"/"QC
  Ultra" — be careful; users can rename devices). `egno/cans` has similar AudioOutput helpers.
- Use CoreAudio HAL: enumerate devices (`kAudioHardwarePropertyDevices`), filter output-capable
  (`kAudioDevicePropertyStreamConfiguration` / output channels > 0), read name
  (`kAudioObjectPropertyName`) and UID (`kAudioDevicePropertyDeviceUID`), get/set default output
  (`kAudioHardwarePropertyDefaultOutputDevice` / `kAudioHardwarePropertyDefaultSystemOutputDevice`
  as appropriate; setting via `AudioHardwareSetProperty` or `AudioObjectSetPropertyData`).
- No microphone recording/audio capture, no special permissions for default output switching.
- UID address matching requires knowing this Mac's Bluetooth address: from `4.9` on headphones
  (local host address) once connected, and cached for this launch. If unavailable, fall back to
  name match and show which device was matched; don't switch the wrong output silently.
- Recovery flow: user clicks "Use this Mac" (or after source switch to this Mac) → start short
  polling window (e.g. 5–10 s) for a matching Bose output; if found switch default output and show
  success (`Mac audio: <name>`); if not found show missing state with "Open Bluetooth Settings" and
  a retry/refresh option. Never claim Mac audio is active just because headphones are connected.

## Scope

- [ ] `MacAudio` module:
  - `AudioOutputDevice` model (id, name, uid, isOutput, isBoseCandidate, isDefault);
  - `MacAudioMonitor` enumerate outputs, publish changes (CoreAudio property listener or polling on
    panel open + after source operation; keep simple, main-actor safe);
  - `defaultOutput()`, `setDefaultOutput(_ id)`;
  - Bose candidate matching: exact UID pattern from Bluetooth address (preferred; needs address
    formatting helper tested), plus conservative name heuristics; mark confidence; never switch to a
    non-Bose device automatically;
  - top-level "Use this Mac" operation with short wait-for-device polling, cancellable.
- [ ] UI row(s) in Audio Sources/panel: "Mac audio" with current default output name; when Bose
      output exists → "Use this Mac" button (or "Using this Mac" state); when missing → "Mac audio
      unavailable" + "Open Bluetooth Settings" + Retry; show informational note when source is not
      this Mac; update after source switch.
- [ ] Abstract `AudioDeviceProviding` protocol for tests/fakes; tests for matching (UID known/unknown,
      renamed speakers, built-in speakers not matched, Atom alias naming quirk if seen), default
      switching command construction with fake provider, wait/poll timeout, no auto-switch without
      user action/integration hook.
- [ ] Integration with {{QC-17}}: after successful switch to this Mac, trigger the recovery check
      (user-facing prompt or automatic default switch if user enabled "Use Bose output when
      available" preference — default: show/offer, or auto-switch with clear feedback; decide and
      document). ANCBuddy auto-switches when Bose audio found after recovery; match that behaviour
      only when the source was explicitly switched to this Mac.
- [ ] Hardware verify on a Mac with Classic audio: confirm UID/name patterns, default switching,
      and behavior when audio profile is missing.

## Acceptance criteria

- [ ] Correctly lists output devices and identifies Bose output via UID and fallback heuristic with
      tests; never switches to a non-Bose output automatically.
- [ ] Switching default output works on real macOS; UI reflects actual default output after change.
- [ ] Missing-output recovery shows guidance and opens Bluetooth Settings; no false "connected
      audio" claims.
- [ ] Module has no Bluetooth protocol dependency; only address string input / provider.

## Out of scope

Audio playback, volume control, EQ DSP, creating/repairing Bluetooth audio profiles, per-app audio
routing, microphone rules ({{QC-21}} uses separate mic detection).
