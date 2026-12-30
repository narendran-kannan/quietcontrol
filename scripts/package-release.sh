#!/usr/bin/env bash
#
# Build and package QuietControl release artifacts:
#   build/release/QuietControl-<version>.dmg
#   build/release/QuietControl-<version>.zip
#   build/release/SHA256SUMS
#
# The app is built by scripts/bundle.sh (release SwiftPM build, app/CLI/widget
# assembly, optional universal arm64+x86_64 lipo), verified (plist, layout,
# lipo architectures, codesign unless --unsigned), then packaged with
# `ditto` (ZIP) and `hdiutil` (DMG with an /Applications symlink).
#
# Signing/notarization is optional and credential-gated:
#   - Signing uses bundle.sh's existing contract (default auto, --no-sign,
#     --unsigned, --identity, SIGNING_IDENTITY, DEVELOPMENT_TEAM).
#   - Notarization runs only when a complete notary credential scheme is
#     configured. Supported schemes (set exactly one; partial env fails):
#       * NOTARYTOOL_KEYCHAIN_PROFILE
#       * NOTARYTOOL_KEY_ID + NOTARYTOOL_ISSUER_ID + NOTARYTOOL_KEY_PATH
#         (passed to notarytool as --key <p8 path> --key-id <id> --issuer <uuid>)
#       * NOTARYTOOL_APPLE_ID + NOTARYTOOL_TEAM_ID + NOTARYTOOL_PASSWORD
#     Notarization requires a Developer ID Application signed app and uses
#     `xcrun notarytool submit --wait`, `xcrun stapler staple/validate` and
#     `spctl -a -vv`. The DMG container is also Developer ID signed (without
#     hardened runtime) before it is notarized/stapled so `spctl -t open
#     --context context:primary-signature` accepts it. Credentials are passed
#     directly to notarytool via an argument array and are never echoed or
#     written to the repository.
#   - Without notary credentials notarization is skipped with an explicit
#     message; ad-hoc/unsigned artifacts are never labeled notarized.
#
# Outputs are gitignored (build/release is under build/).

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="QuietControl"
APP_DIR="${ROOT_DIR}/build/${APP_NAME}.app"
BUNDLE_ID="io.github.narendran-kannan.quietcontrol"

ARCH="${QUIETCONTROL_ARCH:-universal}"
SIGN_ARG=""
SIGN_IDENTITY_ARG=""
OUT_DIR="${ROOT_DIR}/build/release"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Builds and packages QuietControl as QuietControl-<version>.dmg,
QuietControl-<version>.zip and SHA256SUMS under build/release/.

Options:
  --arch <mode>        universal (default) | arm64 | x86_64 | native
  --output-dir <dir>   output directory (default build/release)
  --no-sign            ad-hoc sign without credential lookup
  --unsigned           skip codesign entirely (unsigned artifacts)
  --identity <name>    sign with a specific codesign identity
  -h, --help           show this help

Environment:
  QUIETCONTROL_ARCH, QUIETCONTROL_VERSION, QUIETCONTROL_BUILD_NUMBER
  SIGNING_IDENTITY, DEVELOPMENT_TEAM
  SOURCE_DATE_EPOCH
  Notary credentials (optional, complete scheme only):
    NOTARYTOOL_KEYCHAIN_PROFILE
    or NOTARYTOOL_KEY_ID + NOTARYTOOL_ISSUER_ID + NOTARYTOOL_KEY_PATH
    or NOTARYTOOL_APPLE_ID + NOTARYTOOL_TEAM_ID + NOTARYTOOL_PASSWORD
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --arch needs a value" >&2
        exit 2
      fi
      ARCH="$2"
      shift 2
      ;;
    --output-dir)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --output-dir needs a value" >&2
        exit 2
      fi
      OUT_DIR="$2"
      shift 2
      ;;
    --no-sign)
      SIGN_ARG="--no-sign"
      SIGN_IDENTITY_ARG=""
      shift
      ;;
    --unsigned)
      SIGN_ARG="--unsigned"
      SIGN_IDENTITY_ARG=""
      shift
      ;;
    --identity)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --identity needs a value" >&2
        exit 2
      fi
      SIGN_ARG="--identity"
      SIGN_IDENTITY_ARG="$2"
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

