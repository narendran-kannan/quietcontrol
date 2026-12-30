#!/usr/bin/env bash
#
# Verify already-built QuietControl release artifacts in a directory:
#   QuietControl-<version>.dmg, QuietControl-<version>.zip, SHA256SUMS
#
# Checks:
#   - shasum -a 256 -c SHA256SUMS
#   - ZIP extraction + bundle layout, Info.plist, lipo architectures, codesign
#     (unless --unsigned)
#   - DMG read-only mount + bundle layout/plist/lipo/codesign, /Applications
#     symlink, and detach
#   - with --expect-notarized: stapler validate and spctl -a -vv for app/DMG
#
# This script performs no network access. It never modifies the artifacts.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="QuietControl"
BUNDLE_ID="io.github.narendran-kannan.quietcontrol"
RELEASE_DIR="${ROOT_DIR}/build/release"
ARCH="universal"
EXPECT_UNSIGNED=0
EXPECT_NOTARIZED=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --dir <dir>          release artifact directory (default build/release)
  --arch <mode>        universal (default) | arm64 | x86_64
  --unsigned           skip codesign verification (unsigned artifacts)
  --expect-notarized   require stapler validation and spctl Gatekeeper pass
  -h, --help           show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir)
      [[ $# -ge 2 && -n "${2:-}" ]] || { echo "error: --dir needs a value" >&2; exit 2; }
      RELEASE_DIR="$2"
      shift 2
      ;;
    --arch)
      [[ $# -ge 2 && -n "${2:-}" ]] || { echo "error: --arch needs a value" >&2; exit 2; }
      ARCH="$2"
      shift 2
      ;;
    --unsigned)
      EXPECT_UNSIGNED=1
      shift
      ;;
    --expect-notarized)
      EXPECT_NOTARIZED=1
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

case "$ARCH" in
  arm64|x86_64|universal) ;;
  *) echo "error: unsupported architecture '${ARCH}' (expected arm64|x86_64|universal)" >&2; exit 2 ;;
esac

if [[ "$EXPECT_NOTARIZED" == "1" && "$EXPECT_UNSIGNED" == "1" ]]; then
  echo "error: --expect-notarized cannot be combined with --unsigned" >&2
  exit 2
fi

