---
id: QC-26
title: "[M7] v1.0 release: packaging, Homebrew, signing/notarization, optional Sparkle"
labels: ["type:task", "area:infra", "area:docs", "priority:p2"]
milestone: "M7 - Docs, Hardening & v1.0"
depends_on: ["QC-21", "QC-22", "QC-23", "QC-24", "QC-25"]
---
## Goal

Ship QuietControl 1.0 as a trustworthy public release: reproducible universal build, polished
packaging, install options, and (if credentials allow) Developer ID signing/notarization with
optional self-owned Sparkle updates. No ANCBuddy/Lemon Squeezy/Supabase dependencies.

## Context

- Distribution options:
  - **Minimum (no paid account):** GitHub Releases with universal ad-hoc/self-signed `.dmg`/`.zip`,
    clear Gatekeeper "Open Anyway" instructions, Homebrew Cask (may need notarized or works with
    `--no-quarantine` caveats; document accurately), docs site link.
  - **Preferred (if Apple Developer ID available):** Developer ID Application signing, hardened
    runtime, notarization + stapling, universal DMG, Sparkle 2 with our own EdDSA keypair and
    appcast (feed URL under our control / GitHub Pages), Homebrew Cask without friction.
- Do not reuse ANCBuddy's Sparkle key, appcast, bundle id, or website. New bundle id stays
  `io.github.narendran-kannan.quietcontrol`.
- Release matrix: at least two supported models hardware-verified; all `hardware-needed` issues
  either closed with results or documented as untested in release notes.
- Versioning: SemVer, `CHANGELOG.md` Keep a Changelog style, git tags `vX.Y.Z`, GitHub Release
  notes with checksums and hardware notes.
- CI release workflow: run tests, build universal app, bundle, sign/notarize if secrets present,
  create DMG/ZIP, checksums, attach to release (manual approval gate recommended). Never print
  secrets; use GitHub encrypted secrets.

## Scope

- [ ] Finalize `scripts/bundle.sh` for universal build (`--arch universal`/lipo), deterministic
      contents, version/build from tag/env, Info.plist completeness (usage strings, URL scheme,
      App Intents/widget metadata if applicable, copyright, non-affiliation note), entitlements
      minimal (Bluetooth, Apple Events only if Smart EQ provider uses it, automation if needed).
- [ ] Optional Xcode project or SwiftPM resources needed for App Intents/widgets/bundle structure
      (coordinate with {{QC-22}}); `xcodebuild archive`/export path if signing.
- [ ] DMG creation (nice background, Applications symlink), notarization (`notarytool submit
      --wait`, `stapler staple`, `spctl -a -vv` verify), Gatekeeper test on clean user account/Mac.
- [ ] `CHANGELOG.md`, `docs/RELEASING.md` checklist (version bump, tests, hardware matrix, build,
      sign, notarize, tag, release, Homebrew PR, appcast update), `docs/VERIFYING_RELEASES.md`
      (checksums, codesign/notarization verification, reproducibility notes).
- [ ] GitHub Actions release workflow with secrets optional (works unsigned/skipped signing path
      when secrets absent) and checksums artifact.
- [ ] Sparkle (optional, only if developer account + feed hosting): Sparkle 2 via SwiftPM, EdDSA
      key generation stored in maintainer's keychain + CI secret, `SUFeedURL`/`SUPublicEDKey` in
      Info.plist, appcast.xml, update check menu item + background check respect user setting;
      test update from prior build. If not available, omit Sparkle and rely on GitHub releases/
      Homebrew (record decision in ADR).
- [ ] Homebrew Cask tap/repo (e.g. `homebrew-quietcontrol` or homebrew/cask submission) with
      `brew install --cask quietcontrol`, uninstall/zap stanzas (prefs paths), version livecheck.
- [ ] README installation/upgrade/uninstall + troubleshooting (Bluetooth permission resets after
      rebuild, Gatekeeper, quit Bose app for Classic fallback, etc.).
- [ ] Pre-release audit: full test suite, CI green, hardware matrix, privacy/no-network grep,
      licence/provenance audit, no forbidden proprietary strings/assets, issue labels/milestones
      closed.
- [ ] Tag `v1.0.0`, publish GitHub Release with DMG/ZIP/SHA256SUMS, update docs links.

## Acceptance criteria

- [ ] A clean Mac can install from published artifact using README/Homebrew instructions and run
      the full v1.0 feature set.
- [ ] Artifacts are universal (arm64 + x86_64), checksummed; if signing enabled, `codesign --verify
      --deep --strict`, `spctl -a -vv`, and stapler validation all pass on a clean machine.
- [ ] No secrets/keys/endpoints committed; CI does not expose tokens; signing steps skip/fail
      clearly when secrets are absent.
- [ ] Release notes list hardware verified models/firmware and known limitations.
- [ ] All v1.0 milestone issues closed or explicitly deferred with follow-up issues.

## Out of scope

Mac App Store distribution (sandbox constraints and Bose permissions), paid licensing, Windows/
Linux builds, auto-update infrastructure beyond Sparkle optional path, marketing website (may be a
separate repo issue later).
