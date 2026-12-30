# Mac App Store submission runbook

Status: **preparation**. The notarized Developer ID release (`v1.0.0-rc.2`) is
separate from the Mac App Store build. The Xcode project builds/archives
unsigned, embeds `Metadata.appintents`, and the App Store layout verifier is
ready; the remaining blockers are Apple portal setup (certificates/App
IDs/App Group/app record), a signed archive/export, and App Review artifacts.

Team ID: `QPKM2TY7ZQ`
App bundle ID: `io.github.narendran-kannan.quietcontrol`
Widget bundle ID: `io.github.narendran-kannan.quietcontrol.widget`
App Group ID: `group.io.github.narendran-kannan.quietcontrol`
Deployment target: macOS 14.0

## 1. Apple Developer portal setup (Account Holder)

Do these at [developer.apple.com/account/resources](https://developer.apple.com/account/resources):

1. **Register the App Group**
   - Identifiers → **App Groups** → `+`
   - Description: `QuietControl`
   - Identifier: `group.io.github.narendran-kannan.quietcontrol`

2. **Register the app ID**
   - Identifiers → `+` → **App IDs** → **App**
   - Description: `QuietControl`
   - Bundle ID: Explicit `io.github.narendran-kannan.quietcontrol`
   - Capabilities: enable **App Groups** and assign
     `group.io.github.narendran-kannan.quietcontrol`

3. **Register the widget app ID**
   - Bundle ID: Explicit `io.github.narendran-kannan.quietcontrol.widget`
   - Capabilities: enable **App Groups** and assign the same group

4. **Create certificates** (Certificates → `+`; use a CSR from Keychain Access
   → Certificate Assistant on this Mac, save the `.cer`, double-click to import):
   - **Apple Distribution** — signs the App Store app and widget extension
   - **Mac Installer Distribution** — signs the App Store installer package
   - Note: **Developer ID Application** (already installed) is for notarized
     GitHub/website releases and is not used for App Store signing.
   - Verify both appear with `security find-identity -v`.

5. **App Store Connect app record**
   - [appstoreconnect.apple.com](https://appstoreconnect.apple.com) → Apps → `+` → New App
   - Platform: **macOS**
   - Name: `QuietControl`
   - Primary language: English (U.S.)
   - Bundle ID: `io.github.narendran-kannan.quietcontrol`
   - SKU: `quietcontrol-macos`
   - User Access: Full Access
   - Accept any pending agreements in **Business** if prompted.

After these exist, Xcode automatic signing / manual profiles can sign the
archive. If Xcode cannot fetch profiles automatically, create **App Store**
provisioning profiles for both bundle IDs in the portal (Profiles → `+` →
Distribution → App Store Connect / Mac App Store) and record their names/UUIDs.

## 2. Signed archive and export (run on this Mac)

Local ad-hoc commands (verified):

```sh
# Xcode build + embedded metadata (Debug, local ad-hoc)
xcodebuild -project QuietControl.xcodeproj -scheme QuietControl \
  -configuration Debug -derivedDataPath build/xcode build

# Unsigned archive smoke
xcodebuild archive -project QuietControl.xcodeproj -scheme QuietControl \
  -configuration Release -derivedDataPath build/xcode \
  -archivePath build/xcode/QuietControl.xcarchive CODE_SIGNING_ALLOWED=NO
```

Once the paid-team certificates/profiles/app record exist:

```sh
# Signed archive (automatic signing + Xcode-managed profiles)
xcodebuild archive -project QuietControl.xcodeproj -scheme QuietControl \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath build/xcode \
  -archivePath build/appstore/QuietControl.xcarchive \
  -allowProvisioningUpdates DEVELOPMENT_TEAM=QPKM2TY7ZQ \
  CODE_SIGN_STYLE=Automatic

# Verify App Store layout/signing/entitlements/metadata
./scripts/verify-appstore-archive.sh build/appstore/QuietControl.xcarchive

# Export the App Store package (.pkg) without uploading
xcodebuild -exportArchive -archivePath build/appstore/QuietControl.xcarchive \
  -exportPath build/appstore/export \
  -exportOptionsPlist packaging/appstore/ExportOptions.plist \
  -allowProvisioningUpdates

# Upload with Xcode Organizer/Transporter, or set destination=upload in
# ExportOptions.plist and provide App Store Connect API credentials/account.
```

`MARKETING_VERSION` is numeric `1.0.0` in the Xcode project; increment
`CURRENT_PROJECT_VERSION` for every upload. `verify-appstore-archive.sh` checks
Apple Distribution signing, embedded provisioning profiles, sandbox + Bluetooth
+ App Group entitlements, widget sandbox/App Group entitlements, no CLI helper,
icon/strings/privacy manifest, and `Metadata.appintents`.

## 3. App Store Connect listing copy

Keep **Bose**, **QuietComfort**, **QC Ultra**, and any Bose imagery out of the
app name, subtitle, keywords, and icon. Factual compatibility wording belongs
in the description only, with the non-affiliation disclaimer.

- **Name:** `QuietControl`
- **Subtitle:** `Unofficial headphone controls`
- **Category:** Utilities (secondary: Productivity)
- **Price:** Free (open-source project)
- **Age rating:** 4+
- **Privacy label:** Data Not Collected
- **Privacy policy URL:** use the deployed website privacy page when live; until
  then `https://github.com/narendran-kannan/quietcontrol/blob/main/PRIVACY.md`
- **Support URL:** `https://github.com/narendran-kannan/quietcontrol/issues`
- **Marketing URL:** `https://www.narendran.me/works` (verify live deployment)

**Keywords** (no Bose/QuietComfort/QC Ultra):

```
headphones,bluetooth,equalizer,menu bar,listening modes,automation,shortcuts,privacy,audio,quiet
```

**Description draft:**

> QuietControl is an unofficial, open-source, local-only macOS menu-bar
> controller for compatible headphones. It provides confirmed listening-mode
> switching (Quiet, Aware, Immersion), Immersive Audio, a 3-band EQ with presets,
> battery status, context rules, global hotkeys, Shortcuts actions, a widget,
> and a `quietcontrol://` URL scheme.
>
> Works with Bose QC Ultra Headphones (Gen 1) over Bluetooth Low Energy; other
> models are not yet verified. You need compatible headphones — QuietControl
> does not play audio itself and is not a replacement for Bose's own app.
> QuietControl is not affiliated with, endorsed by, or sponsored by Bose
> Corporation. Bose, QuietComfort, and QC Ultra are trademarks of Bose
> Corporation, used only to describe compatible hardware.
>
> No account, licence, ads, analytics, telemetry, or network calls. Settings
> stay on your Mac. Requires macOS 14 or later.
>
> Source code and issue tracker: https://github.com/narendran-kannan/quietcontrol

Do not mention the CLI or Homebrew in App Store metadata (they are not in the
App Store build). Do not add donation/sponsor links (guideline 3.1.1).

## 4. App Review notes and artifacts

- **Hardware demo video (required):** record the real app connecting to QC Ultra
  Headphones Gen 1 and switching Quiet/Aware/Immersion with the panel visible.
  Attach it to App Review notes; reviewers do not have compatible headphones and
  would otherwise see only "No compatible headphones found".
- **Review notes:** use the template in [`APP_STORE.md`](APP_STORE.md), stating:
  no network/data collection; frontmost-app and microphone-in-use signals are
  in-memory only for user-created rules; widget snapshot is local in the App
  Group; clean-room interoperability with an unpublished local Bluetooth
  protocol; no Bose code/assets/servers; not affiliated with Bose.
- **Screenshots:** capture from the real app on real hardware (do not fabricate).
  Suggested macOS sizes: 1440×900 and 2880×1800 (or 1280×800 / 2560×1600).
- **Optional follow-up:** a clearly labeled "Demo mode (simulated headphones)"
  built on `VirtualHeadphone` for reviewers, visible only when explicitly
  enabled; not implemented yet. Until then the real-hardware video is required.

## 5. Post-upload smoke checks (signed App Store build)

- Launch from /Applications; verify sandbox container creation and Bluetooth
  TCC prompt + Gen 1 connection.
- Modes, EQ, Immersive, battery, rules, hotkeys, Launch at Login toggle.
- Widget gallery install + App Group snapshot read/write + timeline reload.
- Shortcuts action discovery and execution (embedded `Metadata.appintents`).
- Classic RFCOMM fallback / CoreAudio default-output switching / microphone
  in-use detection under sandbox.
- Settings migration note: sandboxed builds use their container, so GitHub
  release settings do not carry over automatically.
