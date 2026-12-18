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
# Mac App Store / sandboxed layout (`--app-store`):
#   - requires a numeric X.Y.Z version (no -rc/+build suffix), because App Store
#     Connect rejects CFBundleShortVersionString values like 1.0.0-rc.1
#   - omits Contents/Helpers/quietcontrol (Terminal-launched executables cannot
#     inherit the App Sandbox and /usr/bin/open is not allowed for App Store)
#   - adds the App Sandbox + Bluetooth + App Group entitlements from
#     packaging/appstore/entitlements and records the App Group identifier in
#     both Info.plist files (`QuietControlAppGroup`)
#   - embeds AppIcon.icns and PrivacyInfo.xcprivacy
#   - QUIETCONTROL_APP_GROUP selects the App Group ID (default
#     group.io.github.narendran-kannan.quietcontrol; must match the identifier
#     registered in the provisioning profile)
#   - Ad-hoc/--no-sign builds in this mode are layout/smoke-test only; a real
#     Mac App Store archive still requires Xcode + Apple Distribution signing,
#     provisioning profiles and Mac Installer Distribution packaging.
#
# Architecture:
#   --arch native      native host architecture (default; fast local/CI builds)
#   --arch arm64       arm64-only build (compiled for macOS 14 deployment target)
#   --arch x86_64      x86_64-only build (compiled for macOS 14 deployment target)
#   --arch universal   arm64 + x86_64 thin builds combined with lipo; every
#                      executable in the app/CLI/widget is verified with `lipo -archs`
#   QUIETCONTROL_ARCH  environment form of --arch
#
# Environment overrides:
#   QUIETCONTROL_VERSION      CFBundleShortVersionString (precedence over tag/env)
#   QUIETCONTROL_BUILD_NUMBER CFBundleVersion
#   QUIETCONTROL_APP_GROUP    App Group ID written into App Store builds
#   GITHUB_REF_TYPE=tag + GITHUB_REF_NAME=vX.Y.Z derive the version when unset
#   GITHUB_RUN_NUMBER         used as CFBundleVersion when unset
#   SOURCE_DATE_EPOCH         timestamp used to normalize bundle contents
#                             (default 1704067200 = 2024-01-01T00:00:00Z)
#
# The script needs only the Xcode Command Line Tools: `swift`, `lipo`, `plutil`,
# `codesign`. Universal builds use per-architecture `swift build --triple`
# scratch directories under .build/arch/<arch> and `lipo` to combine binaries.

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
MIN_MACOS="14.0"

ARCH_MODE="${QUIETCONTROL_ARCH:-native}"
SIGN_MODE="auto"          # auto | adhoc | unsigned | identity
SIGNING_IDENTITY_VALUE="${SIGNING_IDENTITY:-}"
APP_STORE_MODE=0
APP_GROUP_ID="${QUIETCONTROL_APP_GROUP:-group.io.github.narendran-kannan.quietcontrol}"
ENTITLEMENTS_DIR=""
cleanup_entitlements() {
  if [[ -n "$ENTITLEMENTS_DIR" ]]; then
    rm -rf "$ENTITLEMENTS_DIR"
  fi
}
trap cleanup_entitlements EXIT

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Builds the release app + CLI binaries and assembles ${APP_DIR#"${ROOT_DIR}/"}.

Options:
  --arch <mode>        native (default) | arm64 | x86_64 | universal
  --no-sign            ad-hoc sign without looking for Developer ID credentials
  --unsigned           skip codesign entirely (unsigned bundle)
  --identity <name>    codesign identity to use (implies hardened runtime signing)
  --app-store          build the sandboxed Mac App Store layout (numeric X.Y.Z
                       version, app/widget entitlements + App Group, icon,
                       privacy manifest, no CLI helper)
  -h, --help           show this help

Environment:
  QUIETCONTROL_ARCH    alternative to --arch
  DEVELOPMENT_TEAM     team ID used to find an installed signing identity
  SIGNING_IDENTITY     alternative to --identity
  QUIETCONTROL_VERSION, QUIETCONTROL_BUILD_NUMBER
  QUIETCONTROL_APP_GROUP  App Group ID for --app-store builds (default
                       group.io.github.narendran-kannan.quietcontrol)
  SOURCE_DATE_EPOCH    normalized timestamp for bundle contents
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --arch needs a value (native|arm64|x86_64|universal)" >&2
        exit 2
      fi
      ARCH_MODE="$2"
      shift 2
      ;;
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
    --app-store)
      APP_STORE_MODE=1
      shift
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

