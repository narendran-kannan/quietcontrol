# Verifying QuietControl releases

This guide explains how to verify a QuietControl release artifact (DMG, ZIP,
checksums, universal architectures, Info.plist, code signature, Gatekeeper/
notarization, and clean-Mac install). It does not claim that v1.0.0 has been
published; see [`RELEASING.md`](RELEASING.md), [ADR 0003](adr/0003-adhoc-github-website-distribution.md),
and [`../CHANGELOG.md`](../CHANGELOG.md) for the current pre-release state.

QuietControl is local-only and has no network calls in the app. Verification
commands below are run by you in Terminal; only `notarytool` (when verifying a
notarized build) or browser downloads use the network.

## Know what you downloaded

QuietControl release artifacts may be one of:

- **Ad-hoc signed** (**the primary v1 release path**, ADR 0003, because no paid
  Apple Developer account is assumed): `codesign --verify` succeeds locally, but
  it is **not notarized**; `spctl` will reject it, macOS will quarantine browser/
  website downloads, and `stapler validate` will fail because no ticket exists.
  Verify the SHA-256 and use Open Anyway (or deliberate quarantine removal) only
  if you trust the release/source. Never let an ad-hoc artifact be described as
  notarized.
- **Developer ID signed + notarized + stapled** (optional future upgrade when
  Developer ID/notary secrets are configured): `codesign` shows a Developer ID
  Application authority, `stapler validate` succeeds, `spctl -a -vv` accepts the
  app/DMG, and Gatekeeper launches it without Open Anyway.
- **Unsigned** (local `--unsigned` test builds only): `codesign --verify` fails;
  do not distribute or claim these as release artifacts.

## 1. Verify SHA256SUMS

Download the DMG, ZIP, and `SHA256SUMS` into the same directory (for example
`~/Downloads`), then verify from that directory:

```sh
cd ~/Downloads
shasum -a 256 -c SHA256SUMS
# Linux: sha256sum -c SHA256SUMS
```

Expected output lists `QuietControl-<version>.dmg: OK` and
`QuietControl-<version>.zip: OK`. A `FAILED` line means the download is corrupt
or was not the published artifact — stop and re-download; never bypass a
checksum failure. You can also inspect individual hashes:

```sh
shasum -a 256 QuietControl-<version>.dmg QuietControl-<version>.zip
```

The `scripts/verify-release.sh` helper performs checksum, ZIP, DMG mount,
plist, lipo and codesign checks on a local artifact directory:

```sh
./scripts/verify-release.sh --dir build/release --arch universal
# Add --expect-notarized for Developer ID/notarized artifacts, or --unsigned
# when intentionally verifying an unsigned local build.
```

## 2. Verify architectures (universal arm64 + x86_64)

Extract the ZIP (or mount the DMG) and check every embedded executable:

```sh
mkdir -p /tmp/qc-zip && ditto -x -k QuietControl-<version>.zip /tmp/qc-zip
for bin in \
  /tmp/qc-zip/QuietControl.app/Contents/MacOS/QuietControl \
  /tmp/qc-zip/QuietControl.app/Contents/Helpers/quietcontrol \
  /tmp/qc-zip/QuietControl.app/Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget; do
  lipo -archs "$bin"
done
```

Each should report both `arm64` and `x86_64` (order may vary; `lipo -archs`
output like `x86_64 arm64`). The CLI and widget extension are part of the
universal requirement, not just the app executable.

## 3. Verify Info.plist and bundle layout

```sh
APP=/tmp/qc-zip/QuietControl.app
plutil -lint "$APP/Contents/Info.plist"
plutil -p "$APP/Contents/Info.plist"
plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"
plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist"
plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist"
plutil -extract LSUIElement raw "$APP/Contents/Info.plist"
plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/PlugIns/QuietControlWidget.appex/Contents/Info.plist"
```

Expected keys: bundle id `io.github.narendran-kannan.quietcontrol`, widget bundle
id `io.github.narendran-kannan.quietcontrol.widget`, `LSMinimumSystemVersion`
`14.0`, `LSUIElement` `true`, URL scheme `quietcontrol`, `CFBundleIconFile`
`AppIcon`, `ITSAppUsesNonExemptEncryption` `false`, Bluetooth usage string
`NSBluetoothAlwaysUsageDescription` (the obsolete
`NSBluetoothPeripheralUsageDescription` is not expected), `NSHumanReadableCopyright`
with the MIT/non-affiliation note, and widget `NSExtensionPointIdentifier`
`com.apple.widgetkit-extension`. App Intents metadata (`Metadata.appintents`)
may be absent from CLT-only builds; see [`APP_INTENTS.md`](APP_INTENTS.md),
[`APP_STORE.md`](APP_STORE.md), and issue #22.

Bundle layout:

- `Contents/MacOS/QuietControl` — app executable
- `Contents/Helpers/quietcontrol` — CLI (kept separate because APFS is
  case-insensitive)
