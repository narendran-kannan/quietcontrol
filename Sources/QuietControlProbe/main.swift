import Foundation

// Placeholder `quietcontrol-probe` executable.
//
// QC-02 replaces this with the read-only BLE probe (CoreBluetooth + CoreAudio
// reporting over the FEBE GATT service). For now it must simply build, link and
// exit cleanly without touching Bluetooth, so running it never asks for
// permission and no hardware is required.

let usage = """
quietcontrol-probe — read-only BMAP probe (placeholder)

Not implemented yet. The first hardware baseline lands in issue #2 (QC-02):
connection, battery, listening mode and product ID, read-only over BLE.

Usage:
  quietcontrol-probe [--help]
"""

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--help") || arguments.contains("-h") {
  print(usage)
  exit(0)
}

print(usage)
exit(0)