case "$ARCH_MODE" in
  native)
    HOST_ARCH="$(uname -m)"
    case "$HOST_ARCH" in
      arm64|x86_64) TARGET_ARCH="$HOST_ARCH" ;;
      *)
        echo "error: unsupported host architecture ${HOST_ARCH}; use --arch arm64|x86_64|universal" >&2
        exit 2
        ;;
    esac
    ;;
  arm64|x86_64)
    TARGET_ARCH="$ARCH_MODE"
    ;;
  universal)
    TARGET_ARCH="universal"
    ;;
  *)
    echo "error: unsupported architecture '${ARCH_MODE}' (expected native|arm64|x86_64|universal)" >&2
    exit 2
    ;;
esac

# Version/build resolution: explicit env wins, then a v* GitHub tag or exact git
# tag, then the release-candidate 1.0.0-rc.1 / 1 fallback used by unbundled development.
resolve_version() {
  if [[ -n "${QUIETCONTROL_VERSION:-}" ]]; then
    printf '%s' "${QUIETCONTROL_VERSION}"
    return
  fi
  local candidate=""
  if [[ "${GITHUB_REF_TYPE:-}" == "tag" && "${GITHUB_REF_NAME:-}" == v* ]]; then
    candidate="${GITHUB_REF_NAME#v}"
  else
    local tag=""
    tag="$(git -C "$ROOT_DIR" describe --tags --exact-match 2>/dev/null || true)"
    if [[ "$tag" == v* ]]; then
      candidate="${tag#v}"
    fi
  fi
  if [[ -n "$candidate" && "$candidate" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]]; then
    printf '%s' "$candidate"
    return
  fi
  printf '%s' "1.0.0-rc.1"
}

resolve_build_number() {
  if [[ -n "${QUIETCONTROL_BUILD_NUMBER:-}" ]]; then
    printf '%s' "${QUIETCONTROL_BUILD_NUMBER}"
    return
  fi
  if [[ "${GITHUB_RUN_NUMBER:-}" =~ ^[0-9]+$ ]]; then
    printf '%s' "${GITHUB_RUN_NUMBER}"
    return
  fi
  printf '%s' "1"
}

