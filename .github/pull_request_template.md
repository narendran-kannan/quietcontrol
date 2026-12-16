## Linked issue

<!-- Use "Closes #<n>" so the issue closes when this PR merges. -->
Closes #

Local ID (if any): QC-

## Summary

<!-- What changed and why. Keep it scoped to the linked issue. -->

## Tests run

- [ ] `swift build`
- [ ] `swift test`
- [ ] `./scripts/bundle.sh --no-sign`
- [ ] `plutil -lint build/QuietControl.app/Contents/Info.plist`
- [ ] `codesign --verify --deep --strict build/QuietControl.app` (signed builds)
- [ ] `./scripts/lint-no-proprietary.sh`
- [ ] `bash -n` on changed shell scripts
- [ ] Other (describe):

## Hardware tested

State the model(s), firmware and result, or write "none" when the change is
build/CI/docs-only. Hardware-dependent issues must list what remains unverified.

| Model | Firmware | macOS | Result |
|---|---|---|---|
| none | — | — | not hardware-tested |

## Provenance and licence checklist

- [ ] No ANCBuddy code, assets, copy, endpoints, keys or licence logic introduced.
- [ ] No Bose branding/assets beyond descriptive compatibility mentions.
- [ ] Any copied or closely adapted third-party code is MIT-compatible, attributed in
      `THIRD_PARTY_NOTICES.md` with upstream file/commit and copyright header preserved.
- [ ] No new third-party dependency added without an issue/ADR justifying it.
- [ ] Docs updated when behaviour, protocol knowledge or user-visible copy changed.

## No-proprietary-material confirmation

- [ ] `./scripts/lint-no-proprietary.sh` passes and this PR contains no proprietary
      or licence/trial material outside the documented analysis in `docs/`.
