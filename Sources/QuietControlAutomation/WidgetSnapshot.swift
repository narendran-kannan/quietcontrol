import Foundation

/// Confirmed listening-mode state stored in the shared widget snapshot.
///
/// Raw protocol values are preserved honestly: the three controlled presets map
/// to `quiet`/`aware`/`immersion`, other device presets to `cinema`/`custom`,
/// the live-modified `0xFF` state to `liveModified`, and anything else to
/// `unknown` (never guessed as a preset).
public enum WidgetSnapshotMode: Equatable, Hashable, Sendable {
  case quiet
  case aware
  case immersion
  case cinema
  case custom(UInt8)
  case liveModified
  case unknown(UInt8)
  case unavailable

  public init(rawValue: UInt8) {
    switch rawValue {
    case 0: self = .quiet
    case 1: self = .aware
    case 2: self = .immersion
    case 3: self = .cinema
    case 4...10: self = .custom(rawValue)
    case 0xFF: self = .liveModified
    default: self = .unknown(rawValue)
    }
  }

  public var token: String {
    switch self {
    case .quiet: "quiet"
    case .aware: "aware"
    case .immersion: "immersion"
    case .cinema: "cinema"
    case .custom(let value): "custom:\(value)"
    case .liveModified: "liveModified"
    case .unknown(let value): "unknown:\(value)"
    case .unavailable: "unavailable"
    }
  }

  public init?(token: String) {
    switch token {
    case "quiet": self = .quiet
    case "aware": self = .aware
    case "immersion": self = .immersion
    case "cinema": self = .cinema
    case "liveModified": self = .liveModified
    case "unavailable": self = .unavailable
    default:
      if token.hasPrefix("custom:"), let value = UInt8(token.dropFirst("custom:".count)),
        (4...10).contains(value)
      {
        self = .custom(value)
      } else if token.hasPrefix("unknown:"),
        let value = UInt8(token.dropFirst("unknown:".count))
      {
        self = .unknown(value)
      } else {
        return nil
      }
    }
  }

  /// Plain-English label shared by the widget rendering and tests.
  public var displayName: String {
    switch self {
    case .quiet: "Quiet"
    case .aware: "Aware"
    case .immersion: "Immersion"
    case .cinema: "Cinema"
    case .custom(let value): "Custom \(value)"
    case .liveModified: "Modified"
    case .unknown(let value): "Unknown (\(value))"
    case .unavailable: "—"
    }
  }

  public var systemImage: String {
    switch self {
    case .quiet: "moon.fill"
    case .aware: "ear"
    case .immersion: "wave.3.right"
    case .cinema: "film"
    case .custom: "slider.horizontal.3"
    case .liveModified: "slider.horizontal.3"
    case .unknown: "questionmark.circle"
    case .unavailable: "minus.circle"
    }
  }

  /// Only the three controlled presets can be chosen as a quick action.
  public var automationMode: AutomationMode? {
    switch self {
    case .quiet: .quiet
    case .aware: .aware
    case .immersion: .immersion
    default: nil
    }
  }
}

extension WidgetSnapshotMode: Codable {
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let raw = try container.decode(String.self)
    guard let mode = WidgetSnapshotMode(token: raw) else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Unknown widget mode token '\(raw)'")
    }
    self = mode
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(token)
  }
}