VERSION="$(resolve_version)"
BUILD_NUMBER="$(resolve_build_number)"
if [[ ! "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]]; then
  echo "error: invalid version '${VERSION}' (use SemVer characters such as 1.0.0)" >&2
  exit 2
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
  echo "error: invalid build number '${BUILD_NUMBER}' (expected digits, optionally dot-separated)" >&2
  exit 2
fi
if [[ "$APP_STORE_MODE" == "1" ]]; then
  if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: --app-store requires a numeric X.Y.Z version (no -rc/+build suffix); got '${VERSION}'" >&2
    exit 2
  fi
  if [[ ! "$APP_GROUP_ID" =~ ^(group\.)?[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then
    echo "error: invalid QUIETCONTROL_APP_GROUP '${APP_GROUP_ID}'" >&2
    exit 2
  fi
fi
SOURCE_DATE_EPOCH_VALUE="${SOURCE_DATE_EPOCH:-1704067200}"
if [[ ! "$SOURCE_DATE_EPOCH_VALUE" =~ ^[0-9]+$ ]]; then
  echo "error: SOURCE_DATE_EPOCH must be a non-negative integer" >&2
  exit 2
fi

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

export COPYFILE_DISABLE=1

echo "==> Building ${APP_NAME} ${VERSION} (${BUILD_NUMBER}), architecture ${TARGET_ARCH}"

ARCH_SCRATCH_BASE="${ROOT_DIR}/.build/arch"
FAT_BIN_DIR="${BUILD_DIR}/bundle-bin-${ARCH_MODE}"
rm -rf "$FAT_BIN_DIR"
mkdir -p "$FAT_BIN_DIR"

ARM_BIN_DIR=""
ARM_WIDGET_OK=0
X86_BIN_DIR=""
X86_WIDGET_OK=0
NATIVE_BIN_DIR=""
NATIVE_WIDGET_OK=0
WIDGET_BUILT=0

build_native_products() {
  echo "==> Building ${APP_NAME} and ${CLI_PRODUCT} (release, native)"
  swift build --configuration release --package-path "$ROOT_DIR" --product "$APP_PRODUCT"
  if [[ "$APP_STORE_MODE" != "1" ]]; then
    swift build --configuration release --package-path "$ROOT_DIR" --product "$CLI_PRODUCT"
  fi

  # WidgetKit extension: built with SwiftPM/CLT (WidgetKit + SwiftUI are part of
  # the macOS SDK). If a toolchain cannot build it, skip the appex rather than
  # embedding a broken extension; the documented Xcode path remains available.
  echo "==> Building ${WIDGET_PRODUCT} widget extension (release, native)"
  if swift build --configuration release --package-path "$ROOT_DIR" --product "$WIDGET_PRODUCT"; then
    NATIVE_WIDGET_OK=1
  else
    NATIVE_WIDGET_OK=0
    echo "warning: ${WIDGET_PRODUCT} failed to build; continuing without widget extension" >&2
  fi

  NATIVE_BIN_DIR="$(swift build --configuration release --package-path "$ROOT_DIR" --show-bin-path | tail -n 1)"
}

build_arch_products() {
  local arch="$1"
  local triple="${arch}-apple-macosx${MIN_MACOS}"
  local scratch="${ARCH_SCRATCH_BASE}/${arch}"
  local widget_ok=0

  echo "==> Building ${APP_NAME} and ${CLI_PRODUCT} (release, ${arch})"
  swift build --configuration release --package-path "$ROOT_DIR" \
    --triple "$triple" --scratch-path "$scratch" --product "$APP_PRODUCT"
  if [[ "$APP_STORE_MODE" != "1" ]]; then
    swift build --configuration release --package-path "$ROOT_DIR" \
      --triple "$triple" --scratch-path "$scratch" --product "$CLI_PRODUCT"
  fi

  echo "==> Building ${WIDGET_PRODUCT} widget extension (release, ${arch})"
  if swift build --configuration release --package-path "$ROOT_DIR" \
    --triple "$triple" --scratch-path "$scratch" --product "$WIDGET_PRODUCT"; then
    widget_ok=1
  else
    widget_ok=0
    echo "warning: ${WIDGET_PRODUCT} failed to build for ${arch}; continuing without widget extension" >&2
  fi

  local bin_dir
  bin_dir="$(swift build --configuration release --package-path "$ROOT_DIR" \
    --triple "$triple" --scratch-path "$scratch" --show-bin-path | tail -n 1)"
  if [[ "$arch" == "arm64" ]]; then
    ARM_BIN_DIR="$bin_dir"
    ARM_WIDGET_OK="$widget_ok"
  else
    X86_BIN_DIR="$bin_dir"
    X86_WIDGET_OK="$widget_ok"
  fi
}

if [[ "$ARCH_MODE" == "native" ]]; then
  build_native_products
  PRIMARY_BIN_DIR="$NATIVE_BIN_DIR"
  WIDGET_BUILT="$NATIVE_WIDGET_OK"
else
  if [[ "$ARCH_MODE" == "universal" ]]; then
    build_arch_products arm64
    build_arch_products x86_64
  elif [[ "$TARGET_ARCH" == "arm64" ]]; then
    build_arch_products arm64
  else
    build_arch_products x86_64
  fi

  if [[ "$TARGET_ARCH" == "arm64" ]]; then
    PRIMARY_BIN_DIR="$ARM_BIN_DIR"
    WIDGET_BUILT="$ARM_WIDGET_OK"
  elif [[ "$TARGET_ARCH" == "x86_64" ]]; then
    PRIMARY_BIN_DIR="$X86_BIN_DIR"
    WIDGET_BUILT="$X86_WIDGET_OK"
  else
    PRIMARY_BIN_DIR="$ARM_BIN_DIR"
    if [[ "$ARM_WIDGET_OK" == "1" && "$X86_WIDGET_OK" == "1" ]]; then
      WIDGET_BUILT=1
    else
      WIDGET_BUILT=0
      echo "warning: ${WIDGET_PRODUCT} was not built for both architectures; omitting it from the universal bundle" >&2
    fi
  fi

  if [[ "$TARGET_ARCH" == "universal" ]]; then
    echo "==> Combining architectures with lipo (arm64 + x86_64)"
    lipo -create "${ARM_BIN_DIR}/${APP_PRODUCT}" "${X86_BIN_DIR}/${APP_PRODUCT}" \
      -output "${FAT_BIN_DIR}/${APP_PRODUCT}"
    chmod +x "${FAT_BIN_DIR}/${APP_PRODUCT}"
    if [[ "$APP_STORE_MODE" != "1" ]]; then
      lipo -create "${ARM_BIN_DIR}/${CLI_PRODUCT}" "${X86_BIN_DIR}/${CLI_PRODUCT}" \
        -output "${FAT_BIN_DIR}/${CLI_PRODUCT}"
      chmod +x "${FAT_BIN_DIR}/${CLI_PRODUCT}"
    fi
    if [[ "$WIDGET_BUILT" == "1" ]]; then
      lipo -create "${ARM_BIN_DIR}/${WIDGET_PRODUCT}" "${X86_BIN_DIR}/${WIDGET_PRODUCT}" \
        -output "${FAT_BIN_DIR}/${WIDGET_PRODUCT}"
      chmod +x "${FAT_BIN_DIR}/${WIDGET_PRODUCT}"
    fi
  fi
fi

if [[ "$ARCH_MODE" == "native" || "$TARGET_ARCH" != "universal" ]]; then
  BINARY="${PRIMARY_BIN_DIR}/${APP_PRODUCT}"
  CLI_BINARY="${PRIMARY_BIN_DIR}/${CLI_PRODUCT}"
  WIDGET_BINARY="${PRIMARY_BIN_DIR}/${WIDGET_PRODUCT}"
else
  BINARY="${FAT_BIN_DIR}/${APP_PRODUCT}"
  CLI_BINARY="${FAT_BIN_DIR}/${CLI_PRODUCT}"
  WIDGET_BINARY="${FAT_BIN_DIR}/${WIDGET_PRODUCT}"
fi

if [[ ! -x "$BINARY" ]]; then
  echo "error: release binary not found at ${BINARY}" >&2
  exit 1
fi
if [[ "$APP_STORE_MODE" != "1" && ! -x "$CLI_BINARY" ]]; then
  echo "error: release CLI binary not found at ${CLI_BINARY}" >&2
  exit 1
fi
if [[ "$WIDGET_BUILT" == "1" && ! -x "$WIDGET_BINARY" ]]; then
  echo "error: release widget binary not found at ${WIDGET_BINARY}" >&2
  exit 1
fi

echo "==> Assembling ${APP_DIR}"
rm -rf "$APP_DIR"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"
cp "$BINARY" "${APP_DIR}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_DIR}/Contents/MacOS/${APP_NAME}"
if [[ "$APP_STORE_MODE" != "1" ]]; then
  mkdir -p "${APP_DIR}/Contents/Helpers"
  # The CLI lives in Contents/Helpers, not Contents/MacOS: APFS is
  # case-insensitive, so `quietcontrol` and `QuietControl` cannot coexist as
  # separate files in the same directory (the CLI would overwrite the app).
  cp "$CLI_BINARY" "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
  chmod +x "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
fi
printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"

ICON_PATH="${ROOT_DIR}/packaging/appstore/AppIcon.icns"
if [[ ! -f "$ICON_PATH" ]]; then
  echo "error: missing app icon at ${ICON_PATH}; run scripts/make-app-icon.sh" >&2
  exit 1
fi
cp "$ICON_PATH" "${APP_DIR}/Contents/Resources/AppIcon.icns"

PRIVACY_MANIFEST="${ROOT_DIR}/packaging/appstore/PrivacyInfo.xcprivacy"
if [[ ! -f "$PRIVACY_MANIFEST" ]]; then
  echo "error: missing privacy manifest at ${PRIVACY_MANIFEST}" >&2
  exit 1
fi
cp "$PRIVACY_MANIFEST" "${APP_DIR}/Contents/Resources/PrivacyInfo.xcprivacy"

APP_GROUP_PLIST_ENTRY=""
if [[ "$APP_STORE_MODE" == "1" ]]; then
  APP_GROUP_PLIST_ENTRY="  <key>QuietControlAppGroup</key>
  <string>${APP_GROUP_ID}</string>"
fi

# SwiftPM emits localized resources into a resource bundle next to the binary
# (e.g. QuietControl_QuietControl.bundle/en.lproj/Localizable.strings). Copy the
# whole bundle for Bundle.module lookups and mirror the lproj into the standard
# Contents/Resources location for main-bundle localization.
RESOURCE_BUNDLE="${PRIMARY_BIN_DIR}/${APP_NAME}_${APP_NAME}.bundle"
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
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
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
  <key>CFBundleSignature</key>
  <string>????</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_MACOS}</string>
  <key>ITSAppUsesNonExemptEncryption</key>
  <false/>
  <key>LSUIElement</key>
  <true/>
  <key>NSBluetoothAlwaysUsageDescription</key>
  <string>QuietControl connects to your Bose headphones and earbuds over Bluetooth to read and change listening modes, battery and audio settings.</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright (c) 2026 QuietControl contributors. MIT licensed. Not affiliated with Bose Corporation.</string>
${APP_GROUP_PLIST_ENTRY}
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
  cp "$PRIVACY_MANIFEST" "${WIDGET_APPEX}/Contents/Resources/PrivacyInfo.xcprivacy"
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
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
  </array>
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
  <key>NSHumanReadableCopyright</key>
  <string>Copyright (c) 2026 QuietControl contributors. MIT licensed. Not affiliated with Bose Corporation.</string>
${APP_GROUP_PLIST_ENTRY}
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

# Deterministic contents best-effort: drop Finder/AppleDouble leftovers and
# extended attributes, and normalize timestamps before signing.
find "$APP_DIR" \( -name '.DS_Store' -o -name '.AppleDouble' -o -name '._*' \) \
  -prune -exec rm -rf {} +
if command -v xattr >/dev/null 2>&1; then
  xattr -cr "$APP_DIR" 2>/dev/null || true
fi

APP_ENTITLEMENTS=""
WIDGET_ENTITLEMENTS=""
if [[ "$APP_STORE_MODE" == "1" ]]; then
  if [[ "$SIGN_MODE" == "adhoc" ]]; then
    echo "warning: --app-store with ad-hoc signing is a layout/smoke-test build only; a Mac App Store upload needs Apple Distribution signing, provisioning profiles and Mac Installer Distribution packaging" >&2
  fi
  ENTITLEMENTS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/quietcontrol-entitlements.XXXXXX")"
  APP_ENTITLEMENTS="${ENTITLEMENTS_DIR}/QuietControl.appstore.entitlements"
  WIDGET_ENTITLEMENTS="${ENTITLEMENTS_DIR}/QuietControlWidget.appstore.entitlements"
  sed "s/\$(QUIETCONTROL_APP_GROUP)/${APP_GROUP_ID}/g" \
    "${ROOT_DIR}/packaging/appstore/entitlements/QuietControl.appstore.entitlements" > "$APP_ENTITLEMENTS"
  sed "s/\$(QUIETCONTROL_APP_GROUP)/${APP_GROUP_ID}/g" \
    "${ROOT_DIR}/packaging/appstore/entitlements/QuietControlWidget.appstore.entitlements" > "$WIDGET_ENTITLEMENTS"
  plutil -lint "$APP_ENTITLEMENTS" >/dev/null
  plutil -lint "$WIDGET_ENTITLEMENTS" >/dev/null
fi

case "$SIGN_MODE" in
  identity)
    echo "==> Signing with identity: ${SIGNING_IDENTITY_VALUE}"
    if [[ "$APP_STORE_MODE" != "1" ]]; then
      codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY_VALUE" \
        "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
    fi
    if [[ "$WIDGET_BUILT" == "1" ]]; then
      if [[ -n "$WIDGET_ENTITLEMENTS" ]]; then
        codesign --force --options runtime --timestamp --entitlements "$WIDGET_ENTITLEMENTS" \
          --sign "$SIGNING_IDENTITY_VALUE" "$WIDGET_APPEX"
      else
        codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY_VALUE" \
          "$WIDGET_APPEX"
      fi
    fi
    if [[ -n "$APP_ENTITLEMENTS" ]]; then
      codesign --force --options runtime --timestamp --entitlements "$APP_ENTITLEMENTS" \
        --sign "$SIGNING_IDENTITY_VALUE" "$APP_DIR"
    else
      codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY_VALUE" "$APP_DIR"
    fi
    ;;
  adhoc)
    echo "==> Signing ad-hoc (no Developer ID)"
    if [[ "$APP_STORE_MODE" != "1" ]]; then
      codesign --force --sign - --timestamp=none "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
    fi
    if [[ "$WIDGET_BUILT" == "1" ]]; then
      if [[ -n "$WIDGET_ENTITLEMENTS" ]]; then
        codesign --force --sign - --timestamp=none --entitlements "$WIDGET_ENTITLEMENTS" \
          "$WIDGET_APPEX"
      else
        codesign --force --sign - --timestamp=none "$WIDGET_APPEX"
      fi
    fi
    if [[ -n "$APP_ENTITLEMENTS" ]]; then
      codesign --force --sign - --timestamp=none --entitlements "$APP_ENTITLEMENTS" "$APP_DIR"
    else
      codesign --force --sign - --timestamp=none "$APP_DIR"
    fi
    ;;
  unsigned)
    echo "==> Skipping codesign (--unsigned)"
    ;;
  *)
    echo "error: internal signing mode ${SIGN_MODE}" >&2
    exit 1
    ;;
