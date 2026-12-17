# QuietControl cookbook

Practical recipes using only the automation surfaces that exist today. All of
these are local; QuietControl makes no network requests. External tools
(Raycast, Alfred, Stream Deck, Shortcuts) are optional and not bundled.

## Available surfaces (verified from code)

### Deep links (`quietcontrol://`)

| URL | Effect |
|---|---|
| `quietcontrol://mode/quiet` | Confirmed switch to Quiet |
| `quietcontrol://mode/aware` | Confirmed switch to Aware |
| `quietcontrol://mode/immersion` | Confirmed switch to Immersion |
| `quietcontrol://mode/<mode>?announce=1` | Same, with voice announcement requested (`announce=0` default; invalid/conflicting values reject) |
| `quietcontrol://status` | Open/focus the panel and refresh status |
| `quietcontrol://cycle` | Quiet → Aware → Immersion → Quiet from the confirmed mode; refuses unknown/modified `0xFF` |

`quietcontrol://eq/...`, `quietcontrol://immersive/...`, and
`quietcontrol://rule/...` are recognized namespaces but **unsupported** and
rejected (CLI/parser logs/ignores them). URLs work whether the app is running or
launched by the URL. UI shows pending/confirmed/failed; the link itself has no
return channel.

```sh
open "quietcontrol://mode/aware"
open "quietcontrol://mode/immersion?announce=1"
open "quietcontrol://cycle"
open "quietcontrol://status"
```

### CLI (`quietcontrol`)

The CLI lives at `build/QuietControl.app/Contents/Helpers/quietcontrol` (or
run it from `.build/debug/quietcontrol`). It validates input and forwards
accepted URLs through `/usr/bin/open -g` (keeps Terminal focus).

```sh
quietcontrol mode quiet|aware|immersion [--announce]
quietcontrol show
quietcontrol url "quietcontrol://cycle"
quietcontrol --help
quietcontrol --version
```

- `mode`, `show`, and `url` accept only the recognized `mode`/`status`/`cycle`
  URLs; invalid/unsupported input prints an error to stderr and exits 2 without
  opening anything.
- There is no IPC/return channel: `show`/`status` opens and refreshes the panel
  but does not print battery or mode to the shell. To read state from a
  terminal, open the panel (or use App Intents/Shortcuts with an Xcode build as
  below).
- Symlink example (optional):
  `ln -s "$PWD/build/QuietControl.app/Contents/Helpers/quietcontrol" /usr/local/bin/quietcontrol`

### App Intents / App Shortcuts (macOS 14+)

Defined in `Sources/QuietControl/AppIntents.swift`; all delegate to
`AutomationController` and the normal confirmed `AppModel` flows.

| Intent | Parameter | Short title |
|---|---|---|
| `SetListeningModeIntent` | `mode`: Quiet / Aware / Immersion | Set Listening Mode |
| `CycleListeningModeIntent` | — | Cycle Listening Mode |
| `SetImmersiveIntent` | `setting`: Still / Motion (only while Immersion is confirmed active and writes are enabled/supported) | Set Immersive Audio |
| `SetEQPresetIntent` | `preset`: built-in name/id (Flat, Bass+, Vocal, Podcast, Bright) or custom preset name/UUID | Set EQ Preset |
| `GetBatteryIntent` | — | Get Headphone Battery |
| `GetCurrentModeIntent` | — | Get Current Listening Mode |
| `EnableRuleIntent` | `rule`: rule name or UUID | Enable Rule |
| `DisableRuleIntent` | `rule`: rule name or UUID | Disable Rule |
| `RunRuleIntent` | `rule`: saved, enabled valid rule name or UUID (runs actions now; no restore baseline) | Run Rule |
| `ShowPanelIntent` | — | Show QuietControl Panel |

`QuietControlShortcuts` declares phrases such as "Set QuietControl to …",
"Cycle QuietControl listening mode", "Set QuietControl Immersive Audio to …",
"Set QuietControl EQ preset to …", "Check QuietControl battery", "Get
QuietControl listening mode", "Enable/Disable/Run a QuietControl rule", and
"Open QuietControl".

