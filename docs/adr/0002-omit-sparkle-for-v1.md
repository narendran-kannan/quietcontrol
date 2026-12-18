# ADR 0002: Omit Sparkle auto-updates for v1.0

- Status: Accepted
- Date: 2026-12-18
- Deciders: QuietControl maintainers

## Context

Issue QC-26 lists Sparkle 2 as an optional v1.0 distribution feature ("optional
Sparkle"), with the caveat that it should only ship if a developer account,
update-feed hosting, and maintainer-owned EdDSA keys are available. At the time
of the v1.0 release-engineering work:

- No paid Apple Developer account, Developer ID certificate, or notarization
  credentials are assumed available in this repository or CI.
- No public update-feed hosting (for example GitHub Pages or a dedicated
  release endpoint) or maintainer-owned Sparkle EdDSA keypair has been set up.
- QuietControl deliberately has **no third-party package dependencies**, no
  network code in the app, and CI guards that fail if network frameworks/APIs
  or non-allowlisted endpoints enter `Sources/` (`scripts/check-no-network.sh`
  and source-guard tests). Adding Sparkle would introduce a network-capable
  update framework and a new dependency/provenance/security review surface.
- We must not reuse ANCBuddy's Sparkle key, appcast, bundle identifier, or
  website. QuietControl's bundle id remains
  `io.github.narendran-kannan.quietcontrol`.

## Decision

**Do not add Sparkle or any auto-update framework to v1.0.** No Sparkle
dependency, `SUFeedURL`/`SUPublicEDKey` Info.plist keys, appcast feed, or EdDSA
key material is added in this release line.

For v1.0, updates are manual and explicit:

- Users download new versions from GitHub Releases / the personal website
  (DMG/ZIP plus `SHA256SUMS`); an optional future personal-tap Homebrew Cask
  is not an official install path (see ADR 0003).
- The app contains no background update check and makes no network requests;
  it displays its version/build in About and `quietcontrol --version`.
- Release notes, the changelog, and `docs/VERIFYING_RELEASES.md` explain how to
  verify checksums and install updates.

## Consequences

- The local-only, zero-dependency, no-network posture and CI guards remain
  intact for v1.0.
- Users are not notified automatically about new releases; maintainers must
  publish release notes and update the Homebrew Cask version/checksum.
- Adding Sparkle later requires a new ADR and all of the following, with no
  reuse of ANCBuddy material:
  1. A maintainer-owned Sparkle EdDSA keypair generated locally; the public key
     goes in `Info.plist` (`SUPublicEDKey`), and the private key is stored in the
     maintainer's keychain and a protected CI secret (never committed or
     printed).
  2. A stable appcast feed URL under project/maintainer control (for example
     GitHub Pages or a dedicated release asset), with releases signed by that
     key; never an ANCBuddy feed or key, and never a different bundle id.
  3. A privacy/security review and an explicit exception or update to the
     no-network policy and CI network guards for the update-check path, with
     user-visible opt-in/opt-out and no background check without consent.
  4. A tested update path from a prior notarized build, including failure/
     rollback and signature verification, plus documentation in
     `docs/RELEASING.md`.
  5. Developer ID signing/notarization for the app and Sparkle framework as
     required by Sparkle 2.
