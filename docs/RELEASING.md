# Releasing QuietControl

This checklist covers versioning, verification, universal packaging, GitHub
Releases + personal-website publication, Developer ID signing/notarization,
personal-tap Homebrew notes, and rollback. `v1.0.0-rc.2` is published as the
current pre-release (Developer ID signed, notarized, and stapled; Team
`QPKM2TY7ZQ`), while final `v1.0.0` stable is not yet tagged or published.
`v1.0.0-rc.1` remains available as the earlier ad-hoc/not-notarized pre-release.
An optional personal Homebrew tap (`narendran-kannan/homebrew-quietcontrol`)
serves rc.2 in addition to the primary GitHub Release and website downloads.

## Distribution decision for v1 (ADR 0003)

The original v1 path was **ad-hoc signed** through GitHub Releases and the
maintainer's personal website with no paid Apple Developer account. A paid
Apple Developer Program membership was obtained for rc.2, so GitHub Releases
are now **Developer ID signed, notarized, and stapled** through the protected
`release` environment (certificate + App Store Connect API key secrets). The
workflow packages universal `arm64` + `x86_64` DMG/ZIP plus `SHA256SUMS`, signs
and notarizes the app and DMG, verifies them, and waits for manual approval
before publishing. The personal website links to the release and repeats the
download/checksum/install instructions (`docs/WEBSITE.md`). ADR 0003 remains
the historical ad-hoc decision record and notes the later notarized upgrade.

Official `homebrew/cask` requires Developer ID signing and notarization under
Homebrew 5 policy (and deprecates/removes `--no-quarantine`); rc.2 now satisfies
that signing bar, but has not been submitted to `homebrew/cask`. An optional
**personal tap** is published at
`https://github.com/narendran-kannan/homebrew-quietcontrol`
(`Casks/quietcontrol.rb`, installed as
`brew install --cask narendran-kannan/quietcontrol/quietcontrol`);
`packaging/homebrew/` holds the update instructions and placeholder template.

## Becoming an identified ("Known") developer and funding options

Gatekeeper identifies a developer only through an Apple-issued **Developer ID
Application** signature plus **Apple notarization** (outside the App Store), or
through Mac App Store distribution. Free Apple accounts cannot create
Developer ID certificates or notarize; there is no separate free "known
developer" status. The Apple Developer Program costs **US$99/year** (local
currency where available). There is no individual or student discount, and the
fee waiver applies only to eligible legal entities that are nonprofits,
accredited educational institutions, or government entities (not individuals or
sole proprietors). If membership lapses, already notarized builds keep running,
but new certificates/notarization require an active membership.

Until that membership is sponsored or purchased, ad-hoc releases remain the
only option. On **managed/work Macs** with a profile restricting apps to App
Store and identified developers (or App Store only), macOS disables the Open
Anyway override, so ad-hoc builds cannot be approved there; users need IT/MDM
approval and should not bypass the profile. Possible ways to cover the fee
without paying personally: transparent community sponsorship/donations for the
$99/year, or a legitimate organization sponsor (company, nonprofit, school, or
community group) enrolling as an organization (D-U-N-S required) and adding the
maintainer to its team; an eligible nonprofit/school/government sponsor could
request Apple's fee waiver. Do not borrow someone's personal Developer ID
certificate or misrepresent an organization's status. When membership is
available, enable the existing signing/notarization path (`package-release.sh`
and the release workflow secrets) so new releases are Developer ID signed,
notarized, and stapled; then update the public Homebrew/website guidance.
Mac App Store distribution uses the same paid membership but adds App Sandbox,
App Review, an Xcode archive, provisioning profiles, and App Store Connect
metadata; see [`APP_STORE.md`](APP_STORE.md) for the audit mapping, what
`bundle.sh --app-store` prepares, and what remains blocked on Xcode/account.

## Current status and remaining final-v1 blockers

**v1.0.0-rc.2 is published (2026-12-30)** as a Developer ID signed, notarized,
and stapled GitHub pre-release (workflow run 52741252374; published assets
re-verified with `verify-release.sh --expect-notarized`). Published checksums:
DMG `9674b26b51fa0f5586b721d405da3639427d79be9049550e73ca94dd08292d06`, ZIP
`be53c40140d86d22c780d47d86db84e3faf6c3ff396f92bca9075b5b9c3186e0`. The earlier
`v1.0.0-rc.1` (2026-12-18) was ad-hoc signed, not notarized, and passed the
clean user-state install checks recorded below. The workflow's publish job
refuses to publish from a private repository.

