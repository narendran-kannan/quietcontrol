import BmapSession
import Foundation
import Testing

@testable import QuietControl

/// Views, `AppModel`, `AppPresentation`, and the app entry point must stay
/// free of direct CoreBluetooth/IOBluetooth/BmapBLE/BmapRFCOMM imports; only
/// the connection adapter files may import their transport modules:
/// - `BLEHeadphoneConnectionFactory.swift` may import `BmapBLE`;
/// - `ClassicHeadphoneConnectionFactory.swift` may import `BmapRFCOMM`.
/// Neither app adapter imports CoreBluetooth/IOBluetooth directly.
@Test func quietControlViewsAndModelDoNotImportBluetoothFrameworks() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let appSources = repositoryRoot.appending(path: "Sources/QuietControl")
  let allowedBLEAdapter = "BLEHeadphoneConnectionFactory.swift"
  let allowedRFCOMMAdapter = "ClassicHeadphoneConnectionFactory.swift"
  let fileManager = FileManager.default

  guard let enumerator = fileManager.enumerator(
    at: appSources,
    includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles]
  ) else {
    Issue.record("Could not enumerate \(appSources.path())")
    return
  }

  var scanned = 0
  for case let file as URL in enumerator where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    // Ignore doc/line comments when checking for direct API usage.
    let code = contents
      .split(separator: "\n", omittingEmptySubsequences: false)
      .filter { line in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.hasPrefix("//") && !trimmed.hasPrefix("*") && !trimmed.hasPrefix("/*")
      }
      .joined(separator: "\n")
    let source = code.lowercased()
    for framework in ["corebluetooth", "iobluetooth", "coreaudio"] {
      #expect(
        !source.contains("import \(framework)"),
        "\(file.lastPathComponent) must not import \(framework)"
      )
    }
    if file.lastPathComponent != allowedBLEAdapter {
      #expect(
        !source.contains("import bmapble"),
        "\(file.lastPathComponent) must not import BmapBLE")
    }
    if file.lastPathComponent != allowedRFCOMMAdapter {
      #expect(
        !source.contains("import bmaprfcomm"),
        "\(file.lastPathComponent) must not import BmapRFCOMM")
    }
    #expect(
      !source.contains("cbcentralmanager"),
      "\(file.lastPathComponent) must not create a CBCentralManager"
    )
    scanned += 1
  }
  #expect(scanned > 0, "Expected QuietControl Swift sources to be scanned")
}