**Important limitation (#22):** CLT-only builds compile/test the intent types
and controller, but `appintentsmetadataprocessor` is not part of the Command
Line Tools, so no `Metadata.appintents` is embedded and Shortcuts action
discovery is **not verified**. See [`APP_INTENTS.md`](APP_INTENTS.md) for the
full-Xcode build steps and verification checklist. Until that build/smoke is
done, use URLs/CLI in Shortcuts:

- **Shortcuts "Open URLs"** action: `quietcontrol://mode/aware`,
  `quietcontrol://cycle`, `quietcontrol://status`.
- **Shortcuts "Run Shell Script"** action (optional):
  ```sh
  /usr/bin/open -g "quietcontrol://mode/aware"
  ```
  or call the bundled CLI path. Scripts return no headphone state; use the
  panel to read state until App Intents metadata is embedded and verified.

### Global hotkeys

Settings sheet via footer **Hotkeys** (`hotkeys.json`). Disabled by default;
defaults `⌥⌘1` Quiet, `⌥⌘2` Aware, `⌥⌘3` Immersion, `⌥⌘0` Cycle. Enable the
toggle to register; record/clear/reset works per action; conflicts and OS
registration failures are shown inline; disabling or quitting unregisters.
Triggers use the same confirmed path. Live Gen 1 smoke confirmed global
hotkey switching; conflicting-shortcut UI remains available for manual
verification.

### Widget

The `QuietControlWidget` extension (small/medium, not-connected state, no
widget buttons) deep-links to `quietcontrol://status` and reads the local
`widget-snapshot.json`. Live widget-gallery/timeline verification is pending
#22 (Xcode/signed/GUI smoke); see [`APP_INTENTS.md`](APP_INTENTS.md).

## Raycast / Alfred / Stream Deck recipes

No bundled integrations exist; use each tool's generic URL/script runner.

- **Raycast**: create a Quicklink or Script Command that opens
  `quietcontrol://mode/aware`, `quietcontrol://cycle`, or
  `quietcontrol://status`; for a script action use
  `/usr/bin/open -g "quietcontrol://cycle"`.
- **Alfred**: add a Workflow → **Open URL** action (or Run Script with
  `/usr/bin/open -g "quietcontrol://mode/immersion"`) for each mode/cycle/status.
- **Stream Deck**: add **System → Open** with a `quietcontrol://...` URL, or a
  shell command running `/usr/bin/open -g "quietcontrol://mode/quiet"`. Give
  separate buttons for Quiet/Aware/Immersion/Cycle/Show Panel.

Remember URL actions are fire-and-forget: they cannot display current state
back in the external tool. Use hotkeys or the panel for quick manual checks, or
Shortcuts App Intents once the #22 Xcode metadata/smoke is complete.

## Rules recipes

Rules live in the footer **Rules** sheet and persist to
`Application Support/QuietControl/rules.json`. Rules are event-driven and local,
use only confirmed `AppModel` paths, and are tried in priority order (lower
number wins). A rule matches when enabled and **any** trigger matches; manual
panel/URL/CLI changes override rule-owned fields until the context ends. See
[`RULES.md`](RULES.md) for full semantics.

Available triggers: `microphoneInUse` (CoreAudio running-state with 1.5 s start
/ 3 s end debounce; no recording/permission), `frontmostApp` (bundle ID/name),
`headphonesConnected`, `boseAudioOutput` (matched Bose default output), and
`focus` (**gated off/unsupported by default**). Actions: listening mode
Quiet/Aware/Immersion, optional Immersive Still/Motion only with Immersion, and
built-in (`flat`, `bassPlus`, `vocal`, `podcast`, `bright`) or custom EQ preset.
`restoreOnEnd` restores fields the rule changed to the last confirmed values.

Built-in templates (editable):

- **Meeting → Aware**: `microphoneInUse` → Aware, restore on end. Great for
  calls/meetings when any app holds a CoreAudio input; quick mic probes under
  1.5 s are ignored.
- **Music → Quiet + Bass+**: frontmost app `com.apple.Music` / `com.spotify.client`
  (or names Music/Spotify) → Quiet + `bassPlus`, restore on end. Note this
  triggers on the app being frontmost, not on playback state.
- **Podcasts → Quiet + Vocal**: frontmost Podcasts/Overcast/VLC → Quiet +
  `vocal`, restore on end.
- **On connect → Quiet**: `headphonesConnected` → Quiet, `restoreOnEnd: false`
  (persistent on connect).

Custom examples:

- **Focus app to Aware**: add a frontmost-app trigger with your chat/meeting app
  from the running-app picker or its bundle ID → Aware, restore on end.
- **Music app with EQ**: use the built-in Music template or add a custom
  mapping to `Bright`/`Vocal`.
- **Bose output route**: trigger `boseAudioOutput` → your preferred mode/EQ
  (uses the existing MacAudio snapshot; while the panel is closed MacAudio
  observation stops, so route changes update on the next refresh/panel open).
  This depends on macOS exposing/matching a Bose output (see hardware notes for
  the renamed-output false negative).
- **Rule priority/preemption**: put a meeting rule above a music rule; when both
  contexts match, the lower-priority-number rule wins, non-targeted fields from
  the preempted rule restore while preempted, and the next rule re-applies when
  the meeting ends.
- **Safe testing**: use the Rules sheet **Test** button (dry-run logs match/plan
  with no headphone writes). Delete temporary test rules (or clear
  `rules.json`) and restore Quiet/Flat afterward.

Rules cannot run shell scripts, switch audio sources, use network, or add
Focus automations in this release.

## Local Smart EQ recipes

Smart EQ is **off by default**, local, deterministic, and driven by the
headphones' own BMAP `5.6` now-playing metadata (availability varies by
firmware/source; Gen 1 `1.6.7+g6ebabd2` currently reports unavailable). See
[`SMART_EQ.md`](SMART_EQ.md).