Remaining prerequisites before tagging final `v1.0.0` stable:

- **Release hardware gate not met:** only QC Ultra Headphones Gen 1 (`0x4066`,
  variant `0x01`, firmware `1.6.7+g6ebabd2`) is live hardware-verified. Gen 2
  (`0x4082`) and Earbuds 2 (`0x4062`) remain hardware-unverified, and #22/#23
  still have pending items (see `CHANGELOG.md`, `docs/BMAP.md`,
  `docs/hardware-notes.md`). The implementation plan's v1.0 gate calls for at
  least two supported models hardware-verified; leave unverified paths
  documented/`hardware-needed` or defer explicitly.
- **Separate clean-Mac / clean-account install test:** the rc.1 clean user-state
  test below was run on the maintainer account after resetting app state/TCC;
  a fresh macOS user account or second clean Mac remains the final manual
  confirmation (now using the notarized rc.2 build: normal Gatekeeper launch,
  Bluetooth TCC, Launch at Login, URL/CLI, upgrade/uninstall) before final
  v1.0.0.
- **Personal website update:** copy the published `v1.0.0-rc.2` links/checksum
  from `docs/WEBSITE.md` to the personal website and verify links work logged
  out (site deploy was still pending at rc.1).
- **Sparkle is omitted for v1** by decision (`docs/adr/0002-omit-sparkle-for-v1.md`);
  no appcast/EdDSA feed exists.

### v1.0.0-rc.1 clean user-state install verification (2026-12-18, macOS 27 arm64)

- Built local universal ad-hoc artifact with `package-release.sh --arch
  universal --no-sign`; `SHA256SUMS` validated (`OK` for DMG and ZIP),
  `verify-release.sh` passed (checksum/ZIP/DMG read-only mount/lipo/plist/
  codesign), and `spctl -a -vv` rejected the ad-hoc app as expected.
- Mounted DMG, copied `QuietControl.app` to `/Applications`, applied
  `com.apple.quarantine` (`0081;…;Safari;`), reset app state/TCC, and launched:
  Gatekeeper showed “QuietControl” Not Opened (Apple could not verify it is free
  of malware), not an app crash. **System Settings → Privacy & Security**
  listed “QuietControl was blocked to protect your Mac”; clicking **Open
  Anyway**, confirming the follow-up dialog, and entering the macOS
  administrator authentication marked the app user-approved (`syspolicyd:
  Marked application as user approved`) and launched it.
- Opening the panel produced a fresh Bluetooth TCC prompt with the app's
  usage description; after **Allow**, the app connected to Gen 1 headphones
  (battery 50%) and showed `Version 1.0.0-rc.1 (1)` in the footer/About.
- Launch at Login toggled Off → On → Off with the UI reflecting each state;
  `quietcontrol://status` was accepted by the app; bundled CLI `--version`
  printed `quietcontrol 1.0.0-rc.1 (1)` and `--help` worked.
- Quit, removed the app, installed from `QuietControl-1.0.0-rc.1.zip` via
  `ditto`/copy: app launched, settings JSON was preserved, and it reconnected.
- Quit, deleted `/Applications/QuietControl.app` and
  `~/Library/Application Support/QuietControl/`: no app bundle, app-support
  directory, Preferences plist, log directory, or Group Container remained.
- After publication, the public GitHub Release assets
  (`https://github.com/narendran-kannan/quietcontrol/releases/tag/v1.0.0-rc.1`)
  were downloaded and re-verified: `shasum -a 256 -c SHA256SUMS` reported OK for
  the DMG and ZIP; `scripts/verify-release.sh --arch universal` passed checksum,
  ZIP extraction, DMG read-only mount/contents, universal `lipo`, plist, and
  ad-hoc codesign checks. Published asset SHA-256 digests: DMG
  `23bfc218e443f5256f6d9392a380133129825d4182d53ca341d58343c40fa8ae`, ZIP
  `c5e896a2fa1ae3d89b1475fb962e192e8daaab899b25f2a89dafd0ff660c50e8`.
- Limits: performed on the maintainer account with reset state, not a separate
  fresh macOS user/second Mac.

