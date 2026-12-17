# Third-party notices

QuietControl is MIT licensed (see [`LICENSE`](LICENSE)).

## Current status

No third-party source code has been copied, vendored, or closely adapted into
this repository. QuietControl has no third-party package dependencies. All
Swift source under `Sources/` and tests under `Tests/` are original
implementations.

QC-24's `BmapRFCOMM` transport, device/channel resolver, write-retry policy,
selection policy, and settings/diagnostics UI are also original: they were
guided by the public protocol/community findings documented in
`docs/issues/qc-24-rfcomm-fallback.md` and `docs/ANALYSIS_AND_PLAN.md` (SDP SPP
`0x1101` lookup/channel-2 fallback, safe first-write retry behavior mapped from
`kIOReturnUnderrun`, busy/refusal behavior), not copied from another project.

If code is reused or closely adapted in the future, record it here with the
upstream project, file, commit, copyright line, and licence text, and preserve
copyright headers.

## Reference projects (concepts only; no code copied)

The following MIT-licensed projects were consulted for protocol facts, design
ideas, and interoperability reference only. Their protocol notes were
rewritten/summarized with source links in
[`docs/ANALYSIS_AND_PLAN.md`](docs/ANALYSIS_AND_PLAN.md); no source files, code,
fixtures, or assets were copied or adapted.

| Project | Licence | How we use it |
|---|---|---|
| [NightMachinery/bosectl](https://github.com/NightMachinery/bosectl) | MIT | Primary BMAP/BLE protocol and ideas reference; no code copied |
| [egno/cans](https://github.com/egno/cans) | MIT | UI/feature and community protocol notes reference (call detection, presets, scripting, now-playing attribute IDs); no code copied |
| [sdevgill/bose-switcher](https://github.com/sdevgill/bose-switcher) | MIT | Host switching, routing fallback, CoreAudio output-matching ideas reference; no code copied |
| [aaronsb/bosectl](https://github.com/aaronsb/bosectl) | MIT | Protocol notes (`NOTES.md`) reference; no code copied |
| [NerdySouth/bozo](https://github.com/NerdySouth/bozo) | MIT | BLE transport/segmentation notes reference; no code copied |
| [JimmyCalhoun/ANChor](https://github.com/JimmyCalhoun/ANChor) | MIT | Minimal menu-bar app reference; no code copied |
| [MadEyez/quietrebellion](https://github.com/MadEyez/quietrebellion) | MIT | Android/Windows feature/protocol coverage reference; no code copied |
| [docentYT/Bose-QuietComfort-Ultra-Protocol](https://github.com/docentYT/Bose-QuietComfort-Ultra-Protocol) | MIT | Early QC Ultra protocol notes reference; no code copied |

## Fixtures and protocol captures

- `Fixtures/ble/*.json` are QuietControl's own sanitized read-only Gen 1
  (`0x4066`, firmware `1.6.7+g6ebabd2`) captures; device names, MAC addresses
  and serial numbers are omitted.
- `Fixtures/core/*.json` are original synthetic payloads derived from the
  public protocol notes summarized in `docs/ANALYSIS_AND_PLAN.md`; they use
  synthetic locally administered addresses (`02:00:00:00:00:0N`) and
  `Synthetic` names. See `Fixtures/core/README.md` and
  [`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md) for provenance and
  sanitization rules.

## Excluded

ANCBuddy (proprietary, © Deniz Aytac) is not a code source. Only publicly
observable behaviour and protocol facts were studied for interoperability in
`docs/ANALYSIS_AND_PLAN.md`; no ANCBuddy code, assets, copy, endpoints, keys, or
licence/trial logic is included. No Bose assets, logos, icons, screenshots, or
proprietary code are included; Bose and QuietComfort are trademarks of Bose
Corporation, used only to describe compatible hardware. QuietControl is not
affiliated with or endorsed by Bose Corporation.

`scripts/lint-no-proprietary.sh` and CI enforce the no-proprietary-material rule
in source/build files.