esac

MTIME_STAMP="$(TZ=UTC date -u -r "$SOURCE_DATE_EPOCH_VALUE" "+%Y%m%d%H%M.%S")"
TZ=UTC find "$APP_DIR" -exec touch -t "$MTIME_STAMP" {} +

echo "==> Verifying bundle layout"
[[ -x "${APP_DIR}/Contents/MacOS/${APP_NAME}" ]] || { echo "error: missing executable" >&2; exit 1; }
if [[ "$APP_STORE_MODE" != "1" ]]; then
  [[ -x "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}" ]] || {
    echo "error: missing CLI executable" >&2; exit 1
  }
  # Guard against the case-insensitive APFS collision where copying the CLI
  # would overwrite the app executable (both used to land in Contents/MacOS).
  if cmp -s "${APP_DIR}/Contents/MacOS/${APP_NAME}" "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"; then
    echo "error: app and CLI executables are identical" >&2
    exit 1
  fi
else
  [[ ! -e "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}" ]] || {
    echo "error: App Store build must not contain Contents/Helpers/${CLI_PRODUCT}" >&2
    exit 1
  }
fi
[[ -f "${APP_DIR}/Contents/Info.plist" ]] || { echo "error: missing Info.plist" >&2; exit 1; }
[[ -f "${APP_DIR}/Contents/Resources/en.lproj/Localizable.strings" ]] || {
  echo "error: missing localized strings catalog" >&2
  exit 1
}
[[ -f "${APP_DIR}/Contents/Resources/AppIcon.icns" ]] || {
  echo "error: missing AppIcon.icns" >&2; exit 1
}
[[ -f "${APP_DIR}/Contents/Resources/PrivacyInfo.xcprivacy" ]] || {
  echo "error: missing PrivacyInfo.xcprivacy" >&2; exit 1
}
if [[ "$APP_STORE_MODE" == "1" ]]; then
  [[ "$(plutil -extract QuietControlAppGroup raw "${APP_DIR}/Contents/Info.plist")" == "$APP_GROUP_ID" ]] || {
    echo "error: app Info.plist QuietControlAppGroup does not match ${APP_GROUP_ID}" >&2; exit 1
  }
  if [[ "$WIDGET_BUILT" == "1" ]]; then
    [[ -f "${WIDGET_APPEX}/Contents/Resources/PrivacyInfo.xcprivacy" ]] || {
      echo "error: widget is missing PrivacyInfo.xcprivacy" >&2; exit 1
    }
    [[ "$(plutil -extract QuietControlAppGroup raw "${WIDGET_APPEX}/Contents/Info.plist")" == "$APP_GROUP_ID" ]] || {
      echo "error: widget Info.plist QuietControlAppGroup does not match ${APP_GROUP_ID}" >&2; exit 1
    }
  fi
