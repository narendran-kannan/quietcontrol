#!/usr/bin/env bash
#
# Enforce module import boundaries from docs/IMPLEMENTATION_PLAN.md and
# docs/ARCHITECTURE.md. Mirrors the CI import-guard step.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if grep -RInE '^[[:space:]]*import[[:space:]]+(CoreBluetooth|IOBluetooth)' Sources/BmapCore Sources/BmapLink Sources/BmapSession Sources/VirtualHeadphone Sources/QuietControlAutomation Sources/QuietControlCLI; then
  echo "error: BmapCore/BmapLink/BmapSession/VirtualHeadphone/QuietControlAutomation/QuietControlCLI must not import CoreBluetooth or IOBluetooth" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+(SwiftUI|AppKit|ServiceManagement|CoreBluetooth|IOBluetooth)' Sources/QuietControlAutomation Sources/QuietControlCLI; then
  echo "error: QuietControlAutomation and QuietControlCLI must stay Foundation-only" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+ServiceManagement' Sources/QuietControl | grep -v 'Sources/QuietControl/LaunchAtLogin.swift'; then
  echo "error: ServiceManagement may only be imported by the Launch at Login adapter" >&2
  exit 1
fi
# QC-24: IOBluetooth is owned only by BmapRFCOMM; BmapRFCOMM must not
# import CoreBluetooth/BmapBLE; BmapBLE must not import IOBluetooth.
if grep -RInE '^[[:space:]]*import[[:space:]]+IOBluetooth' Sources | grep -v '^Sources/BmapRFCOMM/'; then
  echo "error: IOBluetooth may only be imported by BmapRFCOMM" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+(CoreBluetooth|BmapBLE)' Sources/BmapRFCOMM; then
  echo "error: BmapRFCOMM must not import CoreBluetooth or BmapBLE" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+(IOBluetooth|BmapRFCOMM)' Sources/BmapBLE Sources/MacAudio Sources/BmapCore Sources/BmapLink Sources/BmapSession Sources/VirtualHeadphone Sources/QuietControlProbe Sources/QuietControlProbeCore Sources/QuietControlWidget; then
  echo "error: BmapBLE/MacAudio/Foundation modules must not import IOBluetooth or BmapRFCOMM" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+CoreBluetooth' Sources | grep -v '^Sources/BmapBLE/'; then
  echo "error: CoreBluetooth may only be imported by BmapBLE" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+BmapRFCOMM' Sources/QuietControl | grep -v 'Sources/QuietControl/ClassicHeadphoneConnectionFactory.swift'; then
  echo "error: BmapRFCOMM may only be imported by the Classic connection adapter" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+BmapBLE' Sources/QuietControl | grep -v 'Sources/QuietControl/BLEHeadphoneConnectionFactory.swift'; then
  echo "error: BmapBLE may only be imported by the BLE connection adapter" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+IOBluetooth' Sources/QuietControl; then
  echo "error: QuietControl app sources must not import IOBluetooth directly" >&2
  exit 1
fi
if grep -RInE '^[[:space:]]*import[[:space:]]+CoreBluetooth' Sources/QuietControl; then
  echo "error: QuietControl app sources must not import CoreBluetooth directly" >&2
  exit 1
fi

echo "check-imports: clean"
