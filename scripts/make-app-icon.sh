#!/usr/bin/env bash
#
# Regenerate the app icon artifacts under packaging/appstore/:
#   AppIcon.icns                              (copied into QuietControl.app by bundle.sh)
#   Assets.xcassets/AppIcon.appiconset/       (asset catalog for the Xcode target)
#
# Requires only the Command Line Tools (swift, sips, iconutil). The vector
# artwork is drawn by scripts/render-app-icon.swift.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/packaging/appstore"
ICONSET_NAME="AppIcon.iconset"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/quietcontrol-icon.XXXXXX")"
cleanup() { rm -rf "$WORK_DIR"; }
trap cleanup EXIT

ICONSET="${WORK_DIR}/${ICONSET_NAME}"
swift "${ROOT_DIR}/scripts/render-app-icon.swift" "$ICONSET"
iconutil --convert icns "$ICONSET" --output "${WORK_DIR}/AppIcon.icns"

mkdir -p "$OUT_DIR/Assets.xcassets"
rm -rf "${OUT_DIR}/Assets.xcassets/AppIcon.appiconset"
cp -R "$ICONSET" "${OUT_DIR}/Assets.xcassets/AppIcon.appiconset"

cat > "${OUT_DIR}/Assets.xcassets/Contents.json" <<'JSON'
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON

cat > "${OUT_DIR}/Assets.xcassets/AppIcon.appiconset/Contents.json" <<'JSON'
{
  "images" : [
    {
      "filename" : "icon_16x16.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "16x16"
    },
    {
      "filename" : "icon_16x16@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "16x16"
    },
    {
      "filename" : "icon_32x32.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "32x32"
    },
    {
      "filename" : "icon_32x32@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "32x32"
    },
    {
      "filename" : "icon_128x128.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "128x128"
    },
    {
      "filename" : "icon_128x128@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "128x128"
    },
    {
      "filename" : "icon_256x256.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "256x256"
    },
    {
      "filename" : "icon_256x256@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "256x256"
    },
    {
      "filename" : "icon_512x512.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "512x512"
    },
    {
      "filename" : "icon_512x512@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "512x512"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON

cp "${WORK_DIR}/AppIcon.icns" "${OUT_DIR}/AppIcon.icns"
echo "Wrote ${OUT_DIR}/AppIcon.icns and ${OUT_DIR}/Assets.xcassets/AppIcon.appiconset"
