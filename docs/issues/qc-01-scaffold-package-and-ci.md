---
id: QC-01
title: "[M0] Scaffold Swift package, app bundle script, and CI"
labels: ["type:task", "area:infra", "area:core", "priority:p0"]
milestone: "M0 - Foundations"
depends_on: []
---
## Goal

Create the buildable skeleton of QuietControl so every later issue starts from a green baseline:
a SwiftPM package with the planned modules, a minimal menu-bar app, an app bundle script, and CI.

## Context

- Read `docs/IMPLEMENTATION_PLAN.md` §2 and `docs/adr/0001-base-stack-and-licensing.md` first.
- Target: Swift 6, macOS 14+, no third-party dependencies yet (add only when an issue needs one).
- Bundle identifier: `io.github.narendran-kannan.quietcontrol`; URL scheme `quietcontrol`.

## Scope

- [ ] `Package.swift` with targets:
  - libraries `BmapCore` (Foundation only), `BmapBLE` (CoreBluetooth), `MacAudio` (CoreAudio),
  - executable `QuietControl` (the menu-bar app / CLI driver),
  - executable `quietcontrol-probe` (placeholder until {{QC-02}}),
  - test targets `BmapCoreTests`, `BmapBLETests`, `MacAudioTests`, `QuietControlTests`.
- [ ] Minimal `QuietControlApp` using `MenuBarExtra` (label: headphones SF Symbol, no Dock icon)
  with an empty popover stub ("QuietControl — setup pending"). No Bluetooth calls yet, so no TCC
  prompt appears on launch.
- [ ] `scripts/bundle.sh`: builds the release binary, assembles `build/QuietControl.app`, writes
  `Info.plist` (`LSUIElement=true`, `LSMinimumSystemVersion=14.0`, Bluetooth usage strings, URL
  scheme, bundle id/version), signs ad-hoc unless a `DEVELOPMENT_TEAM` / identity is provided.
- [ ] `.github/workflows/ci.yml`: on push/PR, macOS runner: `swift test`, `swift build -c release`,
  `./scripts/bundle.sh --no-sign`, `plutil -lint` on generated plist, `codesign --verify` on bundle.
- [ ] `.github/ISSUE_TEMPLATE` already exists; add `.github/pull_request_template.md` with issue
  link, tests, hardware-tested matrix, provenance check.
- [ ] `scripts/lint-no-proprietary.sh` or equivalent check that fails if forbidden strings
  (`ancbuddy`, `lemonsqueezy`, `supabase`, relay URL fragments) are added to source, with an
  allowlist for docs under `docs/` that legitimately discuss them.

## Acceptance criteria

- [ ] `swift build && swift test` succeeds from a clean checkout with only Xcode Command Line Tools.
- [ ] `./scripts/bundle.sh --no-sign` produces a launchable `QuietControl.app`; menu-bar item appears,
      no Dock icon, no window at launch, and no Bluetooth permission prompt.
- [ ] CI workflow passes on GitHub Actions for the initial commit.
- [ ] `BmapCore` has no CoreBluetooth / IOBluetooth import (enforced by a test or CI grep).
- [ ] README build instructions work as written.

## Out of scope

Hardware access, real protocol code, UI beyond the stub, signing credentials, Homebrew/Sparkle.

## Verification

```sh
swift build
swift test
./scripts/bundle.sh --no-sign
open build/QuietControl.app
```
