import Foundation
import Testing

@testable import QuietControlAutomation

// MARK: - Widget snapshot model

@Test func widgetSnapshotModeMapsRawValuesTokensAndDisplay() {
  #expect(WidgetSnapshotMode(rawValue: 0) == .quiet)
  #expect(WidgetSnapshotMode(rawValue: 1) == .aware)
  #expect(WidgetSnapshotMode(rawValue: 2) == .immersion)
  #expect(WidgetSnapshotMode(rawValue: 3) == .cinema)
  #expect(WidgetSnapshotMode(rawValue: 4) == .custom(4))
  #expect(WidgetSnapshotMode(rawValue: 10) == .custom(10))
  #expect(WidgetSnapshotMode(rawValue: 0xFF) == .liveModified)
  #expect(WidgetSnapshotMode(rawValue: 200) == .unknown(200))

  let modes: [WidgetSnapshotMode] = [
    .quiet, .aware, .immersion, .cinema, .custom(4), .liveModified, .unknown(200), .unavailable,
  ]
  for mode in modes {
    #expect(WidgetSnapshotMode(token: mode.token) == mode)
    #expect(WidgetSnapshotMode(rawValue: 0) == .quiet)
    #expect(!mode.displayName.isEmpty)
    #expect(!mode.systemImage.isEmpty)
  }
  #expect(WidgetSnapshotMode.quiet.displayName == "Quiet")
  #expect(WidgetSnapshotMode.aware.displayName == "Aware")
  #expect(WidgetSnapshotMode.immersion.displayName == "Immersion")
  #expect(WidgetSnapshotMode.cinema.displayName == "Cinema")
  #expect(WidgetSnapshotMode.custom(4).displayName == "Custom 4")
  #expect(WidgetSnapshotMode.liveModified.displayName == "Modified")
  #expect(WidgetSnapshotMode.unknown(200).displayName == "Unknown (200)")
  #expect(WidgetSnapshotMode.quiet.automationMode == .quiet)
  #expect(WidgetSnapshotMode.aware.automationMode == .aware)
  #expect(WidgetSnapshotMode.immersion.automationMode == .immersion)
  #expect(WidgetSnapshotMode.liveModified.automationMode == nil)
  #expect(WidgetSnapshotMode.unavailable.automationMode == nil)
  #expect(WidgetSnapshotMode(token: "bogus") == nil)
  #expect(WidgetSnapshotMode(token: "custom:200") == nil)
}

@Test func widgetSnapshotRoundTripsEveryModeAndSanitizesFields() throws {
  let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
  for mode in [
    WidgetSnapshotMode.quiet, .aware, .immersion, .cinema, .custom(5), .liveModified,
    .unknown(200), .unavailable,
  ] {
    let snapshot = WidgetSnapshot(
      deviceName: "  Test Headphones  ",
      batteryPercent: 78,
      connected: true,
      mode: mode,
      timestamp: timestamp
    )
    let data = try JSONEncoder().encode(snapshot)
    let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: data)
    #expect(decoded == snapshot)
    #expect(decoded.schemaVersion == WidgetSnapshot.currentSchemaVersion)
    #expect(decoded.deviceName == "Test Headphones")
    #expect(decoded.batteryPercent == 78)
    #expect(decoded.mode == mode)
    #expect(decoded.timestamp == timestamp)
  }

  let invalidBattery = WidgetSnapshot(
    deviceName: "   ",
    batteryPercent: 150,
    connected: true,
    mode: .quiet,
    timestamp: timestamp
  )
  #expect(invalidBattery.batteryPercent == nil)
  #expect(invalidBattery.deviceName == nil)
  #expect(
    WidgetSnapshot(
      deviceName: "X", batteryPercent: -1, connected: false, mode: .unavailable, timestamp: timestamp
    ).batteryPercent == nil)
}

@Test func widgetSnapshotRejectsUnsupportedSchemaVersion() throws {
  let json = Data(
    #"{"schemaVersion":99,"deviceName":"X","batteryPercent":50,"connected":true,"mode":"quiet","timestamp":0}"#.utf8
  )
  #expect(throws: DecodingError.self) {
    try JSONDecoder().decode(WidgetSnapshot.self, from: json)
  }
}