Apple Developer ID signing/notarization is **optional future tooling**, not a v1
gate: the workflow supports it when secrets are configured, but v1 artifacts are
ad-hoc signed and explicitly NOT notarized. Universal ad-hoc builds,
DMG/ZIP/SHA256SUMS packaging, and checksum/DMG verification work locally with
Command Line Tools only.

## Versioning and metadata

- QuietControl uses [Semantic Versioning](https://semver.org/) (`MAJOR.MINOR.PATCH`,
  optional pre-release/build suffix) and git tags of the form `vX.Y.Z`.
- `CHANGELOG.md` follows Keep a Changelog. Move `[Unreleased]` entries into
  `[X.Y.Z] - YYYY-MM-DD` when the release date is real (do not fabricate dates
  for draft/unreleased versions).
- Mac App Store builds require a numeric `X.Y.Z` version (no `-rc`/`+build`
  suffix): `bundle.sh --app-store` rejects prerelease version strings because
  App Store Connect refuses them. GitHub pre-releases keep SemVer prerelease
  versions.
- `scripts/bundle.sh` resolves `CFBundleShortVersionString` in this order:
  1. `QUIETCONTROL_VERSION`
  2. `GITHUB_REF_NAME` stripped of `v` when `GITHUB_REF_TYPE=tag` and it is SemVer
  3. exact local git tag `v*` (SemVer)
  4. fallback `1.0.0-rc.2`
  `CFBundleVersion` resolves from `QUIETCONTROL_BUILD_NUMBER`, then numeric
  `GITHUB_RUN_NUMBER`, then `1`.
- Before a real release, also update the source fallback
  `QuietControlBuild.version`/`buildNumber` in
  `Sources/QuietControlAutomation/QuietControlBuild.swift` if you want the
  unbundled/CLI fallback (`quietcontrol --version`) to report the release
  version. The released app's About/Info.plist version comes from the tag/env.
- `SOURCE_DATE_EPOCH` (default `1704067200`, i.e. 2024-01-01T00:00:00Z) normalizes
  bundle timestamps in `bundle.sh`. This improves determinism but does not make
  DMG/ZIP artifacts byte-for-byte reproducible (see limitations below).

## One-time maintainer/CI setup

### Ad-hoc GitHub Releases + personal website (current v1 path)

1. Make the repository public before publishing a release.
2. Configure the repository's `release` GitHub Environment with required
   reviewers (and restrict deployment branches/tags to `v*`). Both
   `build-package` (which receives signing/notarization secrets) and
   `publish-release` use `environment: release`, so tag pushes and dry runs wait
   for approval before any signing credential is available or a release is
   published. Prefer storing the signing/notary secrets in that environment.
   The unprivileged `build-verify` job runs tests/guards and an ad-hoc
   `--app-store` layout smoke build without secrets. Workflows run on
   `macos-26-intel` to avoid GitHub's hosted macOS arm64 capacity queue
   (arm64 release binaries are cross-compiled with `swift build --triple`).
3. No signing secrets are required. The workflow packages ad-hoc signed
   universal artifacts when the signing secrets below are absent and explicitly
   labels them NOT notarized. All `uses:` actions in `release.yml`/`ci.yml` are
   pinned to full commit SHAs.

### Optional future Developer ID signing/notarization

Only set these up if a paid Apple Developer membership becomes available (see
ADR 0003). Store secrets only in GitHub encrypted secrets or the local
environment; never commit `.p12`, `.p8`, passwords, keychains, or tokens. The
release workflow never prints secret values and removes temporary keychain/key
files in an `always()` cleanup step.

Required GitHub Secrets for Developer ID signed releases:

| Secret | Purpose |
|---|---|
| `MACOS_CERTIFICATE_P12_BASE64` | Base64 of a Developer ID Application certificate + private key exported as `.p12` |
| `MACOS_CERTIFICATE_PASSWORD` | Password for the `.p12` |
| `MACOS_KEYCHAIN_PASSWORD` | Ephemeral CI keychain password |
| `SIGNING_IDENTITY` (optional) | Exact identity name; if absent the workflow picks the first Developer ID Application identity from the imported keychain |

Notary credentials (configure exactly one complete scheme; the workflow and
`package-release.sh` fail clearly on partial or multiple configurations):