/// QC-24: `BmapRFCOMM` owns IOBluetooth and must stay free of CoreBluetooth/
/// BmapBLE; `BmapBLE` stays free of IOBluetooth/BmapRFCOMM; the Foundation
/// modules and MacAudio stay free of both Bluetooth transport modules.
@Test func bluetoothFrameworkImportsStayIsolatedToTheirModules() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let sources = repositoryRoot.appending(path: "Sources")
  let fileManager = FileManager.default

  func swiftFiles(in module: String) throws -> [URL] {
    let directory = sources.appending(path: module)
    guard
      let enumerator = fileManager.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return []
    }
    var files: [URL] = []
    for case let file as URL in enumerator where file.pathExtension == "swift" {
      files.append(file)
    }
    return files
  }

  // BmapRFCOMM may import IOBluetooth, never CoreBluetooth/BmapBLE.
  let rfcommFiles = try swiftFiles(in: "BmapRFCOMM")
  #expect(!rfcommFiles.isEmpty)
  var rfcommImportsIOBluetooth = false
  for file in rfcommFiles {
    let contents = try String(contentsOf: file, encoding: .utf8)
    if contents.contains("import IOBluetooth") {
      rfcommImportsIOBluetooth = true
    }
    for forbidden in ["CoreBluetooth", "BmapBLE", "SwiftUI", "AppKit", "CoreAudio"] {
      #expect(
        !contents.contains("import \(forbidden)"),
        "BmapRFCOMM/\(file.lastPathComponent) must not import \(forbidden)")
    }
  }
  #expect(rfcommImportsIOBluetooth, "BmapRFCOMM production adapter should import IOBluetooth")

  // BmapBLE stays CoreBluetooth-only (no IOBluetooth/BmapRFCOMM).
  for file in try swiftFiles(in: "BmapBLE") {
    let contents = try String(contentsOf: file, encoding: .utf8)
    for forbidden in ["IOBluetooth", "BmapRFCOMM"] {
      #expect(
        !contents.contains("import \(forbidden)"),
        "BmapBLE/\(file.lastPathComponent) must not import \(forbidden)")
    }
  }

  // Foundation-only modules and MacAudio never import Bluetooth frameworks.
  let nonBluetoothModules = [
    "BmapCore", "BmapLink", "BmapSession", "VirtualHeadphone",
    "QuietControlAutomation", "QuietControlCLI", "MacAudio",
    "QuietControlProbeCore", "QuietControlWidget",
  ]
  for module in nonBluetoothModules {
    for file in try swiftFiles(in: module) {
      let contents = try String(contentsOf: file, encoding: .utf8)
      for forbidden in ["CoreBluetooth", "IOBluetooth", "BmapBLE", "BmapRFCOMM"] {
        #expect(
          !contents.contains("import \(forbidden)"),
          "\(module)/\(file.lastPathComponent) must not import \(forbidden)")
      }
    }
  }
  // The read-only probe intentionally links BmapBLE (never raw Bluetooth
  // frameworks or the optional BmapRFCOMM fallback).
  for file in try swiftFiles(in: "QuietControlProbe") {
    let contents = try String(contentsOf: file, encoding: .utf8)
    for forbidden in ["CoreBluetooth", "IOBluetooth", "BmapRFCOMM"] {
      #expect(
        !contents.contains("import \(forbidden)"),
        "QuietControlProbe/\(file.lastPathComponent) must not import \(forbidden)")
    }
  }
}

/// Foundation-only modules must not import CoreAudio/MacAudio; CoreAudio stays
/// isolated to the MacAudio module.
@Test func coreAudioImportsStayIsolatedToMacAudioModule() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let sources = repositoryRoot.appending(path: "Sources")
  let foundationModules = [
    "BmapCore", "BmapLink", "BmapSession", "VirtualHeadphone",
    "QuietControlAutomation", "QuietControlCLI",
  ]
  for module in foundationModules {
    let directory = sources.appending(path: module)
    let files = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil)
    for file in files where file.pathExtension == "swift" {
      let contents = try String(contentsOf: file, encoding: .utf8)
      for framework in ["CoreAudio", "MacAudio"] {
        #expect(
          !contents.contains("import \(framework)"),
          "\(module)/\(file.lastPathComponent) must not import \(framework)")
      }
    }
  }
}

/// ServiceManagement stays isolated to the Launch at Login production adapter.
@Test func serviceManagementImportIsIsolatedToLaunchAtLoginAdapter() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let appSources = repositoryRoot.appending(path: "Sources/QuietControl")
  let allowed = "LaunchAtLogin.swift"
  let files = try FileManager.default.contentsOfDirectory(
    at: appSources, includingPropertiesForKeys: nil)
  for file in files where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    if file.lastPathComponent == allowed { continue }
    #expect(
      !contents.contains("import ServiceManagement"),
      "\(file.lastPathComponent) must not import ServiceManagement")
  }
}

/// The production `AppModel()` and menu-bar label must not touch Bluetooth at
/// launch: the BLE central is lazily created only on the first connect call.
@MainActor
@Test func productionModelAndMenuBarPresentationDoNotCreateCentralAtLaunch() async {
  let factory = BLEHeadphoneConnectionFactory()
  #expect(factory.hasCreatedCentral == false)
  let rfcommFactory = RFCOMMHeadphoneConnectionFactory()
  #expect(rfcommFactory.hasCreatedCentral == false)

  let idle = MenuBarPresentation.make(
    for: .idle, battery: BatteryStatus.empty)
  #expect(idle.percentageText == nil)
  #expect(factory.hasCreatedCentral == false)
  #expect(rfcommFactory.hasCreatedCentral == false)

  let model = AppModel()
  #expect(model.state == .idle)
  #expect(model.menuBar.percentageText == nil)
  #expect(model.header.battery.isUnavailable)
  #expect(model.connectionSettings.classicFallbackEnabled == false)
  #expect(model.connectionSettingsPresentation.activeTransportText == L10n.connectionTransportNotActive)
  #expect(factory.hasCreatedCentral == false)
  #expect(rfcommFactory.hasCreatedCentral == false)
  await model.shutdown()
}