@Test func widgetFileStoreRoundTripsAndTreatsMissingCorruptAndVersionMismatchAsNoSnapshot() throws {
  let tempDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-widget-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: tempDirectory) }
  let url = tempDirectory.appendingPathComponent("nested/widget-snapshot.json")
  let store = FileWidgetSnapshotStore(url: url)

  #expect(store.load() == nil)
  let snapshot = WidgetSnapshot(
    deviceName: "Test Headphones",
    batteryPercent: 64,
    connected: true,
    mode: .immersion,
    timestamp: Date(timeIntervalSince1970: 1_700_000_000)
  )
  try store.save(snapshot)
  #expect(store.load() == snapshot)
  let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
    as? NSNumber
  #expect(permissions != nil)
  #expect((permissions?.intValue ?? 0) & 0o777 == 0o600)

  try Data("corrupt json".utf8).write(to: url)
  #expect(store.load() == nil)

  try Data(
    #"{"schemaVersion":99,"deviceName":"X","batteryPercent":50,"connected":true,"mode":"quiet","timestamp":0}"#.utf8
  ).write(to: url)
  #expect(store.load() == nil)

  try store.save(snapshot)
  store.clear()
  #expect(store.load() == nil)
  #expect(FileManager.default.fileExists(atPath: url.path) == false)
}

@Test func widgetInMemoryStoreRoundTripsAndClears() throws {
  let store = InMemoryWidgetSnapshotStore()
  #expect(store.load() == nil)
  let snapshot = WidgetSnapshot(
    deviceName: "Test Headphones",
    batteryPercent: 50,
    connected: true,
    mode: .aware,
    timestamp: Date(timeIntervalSince1970: 1_700_000_000)
  )
  try store.save(snapshot)
  #expect(store.load() == snapshot)
  store.clear()
  #expect(store.load() == nil)
}

// MARK: - Presentation helpers

@Test func widgetPresentationCoversMissingConnectedDisconnectedAndUnknown() {
  let missing = WidgetSnapshotPresentation.make(snapshot: nil)
  #expect(!missing.hasSnapshot)
  #expect(!missing.isConnected)
  #expect(missing.deviceText == "QuietControl")
  #expect(missing.statusText == "Not connected")
  #expect(missing.batteryText == "—")
  #expect(missing.modeText == "—")
  #expect(missing.deepLinkURL.absoluteString == "quietcontrol://status")
  #expect(missing.accessibilityLabel == "QuietControl, not connected")

  let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
  let connected = WidgetSnapshotPresentation.make(
    snapshot: WidgetSnapshot(
      deviceName: "Test Headphones",
      batteryPercent: 78,
      connected: true,
      mode: .immersion,
      timestamp: timestamp
    ))
  #expect(connected.hasSnapshot)
  #expect(connected.isConnected)
  #expect(connected.deviceText == "Test Headphones")
  #expect(connected.statusText == "Connected")
  #expect(connected.batteryText == "78%")
  #expect(connected.batteryDetailText == "Battery 78%")
  #expect(connected.modeText == "Immersion")
  #expect(connected.modeSystemImage == "wave.3.right")
  #expect(connected.deepLinkURL.absoluteString == "quietcontrol://status")
  #expect(connected.accessibilityLabel.contains("QuietControl"))
  #expect(connected.accessibilityLabel.contains("Connected"))
  #expect(connected.accessibilityLabel.contains("Test Headphones"))
  #expect(connected.accessibilityLabel.contains("Immersion"))
  #expect(connected.accessibilityLabel.contains("Battery 78%"))

  let unknownBattery = WidgetSnapshotPresentation.make(
    snapshot: WidgetSnapshot(
      deviceName: "Test Headphones",
      batteryPercent: nil,
      connected: true,
      mode: .liveModified,
      timestamp: timestamp
    ))
  #expect(unknownBattery.batteryText == "—")
  #expect(unknownBattery.batteryDetailText == "Battery unknown")
  #expect(unknownBattery.modeText == "Modified")
  #expect(unknownBattery.accessibilityLabel.contains("Battery unknown"))

  let disconnected = WidgetSnapshotPresentation.make(
    snapshot: WidgetSnapshot(
      deviceName: "Last Device",
      batteryPercent: 55,
      connected: false,
      mode: .aware,
      timestamp: timestamp
    ))
  #expect(disconnected.hasSnapshot)
  #expect(!disconnected.isConnected)
  #expect(disconnected.deviceText == "Last Device")
  #expect(disconnected.statusText == "Not connected")
  #expect(disconnected.modeText == "—")
  #expect(disconnected.modeSystemImage == "headphones")

  // Unknown device name with connected snapshot falls back to app name.
  let nameless = WidgetSnapshotPresentation.make(
    snapshot: WidgetSnapshot(
      deviceName: nil,
      batteryPercent: 20,
      connected: true,
      mode: .quiet,
      timestamp: timestamp
    ))
  #expect(nameless.deviceText == "QuietControl")
  #expect(nameless.modeText == "Quiet")
}

// MARK: - Cycle URL extension