/// Versioned local snapshot shared between the app and the WidgetKit extension.
///
/// The snapshot contains only confirmed app state (ready connection, device
/// display name, aggregate battery percentage, confirmed listening mode) and a
/// timestamp. It is written atomically to a local JSON file; no network or
/// third-party storage is involved.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
  public static let currentSchemaVersion = 1

  public let schemaVersion: Int
  public let deviceName: String?
  public let batteryPercent: Int?
  public let connected: Bool
  public let mode: WidgetSnapshotMode
  public let timestamp: Date

  public init(
    deviceName: String?,
    batteryPercent: Int?,
    connected: Bool,
    mode: WidgetSnapshotMode,
    timestamp: Date,
    schemaVersion: Int = WidgetSnapshot.currentSchemaVersion
  ) {
    self.schemaVersion = schemaVersion
    let trimmed = deviceName?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.deviceName = (trimmed?.isEmpty == false) ? trimmed : nil
    if let batteryPercent, (0...100).contains(batteryPercent) {
      self.batteryPercent = batteryPercent
    } else {
      self.batteryPercent = nil
    }
    self.connected = connected
    self.mode = mode
    self.timestamp = timestamp
  }

  private enum CodingKeys: String, CodingKey {
    case schemaVersion
    case deviceName
    case batteryPercent
    case connected
    case mode
    case timestamp
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let version = try container.decode(Int.self, forKey: .schemaVersion)
    guard version == Self.currentSchemaVersion else {
      throw DecodingError.dataCorruptedError(
        forKey: .schemaVersion,
        in: container,
        debugDescription:
          "Unsupported widget snapshot schema version \(version) (expected \(Self.currentSchemaVersion))"
      )
    }
    let deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName)
    let batteryPercent = try container.decodeIfPresent(Int.self, forKey: .batteryPercent)
    let connected = try container.decode(Bool.self, forKey: .connected)
    let mode = try container.decode(WidgetSnapshotMode.self, forKey: .mode)
    let timestamp = try container.decode(Date.self, forKey: .timestamp)
    self.init(
      deviceName: deviceName,
      batteryPercent: batteryPercent,
      connected: connected,
      mode: mode,
      timestamp: timestamp,
      schemaVersion: version
    )
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(schemaVersion, forKey: .schemaVersion)
    try container.encodeIfPresent(deviceName, forKey: .deviceName)
    try container.encodeIfPresent(batteryPercent, forKey: .batteryPercent)
    try container.encode(connected, forKey: .connected)
    try container.encode(mode, forKey: .mode)
    try container.encode(timestamp, forKey: .timestamp)
  }
}

/// Local injectable persistence boundary for the widget snapshot.
public protocol WidgetSnapshotStoring: AnyObject {
  func load() -> WidgetSnapshot?
  func save(_ snapshot: WidgetSnapshot) throws
  func clear()
}

/// Atomic JSON file store at `Application Support/QuietControl/widget-snapshot.json`
/// (or an injected URL for tests). Missing, corrupt, or version-mismatched files
/// are treated as "no snapshot" rather than crashing.
public final class FileWidgetSnapshotStore: WidgetSnapshotStoring, @unchecked Sendable {
  public let url: URL
  private let fileManager: FileManager
  private let lock = NSLock()

  public init(url: URL, fileManager: FileManager = .default) {
    self.url = url
    self.fileManager = fileManager
  }

  /// Default App Group identifier used by App Store / sandboxed builds. The
  /// actual identifier is build-configured through the `QuietControlAppGroup`
  /// Info.plist key (present in both the app and the widget) so it can match
  /// the team-prefixed or registered `group.*` identifier in the provisioning
  /// profile. Ad-hoc/GitHub builds omit the key and never touch App Group
  /// containers.
  public static let defaultAppGroupIdentifier = "group.io.github.narendran-kannan.quietcontrol"
  public static let appGroupInfoPlistKey = "QuietControlAppGroup"

  /// Returns the configured App Group identifier from an Info.plist
  /// dictionary, or `nil` when the key is absent/empty. Callers must not call
  /// `containerURL(forSecurityApplicationGroupIdentifier:)` without it: on
  /// macOS 15+ asking for an unentitled group container can show users a
  /// "would like to access data from other apps" prompt on every launch.
  public static func configuredAppGroupIdentifier(
    infoDictionary: [String: Any]?
  ) -> String? {
    guard let raw = infoDictionary?[appGroupInfoPlistKey] as? String else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  public static func defaultURL(
    fileManager: FileManager = .default,
    infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
    containerURL: ((String) -> URL?)? = nil
  ) -> URL {
    // Only consult the App Group container when the bundle was explicitly
    // configured with one (sandboxed App Store builds). `containerURL` can
    // return a non-nil path even when the process lacks the App Groups
    // entitlement; using that nonexistent, unwritable container would silently
    // drop every snapshot write, so require an existing writable directory (or
    // one that can be created, as in entitled builds).
    if let groupIdentifier = configuredAppGroupIdentifier(infoDictionary: infoDictionary) {
      let resolver =
        containerURL ?? { identifier in
          fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        }
      let groupURL = resolver(groupIdentifier)
      if let groupBase = usableGroupBaseURL(groupURL, fileManager: fileManager) {
        return groupBase.appending(path: "widget-snapshot.json", directoryHint: .notDirectory)
      }
    }
    let base = applicationSupportBase(fileManager: fileManager)
    return
      base
      .appending(path: "QuietControl", directoryHint: .isDirectory)
      .appending(path: "widget-snapshot.json", directoryHint: .notDirectory)
  }

  /// Returns `groupURL` only when it is an existing writable directory or can
  /// be created (entitled builds). Unentitled ad-hoc builds fall back to the
  /// shared Application Support path instead of failing every save.
  static func usableGroupBaseURL(_ groupURL: URL?, fileManager: FileManager) -> URL? {
    guard let groupURL else { return nil }
    var isDirectory: ObjCBool = false
    if fileManager.fileExists(atPath: groupURL.path, isDirectory: &isDirectory) {
      guard isDirectory.boolValue, fileManager.isWritableFile(atPath: groupURL.path) else {
        return nil
      }
      return groupURL
    }
    do {
      try fileManager.createDirectory(at: groupURL, withIntermediateDirectories: true)
      return groupURL
    } catch {
      return nil
    }
  }

  static func applicationSupportBase(fileManager: FileManager) -> URL {
    (try? fileManager.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )) ?? fileManager.homeDirectoryForCurrentUser.appending(
      path: "Library/Application Support", directoryHint: .isDirectory)
  }

