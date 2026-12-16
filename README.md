# QuietControl

An unofficial, open-source, native macOS menu-bar controller for Bose QuietComfort Ultra headphones and earbuds.

> Status: **planning / private**. Nothing here is released yet.

QuietControl is an independent project. It is not affiliated with, endorsed by, or sponsored by Bose Corporation. Bose, QuietComfort, QC Ultra, and related marks are trademarks of Bose Corporation, used here only to describe compatible hardware.

## Why another Bose Mac app?

- **BLE-first, with Classic fallback planned.** Talks BMAP over the `FEBE` GATT service so it can coexist with the Bose phone app and inspect state without waking the Mac audio link.
- **Context rules.** Automatically switch to Aware for meetings, Quiet + EQ for music, and restore your previous mode afterwards.
- **Private Smart EQ.** Optional track-aware EQ driven by local mappings and the headphones' own now-playing metadata, with no cloud relay.
- **Native macOS automation.** Shortcuts / App Intents, URL scheme, CLI, hotkeys, and a widget.
- **No licence, account, telemetry, or trial.** MIT licensed.

## Planned scope

| Release | Theme | Highlights |
|---|---|---|
| v0.1 | Modes MVP | BLE connection, battery, Quiet / Aware / Immersion, reconnect, launch at login |
| v0.2 | Sound | Immersive Audio Still / Motion, 3-band EQ with presets |
| v0.3 | Sources | Active / connected / remembered audio sources, switching, pairing, Mac audio recovery |
| v0.4 / v1.0 | Automation | Context rules, Shortcuts actions, hotkeys, widget, local Smart EQ, optional RFCOMM fallback |

## Documentation

- [Analysis and reverse-engineering notes](docs/ANALYSIS_AND_PLAN.md) — what ANCBuddy does, how BMAP works, competitive landscape, risks.
- [Implementation plan](docs/IMPLEMENTATION_PLAN.md) — architecture, ordered backlog, release gates, definition of done.
- [Issue map](docs/ISSUE_MAP.md) — local backlog IDs (QC-01…QC-26) mapped to GitHub issue numbers, milestones, and dependencies.
- [ADR 0001: base stack and licensing](docs/adr/0001-base-stack-and-licensing.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)

The task backlog lives in GitHub Issues and Milestones (M0–M7). Each issue is also mirrored in `docs/issues/` so the plan is readable offline. The backlog can be re-synced idempotently with `python3 scripts/create_issues.py --repo narendran-kannan/quietcontrol`.

## Build

Not yet scaffolded. Target: Swift 6, macOS 14+, SwiftPM package with a `scripts/bundle.sh` app-bundle build. See issue QC-01 in the implementation plan.

## Licence

MIT — see [LICENSE](LICENSE).
