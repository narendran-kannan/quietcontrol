import Foundation

/// Local-only connection preference settings (QC-24). Classic RFCOMM fallback
/// is off by default; BLE remains the primary/default transport.
struct ConnectionSettings: Codable, Equatable, Sendable {
  static let currentSchemaVersion = 1

  var schemaVersion: Int
  var classicFallbackEnabled: Bool

  init(
    schemaVersion: Int = ConnectionSettings.currentSchemaVersion,
    classicFallbackEnabled: Bool = false
  ) {
    self.schemaVersion = schemaVersion
    self.classicFallbackEnabled = classicFallbackEnabled
  }

  static let `default` = ConnectionSettings()

  private enum CodingKeys: String, CodingKey {
    case schemaVersion
    case classicFallbackEnabled
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let version = try container.decode(Int.self, forKey: .schemaVersion)
    guard version == Self.currentSchemaVersion else {
      throw DecodingError.dataCorruptedError(
        forKey: .schemaVersion,
        in: container,
        debugDescription:
          "Unsupported connection settings schema version \(version) (expected \(Self.currentSchemaVersion))"
      )
    }
    let enabled = try container.decodeIfPresent(Bool.self, forKey: .classicFallbackEnabled) ?? false
    self.init(schemaVersion: version, classicFallbackEnabled: enabled)
  }
}

struct ConnectionSettingsLoadResult: Equatable, Sendable {
  let settings: ConnectionSettings
  let error: String?

  init(settings: ConnectionSettings = .default, error: String? = nil) {
    self.settings = settings
    self.error = error
  }
}

enum ConnectionSettingsStoreError: Error, Equatable, Sendable, CustomStringConvertible {
  case writeFailed(String)

  var description: String {
    switch self {
    case .writeFailed(let detail):
      "Couldn't save connection settings: \(detail)"
    }
  }
}

/// Injectable store. Explicit test `AppModel` initializers default to
/// `InMemoryConnectionSettingsStore`, so tests never touch real user files.
protocol ConnectionSettingsStoring: AnyObject {
  func load() -> ConnectionSettingsLoadResult
  func save(_ settings: ConnectionSettings) throws
}

final class InMemoryConnectionSettingsStore: ConnectionSettingsStoring {
  private var stored: ConnectionSettings
  private var loadError: String?

  init(initial: ConnectionSettings = .default, loadError: String? = nil) {
    self.stored = initial
    self.loadError = loadError
  }

  func load() -> ConnectionSettingsLoadResult {
    ConnectionSettingsLoadResult(settings: stored, error: loadError)
  }

  func save(_ settings: ConnectionSettings) throws {
    stored = settings
    loadError = nil
  }
}

/// Local-only JSON persistence at
/// `Application Support/QuietControl/connection.json`. Missing, corrupt, or
/// version-mismatched files recover to safe defaults (fallback off) and
/// surface an error string.
final class FileConnectionSettingsStore: ConnectionSettingsStoring {
  let fileURL: URL

  init(fileURL: URL) {
    self.fileURL = fileURL
  }

  /// Production location: Application Support/QuietControl/connection.json.
  static func defaultStore(fileManager: FileManager = .default) -> FileConnectionSettingsStore {
    let base =
      fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support")
    let directory = base.appendingPathComponent("QuietControl", isDirectory: true)
    return FileConnectionSettingsStore(
      fileURL: directory.appendingPathComponent("connection.json"))
  }

  func load() -> ConnectionSettingsLoadResult {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return ConnectionSettingsLoadResult(settings: .default, error: nil)
    }
    do {
      let data = try Data(contentsOf: fileURL)
      if data.isEmpty {
        return ConnectionSettingsLoadResult(
          settings: .default, error: L10n.connectionStoreCorrupt("empty file"))
      }
      let decoded = try JSONDecoder().decode(ConnectionSettings.self, from: data)
      return ConnectionSettingsLoadResult(settings: decoded, error: nil)
    } catch {
      return ConnectionSettingsLoadResult(
        settings: .default,
        error: L10n.connectionStoreCorrupt(String(describing: error))
      )
    }
  }

  func save(_ settings: ConnectionSettings) throws {
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      let data = try encoder.encode(settings)
      let directory = fileURL.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try data.write(to: fileURL, options: .atomic)
    } catch {
      throw ConnectionSettingsStoreError.writeFailed(String(describing: error))
    }
  }
}
