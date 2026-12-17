## Linked issue

<!-- Use "Closes #<n>" only when the PR completes the issue; use "Refs #<n>" for partial work. -->
Closes #

Local ID (if any): QC-

## Summary

<!-- What changed and why. Keep it scoped to the linked issue. -->

## Tests run

- [ ] `swift build`
- [ ] `swift test` (Swift Testing; report total/failures if relevant)
- [ ] `swift build -c release`
- [ ] `./scripts/bundle.sh --no-sign`
- [ ] `plutil -lint build/QuietControl.app/Contents/Info.plist`
- [ ] `codesign --verify --deep --strict --verbose=2 build/QuietControl.app`
- [ ] `./scripts/lint-no-proprietary.sh`
- [ ] `./scripts/check-no-network.sh` (no network frameworks/APIs/endpoints in app code)
- [ ] `bash -n` on changed shell scripts
- [ ] Other (describe):

## Hardware tested

State the model(s), product ID/variant, firmware, macOS/arch, transport
(BLE/RFCOMM), and result, or write "none" when the change is build/CI/docs-only.
Hardware-dependent issues must list what remains unverified. Never present
simulator/fixture results as hardware verification.

| Model | Product ID / firmware | macOS / arch | Transport | Result |
|---|---|---|---|---|
| none | — | — | — | not hardware-tested |

- [ ] Hardware matrix checked against `docs/BMAP.md` and `docs/HARDWARE_TESTING.md`; unverified paths remain `hardware-needed`/documented.
- [ ] `docs/hardware-notes.md` updated for any new sanitized live results (or explicitly note none).
- [ ] Limitations from #22/#23 (Shortcuts metadata/Xcode, widget gallery, real AVRCP track metadata) are stated honestly if touched.

## Provenance and licence checklist

- [ ] No ANCBuddy code, assets, copy, endpoints, keys or licence logic introduced.
- [ ] No Bose branding/assets beyond descriptive compatibility mentions.
- [ ] Any copied or closely adapted third-party code is MIT-compatible, attributed in `THIRD_PARTY_NOTICES.md` with upstream file/commit and copyright header preserved.
- [ ] No new third-party dependency added without an issue/ADR justifying it and provenance/privacy review.
- [ ] Docs updated when behaviour, protocol knowledge or user-visible copy changed (including `docs/BMAP.md`, `PRIVACY.md`, `SECURITY.md`, README as applicable).
- [ ] Required docs/templates/source guards still pass (`swift test` includes docs/network guards).

## Privacy, fixtures and no-proprietary confirmation

- [ ] No network access, telemetry, analytics, accounts, cloud AI/relay, or remote endpoints added; local-only policy and no-network guard preserved. Static GitHub/documentation links only opened on user click.
- [ ] Fixtures/captures are sanitized: no real MAC addresses, serial numbers, device names, UUIDs, host names, or track metadata; synthetic addresses use `02:00:00:00:00:0N`; simulated fixtures are labelled simulated, not hardware-verified.
- [ ] Smart EQ/now-playing metadata remains in-memory only (no persistence/logging by default); privacy statements still match code.
- [ ] `./scripts/lint-no-proprietary.sh` passes and this PR contains no proprietary or licence/trial material outside the documented analysis in `docs/`.