/// Smart EQ is local-only: no network APIs, no MediaRemote/private framework,
/// no Apple Events/ScriptingBridge helper, and no URLSession anywhere in the
/// package source code. (QuietControlAutomation's URL opener only calls
/// NSWorkspace on an existing URL.)
@Test func localSmartEQAndSourcesContainNoNetworkOrMediaRemoteAccess() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let sources = repositoryRoot.appending(path: "Sources")
  let fileManager = FileManager.default
  guard let enumerator = fileManager.enumerator(
    at: sources,
    includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles]
  ) else {
    Issue.record("Could not enumerate \(sources.path())")
    return
  }
  var scanned = 0
  for case let file as URL in enumerator where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    let code = contents
      .split(separator: "\n", omittingEmptySubsequences: false)
      .filter { line in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.hasPrefix("//") && !trimmed.hasPrefix("*") && !trimmed.hasPrefix("/*")
      }
      .joined(separator: "\n")
      .lowercased()
    for forbidden in [
      "urlsession", "import network", "mediaremote", "nsapplescript", "scriptingbridge",
      "nwconnection",
    ] {
      #expect(
        !code.contains(forbidden),
        "\(file.lastPathComponent) must not contain local/network forbidden token \(forbidden)")
    }
    scanned += 1
  }
  #expect(scanned > 0)

  // Smart EQ files specifically stay Foundation/SwiftUI/local only.
  let smartEQFiles = [
    "Sources/BmapCore/NowPlaying.swift",
    "Sources/BmapSession/NowPlaying.swift",
    "Sources/QuietControl/SmartEQModel.swift",
    "Sources/QuietControl/SmartEQStatus.swift",
    "Sources/QuietControl/SmartEQController.swift",
    "Sources/QuietControl/SmartEQPresentation.swift",
    "Sources/QuietControl/AppModel+SmartEQ.swift",
  ]
  for relativePath in smartEQFiles {
    let contents = try String(
      contentsOf: repositoryRoot.appending(path: relativePath), encoding: .utf8)
    let code = contents
      .split(separator: "\n", omittingEmptySubsequences: false)
      .filter { line in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.hasPrefix("//") && !trimmed.hasPrefix("*") && !trimmed.hasPrefix("/*")
      }
      .joined(separator: "\n")
    for forbidden in ["import Network", "URLSession", "MediaRemote", "NSAppleScript"] {
      #expect(!code.contains(forbidden), "\(relativePath) contains \(forbidden)")
    }
  }
}

/// The WidgetKit extension is a separate executable target that must stay
/// independent of Bluetooth/CoreAudio/AppKit and only depend on the shared
/// Foundation-only snapshot model in QuietControlAutomation.
@Test func widgetExtensionStaysFreeOfBluetoothCoreAudioAndAppKit() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let widgetSources = repositoryRoot.appending(path: "Sources/QuietControlWidget")
  let files = try FileManager.default.contentsOfDirectory(
    at: widgetSources, includingPropertiesForKeys: nil)
  var scanned = 0
  for file in files where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    for framework in [
      "CoreBluetooth", "IOBluetooth", "BmapBLE", "BmapSession", "CoreAudio", "MacAudio", "AppKit",
      "Carbon", "ServiceManagement",
    ] {
      #expect(
        !contents.contains("import \(framework)"),
        "\(file.lastPathComponent) must not import \(framework)")
    }
    #expect(
      contents.contains("import WidgetKit"),
      "\(file.lastPathComponent) should be the WidgetKit extension")
    scanned += 1
  }
  #expect(scanned > 0)
}
