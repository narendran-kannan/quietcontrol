# ADR 0001: Base stack, code reuse, and licensing

- Status: Accepted (provisional until QC-02 hardware probe confirms BLE path)
- Date: 2026-12-16
- Deciders: QuietControl maintainers

## Context

We want a clean-room, MIT-licensed native macOS app that covers ANCBuddy's local
features and adds context rules, private Smart EQ, and native automation. Several
MIT-licensed projects already implement BMAP and related macOS plumbing:

- `NightMachinery/bosectl` — Swift, MIT: pure BMAP core, packet codec, LE
  segmentation/session, hosts, modes, EQ, RFCOMM + BLE.
- `egno/cans` — Swift, MIT: full native menu-bar UI, modes, custom modes, EQ
  presets, call mode, scripting, tests, bundle scripts. RFCOMM only.
- `sdevgill/bose-switcher` — Swift, MIT: host switching, routing fallback,
  CoreAudio output matching, shortcuts.
- `aaronsb/bosectl`, `NerdySouth/bozo`, `JimmyCalhoun/ANChor`, etc. — protocol
  references and prior art.

ANCBuddy itself is closed-source and proprietary. Its binary was studied for
interoperability only; no ANCBuddy code, assets, copy, backend endpoints, or
licence logic may enter this repository.

## Decision

1. **Build a new SwiftPM-based project** with these modules:
   `BmapCore` (pure protocol), `BmapBLE` (CoreBluetooth), `MacAudio`
   (CoreAudio), `QuietControl` (app + CLI driver), and test targets.
2. **Use `NightMachinery/bosectl` as the primary protocol and BLE reference.**
   Where code is copied or closely adapted, record the source file, upstream
   commit, and MIT notice in `THIRD_PARTY_NOTICES.md` and preserve copyright
   headers. Licensing is compatible (MIT in, MIT out).
3. **Use `egno/cans` as the primary UI/feature reference** (call detection,
   presets, scripting) and `sdevgill/bose-switcher` for routing/CoreAudio
   specifics. Reuse only under the same attribution rules.
4. **Keep `BmapCore` dependency-free.** No CoreBluetooth/IOBluetooth imports in
   pure protocol code, so it stays portable and unit-testable.
5. **No proprietary dependencies or services.** No ANCBuddy relay, Supabase,
   Lemon Squeezy, MediaRemote-via-Perl helper, or Bose cloud authentication.
6. **Ship under MIT.** App name "QuietControl" is a working name; do not use
   ANCBuddy or Bose branding in the icon or product name.

## Consequences

- We can get a working hardware probe quickly while keeping a clean module
  boundary for future transport work.
- Any direct code reuse requires deliberate attribution work in the PR that
  introduces it (PR checklist item).
- Protocol docs from other projects must be rewritten/summarized with source
  links, not copied verbatim.
- Revisit this ADR if QC-02 shows that the chosen BLE approach needs a
  materially different transport or if licensing of any candidate code is
  unclear.
