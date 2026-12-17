#!/usr/bin/env bash
#
# Assemble build/QuietControl.app from the SwiftPM release build.
#
# Signing behaviour (documented contract):
#   default            ad-hoc signature (`codesign --sign -`) unless credentials exist
#   --no-sign          skip credential lookup and ad-hoc sign; never uses a Developer ID
#   --unsigned         do not run codesign at all (the bundle is left unsigned)
#   --identity <name>  sign with the given codesign identity, hardened runtime + timestamp
#   DEVELOPMENT_TEAM   when set (and no identity/--no-sign), use a matching signing
#                      identity for the team if one is installed; otherwise ad-hoc
#   SIGNING_IDENTITY   same as --identity (environment form)
#
# Environment overrides:
#   QUIETCONTROL_VERSION      CFBundleShortVersionString (default 0.1.0)
#   QUIETCONTROL_BUILD_NUMBER CFBundleVersion            (default 1)
#
# The script needs only the Xcode Command Line Tools: `swift`, `plutil`, `codesign`.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${ROOT_DIR}/build"
APP_NAME="QuietControl"
# SwiftPM product name for the app target (kept distinct from the lowercase
# `quietcontrol` CLI product because macOS APFS is case-insensitive).
APP_PRODUCT="QuietControlApp"
CLI_PRODUCT="quietcontrol"
WIDGET_PRODUCT="QuietControlWidget"
APP_DIR="${BUILD_DIR}/${APP_NAME}.app"
WIDGET_APPEX="${APP_DIR}/Contents/PlugIns/${WIDGET_PRODUCT}.appex"
BUNDLE_ID="io.github.narendran-kannan.quietcontrol"
WIDGET_BUNDLE_ID="${BUNDLE_ID}.widget"
VERSION="${QUIETCONTROL_VERSION:-0.1.0}"
BUILD_NUMBER="${QUIETCONTROL_BUILD_NUMBER:-1}"
MIN_MACOS="14.0"

SIGN_MODE="auto"          # auto | adhoc | unsigned | identity
SIGNING_IDENTITY_VALUE="${SIGNING_IDENTITY:-}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Builds the release app + CLI binaries and assembles ${APP_DIR#"${ROOT_DIR}/"}.

Options:
  --no-sign            ad-hoc sign without looking for Developer ID credentials
  --unsigned           skip codesign entirely (unsigned bundle)
  --identity <name>    codesign identity to use (implies hardened runtime signing)
  -h, --help           show this help

