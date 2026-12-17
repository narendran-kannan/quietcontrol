# Third-party notices

QuietControl is MIT licensed. No third-party source code has been copied into
this repository yet. When code is reused or closely adapted, record it here
with the upstream project, file, commit, copyright line, and licence text.

No third-party source code has been copied into this repository. QC-24's
`BmapRFCOMM` transport, device/channel resolver, write-retry policy, selection
policy, and settings/diagnostics UI are an original implementation guided by
the public protocol/community findings documented in
`docs/issues/qc-24-rfcomm-fallback.md` and `docs/ANALYSIS_AND_PLAN.md` (SDP SPP
`0x1101` lookup/channel-2 fallback, `kIOReturnUnderrun` safe first-write retry,
busy/refusal behavior). Reference projects consulted conceptually include
[NightMachinery/bosectl](https://github.com/NightMachinery/bosectl),
[egno/cans](https://github.com/egno/cans), and
[sdevgill/bose-switcher](https://github.com/sdevgill/bose-switcher) (all MIT);
no source files, code, or assets were copied or adapted from them.

## Reference projects (no code copied yet)

| Project | Licence | How we use it |
|---|---|---|
| [NightMachinery/bosectl](https://github.com/NightMachinery/bosectl) | MIT | Primary BMAP protocol + BLE reference; candidate for adapted Swift code |
| [egno/cans](https://github.com/egno/cans) | MIT | UI/feature reference (call detector, presets, scripting) |
| [sdevgill/bose-switcher](https://github.com/sdevgill/bose-switcher) | MIT | Host switching, routing fallback, CoreAudio output matching |
| [aaronsb/bosectl](https://github.com/aaronsb/bosectl) | MIT | Protocol notes (`NOTES.md`) |
| [NerdySouth/bozo](https://github.com/NerdySouth/bozo) | MIT | BLE transport/segmentation notes |
| [JimmyCalhoun/ANChor](https://github.com/JimmyCalhoun/ANChor) | MIT | Minimal menu-bar app reference |
| [MadEyez/quietrebellion](https://github.com/MadEyez/quietrebellion) | MIT | Android/Windows feature coverage reference |
| [docentYT/Bose-QuietComfort-Ultra-Protocol](https://github.com/docentYT/Bose-QuietComfort-Ultra-Protocol) | MIT | Early QC Ultra protocol notes |

## Excluded

ANCBuddy (proprietary, © Deniz Aytac) is not a code source. Only publicly
observable behaviour and protocol facts were studied for interoperability.