case "$ARCH" in
  native)
    ARCH="$(uname -m)"
    ;;
esac
case "$ARCH" in
  arm64|x86_64|universal) ;;
  *)
    echo "error: unsupported architecture '${ARCH}' (expected arm64|x86_64|universal|native)" >&2
    exit 2
    ;;
esac

if [[ "$OUT_DIR" != /* ]]; then
  OUT_DIR="${ROOT_DIR}/${OUT_DIR}"
fi

# --- Notary credential preflight -------------------------------------------
# Detect complete schemes and fail on partial configuration rather than
# silently producing an artifact that claims to be notarized (or skipping a
# half-configured setup).
NOTARY_SCHEME=""
NOTARY_SCHEME_COUNT=0

nonempty() { [[ -n "${!1:-}" ]]; }

if nonempty NOTARYTOOL_KEYCHAIN_PROFILE; then
  NOTARY_SCHEME="profile"
  NOTARY_SCHEME_COUNT=$((NOTARY_SCHEME_COUNT + 1))
fi

api_count=0
for var in NOTARYTOOL_KEY_ID NOTARYTOOL_ISSUER_ID NOTARYTOOL_KEY_PATH; do
  if nonempty "$var"; then
    api_count=$((api_count + 1))
  fi
done
if [[ "$api_count" -gt 0 && "$api_count" -lt 3 ]]; then
  echo "error: partial notary API key configuration: set NOTARYTOOL_KEY_ID, NOTARYTOOL_ISSUER_ID and NOTARYTOOL_KEY_PATH together" >&2
  exit 1
elif [[ "$api_count" -eq 3 ]]; then
  NOTARY_SCHEME="api"
  NOTARY_SCHEME_COUNT=$((NOTARY_SCHEME_COUNT + 1))
fi

apple_count=0
for var in NOTARYTOOL_APPLE_ID NOTARYTOOL_TEAM_ID NOTARYTOOL_PASSWORD; do
  if nonempty "$var"; then
    apple_count=$((apple_count + 1))
  fi
done
if [[ "$apple_count" -gt 0 && "$apple_count" -lt 3 ]]; then
  echo "error: partial notary Apple ID configuration: set NOTARYTOOL_APPLE_ID, NOTARYTOOL_TEAM_ID and NOTARYTOOL_PASSWORD together" >&2
  exit 1
elif [[ "$apple_count" -eq 3 ]]; then
  NOTARY_SCHEME="apple-id"
  NOTARY_SCHEME_COUNT=$((NOTARY_SCHEME_COUNT + 1))
fi

if [[ "$NOTARY_SCHEME_COUNT" -gt 1 ]]; then
  echo "error: multiple notary credential schemes are configured; set only one of keychain profile, API key, or Apple ID" >&2
  exit 1
fi

if [[ "$NOTARY_SCHEME" == "api" ]]; then
  if [[ ! -r "$NOTARYTOOL_KEY_PATH" || ! -s "$NOTARYTOOL_KEY_PATH" ]]; then
    echo "error: NOTARYTOOL_KEY_PATH is not a readable, non-empty file" >&2
    exit 1
  fi
fi

if [[ -n "$NOTARY_SCHEME" ]]; then
  if [[ "$SIGN_ARG" == "--no-sign" || "$SIGN_ARG" == "--unsigned" ]]; then
    echo "error: notary credentials are configured but ${SIGN_ARG} requests an ad-hoc/unsigned build; notarization requires a Developer ID Application signature" >&2
    exit 1
  fi
  if [[ -z "$SIGN_ARG" && -z "${SIGNING_IDENTITY:-}" && -z "${DEVELOPMENT_TEAM:-}" ]]; then
    echo "error: notary credentials are configured but no signing identity/team is configured; set --identity, SIGNING_IDENTITY or DEVELOPMENT_TEAM" >&2
    exit 1
  fi
fi

# --- Build bundle ----------------------------------------------------------
BUNDLE_ARGS=(--arch "$ARCH")
case "$SIGN_ARG" in
  --no-sign) BUNDLE_ARGS+=(--no-sign) ;;
  --unsigned) BUNDLE_ARGS+=(--unsigned) ;;
  --identity) BUNDLE_ARGS+=(--identity "$SIGN_IDENTITY_ARG") ;;
  "") ;;
  *)
    echo "error: internal signing argument ${SIGN_ARG}" >&2
    exit 1
    ;;
esac

echo "==> Building app bundle (arch ${ARCH})"
"${ROOT_DIR}/scripts/bundle.sh" "${BUNDLE_ARGS[@]}"

[[ -d "$APP_DIR" ]] || { echo "error: app bundle missing at ${APP_DIR}" >&2; exit 1; }
plutil -lint "${APP_DIR}/Contents/Info.plist" >/dev/null
VERSION="$(plutil -extract CFBundleShortVersionString raw "${APP_DIR}/Contents/Info.plist")"
BUILD_NUMBER="$(plutil -extract CFBundleVersion raw "${APP_DIR}/Contents/Info.plist")"
ID="$(plutil -extract CFBundleIdentifier raw "${APP_DIR}/Contents/Info.plist")"
if [[ "$ID" != "$BUNDLE_ID" ]]; then
  echo "error: unexpected bundle id '${ID}' (expected ${BUNDLE_ID})" >&2
  exit 1
fi
if [[ ! "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]]; then
  echo "error: version '${VERSION}' is not safe for artifact file names" >&2
  exit 1
fi
echo "==> Packaging ${APP_NAME} ${VERSION} (${BUILD_NUMBER})"

# --- Verify bundle ---------------------------------------------------------
if [[ ! -x "${APP_DIR}/Contents/MacOS/${APP_NAME}" ]]; then
  echo "error: missing app executable" >&2
  exit 1
fi
if [[ ! -x "${APP_DIR}/Contents/Helpers/quietcontrol" ]]; then
  echo "error: missing CLI executable" >&2
  exit 1
fi
if cmp -s "${APP_DIR}/Contents/MacOS/${APP_NAME}" "${APP_DIR}/Contents/Helpers/quietcontrol"; then
  echo "error: app and CLI executables are identical" >&2
  exit 1
fi

verify_archs() {
  local file="$1"
  local archs
  archs="$(lipo -archs "$file" 2>/dev/null)" || {
    echo "error: lipo could not read ${file}" >&2
    exit 1
  }
  if [[ "$ARCH" == "universal" ]]; then
    if [[ " $archs " != *" arm64 "* || " $archs " != *" x86_64 "* ]]; then
      echo "error: ${file} is not universal (found: ${archs})" >&2
      exit 1
    fi
  elif [[ " $archs " != *" ${ARCH} "* ]]; then
    echo "error: ${file} has architecture [${archs}], expected ${ARCH}" >&2
    exit 1
  fi
  echo "    archs: ${archs} (${file#"${ROOT_DIR}/"})"
}

verify_archs "${APP_DIR}/Contents/MacOS/${APP_NAME}"
verify_archs "${APP_DIR}/Contents/Helpers/quietcontrol"
if [[ -x "${APP_DIR}/Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget" ]]; then
  verify_archs "${APP_DIR}/Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget"
  plutil -lint "${APP_DIR}/Contents/PlugIns/QuietControlWidget.appex/Contents/Info.plist" >/dev/null
else
  echo "warning: widget extension not embedded" >&2
fi

SIGN_LABEL="unsigned"
DEVELOPER_ID_SIGNED=0
SIGNING_AUTHORITY=""
if [[ "$SIGN_ARG" == "--unsigned" ]]; then
  echo "==> Signature check skipped (--unsigned)"
else
  codesign --verify --deep --strict --verbose=2 "$APP_DIR"
  SIGN_INFO="$(codesign -dv --verbose=2 "$APP_DIR" 2>&1 || true)"
  if printf '%s\n' "$SIGN_INFO" | grep -q '^Authority=Developer ID Application'; then
    DEVELOPER_ID_SIGNED=1
    SIGNING_AUTHORITY="$(printf '%s\n' "$SIGN_INFO" | sed -n 's/^Authority=//p' | head -n 1)"
    SIGN_LABEL="Developer ID signed"
  elif printf '%s\n' "$SIGN_INFO" | grep -q 'Signature=adhoc'; then
    SIGN_LABEL="ad-hoc signed"
  else
    SIGN_LABEL="signed (non-Developer-ID)"
  fi
  echo "    signature: valid (${SIGN_LABEL})"
fi

if [[ -n "$NOTARY_SCHEME" && "$DEVELOPER_ID_SIGNED" != "1" ]]; then
  echo "error: notary credentials are configured but the app is not Developer ID Application signed (${SIGN_LABEL}); refusing to produce mislabeled artifacts" >&2
  exit 1
fi

# --- Notarization helpers --------------------------------------------------
NOTARY_ARGS=()
if [[ "$NOTARY_SCHEME" == "profile" ]]; then
  NOTARY_ARGS=(--keychain-profile "$NOTARYTOOL_KEYCHAIN_PROFILE")
elif [[ "$NOTARY_SCHEME" == "api" ]]; then
  # notarytool expects the .p8 path for --key, plus --key-id and --issuer.
  NOTARY_ARGS=(--key "$NOTARYTOOL_KEY_PATH" --key-id "$NOTARYTOOL_KEY_ID" --issuer "$NOTARYTOOL_ISSUER_ID")
elif [[ "$NOTARY_SCHEME" == "apple-id" ]]; then
  NOTARY_ARGS=(--apple-id "$NOTARYTOOL_APPLE_ID" --team-id "$NOTARYTOOL_TEAM_ID" --password "$NOTARYTOOL_PASSWORD")
fi

check_notary_tools() {
  command -v xcrun >/dev/null 2>&1 || { echo "error: xcrun is required for notarization" >&2; exit 1; }
  xcrun --find notarytool >/dev/null 2>&1 || {
    echo "error: xcrun notarytool is unavailable; install a toolchain with notarytool to notarize" >&2
    exit 1
  }
  xcrun --find stapler >/dev/null 2>&1 || {
    echo "error: xcrun stapler is unavailable" >&2
    exit 1
  }
  command -v spctl >/dev/null 2>&1 || { echo "error: spctl is unavailable" >&2; exit 1; }
}

submit_for_notarization() {
  local submit_path="$1"
  local label="$2"
  local output
  echo "==> Submitting ${label} for notarization (network access is used by notarytool only)"
  if ! output="$(xcrun notarytool submit "$submit_path" "${NOTARY_ARGS[@]}" --wait --output-format json 2>&1)"; then
    printf '%s\n' "$output" >&2
    echo "error: notarization submission failed for ${label}" >&2
    exit 1
  fi
  printf '%s\n' "$output"
  if ! printf '%s\n' "$output" | grep -Eq '"status"[[:space:]]*:[[:space:]]*"Accepted"'; then
    echo "error: notarization was not Accepted for ${label}" >&2
    exit 1
  fi
}

OUT_DIR_ABS="$OUT_DIR"
mkdir -p "$OUT_DIR_ABS"
STAGING_DIR="${OUT_DIR_ABS}/.staging"
DMG_ROOT="${STAGING_DIR}/dmg-root"
cleanup() {
  rm -rf "$STAGING_DIR"
}
trap cleanup EXIT
rm -rf "$STAGING_DIR"
mkdir -p "$DMG_ROOT"

DMG_NAME="QuietControl-${VERSION}.dmg"
ZIP_NAME="QuietControl-${VERSION}.zip"
DMG_PATH="${OUT_DIR_ABS}/${DMG_NAME}"
ZIP_PATH="${OUT_DIR_ABS}/${ZIP_NAME}"
SUMS_PATH="${OUT_DIR_ABS}/SHA256SUMS"
rm -f "$DMG_PATH" "$ZIP_PATH" "$SUMS_PATH"

if [[ -n "$NOTARY_SCHEME" ]]; then
  check_notary_tools
  NOTARY_ZIP="${STAGING_DIR}/QuietControl-notarize.zip"
  echo "==> Creating temporary app archive for notarization"
  ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$NOTARY_ZIP"
  submit_for_notarization "$NOTARY_ZIP" "app bundle"
  echo "==> Stapling app bundle"
  xcrun stapler staple "$APP_DIR"
  xcrun stapler validate "$APP_DIR"
  echo "==> Gatekeeper assessment (app)"
  spctl -a -vv "$APP_DIR"
fi

# --- DMG -------------------------------------------------------------------
echo "==> Creating ${DMG_NAME}"
command -v hdiutil >/dev/null 2>&1 || { echo "error: hdiutil is unavailable; cannot create DMG" >&2; exit 1; }
ditto "$APP_DIR" "${DMG_ROOT}/QuietControl.app"
ln -s /Applications "${DMG_ROOT}/Applications"
cp "${ROOT_DIR}/LICENSE" "${DMG_ROOT}/LICENSE"
cp "${ROOT_DIR}/THIRD_PARTY_NOTICES.md" "${DMG_ROOT}/THIRD_PARTY_NOTICES.md"
hdiutil create -volname "${APP_NAME} ${VERSION}" -srcfolder "$DMG_ROOT" \
  -ov -format UDZO "$DMG_PATH" >/dev/null

# Sign the DMG container with the same Developer ID Application identity before
# notarization. Disk images are not executable code, so no hardened-runtime
# option is needed; without this signature spctl reports "no usable signature"
# for the DMG even when it is notarized and stapled.
if [[ "$DEVELOPER_ID_SIGNED" == "1" ]]; then
  echo "==> Signing ${DMG_NAME}"
  codesign --force --timestamp --sign "$SIGNING_AUTHORITY" "$DMG_PATH"
  codesign --verify --strict --verbose=2 "$DMG_PATH"
fi

if [[ -n "$NOTARY_SCHEME" ]]; then
  submit_for_notarization "$DMG_PATH" "DMG"
  echo "==> Stapling DMG"
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  echo "==> Gatekeeper assessment (DMG)"
  spctl -a -vv -t open --context context:primary-signature "$DMG_PATH"
fi

# --- ZIP -------------------------------------------------------------------
echo "==> Creating ${ZIP_NAME}"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

# --- Checksums -------------------------------------------------------------
echo "==> Writing SHA256SUMS"
command -v shasum >/dev/null 2>&1 || { echo "error: shasum is unavailable" >&2; exit 1; }
(
  cd "$OUT_DIR_ABS"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)

if [[ -n "$NOTARY_SCHEME" ]]; then
  NOTARY_LABEL="notarized and stapled (notary scheme: ${NOTARY_SCHEME})"
else
  NOTARY_LABEL="NOT notarized (no notary credentials configured; signing: ${SIGN_LABEL})"
fi

echo "==> Release artifacts ready in ${OUT_DIR_ABS}"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$SUMS_PATH"
echo "    version/build: ${VERSION} (${BUILD_NUMBER})"
echo "    architecture: ${ARCH}"
echo "    signing: ${SIGN_LABEL}"
echo "    notarization: ${NOTARY_LABEL}"
echo "    verify: (cd \"${OUT_DIR_ABS}\" && shasum -a 256 -c SHA256SUMS && \"${ROOT_DIR}/scripts/verify-release.sh\" --dir \"${OUT_DIR_ABS}\" --arch ${ARCH})"