Environment:
  DEVELOPMENT_TEAM     team ID used to find an installed signing identity
  SIGNING_IDENTITY     alternative to --identity
  QUIETCONTROL_VERSION, QUIETCONTROL_BUILD_NUMBER
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-sign)
      SIGN_MODE="adhoc"
      shift
      ;;
    --unsigned)
      SIGN_MODE="unsigned"
      shift
      ;;
    --identity)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --identity needs a value" >&2
        exit 2
      fi
      SIGNING_IDENTITY_VALUE="$2"
      SIGN_MODE="identity"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$SIGN_MODE" == "auto" ]]; then
  if [[ -n "$SIGNING_IDENTITY_VALUE" ]]; then
    SIGN_MODE="identity"
  elif [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    # Find an installed codesigning identity for the requested team. The output of
    # `security find-identity` looks like: 1) HASH "Developer ID Application: X (TEAM)"
    match="$(security find-identity -v -p codesigning 2>/dev/null \
      | grep -F "(${DEVELOPMENT_TEAM})" \
      | head -n 1 \
      | sed -E 's/^[[:space:]]*[0-9]+\)[[:space:]]+[A-F0-9]+[[:space:]]+"(.*)"$/\1/')"
    if [[ -n "$match" && "$match" != *"(${DEVELOPMENT_TEAM})"* ]]; then
      SIGNING_IDENTITY_VALUE="$match"
      SIGN_MODE="identity"
      echo "Using signing identity for team ${DEVELOPMENT_TEAM}: ${SIGNING_IDENTITY_VALUE}"
    else
      echo "warning: DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM} set but no matching identity found; signing ad-hoc" >&2
      SIGN_MODE="adhoc"
    fi
  else
    SIGN_MODE="adhoc"
  fi
fi

echo "==> Building ${APP_NAME} and ${CLI_PRODUCT} (release)"
swift build --configuration release --package-path "$ROOT_DIR" --product "$APP_PRODUCT"
swift build --configuration release --package-path "$ROOT_DIR" --product "$CLI_PRODUCT"

# WidgetKit extension: built with SwiftPM/CLT (WidgetKit + SwiftUI are part of
# the macOS SDK). If a toolchain cannot build it, skip the appex rather than
# embedding a broken extension; the documented Xcode path remains available.
echo "==> Building ${WIDGET_PRODUCT} widget extension (release)"
WIDGET_BUILT=0
if swift build --configuration release --package-path "$ROOT_DIR" --product "$WIDGET_PRODUCT"; then
  WIDGET_BUILT=1
else
  echo "warning: ${WIDGET_PRODUCT} failed to build; continuing without widget extension" >&2
fi

BIN_DIR="$(swift build --configuration release --package-path "$ROOT_DIR" --show-bin-path)"
BINARY="${BIN_DIR}/${APP_PRODUCT}"
if [[ ! -x "$BINARY" ]]; then
  echo "error: release binary not found at ${BINARY}" >&2
  exit 1
fi
CLI_BINARY="${BIN_DIR}/${CLI_PRODUCT}"
if [[ ! -x "$CLI_BINARY" ]]; then
  echo "error: release CLI binary not found at ${CLI_BINARY}" >&2
  exit 1
fi
WIDGET_BINARY="${BIN_DIR}/${WIDGET_PRODUCT}"
if [[ "$WIDGET_BUILT" == "1" && ! -x "$WIDGET_BINARY" ]]; then
  echo "error: release widget binary not found at ${WIDGET_BINARY}" >&2
  exit 1
fi

echo "==> Assembling ${APP_DIR}"
rm -rf "$APP_DIR"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Helpers" \
  "${APP_DIR}/Contents/Resources"
cp "$BINARY" "${APP_DIR}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_DIR}/Contents/MacOS/${APP_NAME}"
# The CLI lives in Contents/Helpers, not Contents/MacOS: APFS is
# case-insensitive, so `quietcontrol` and `QuietControl` cannot coexist as
# separate files in the same directory (the CLI would overwrite the app).
cp "$CLI_BINARY" "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
chmod +x "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"

# SwiftPM emits localized resources into a resource bundle next to the binary
# (e.g. QuietControl_QuietControl.bundle/en.lproj/Localizable.strings). Copy the
# whole bundle for Bundle.module lookups and mirror the lproj into the standard
# Contents/Resources location for main-bundle localization.
RESOURCE_BUNDLE="${BIN_DIR}/${APP_NAME}_${APP_NAME}.bundle"
if [[ -d "$RESOURCE_BUNDLE" ]]; then
  cp -R "$RESOURCE_BUNDLE" "${APP_DIR}/Contents/Resources/"
  LPROJ_SRC="${RESOURCE_BUNDLE}/Contents/Resources/en.lproj"
  if [[ ! -d "$LPROJ_SRC" ]]; then
    LPROJ_SRC="${RESOURCE_BUNDLE}/en.lproj"
  fi
  if [[ -d "$LPROJ_SRC" ]]; then
    cp -R "$LPROJ_SRC" "${APP_DIR}/Contents/Resources/"
  fi
else
  echo "error: resource bundle not found at ${RESOURCE_BUNDLE}" >&2
  exit 1
fi

cat > "${APP_DIR}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
  </array>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_MACOS}</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSBluetoothAlwaysUsageDescription</key>
  <string>QuietControl connects to your Bose headphones and earbuds over Bluetooth to read and change listening modes, battery and audio settings.</string>
  <key>NSBluetoothPeripheralUsageDescription</key>
  <string>QuietControl connects to your Bose headphones and earbuds over Bluetooth to read and change listening modes, battery and audio settings.</string>
  <key>NSHumanReadableCopyright</key>
  <string>MIT licensed. Not affiliated with Bose Corporation.</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>${BUNDLE_ID}</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>quietcontrol</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
PLIST