- `Contents/Resources/en.lproj/Localizable.strings` — localized strings
- `Contents/Resources/AppIcon.icns`, `Contents/Resources/PrivacyInfo.xcprivacy`
  — app icon and privacy manifest (App Store layout also embeds the manifest in
  the widget and omits `Contents/Helpers/quietcontrol`)
- `Contents/PlugIns/QuietControlWidget.appex` — widget extension
- `Contents/PkgInfo`, `Contents/Info.plist`, `_CodeSignature/`

## 4. Verify code signature and hardened runtime

```sh
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv --verbose=4 "$APP" 2>&1 | sed -n '1,30p'
```

- For a **Developer ID** build, `Authority=Developer ID Application: ...` and a
  `TeamIdentifier` appear; `codesign --verify --deep --strict` passes.
- For an **ad-hoc** build, `Signature=adhoc` appears and no notarization ticket
  exists; it is not eligible for Developer ID Gatekeeper acceptance.
- Check that no unexpected entitlements were added if you are auditing a build:
  `codesign -d --entitlements :- "$APP"` (the current bundle script does not add
  an entitlements file or App Group entitlement).

## 5. Verify notarization/stapling/Gatekeeper (when signed/notarized)

```sh
xcrun stapler validate "$APP"
spctl -a -vv "$APP"

# DMG verification (mount first or point at the DMG file):
xcrun stapler validate QuietControl-<version>.dmg
spctl -a -vv -t open --context context:primary-signature QuietControl-<version>.dmg
```

For a notarized release, `stapler validate` reports a valid ticket and
`spctl -a -vv` reports `accepted` (typically `source=Notarized Developer ID`).
For an ad-hoc/unsigned build, `spctl` rejecting the app is expected and means
"not notarized", not that the checksum is wrong. Do not claim notarization
unless both `stapler validate` and `spctl` pass on the artifact.

### Gatekeeper, quarantine, and Open Anyway

- Browser downloads receive `com.apple.quarantine`. A notarized Developer ID
  app opens normally; an ad-hoc/unsigned app is blocked with a Gatekeeper
  dialog. Verify `SHA256SUMS` first, then open **System Settings → Privacy &
  Security → Open Anyway** (or right-click the app → Open) and confirm.
- To inspect/remove quarantine only after verifying the checksum:
  `xattr -l /Applications/QuietControl.app`; removing it deliberately is
  `xattr -dr com.apple.quarantine /Applications/QuietControl.app`. Only do this
  for an artifact whose checksum and source you trust.
- **Managed/work Macs:** a configuration profile (`com.apple.systempolicy.control`)
  limiting apps to App Store and identified developers (or App Store only) can
  disable Gatekeeper overrides/Open Anyway. An ad-hoc build (including via the
  personal Homebrew tap) cannot be approved there; do not attempt to bypass the
  management profile. "Identified/Known Developer" requires a Developer ID
  Application certificate from a paid Apple Developer Program membership plus
  Apple notarization (or App Store distribution). Ask IT/MDM for an approved
  exception or wait for a notarized release.
- Homebrew: official `homebrew/cask` requires Developer ID signing and
  notarization under Homebrew 5+ policy, so QuietControl v1 ad-hoc builds are not
  eligible there. An optional personal tap is published at
  `narendran-kannan/homebrew-quietcontrol`:
  `brew install --cask narendran-kannan/quietcontrol/quietcontrol` (Homebrew 6+
  trusts the fully qualified cask; otherwise tap and
  `brew trust --cask narendran-kannan/quietcontrol/quietcontrol`). It verifies
  the pinned DMG SHA-256 but does not bypass Gatekeeper: confirm/trust the tap
  as required by your Homebrew version, then approve the app via **Open Anyway**
  or deliberate `xattr -dr com.apple.quarantine` removal. Do not rely on
  `--no-quarantine` (deprecated in Homebrew 5 and removed in current Homebrew)
  or disable Gatekeeper/SIP. See `packaging/homebrew/README.md` and
  `docs/RELEASING.md`.

## 6. Verify and mount the DMG read-only

```sh
hdiutil attach -readonly -nobrowse -noautoopen QuietControl-<version>.dmg
# Note the mounted volume path printed by hdiutil (e.g. /Volumes/QuietControl X.Y.Z)
ls -la "/Volumes/QuietControl <version>"
test -L "/Volumes/QuietControl <version>/Applications"
readlink "/Volumes/QuietControl <version>/Applications"   # should print /Applications
codesign --verify --deep --strict --verbose=2 "/Volumes/QuietControl <version>/QuietControl.app"
hdiutil detach "/Volumes/QuietControl <version>"
```

The DMG contains `QuietControl.app`, an `Applications` symlink, `LICENSE`, and
`THIRD_PARTY_NOTICES.md`; no third-party background image/assets are bundled.
`scripts/verify-release.sh` automates this read-only mount/verify/detach flow.

## 7. Clean-Mac / clean-user-account test

CI covers builds/tests/guards and packaging; it does **not** touch live
Bluetooth, launch the GUI, or test Gatekeeper on a fresh account.