@Test func cycleURLParsesBuildsAndWorksThroughCLI() {
  let url = ControlURLBuilder.cycleURL()
  #expect(url.absoluteString == "quietcontrol://cycle")
  #expect(ControlURLParser.parse(url) == .cycle)
  #expect(ControlURLParser.parse(string: "quietcontrol://cycle") == .cycle)
  #expect(ControlURLParser.parse(string: "quietcontrol://cycle/") == .cycle)
  #expect(ControlURLParser.parse(string: "quietcontrol://CYCLE?ignored=1") == .cycle)
  #expect(ControlURLParser.parse(string: "quietcontrol://cycle").isRecognized == true)
  #expect(ControlURLParser.parse(string: "quietcontrol://cycle").rejectionDescription == nil)
  let extra = ControlURLParser.parse(string: "quietcontrol://cycle/extra")
  guard case .unknown(let reason) = extra else {
    Issue.record("Expected unknown for cycle extra path, got \(extra)")
    return
  }
  #expect(reason.contains("/extra"))
  #expect(!extra.isRecognized)

  #expect(
    CLIArgumentParser.parse(["url", "quietcontrol://cycle"])
      == .action(.url(url)))
  #expect(CLIArgumentParser.parse(["mode", "quiet"]) == .action(.mode(.quiet, announce: false)))
  #expect(CLIArgumentParser.parse(["show"]) == .action(.show))
}

@Test func widgetDefaultURLAvoidsUnusableGroupContainerAndFallsBack() throws {
  let fm = FileManager.default
  let temp = fm.temporaryDirectory.appendingPathComponent("widget-store-\(UUID().uuidString)")
  try fm.createDirectory(at: temp, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: temp) }

  // Existing writable group container is used.
  #expect(FileWidgetSnapshotStore.usableGroupBaseURL(temp, fileManager: fm) == temp)

  // Non-nil container path that cannot be created (unentitled ad-hoc process)
  // must be rejected so writes fall back to Application Support.
  let unusable = URL(fileURLWithPath: "/dev/null/quietcontrol-group")
  #expect(FileWidgetSnapshotStore.usableGroupBaseURL(unusable, fileManager: fm) == nil)
  #expect(FileWidgetSnapshotStore.usableGroupBaseURL(nil, fileManager: fm) == nil)

  // A regular file at the container path is not a usable directory.
  let fileURL = temp.appendingPathComponent("not-a-directory")
  try Data("x".utf8).write(to: fileURL)
  #expect(FileWidgetSnapshotStore.usableGroupBaseURL(fileURL, fileManager: fm) == nil)

  // Without the build-configured key, defaultURL must not call containerURL
  // (avoids the macOS 15+ "access data from other apps" prompt on ad-hoc builds).
  let supportBase = FileWidgetSnapshotStore.applicationSupportBase(fileManager: fm)
  let expectedFallback = supportBase
    .appending(path: "QuietControl", directoryHint: .isDirectory)
    .appending(path: "widget-snapshot.json", directoryHint: .notDirectory)
  let resolvedWithoutKey = FileWidgetSnapshotStore.defaultURL(
    fileManager: fm, infoDictionary: [:])
  #expect(resolvedWithoutKey == expectedFallback)

  // Key parsing: trimmed non-empty string wins; missing/empty/non-string are nil.
  #expect(FileWidgetSnapshotStore.configuredAppGroupIdentifier(infoDictionary: nil) == nil)
  #expect(FileWidgetSnapshotStore.configuredAppGroupIdentifier(infoDictionary: [:]) == nil)
  #expect(
    FileWidgetSnapshotStore.configuredAppGroupIdentifier(
      infoDictionary: [FileWidgetSnapshotStore.appGroupInfoPlistKey: "   "]) == nil)
  #expect(
    FileWidgetSnapshotStore.configuredAppGroupIdentifier(
      infoDictionary: [FileWidgetSnapshotStore.appGroupInfoPlistKey: 42]) == nil)
  #expect(
    FileWidgetSnapshotStore.configuredAppGroupIdentifier(
      infoDictionary: [
        FileWidgetSnapshotStore.appGroupInfoPlistKey:
          "  group.io.github.narendran-kannan.quietcontrol  "
      ]) == "group.io.github.narendran-kannan.quietcontrol")
  #expect(
    FileWidgetSnapshotStore.defaultAppGroupIdentifier
      == "group.io.github.narendran-kannan.quietcontrol")

  // A configured group container is used when the resolver returns a usable
  // directory, and falls back to Application Support when it does not.
  let groupInfo = [
    FileWidgetSnapshotStore.appGroupInfoPlistKey: "group.io.github.narendran-kannan.quietcontrol"
  ]
  let resolvedConfigured = FileWidgetSnapshotStore.defaultURL(
    fileManager: fm, infoDictionary: groupInfo, containerURL: { _ in temp })
  #expect(resolvedConfigured == temp.appending(path: "widget-snapshot.json"))
  let resolvedUnusable = FileWidgetSnapshotStore.defaultURL(
    fileManager: fm, infoDictionary: groupInfo, containerURL: { _ in nil })
  #expect(resolvedUnusable == expectedFallback)
}
