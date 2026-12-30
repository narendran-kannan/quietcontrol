# ADR 0003: Ad-hoc GitHub Releases and personal-website distribution for v1

- Status: Accepted
- Date: 2026-12-18
- Deciders: QuietControl maintainers

## Context

QuietControl is a local-only, MIT-licensed utility with no monetization plan.
The Apple Developer Program costs about US$99/year, and Developer ID signing
plus notarization require a paid membership (there is no free way to get a
Developer ID Application certificate and notarized macOS artifacts).

Homebrew 5.0 tightened its trust policy for the official `homebrew/cask` tap:
Gatekeeper-assessable apps must pass Homebrew's Gatekeeper checks (Developer ID
signed and notarized), unsigned/unnotarized casks are deprecated/disabled, and
the `--no-quarantine` workaround is deprecated. Homebrew maintainers point
unsigned projects to personal/third-party taps, which do not make the
Gatekeeper prompt disappear and add another repository to maintain and trust.

The repository already has a no-credentials release path: universal
(`arm64` + `x86_64`) ad-hoc signed app/CLI/widget bundles, DMG/ZIP packaging,
`SHA256SUMS`, a tag-triggered release workflow with a manual approval
environment, and an optional Developer ID/notarization path behind GitHub
secrets.

## Decision

For v1.0, distribute QuietControl without an Apple Developer account:

1. **Primary distribution is GitHub Releases plus the maintainer's personal
   website.** Publish universal ad-hoc signed `QuietControl-<version>.dmg`,
   `QuietControl-<version>.zip`, and `SHA256SUMS` on GitHub Releases (the
   repository must be public first) and link them from the personal website
   with the download/verification/install guidance in `docs/WEBSITE.md`. The
   bundle identifier remains `io.github.narendran-kannan.quietcontrol`; no
   third-party or ANCBuddy identifier/feed is reused.
2. **Artifacts are universal ad-hoc signed bundles, not notarized.** The release
   workflow packages ad-hoc when signing secrets are absent and labels the
   artifacts honestly as not notarized. Gatekeeper `Open Anyway` /
   `xattr -dr com.apple.quarantine` steps and `SHA256SUMS` verification are
   documented prominently rather than hidden.
3. **No official Homebrew submission for v1.** `homebrew/cask` requires
   Developer ID signing and notarization under Homebrew 5 policy, so QuietControl
   is not eligible there without a paid Apple Developer account. The
   `packaging/homebrew` template is retained only as an optional personal-tap
   starting point after a public release, with honest Gatekeeper/tap-trust
   caveats; it is not a release gate.
4. **Keep the optional Developer ID/notarization path in the workflow.** It
   remains gated on secrets and fails clearly on partial configuration, so a
   future paid membership can start notarizing new releases without redesigning
   packaging.
5. **No automatic updates in v1** (see ADR 0002). Users update manually from
   GitHub Releases / the personal website and verify checksums.
6. **Trust comes from source and checksums:** public source tags, release notes,
   `SHA256SUMS` published on the release and website, and the option to build
   from source with Command Line Tools only.

## Consequences

- Maintainers pay nothing to publish v1, and the app remains fully
  open-source/local-only with no signing or hosting service dependency.
- Users face a Gatekeeper warning on first launch and must verify checksums and
  explicitly approve the app. Some users will decline; this is documented as an
  accepted trade-off.
- Ad-hoc builds have no stable signing identity, so Bluetooth TCC permission
  and Launch at Login may need to be re-granted after upgrades; README,
  `docs/VERIFYING_RELEASES.md`, and the website snippet explain this.
- The official `homebrew/cask` route is unavailable until the project signs and
  notarizes with a Developer ID; a personal tap is possible later but optional.
- GitHub artifact attestations or signed checksums can be added later as
  optional trust signals; they do not replace Apple notarization.
- Revisit this ADR if a paid Apple Developer account (for example through
  sponsorship or a fee waiver) becomes available; then enable the existing
  signing/notarization secrets, update the docs/Homebrew guidance, and start
  shipping notarized releases.

## Update (2026-12-30): paid Developer ID + notarization

A paid Apple Developer Program membership was obtained. Starting with
`v1.0.0-rc.2`, GitHub Releases are **Developer ID signed, notarized, and
stapled** (app and DMG) instead of ad-hoc/not notarized. This ADR remains the
historical v1 ad-hoc decision record; the personal website and optional
personal Homebrew tap continue to distribute the GitHub Release artifacts. The
earlier `v1.0.0-rc.1` ad-hoc build remains available historically.
