#!/usr/bin/env bash
#
# Verify a signed Mac App Store archive created from QuietControl.xcodeproj:
#   xcodebuild archive ... -archivePath build/appstore/QuietControl.xcarchive
#
# Checks the App Store layout/signing invariants: numeric marketing version,
# no CLI helper, embedded widget, PrivacyInfo in app + widget, App Intents
# metadata, App Sandbox + Bluetooth + App Group entitlements (app) and App
# Sandbox + App Group (widget), no network/microphone/Apple Events entitlements,
# provisioning profiles present, icon/catalog, and codesign deep-strict verify.

set -euo pipefail

ARCHIVE="${1:-}"
if [[ -z "$ARCHIVE" || "$ARCHIVE" == "-h" || "$ARCHIVE" == "--help" ]]; then
  cat <<EOF
Usage: $(basename "$0") <path/to/QuietControl.xcarchive>

Verifies the archived QuietControl.app and embedded QuietControlWidget.appex for
Mac App Store submission readiness. Exits non-zero on the first failure.
EOF
  [[ -n "$ARCHIVE" ]] && exit 0
  exit 2
fi

fail() {
  echo "error: $*" >&2
  exit 1
}

[[ -d "$ARCHIVE" ]] || fail "archive not found: $ARCHIVE"
APP="$ARCHIVE/Products/Applications/QuietControl.app"
WIDGET="$APP/Contents/PlugIns/QuietControlWidget.appex"
[[ -d "$APP" ]] || fail "archived app missing: $APP"
[[ -d "$WIDGET" ]] || fail "widget extension missing: $WIDGET"

plutil -lint "$APP/Contents/Info.plist" >/dev/null || fail "invalid app Info.plist"
plutil -lint "$WIDGET/Contents/Info.plist" >/dev/null || fail "invalid widget Info.plist"