1. Open **Sound → Smart EQ**, enable the toggle, and choose a fallback preset
   (default Flat). Enabling alone does not write EQ until a track is read and a
   mapping/fallback is selected; current track data stays in memory and is not
   logged or saved.
2. Open **Edit Mappings → Add Mapping**:
   - Match by **Genre** keyword `jazz` → built-in `Vocal` (or a custom preset).
   - Match by **Title** keyword `acoustic` → `Flat`, or a custom preset UUID/name.
   - Match by **Artist** keyword `podcast` → `Podcast`/`Vocal`.
   - Match by **App** bundle ID is stored/evaluated but dormant in v1 because
     BMAP `5.6` does not expose which Mac app is playing (no MediaRemote/Apple
     Events provider).
   - Keywords are normalized (case/diacritics/width/whitespace folded); the
     first enabled matching priority wins (lower number first; declaration then
     UUID tie-break). Use Up/Down to reorder and enable/disable rows.
   - **Add Suggested Rules** adds editable example mappings only when clicked;
     nothing is auto-added.
3. On track change Smart EQ debounces (1.5 s default), applies the matched
   preset (or fallback when no match) through the verified `1.7` EQ path with
   read-back/sibling validation, and skips writes when the confirmed profile
   already matches. Manual EQ changes pause Smart EQ until the next distinct
   track; an active rules-engine EQ ownership pauses Smart EQ (`Paused by a
   rule`); disabling restores the configured fallback when ready and no rule
   owns EQ.
4. Settings/mappings persist only to `smart-eq.json` (enabled, fallback,
   user-authored mapping keywords/labels/presets — **no track metadata**).
   Corrupt/partial files recover with an in-app notice.

## Quick verification/cleanup recipes

```sh
# Verify bundle state
plutil -lint build/QuietControl.app/Contents/Info.plist
codesign --verify --deep --strict --verbose=2 build/QuietControl.app

# Local state files (remove temporary test rules/mappings/hotkeys/settings)
ls -la "$HOME/Library/Application Support/QuietControl/"

# Recent QuietControl logs (sanitize before sharing)
log show --last 10m --info --debug --style compact \
  --predicate 'subsystem == "io.github.narendran-kannan.quietcontrol"'

# Read-only protocol probe (no writes)
./.build/debug/quietcontrol-probe --timeout 15 --trace
```

After testing, restore **Quiet** and **Flat** EQ, turn fallback off, remove
temporary JSON state, and quit.