- **App Store Connect API key (recommended for CI):**
  `NOTARYTOOL_KEY_ID`, `NOTARYTOOL_ISSUER_ID`, `NOTARYTOOL_KEY_P8_BASE64`
  (workflow decodes the `.p8` to a temporary file and passes
  `NOTARYTOOL_KEY_PATH` to `package-release.sh`, which invokes
  `notarytool submit --key <p8 path> --key-id <key id> --issuer <issuer id>`).
  `package-release.sh` notarizes/staples the app first, then Developer-ID signs
  the DMG container before notarizing/stapling it, so Gatekeeper's primary
  signature assessment accepts the DMG.
- **Apple ID:** `NOTARYTOOL_APPLE_ID`, `NOTARYTOOL_TEAM_ID`,
  `NOTARYTOOL_PASSWORD` (app-specific password).
- **Keychain profile:** `NOTARYTOOL_KEYCHAIN_PROFILE` (local use; a pre-created
  `notarytool store-credentials` profile is normally not present on a fresh
  hosted runner).

Without the `.p12` trio the workflow packages ad-hoc signed artifacts
(`--no-sign`) and reports them as NOT notarized. Setting only some credential
variables is a hard error rather than a silent fallback.

## Release checklist

### 1. Pre-release audit and version bump

1. Verify `git status` is clean and `main` CI is green.
2. Run the local checks:
   ```sh
   swift build
   swift test
   swift build -c release
   ./scripts/check-imports.sh
   ./scripts/lint-no-proprietary.sh
   ./scripts/check-no-network.sh
   bash -n scripts/*.sh
   git diff --check
   ```
3. Audit the hardware matrix in `docs/BMAP.md`, `docs/hardware-notes.md`,
   `docs/HARDWARE_TESTING.md`, and `CHANGELOG.md`. Only claim hardware
   verification for models/firmware with sanitized evidence; leave Gen 2
   (`0x4082`) and Earbuds 2 (`0x4062`) unverified, and keep #22 (Xcode App
   Intents metadata/widget gallery) and #23 (real AVRCP `5.6` metadata) caveats
   accurate.
4. Review licence/provenance: `LICENSE`, `THIRD_PARTY_NOTICES.md`, no
   proprietary assets/strings, no new third-party dependencies, no network code
   or endpoints, no secrets/keys committed.
5. Update `CHANGELOG.md` with the release date and move entries out of
   `[Unreleased]`. Create/update `docs/release-notes/vX.Y.Z.md` (the workflows
   use it if present; remove any draft banner once vetted). Remove the draft/
   not-released wording from README/SECURITY as appropriate **only after** the
   release is actually published.
6. Update the version fallback in `QuietControlBuild.swift` if desired (see
   Versioning above), and commit the release prep.

### 2. Build and verify universal artifacts locally

```sh
# Fast native bundle (CI-style):
./scripts/bundle.sh --no-sign

# Universal release bundle (arm64 + x86_64, ad-hoc signed):
./scripts/bundle.sh --no-sign --arch universal
plutil -lint build/QuietControl.app/Contents/Info.plist
codesign --verify --deep --strict --verbose=2 build/QuietControl.app
for bin in Contents/MacOS/QuietControl Contents/Helpers/quietcontrol \
  Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget; do
  lipo -archs "build/QuietControl.app/$bin"
done
```

`bundle.sh --arch universal` compiles each architecture with
`swift build --triple <arch>-apple-macosx14.0` in `.build/arch/<arch>`, combines
the app, CLI, and widget binaries with `lipo`, and fails if any embedded
executable lacks arm64 or x86_64. A missing/unbuildable widget across both
architectures is omitted with a warning rather than fake-embedded.

Package the artifacts (outputs are gitignored under `build/release/`):

```sh
# Unsigned/ad-hoc local packaging (no notarization):
./scripts/package-release.sh --arch universal --no-sign
# or unsigned (no codesign at all):
./scripts/package-release.sh --arch universal --unsigned

# Verify checksums, ZIP extraction, DMG mount/contents, lipo, plist, codesign:
(cd build/release && shasum -a 256 -c SHA256SUMS)
./scripts/verify-release.sh --dir build/release --arch universal
# For unsigned artifacts add --unsigned to verify-release.sh.
```

With notary credentials present (and a Developer ID Application identity
available via `--identity`, `SIGNING_IDENTITY`, or a matching
`DEVELOPMENT_TEAM`), `package-release.sh` submits a temporary app ZIP to
`xcrun notarytool submit --wait`, runs `xcrun stapler staple`/`stapler validate`
on the app, creates the DMG, submits/staples/validates the DMG with `stapler`,
runs `spctl -a -vv` checks, then creates the
final ZIP and `SHA256SUMS`. A partial or incompatible credential/signing setup
fails before producing mislabeled artifacts. Never describe an unsigned/ad-hoc
artifact as signed or notarized.