if [[ "$RELEASE_DIR" != /* ]]; then
  RELEASE_DIR="${ROOT_DIR}/${RELEASE_DIR}"
fi

fail() {
  echo "error: $*" >&2
  exit 1
}

[[ -d "$RELEASE_DIR" ]] || fail "release directory not found: ${RELEASE_DIR}"
[[ -f "${RELEASE_DIR}/SHA256SUMS" ]] || fail "SHA256SUMS not found in ${RELEASE_DIR}"

echo "==> Verifying SHA256SUMS in ${RELEASE_DIR}"
(
  cd "$RELEASE_DIR"
  shasum -a 256 -c SHA256SUMS
)

DMG_NAME="$(awk '$2 ~ /^QuietControl-.*\.dmg$/ {print $2}' "${RELEASE_DIR}/SHA256SUMS" | head -n 1)"
ZIP_NAME="$(awk '$2 ~ /^QuietControl-.*\.zip$/ {print $2}' "${RELEASE_DIR}/SHA256SUMS" | head -n 1)"
[[ -n "$DMG_NAME" ]] || fail "no QuietControl-*.dmg entry in SHA256SUMS"
[[ -n "$ZIP_NAME" ]] || fail "no QuietControl-*.zip entry in SHA256SUMS"
DMG_PATH="${RELEASE_DIR}/${DMG_NAME}"
ZIP_PATH="${RELEASE_DIR}/${ZIP_NAME}"
[[ -f "$DMG_PATH" ]] || fail "DMG missing: ${DMG_PATH}"
[[ -f "$ZIP_PATH" ]] || fail "ZIP missing: ${ZIP_PATH}"

VERSION_FROM_NAME="${DMG_NAME#QuietControl-}"
VERSION_FROM_NAME="${VERSION_FROM_NAME%.dmg}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/quietcontrol-verify.XXXXXX")"
MOUNT_DIR=""
MOUNTED=0
cleanup() {
  if [[ "$MOUNTED" == "1" && -n "$MOUNT_DIR" ]]; then
    hdiutil detach "$MOUNT_DIR" >/dev/null 2>&1 || hdiutil detach -force "$MOUNT_DIR" >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

verify_archs() {
  local file="$1"
  local archs
  archs="$(lipo -archs "$file" 2>/dev/null)" || fail "lipo could not read ${file}"
  if [[ "$ARCH" == "universal" ]]; then
    if [[ " $archs " != *" arm64 "* || " $archs " != *" x86_64 "* ]]; then
      fail "${file} is not universal (found: ${archs})"
    fi
  elif [[ " $archs " != *" ${ARCH} "* ]]; then
    fail "${file} has architecture [${archs}], expected ${ARCH}"
  fi
  echo "    archs: ${archs} ($(basename "$file"))"
}

verify_app() {
  local app="$1"
  local label="$2"

  echo "==> Verifying ${label}"
  [[ -d "$app" ]] || fail "${label}: app bundle missing at ${app}"
  plutil -lint "${app}/Contents/Info.plist" >/dev/null
  local id version
  id="$(plutil -extract CFBundleIdentifier raw "${app}/Contents/Info.plist")"
  version="$(plutil -extract CFBundleShortVersionString raw "${app}/Contents/Info.plist")"
  [[ "$id" == "$BUNDLE_ID" ]] || fail "${label}: unexpected bundle id '${id}'"
  [[ "$version" == "$VERSION_FROM_NAME" ]] || fail "${label}: version '${version}' does not match artifact name version '${VERSION_FROM_NAME}'"
  plutil -extract LSUIElement raw "${app}/Contents/Info.plist" | grep -qx 'true' \
    || fail "${label}: LSUIElement must be true"
  plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "${app}/Contents/Info.plist" \
    | grep -qx 'quietcontrol' || fail "${label}: quietcontrol URL scheme missing"

  [[ -x "${app}/Contents/MacOS/${APP_NAME}" ]] || fail "${label}: app executable missing"
  [[ -x "${app}/Contents/Helpers/quietcontrol" ]] || fail "${label}: CLI missing"
  [[ -f "${app}/Contents/Resources/en.lproj/Localizable.strings" ]] || fail "${label}: localized strings missing"
  if [[ -x "${app}/Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget" ]]; then
    plutil -lint "${app}/Contents/PlugIns/QuietControlWidget.appex/Contents/Info.plist" >/dev/null
    verify_archs "${app}/Contents/PlugIns/QuietControlWidget.appex/Contents/MacOS/QuietControlWidget"
  else
    echo "    warning: widget extension not embedded" >&2
  fi
  verify_archs "${app}/Contents/MacOS/${APP_NAME}"
  verify_archs "${app}/Contents/Helpers/quietcontrol"

  if [[ "$EXPECT_UNSIGNED" == "1" ]]; then
    echo "    signature: skipped (--unsigned)"
  else
    codesign --verify --deep --strict --verbose=2 "$app"
    echo "    signature: valid"
  fi

  if [[ "$EXPECT_NOTARIZED" == "1" ]]; then
    xcrun --find stapler >/dev/null 2>&1 || fail "xcrun stapler is unavailable"
    xcrun stapler validate "$app"
    spctl -a -vv "$app"
  fi
}

# --- ZIP -------------------------------------------------------------------
echo "==> Extracting ${ZIP_NAME}"
command -v ditto >/dev/null 2>&1 || fail "ditto is unavailable"
if command -v unzip >/dev/null 2>&1; then
  unzip -tq "$ZIP_PATH" >/dev/null || fail "ZIP integrity test failed for ${ZIP_NAME}"
fi
ZIP_DIR="${WORK_DIR}/zip"
mkdir -p "$ZIP_DIR"
ditto -x -k "$ZIP_PATH" "$ZIP_DIR"
verify_app "${ZIP_DIR}/${APP_NAME}.app" "ZIP app"

# --- DMG -------------------------------------------------------------------
echo "==> Mounting ${DMG_NAME} read-only"
command -v hdiutil >/dev/null 2>&1 || fail "hdiutil is unavailable"
MOUNT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/quietcontrol-dmg.XXXXXX")"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT_DIR" "$DMG_PATH" >/dev/null
MOUNTED=1

[[ -L "${MOUNT_DIR}/Applications" ]] || fail "DMG missing Applications symlink"
[[ "$(readlink "${MOUNT_DIR}/Applications")" == "/Applications" ]] \
  || fail "DMG Applications symlink does not point to /Applications"
[[ -f "${MOUNT_DIR}/LICENSE" ]] || fail "DMG missing LICENSE"
[[ -f "${MOUNT_DIR}/THIRD_PARTY_NOTICES.md" ]] || fail "DMG missing THIRD_PARTY_NOTICES.md"
verify_app "${MOUNT_DIR}/${APP_NAME}.app" "DMG app"

if [[ "$EXPECT_NOTARIZED" == "1" ]]; then
  echo "==> Verifying DMG notarization/Gatekeeper"
  codesign --verify --strict --verbose=2 "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  spctl -a -vv -t open --context context:primary-signature "$DMG_PATH"
else
  echo "==> Notarization checks skipped (pass --expect-notarized for stapled/Developer ID artifacts)"
fi

echo "==> Detaching DMG"
hdiutil detach "$MOUNT_DIR" >/dev/null
MOUNTED=0
rmdir "$MOUNT_DIR"
MOUNT_DIR=""

echo "==> Release artifact verification passed (${DMG_NAME}, ${ZIP_NAME}, SHA256SUMS)"