fi

verify_architectures() {
  local path="$1"
  local archs
  archs="$(lipo -archs "$path" 2>/dev/null)" || {
    echo "error: could not read architectures for ${path}" >&2
    exit 1
  }
  if [[ "$TARGET_ARCH" == "universal" ]]; then
    if [[ " $archs " != *" arm64 "* || " $archs " != *" x86_64 "* ]]; then
      echo "error: ${path} is not universal (found: ${archs}; expected arm64 and x86_64)" >&2
      exit 1
    fi
  elif [[ " $archs " != *" ${TARGET_ARCH} "* ]]; then
    echo "error: ${path} has architecture [${archs}], expected ${TARGET_ARCH}" >&2
    exit 1
  fi
  echo "    archs: ${archs} ($(basename "$path"))"
}

verify_architectures "${APP_DIR}/Contents/MacOS/${APP_NAME}"
if [[ "$APP_STORE_MODE" != "1" ]]; then
  verify_architectures "${APP_DIR}/Contents/Helpers/${CLI_PRODUCT}"
fi
if [[ "$WIDGET_BUILT" == "1" ]]; then
  verify_architectures "${WIDGET_APPEX}/Contents/MacOS/${WIDGET_PRODUCT}"
fi

if [[ "$SIGN_MODE" != "unsigned" ]]; then
  codesign --verify --deep --strict "$APP_DIR"
  echo "    signature: valid ($SIGN_MODE)"
else
  echo "    signature: skipped (unsigned)"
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