Do not commit `build/`, `dist/`, `.dmg`, `.zip`, `.p12`, `.p8`, or keychain
files.

### 3. Clean-Mac verification

Before publishing, perform the manual clean-Mac/clean-user test in
`docs/VERIFYING_RELEASES.md`: verify SHA256SUMS, mount DMG, drag to
`/Applications`, pass Gatekeeper (or document the Open Anyway path for an
ad-hoc release), grant Bluetooth, smoke Gen 1 features, test Launch at Login,
URL scheme/CLI, widget, upgrade, and uninstall. Record what was actually tested;
do not fabricate screenshots or hardware results.

### 4. Tag and publish via the release workflow

1. Push the release commit to `main` and confirm CI is green.
2. Dry-run the release workflow without publishing: Actions → **Release** →
   **Run workflow** on `main`, set `version` to `X.Y.Z` (or leave blank for
   `0.0.0-dev`), leave `publish` **false**. `build-verify` runs debug/release
   builds, tests, import/network/proprietary/shell guards, and the App Store
   layout smoke build; `build-package` (after `release` environment approval)
   runs optional signing preflight, universal packaging, and artifact
   verification, then uploads workflow artifacts.
3. Create and push the tag only after review:
   ```sh
   git tag -a vX.Y.Z -m "QuietControl X.Y.Z"
   git push origin vX.Y.Z
   ```
   The tag push triggers `.github/workflows/release.yml`. The
   `build-verify` job runs tests/guards; the `build-package` job waits on the
   `release` environment, builds/signs/notarizes when secrets are configured
   (otherwise ad-hoc and clearly not notarized), packages
   `QuietControl-X.Y.Z.dmg`, `QuietControl-X.Y.Z.zip`, and `SHA256SUMS`,
   verifies them, and uploads the workflow artifact.
4. The `publish-release` job (permissions `contents: write`, the only job with
   write access) waits on the `release` environment for manual approval, then
   verifies checksums on the downloaded artifact, prepares notes from
   `docs/release-notes/vX.Y.Z.md` (or a fallback hardware-matrix note), and runs
   `gh release create vX.Y.Z ...`. It will not overwrite an existing release.
   For a manual `workflow_dispatch` publish, set `version` and `publish: true`;
   the same environment gate applies and the tag is created at the workflow
   commit. Do not bypass the approval gate or publish from an unreviewed branch.
5. Check the GitHub Release: assets attached, SHA256SUMS matches local
   artifacts, release notes list verified/unverified hardware and known
   limitations, and the signing/notarization status is stated accurately.
6. Update the personal website download/install section from
   `docs/WEBSITE.md` with the published version/tag links and `SHA256SUMS`
   link; verify the links resolve while logged out/incognito and confirm the
   website makes no analytics/network additions beyond static links.

### 5. Homebrew (personal tap; NOT official homebrew/cask)

QuietControl rc.2 is Developer ID signed and notarized, so it meets the
signing/notarization bar for official `homebrew/cask` under Homebrew 5+ policy
(which deprecates/removes `--no-quarantine`), but it has **not** been submitted
there. Do not describe the personal tap as official Homebrew.

The optional personal tap is published at
`https://github.com/narendran-kannan/homebrew-quietcontrol`, with the cask at
`Casks/quietcontrol.rb`. For `v1.0.0-rc.2` it pins `version "1.0.0-rc.2"` and
`sha256 "9674b26b51fa0f5586b721d405da3639427d79be9049550e73ca94dd08292d06"`
(the published `.dmg` checksum). Install with
`brew install --cask narendran-kannan/quietcontrol/quietcontrol` (Homebrew 6+
trusts the fully qualified cask) or tap + `brew trust --cask
narendran-kannan/quietcontrol/quietcontrol` before a short-name install.
Homebrew verifies the pinned checksum; rc.2 is notarized and stapled so
Gatekeeper accepts it on personal Macs and managed Macs allowing App Store and
identified developers. Do not recommend `--no-quarantine` or disabling
Gatekeeper/SIP. Legacy rc.1 was ad-hoc/not notarized and required **Open
Anyway** or deliberate `xattr -dr com.apple.quarantine` after verifying trust.