**v1.0.0-rc.1 check (2026-12-18, macOS 27 arm64):** performed on the maintainer
account with app data removed and quarantined DMG copy in `/Applications`.
Gatekeeper blocked the first launch with the “Not Opened” alert; System
Settings → Privacy & Security → **Open Anyway** plus macOS administrator
authentication marked the app user-approved and launched it; a fresh Bluetooth
TCC prompt appeared; Gen 1 connected (battery 50%); Launch at Login toggled
On/Off; `quietcontrol://status`, bundled CLI `--version`/`--help`, ZIP reinstall
(settings preserved), and uninstall cleanup all passed. A **separate fresh
macOS user account or second clean Mac** re-check is still recommended before
final `v1.0.0`. See `docs/RELEASING.md` for the full record.

Before publishing the final stable release, manually test on a clean Mac or
clean user account with no prior QuietControl install/TCC/login-item state:

1. Download DMG + ZIP + SHA256SUMS; verify checksums.
2. Mount DMG, drag `QuietControl.app` to `/Applications`, eject.
3. Launch from `/Applications`: menu-bar item appears, no Dock icon/panel at
   launch. For v1 ad-hoc builds, confirm the documented Open Anyway/quarantine
   behavior (and verify `SHA256SUMS` first); only a future notarized build should
   launch without that prompt.
4. Grant Bluetooth when prompted; verify connection and header/battery/mode on
   supported hardware. **Only Gen 1 QC Ultra Headphones (`0x4066`, variant
   `0x01`, firmware `1.6.7+g6ebabd2`) is live-verified**; do not present Gen 2
   (`0x4082`) or Earbuds 2 (`0x4062`) behavior as verified.
5. Exercise modes, EQ, Immersive (Gen 1 guarded), rules, hotkeys (default off),
   URL scheme (`open quietcontrol://status`), CLI version/help from
   `Contents/Helpers/quietcontrol`, and widget gallery/timeline if available.
   Note #22 CLT metadata limitation and #23 real AVRCP metadata limitation.
6. Test Launch at Login register/unregister (app copied to `/Applications`;
   `SMAppService.mainApp`), then quit/reopen.
7. Test upgrade by replacing `/Applications/QuietControl.app` with a newer
   build: confirm settings in `~/Library/Application Support/QuietControl/`
   persist and note whether re-granting Bluetooth/Login Items is needed.
8. Test uninstall: turn off Launch at Login, remove from Login Items if listed,
   remove widget, delete `/Applications/QuietControl.app`, optionally delete
   `~/Library/Application Support/QuietControl/`, and verify no leftover
   preferences/log files.
9. Record the exact macOS version/arch, artifact SHA-256, signature/notarization
   status, hardware model/firmware, and what could not be tested. Never
   fabricate screenshots or hardware evidence.

### Ad-hoc rebuild and TCC / Launch at Login reset

Ad-hoc/unsigned signatures change when the app is rebuilt or re-signed. macOS
TCC (Bluetooth permission) and Launch at Login registration can treat the new
binary as a different app identity, so permissions may need to be re-granted.
If Bluetooth connects fail with permission errors after rebuilding:

- Quit QuietControl, open **System Settings → Privacy & Security → Bluetooth**,
  turn QuietControl off/remove it if present, then relaunch and grant the prompt
  again; or reset the app's Bluetooth TCC entry with
  `tccutil reset Bluetooth io.github.narendran-kannan.quietcontrol` where your
  macOS version accepts the Bluetooth service name.
- For Launch at Login, use a copy in `/Applications`; toggle the footer control
  off/on, and remove/re-add QuietControl in **System Settings → General →
  Login Items** if needed.

## 8. Reproducibility limitations

`scripts/bundle.sh` is deterministic **best-effort**: it sets
`COPYFILE_DISABLE=1`, strips `.DS_Store`/AppleDouble/extended attributes,
normalizes bundle mtimes via `SOURCE_DATE_EPOCH` (default `1704067200`), writes
stable plist keys, and verifies lipo architectures. It is not guaranteed to
produce bit-identical artifacts across rebuilds because SwiftPM/compiler/SDK
versions, linker UUIDs, code-signing timestamps/TeamIdentifier, ad-hoc
CodeResources, `hdiutil` DMG metadata/compression, `ditto` ZIP metadata, and
the `CFBundleVersion` (`GITHUB_RUN_NUMBER` in CI) can differ. Verify the tag
commit, published `SHA256SUMS`, plist version, architectures, and signature;
compare semantic contents rather than hashes when rebuilding from source.

## Reporting verification results

When reporting a verification issue, include artifact version/SHA-256, macOS
version/arch, whether `spctl`/`stapler` passed, exact command output (sanitized),
and whether the artifact was ad-hoc or notarized. Follow
[`../SECURITY.md`](../SECURITY.md) for sensitive reports and [`HARDWARE_TESTING.md`](HARDWARE_TESTING.md)
for sanitized hardware evidence.