  public static func defaultStore(fileManager: FileManager = .default) -> FileWidgetSnapshotStore {
    FileWidgetSnapshotStore(url: defaultURL(fileManager: fileManager), fileManager: fileManager)
  }

  public func load() -> WidgetSnapshot? {
    lock.lock()
    defer { lock.unlock() }
    guard let data = try? Data(contentsOf: url) else { return nil }
    let decoder = JSONDecoder()
    return try? decoder.decode(WidgetSnapshot.self, from: data)
  }

  public func save(_ snapshot: WidgetSnapshot) throws {
    lock.lock()
    defer { lock.unlock() }
    let directory = url.deletingLastPathComponent()
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(snapshot)
    try data.write(to: url, options: [.atomic])
    // The snapshot contains the headphone display name; keep it readable only
    // by the current user (app, widget, and App Group members run as the user).
    try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  public func clear() {
    lock.lock()
    defer { lock.unlock() }
    try? fileManager.removeItem(at: url)
  }
}

/// Test-safe in-memory store; never touches disk.
public final class InMemoryWidgetSnapshotStore: WidgetSnapshotStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var storedSnapshot: WidgetSnapshot?

  public init(snapshot: WidgetSnapshot? = nil) {
    self.storedSnapshot = snapshot
  }

  public func load() -> WidgetSnapshot? {
    lock.lock()
    defer { lock.unlock() }
    return storedSnapshot
  }

  public func save(_ snapshot: WidgetSnapshot) throws {
    lock.lock()
    storedSnapshot = snapshot
    lock.unlock()
  }

  public func clear() {
    lock.lock()
    storedSnapshot = nil
    lock.unlock()
  }
}

/// Pure presentation model for the widget's small/medium layouts. Kept
/// Foundation-only so it is unit-testable without linking WidgetKit.
public struct WidgetSnapshotPresentation: Equatable, Sendable {
  public let hasSnapshot: Bool
  public let isConnected: Bool
  public let deviceText: String
  public let statusText: String
  public let batteryText: String
  public let batteryDetailText: String
  public let modeText: String
  public let modeSystemImage: String
  public let deepLinkURL: URL
  public let accessibilityLabel: String

  public static func make(snapshot: WidgetSnapshot?) -> WidgetSnapshotPresentation {
    let deepLink = ControlURLBuilder.statusURL()
    guard let snapshot else {
      return WidgetSnapshotPresentation(
        hasSnapshot: false,
        isConnected: false,
        deviceText: "QuietControl",
        statusText: "Not connected",
        batteryText: "—",
        batteryDetailText: "Battery unknown",
        modeText: "—",
        modeSystemImage: "headphones",
        deepLinkURL: deepLink,
        accessibilityLabel: "QuietControl, not connected"
      )
    }
    let connected = snapshot.connected
    let device = snapshot.deviceName ?? "QuietControl"
    let batteryText = snapshot.batteryPercent.map { "\($0)%" } ?? "—"
    let batteryDetail =
      snapshot.batteryPercent.map { "Battery \($0)%" } ?? "Battery unknown"
    let modeText = connected ? snapshot.mode.displayName : "—"
    let modeImage = connected ? snapshot.mode.systemImage : "headphones"
    let status = connected ? "Connected" : "Not connected"
    let accessibility =
      [
        "QuietControl", status, device, modeText == "—" ? nil : "Mode \(modeText)",
        batteryDetail,
      ].compactMap { $0 }.joined(separator: ", ")
    return WidgetSnapshotPresentation(
      hasSnapshot: true,
      isConnected: connected,
      deviceText: device,
      statusText: status,
      batteryText: batteryText,
      batteryDetailText: batteryDetail,
      modeText: modeText,
      modeSystemImage: modeImage,
      deepLinkURL: deepLink,
      accessibilityLabel: accessibility
    )
  }
}