The tap cask for rc.2 passes `ruby -c Casks/quietcontrol.rb`, and its URL and
checksum match the published release. Homebrew was not installed on the build
Mac, so `brew style`, `brew audit`, and functional `brew install --cask` /
launch / `brew uninstall --cask` checks remain manual on a Mac with Homebrew.
`livecheck` is intentionally omitted for prereleases because `:github_latest`
ignores GitHub pre-releases.

On each future release:

1. Publish the public tagged GitHub Release with `QuietControl-<version>.dmg`,
   `.zip`, and `SHA256SUMS`.
2. Update the tap's `Casks/quietcontrol.rb` `version` (no leading `v`) and
   `sha256` from the published `.dmg` checksum (never commit placeholder
   checksums). Keep `packaging/homebrew/quietcontrol.rb` as the placeholder
   template and sync its caveats if wording changes, per
   `packaging/homebrew/README.md`.
3. Validate with `ruby -c Casks/quietcontrol.rb`, `brew style` where available,
   and a functional `brew install --cask narendran-kannan/quietcontrol/quietcontrol`
   / uninstall test. Do not misrepresent `brew audit` results: an ad-hoc
   unsigned app may be flagged by design.
4. Add/restore `livecheck` once a stable release exists (or keep updating
   version/sha256 manually), and document any Homebrew tap-trust changes.
5. If you later distribute a Developer ID signed and notarized release, revisit
   eligibility for the official `homebrew/cask` tap.

### 6. Sparkle/appcast (not part of v1)

Per `docs/adr/0002-omit-sparkle-for-v1.md`, v1.0 ships without Sparkle/appcast.
Only revisit with a new ADR, maintainer-owned EdDSA keypair (private key in the
maintainer keychain and a protected CI secret), a feed under project control,
no reuse of any other project's key/feed/bundle id, privacy/no-network policy
review/guard updates, and an end-to-end update test from a prior notarized build.

## Rebuild, rollback, and reproducibility

- **Rollback/yank a bad release:** do not silently replace an attached asset
  under the same version (checksums would become ambiguous). Mark the GitHub
  Release as pre-release/draft or delete the release/tag per GitHub UI only if
  no users depend on it, and publish a new patch version (`X.Y.(Z+1)`) with
  fixed notes. Revert/update the Homebrew Cask to the previous version/sha256
  or the fixed release; keep `CHANGELOG.md` and `docs/hardware-notes.md`
  accurate.
- **Rebuild a tag/tagless dispatch:** the release workflow only uses
  `GITHUB_RUN_NUMBER` for `CFBundleVersion` when `QUIETCONTROL_BUILD_NUMBER` is
  unset; for a tagged release pass/record the build number if determinism
  matters. Tag pushes build from the tagged commit.
- **Reproducibility limitations:** `bundle.sh` normalizes bundle timestamps
  (`SOURCE_DATE_EPOCH`), strips `.DS_Store`/AppleDouble/extended attributes, and
  uses stable plist keys, but artifacts are better-effort reproducible rather
  than bit-identical: Swift compiler/toolchain/SDK versions, linker UUIDs,
  code-signing timestamps/TeamIdentifier, `hdiutil` DMG metadata/compression,
  `ditto` ZIP metadata, and ad-hoc CodeResources can change hashes. Always
  verify the published checksum/signature and tag commit; see
  `docs/VERIFYING_RELEASES.md`.

## Related documents

- [`VERIFYING_RELEASES.md`](VERIFYING_RELEASES.md) — checksum, plist, lipo,
  codesign/notarization, Gatekeeper, and clean-Mac verification steps.
- [`../CHANGELOG.md`](../CHANGELOG.md) — draft `1.0.0` and known limitations.
- [`release-notes/v1.0.0.md`](release-notes/v1.0.0.md) — draft release notes.
- [`adr/0002-omit-sparkle-for-v1.md`](adr/0002-omit-sparkle-for-v1.md) —
  Sparkle omission decision.
- [`adr/0003-adhoc-github-website-distribution.md`](adr/0003-adhoc-github-website-distribution.md)
  — ad-hoc GitHub Releases + personal-website distribution decision.
- [`WEBSITE.md`](WEBSITE.md) — personal-website download/install/verification
  snippet.
- [`../packaging/homebrew/README.md`](../packaging/homebrew/README.md) — published
  personal-tap cask, template, validation status, and update instructions.
- [`../README.md`](../README.md) — user installation/upgrade/uninstall and
  troubleshooting.