# Version / privacy / icon / URL scheme / app group key.
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "marketing version is not numeric X.Y.Z: $VERSION"
BUILD="$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")"
[[ "$BUILD" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "build number is not numeric: $BUILD"
[[ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" == "io.github.narendran-kannan.quietcontrol" ]] \
  || fail "unexpected app bundle id"
[[ "$(plutil -extract CFBundleIdentifier raw "$WIDGET/Contents/Info.plist")" == "io.github.narendran-kannan.quietcontrol.widget" ]] \
  || fail "unexpected widget bundle id"
[[ "$(plutil -extract ITSAppUsesNonExemptEncryption raw "$APP/Contents/Info.plist")" == "false" ]] \
  || fail "ITSAppUsesNonExemptEncryption must be false"
[[ "$(plutil -extract CFBundleIconName raw "$APP/Contents/Info.plist")" == "AppIcon" ]] \
  || fail "CFBundleIconName must be AppIcon"
[[ "$(plutil -extract LSUIElement raw "$APP/Contents/Info.plist")" == "true" ]] \
  || fail "LSUIElement must be true"
! plutil -extract NSBluetoothPeripheralUsageDescription raw "$APP/Contents/Info.plist" >/dev/null 2>&1 \
  || fail "obsolete NSBluetoothPeripheralUsageDescription is present"
plutil -extract NSBluetoothAlwaysUsageDescription raw "$APP/Contents/Info.plist" >/dev/null \
  || fail "NSBluetoothAlwaysUsageDescription missing"
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$APP/Contents/Info.plist")" == "quietcontrol" ]] \
  || fail "quietcontrol URL scheme missing"
APP_GROUP="$(plutil -extract QuietControlAppGroup raw "$APP/Contents/Info.plist")"
[[ -n "$APP_GROUP" && "$APP_GROUP" != *'$('* ]] || fail "app QuietControlAppGroup not expanded: $APP_GROUP"
[[ "$(plutil -extract QuietControlAppGroup raw "$WIDGET/Contents/Info.plist")" == "$APP_GROUP" ]] \
  || fail "widget QuietControlAppGroup does not match app group '$APP_GROUP'"
[[ "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$WIDGET/Contents/Info.plist")" == "com.apple.widgetkit-extension" ]] \
  || fail "widget extension point missing"

# App Store layout: no CLI helper, icon/resources/metadata present.
[[ ! -e "$APP/Contents/Helpers/quietcontrol" ]] || fail "CLI helper must not be in the App Store build"
[[ -f "$APP/Contents/Resources/PrivacyInfo.xcprivacy" ]] || fail "app PrivacyInfo.xcprivacy missing"
[[ -f "$WIDGET/Contents/Resources/PrivacyInfo.xcprivacy" ]] || fail "widget PrivacyInfo.xcprivacy missing"
plutil -lint "$APP/Contents/Resources/PrivacyInfo.xcprivacy" >/dev/null
[[ -f "$APP/Contents/Resources/AppIcon.icns" || -f "$APP/Contents/Resources/Assets.car" ]] \
  || fail "compiled app icon resources missing"
[[ -f "$APP/Contents/Resources/en.lproj/Localizable.strings" ]] || fail "localized strings missing"
[[ -f "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" ]] \
  || fail "App Intents metadata missing (Metadata.appintents)"
grep -q '"SetListeningModeIntent"' "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" \
  || fail "App Intents metadata missing SetListeningModeIntent"
grep -q '"SetEQPresetIntent"' "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" \
  || fail "App Intents metadata missing SetEQPresetIntent"

# Signing / provisioning.
codesign --verify --deep --strict --verbose=2 "$APP" >/dev/null || fail "codesign verification failed"
APP_SIGN="$(codesign -dv --verbose=2 "$APP" 2>&1 || true)"
WIDGET_SIGN="$(codesign -dv --verbose=2 "$WIDGET" 2>&1 || true)"
printf '%s\n' "$APP_SIGN" | grep -q '^Authority=Apple Distribution' \
  || fail "app is not signed with an Apple Distribution certificate"
printf '%s\n' "$WIDGET_SIGN" | grep -q '^Authority=Apple Distribution' \
  || fail "widget is not signed with an Apple Distribution certificate"
[[ -f "$APP/Contents/embedded.provisionprofile" ]] || fail "app embedded.provisionprofile missing"
[[ -f "$WIDGET/Contents/embedded.provisionprofile" ]] || fail "widget embedded.provisionprofile missing"

# Entitlements: check exact set via plist extraction from codesign.
APP_ENT="$(mktemp "${TMPDIR:-/tmp}/qc-app-ent.XXXXXX")"
WIDGET_ENT="$(mktemp "${TMPDIR:-/tmp}/qc-widget-ent.XXXXXX")"
cleanup() { rm -f "$APP_ENT" "$WIDGET_ENT"; }
trap cleanup EXIT
codesign -d --entitlements :- "$APP" 2>/dev/null > "$APP_ENT"
codesign -d --entitlements :- "$WIDGET" 2>/dev/null > "$WIDGET_ENT"
[[ -s "$APP_ENT" ]] || fail "could not extract app entitlements"
[[ -s "$WIDGET_ENT" ]] || fail "could not extract widget entitlements"
plutil -lint "$APP_ENT" >/dev/null || fail "app entitlements are not a valid plist"
plutil -lint "$WIDGET_ENT" >/dev/null || fail "widget entitlements are not a valid plist"

python3 - "$APP_ENT" "$WIDGET_ENT" "$APP_GROUP" <<'PY'
import plistlib
import sys

app_path, widget_path, app_group = sys.argv[1:4]

with open(app_path, "rb") as fh:
    app = plistlib.load(fh)
with open(widget_path, "rb") as fh:
    widget = plistlib.load(fh)

forbidden_app = {
    "com.apple.security.network.client",
    "com.apple.security.network.server",
    "com.apple.security.device.audio-input",
    "com.apple.security.device.microphone",
    "com.apple.security.device.camera",
    "com.apple.security.automation.apple-events",
    "com.apple.security.files.user-selected.read-write",
    "com.apple.security.get-task-allow",
}
forbidden_widget = {
    "com.apple.security.device.bluetooth",
    "com.apple.security.network.client",
    "com.apple.security.network.server",
    "com.apple.security.device.audio-input",
    "com.apple.security.device.microphone",
    "com.apple.security.device.camera",
    "com.apple.security.automation.apple-events",
    "com.apple.security.get-task-allow",
}

def fail(msg):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)

if app.get("com.apple.security.app-sandbox") is not True:
    fail(f"app entitlements: app-sandbox is {app.get('com.apple.security.app-sandbox')!r} (expected True)")
if app.get("com.apple.security.device.bluetooth") is not True:
    fail(f"app entitlements: bluetooth is {app.get('com.apple.security.device.bluetooth')!r} (expected True)")
if app.get("com.apple.security.application-groups") != [app_group]:
    fail(f"app entitlements: application-groups is {app.get('com.apple.security.application-groups')!r} (expected [{app_group!r}])")
for key in forbidden_app:
    if key in app:
        fail(f"app entitlements: forbidden entitlement {key} present")
if app.get("com.apple.application-identifier") != "QPKM2TY7ZQ.io.github.narendran-kannan.quietcontrol":
    fail(f"app entitlements: unexpected application-identifier {app.get('com.apple.application-identifier')!r}")

if widget.get("com.apple.security.app-sandbox") is not True:
    fail(f"widget entitlements: app-sandbox is {widget.get('com.apple.security.app-sandbox')!r} (expected True)")
if widget.get("com.apple.security.application-groups") != [app_group]:
    fail(f"widget entitlements: application-groups is {widget.get('com.apple.security.application-groups')!r} (expected [{app_group!r}])")
for key in forbidden_widget:
    if key in widget:
        fail(f"widget entitlements: forbidden entitlement {key} present")
if widget.get("com.apple.application-identifier") != "QPKM2TY7ZQ.io.github.narendran-kannan.quietcontrol.widget":
    fail(f"widget entitlements: unexpected application-identifier {widget.get('com.apple.application-identifier')!r}")

allowed_app = {
    "com.apple.application-identifier",
    "com.apple.developer.team-identifier",
    "com.apple.security.app-sandbox",
    "com.apple.security.application-groups",
    "com.apple.security.device.bluetooth",
}
allowed_widget = {
    "com.apple.application-identifier",
    "com.apple.developer.team-identifier",
    "com.apple.security.app-sandbox",
    "com.apple.security.application-groups",
}
extra_app = set(app) - allowed_app
extra_widget = set(widget) - allowed_widget
if extra_app:
    fail(f"app entitlements: unexpected entitlements {sorted(extra_app)}")
if extra_widget:
    fail(f"widget entitlements: unexpected entitlements {sorted(extra_widget)}")
PY

echo "App Store archive verification passed:"
echo "    version/build: $VERSION ($BUILD)"
echo "    app group: $APP_GROUP"
echo "    signing: Apple Distribution (app + widget), provisioning profiles embedded"
echo "    entitlements: sandbox + Bluetooth + App Group (app); sandbox + App Group (widget)"
echo "    metadata: Metadata.appintents present; CLI helper absent"