plutil -lint "${APP_DIR}/Contents/Info.plist" >/dev/null

if [[ "$WIDGET_BUILT" == "1" ]]; then
  echo "==> Assembling widget extension ${WIDGET_APPEX#"${ROOT_DIR}/"}"
  mkdir -p "${WIDGET_APPEX}/Contents/MacOS" "${WIDGET_APPEX}/Contents/Resources"
  cp "$WIDGET_BINARY" "${WIDGET_APPEX}/Contents/MacOS/${WIDGET_PRODUCT}"
  chmod +x "${WIDGET_APPEX}/Contents/MacOS/${WIDGET_PRODUCT}"
  printf 'XPC!????' > "${WIDGET_APPEX}/Contents/PkgInfo"
  cat > "${WIDGET_APPEX}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME} Widget</string>
  <key>CFBundleExecutable</key>
  <string>${WIDGET_PRODUCT}</string>
  <key>CFBundleIdentifier</key>
  <string>${WIDGET_BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${WIDGET_PRODUCT}</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_MACOS}</string>
  <key>NSExtension</key>
  <dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.widgetkit-extension</string>
  </dict>
</dict>
</plist>
PLIST
  plutil -lint "${WIDGET_APPEX}/Contents/Info.plist" >/dev/null
fi

case "$SIGN_MODE" in
  identity)
    echo "==> Signing with identity: ${SIGNING_IDENTITY_VALUE}"
    codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY_VALUE" \
      "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
    if [[ "$WIDGET_BUILT" == "1" ]]; then
      codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY_VALUE" \
        "$WIDGET_APPEX"
    fi
    codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY_VALUE" "$APP_DIR"
    ;;
  adhoc)
    echo "==> Signing ad-hoc (no Developer ID)"
    codesign --force --sign - --timestamp=none "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
    if [[ "$WIDGET_BUILT" == "1" ]]; then
      codesign --force --sign - --timestamp=none "$WIDGET_APPEX"
    fi
    codesign --force --sign - --timestamp=none "$APP_DIR"
    ;;
  unsigned)
    echo "==> Skipping codesign (--unsigned)"
    ;;
  *)
    echo "error: internal signing mode ${SIGN_MODE}" >&2
    exit 1
    ;;
esac

echo "==> Verifying bundle layout"
[[ -x "${APP_DIR}/Contents/MacOS/${APP_NAME}" ]] || { echo "error: missing executable" >&2; exit 1; }
[[ -x "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}" ]] || {
  echo "error: missing CLI executable" >&2; exit 1
}
# Guard against the case-insensitive APFS collision where copying the CLI
# would overwrite the app executable (both used to land in Contents/MacOS).
if cmp -s "${APP_DIR}/Contents/MacOS/${APP_NAME}" "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"; then
  echo "error: app and CLI executables are identical" >&2
  exit 1
fi
[[ -f "${APP_DIR}/Contents/Info.plist" ]] || { echo "error: missing Info.plist" >&2; exit 1; }
[[ -f "${APP_DIR}/Contents/Resources/en.lproj/Localizable.strings" ]] || {
  echo "error: missing localized strings catalog" >&2; exit 1
}

if [[ "$SIGN_MODE" != "unsigned" ]]; then
  codesign --verify --deep --strict "$APP_DIR"
  echo "    signature: valid ($SIGN_MODE)"
fi

# App Intents metadata: Xcode's appintentsmetadataprocessor is not part of the
# Command Line Tools, and SwiftPM does not invoke it. Detect it so CLT-only
# builds say so honestly instead of pretending Shortcuts actions are indexed.
if command -v xcrun >/dev/null 2>&1 && xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
  echo "info: appintentsmetadataprocessor is available. SwiftPM does not run the Xcode ExtractAppIntentsMetadata build phase automatically; use the documented Xcode app-target build to embed Metadata.appintents (see docs/APP_INTENTS.md)."
else
  echo "info: appintentsmetadataprocessor unavailable (CLT-only toolchain); App Intents types are compiled/tested but Shortcuts metadata is not embedded. See docs/APP_INTENTS.md for the Xcode build steps."
fi

echo "==> Done: ${APP_DIR}"
