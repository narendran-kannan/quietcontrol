// swift-tools-version: 6.0
//
// QuietControl — SwiftPM package definition (issue QC-01).
//
// Module rules (docs/IMPLEMENTATION_PLAN.md §2):
//   BmapCore     Foundation only; no CoreBluetooth / IOBluetooth imports.
//   BmapBLE      CoreBluetooth + BmapCore.
//   MacAudio     CoreAudio + BmapCore.
//   QuietControl menu-bar app + CLI driver.
// No third-party dependencies are permitted at this stage.

import PackageDescription

let package = Package(
  name: "QuietControl",
  platforms: [.macOS(.v14)],
  products: [

  // ── libraries ──────────────────────────────────────────────────────

  .library(name: "BmapCore", targets: ["BmapCore"]),
  .library(name: "BmapBLE", targets: ["BmapBLE"]),
  .library(name: "MacAudio", targets: ["MacAudio"]),

  // ── executables ────────────────────────────────────────────────────

  .executable(name: "QuietControl", targets: ["QuietControl"]),
  .executable(name: "quietcontrol-probe", targets: ["QuietControlProbe"]),
  ],
  targets: [

  // ── library targets ────────────────────────────────────────────────

  .target(name: "BmapCore"),
  .target(name: "BmapBLE", dependencies: ["BmapCore"]),
  .target(name: "MacAudio", dependencies: ["BmapCore"]),

  // ── executable targets ─────────────────────────────────────────────

  .executableTarget(name: "QuietControl", dependencies: ["BmapCore", "BmapBLE", "MacAudio"]),
  .executableTarget(name: "QuietControlProbe", dependencies: ["BmapCore"]),

  // ── test targets ───────────────────────────────────────────────────

  .testTarget(name: "BmapCoreTests", dependencies: ["BmapCore"]),
  .testTarget(name: "BmapBLETests", dependencies: ["BmapBLE"]),
  .testTarget(name: "MacAudioTests", dependencies: ["MacAudio"]),
  .testTarget(name: "QuietControlTests", dependencies: ["QuietControl"]),
  ],
  swiftLanguageModes: [.v6]
)
