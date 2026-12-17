// swift-tools-version: 6.0
//
// QuietControl — SwiftPM package definition (issue QC-01).
//
// Module rules (docs/IMPLEMENTATION_PLAN.md §2):
//   BmapCore     Foundation only; no CoreBluetooth / IOBluetooth imports.
//   BmapLink     Foundation + BmapCore only; transport-agnostic request broker.
//   BmapSession  Foundation + os logging + BmapCore/BmapLink; no CoreBluetooth /
//                IOBluetooth imports; transport-agnostic HeadphoneSession lifecycle.
//   VirtualHeadphone Foundation + BmapCore/BmapLink (no Bluetooth imports);
//                deterministic in-memory BMAP headphone simulator for tests.
//   BmapBLE      CoreBluetooth + BmapCore.
//   BmapRFCOMM   IOBluetooth + Foundation + BmapCore; optional Classic fallback
//                transport (no CoreBluetooth/BmapBLE imports).
//   MacAudio     CoreAudio + Foundation + BmapCore (no Bluetooth/CoreBluetooth/
//                IOBluetooth/BmapLink/BmapSession/SwiftUI imports).
//   QuietControlAutomation Foundation only; shared URL grammar, CLI parser/driver,
//                and build identity used by both the app and the CLI.
//   QuietControl menu-bar app.
//   QuietControlCLI (`quietcontrol`) Foundation-only CLI driver.
// No third-party dependencies are permitted at this stage.

import Foundation
import PackageDescription

// Swift 6.4 Command Line Tools places the Swift Testing macro plugin in a
// `testing` subdirectory that SwiftPM does not add to test-target compiles
// automatically. Add it only when that CLT layout is present; full Xcode
// toolchains are left untouched.
let cltTestingPluginPath = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSwiftSettings: [SwiftSetting] =
  FileManager.default.fileExists(atPath: cltTestingPluginPath)
  ? [.unsafeFlags(["-plugin-path", cltTestingPluginPath])]
  : []

let package = Package(
  name: "QuietControl",
  defaultLocalization: "en",
  platforms: [.macOS(.v14)],
  products: [

  // ── libraries ──────────────────────────────────────────────────────

  .library(name: "BmapCore", targets: ["BmapCore"]),
  .library(name: "BmapLink", targets: ["BmapLink"]),
  .library(name: "BmapSession", targets: ["BmapSession"]),
  .library(name: "VirtualHeadphone", targets: ["VirtualHeadphone"]),
  .library(name: "BmapBLE", targets: ["BmapBLE"]),
  .library(name: "BmapRFCOMM", targets: ["BmapRFCOMM"]),
  .library(name: "MacAudio", targets: ["MacAudio"]),
  .library(name: "QuietControlAutomation", targets: ["QuietControlAutomation"]),

  // ── executables ────────────────────────────────────────────────────

  // Case-insensitive APFS collides product build outputs that differ only by
  // case, so the app's SwiftPM product is QuietControlApp; the bundle script
  // installs it as QuietControl.app/Contents/MacOS/QuietControl. The target and
  // module remain QuietControl. The CLI product is `quietcontrol`.
  .executable(name: "QuietControlApp", targets: ["QuietControl"]),
  .executable(name: "QuietControlWidget", targets: ["QuietControlWidget"]),
  .executable(name: "quietcontrol", targets: ["QuietControlCLI"]),
  .executable(name: "quietcontrol-probe", targets: ["QuietControlProbe"]),
  ],
  targets: [

  // ── library targets ────────────────────────────────────────────────

  .target(name: "BmapCore"),
  .target(name: "BmapLink", dependencies: ["BmapCore"]),
  .target(name: "BmapSession", dependencies: ["BmapCore", "BmapLink"]),
  .target(name: "VirtualHeadphone", dependencies: ["BmapCore", "BmapLink"]),
  .target(name: "BmapBLE", dependencies: ["BmapCore"]),
  .target(name: "BmapRFCOMM", dependencies: ["BmapCore"]),
  .target(name: "MacAudio", dependencies: ["BmapCore"]),
  .target(name: "QuietControlAutomation"),
  .target(name: "QuietControlProbeCore", dependencies: ["BmapCore"]),

  // ── executable targets ─────────────────────────────────────────────

  .executableTarget(
    name: "QuietControl",
    dependencies: [
      "BmapCore", "BmapLink", "BmapSession", "BmapBLE", "BmapRFCOMM", "MacAudio",
      "QuietControlAutomation",
    ],
    resources: [.process("Resources")]
  ),
  .executableTarget(
    name: "QuietControlWidget", dependencies: ["QuietControlAutomation"]),
  .executableTarget(
    name: "QuietControlCLI", dependencies: ["QuietControlAutomation"]),
  .executableTarget(
    name: "QuietControlProbe", dependencies: ["BmapCore", "BmapBLE", "QuietControlProbeCore"]),

  // ── test targets ───────────────────────────────────────────────────

  .testTarget(name: "BmapCoreTests", dependencies: ["BmapCore"], swiftSettings: testSwiftSettings),
  .testTarget(
    name: "BmapLinkTests", dependencies: ["BmapLink", "BmapCore", "VirtualHeadphone"],
    swiftSettings: testSwiftSettings),
  .testTarget(
    name: "BmapSessionTests",
    dependencies: ["BmapSession", "BmapLink", "BmapCore", "VirtualHeadphone"],
    swiftSettings: testSwiftSettings),
  .testTarget(
    name: "VirtualHeadphoneTests",
    dependencies: ["VirtualHeadphone", "BmapCore", "BmapLink"],
    swiftSettings: testSwiftSettings),
  .testTarget(
    name: "QuietControlProbeTests", dependencies: ["QuietControlProbeCore", "BmapCore"],
    swiftSettings: testSwiftSettings),
  .testTarget(
    name: "BmapBLETests", dependencies: ["BmapBLE", "BmapCore", "BmapLink", "VirtualHeadphone"],
    swiftSettings: testSwiftSettings),
  .testTarget(
    name: "BmapRFCOMMTests",
    dependencies: [
      "BmapRFCOMM", "BmapCore", "BmapLink", "BmapSession", "VirtualHeadphone",
    ],
    swiftSettings: testSwiftSettings),
  .testTarget(
    name: "MacAudioTests", dependencies: ["MacAudio", "BmapCore"], swiftSettings: testSwiftSettings),
  .testTarget(
    name: "QuietControlAutomationTests", dependencies: ["QuietControlAutomation"],
    swiftSettings: testSwiftSettings),
  .testTarget(
    name: "QuietControlTests",
    dependencies: [
      "QuietControl", "QuietControlAutomation", "BmapCore", "BmapLink", "BmapSession", "BmapBLE",
      "BmapRFCOMM", "MacAudio", "VirtualHeadphone",
    ],
    swiftSettings: testSwiftSettings),
  ],
  swiftLanguageModes: [.v6]
)
