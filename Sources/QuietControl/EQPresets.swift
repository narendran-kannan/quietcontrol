import BmapCore
import CoreFoundation
import Foundation

/// Built-in 3-band EQ presets (QC-15). This is the single editable table:
/// values are ordered Bass, Mid, Treble and stay within the protocol −10…+10
/// range. When the device reports a narrower min/max range, application clamps
/// each target to the device range before diffing/applying.
enum BuiltInEQPreset: String, CaseIterable, Equatable, Hashable, Sendable {
  case flat
  case bassPlus
  case vocal
  case podcast
  case bright

  var id: String { rawValue }

  /// Values in Bass, Mid, Treble order.
  var values: [Int] {
    switch self {
    case .flat: [0, 0, 0]
    case .bassPlus: [4, 1, 2]
    case .vocal: [0, 3, 1]
    case .podcast: [-2, 3, 0]
    case .bright: [0, 1, 4]
    }
  }

  var displayName: String {
    switch self {
    case .flat: L10n.eqPresetFlat
    case .bassPlus: L10n.eqPresetBassPlus
    case .vocal: L10n.eqPresetVocal
    case .podcast: L10n.eqPresetPodcast
    case .bright: L10n.eqPresetBright
    }
  }

  /// Bag of names reserved by the built-in table (used to reject ambiguous
  /// custom preset names case-insensitively).
  static func reservedNameKeys() -> Set<String> {
    var keys = Set(allCases.map { CustomEQPreset.nameKey($0.displayName) })
    for preset in allCases {
      keys.insert(CustomEQPreset.nameKey(preset.rawValue))
    }
    return keys
  }
}

/// A selectable EQ preset: either a built-in table entry or a user-saved
/// custom preset.
enum EQPreset: Equatable, Hashable, Sendable {
  case builtIn(BuiltInEQPreset)
  case custom(CustomEQPreset)

  var id: String {
    switch self {
    case .builtIn(let preset): preset.id
    case .custom(let preset): preset.id.uuidString
    }
  }

  var values: [Int] {
    switch self {
    case .builtIn(let preset): preset.values
    case .custom(let preset): preset.values
    }
  }

  var displayName: String {
    switch self {
    case .builtIn(let preset): preset.displayName
    case .custom(let preset): preset.name
    }
  }

  var isBuiltIn: Bool {
    if case .builtIn = self { return true }
    return false
  }
}

enum CustomEQPresetValidationError: Error, Equatable, Sendable {
  case emptyName
  case nameTooLong
  case invalidValues
  case duplicateName
  case unavailable
  case storageFailed(String)
}

/// Locally stored custom EQ preset: `id`, trimmed display name, and three
/// integer values in Bass/Mid/Treble order within −10…+10.
enum CustomEQPresetSaveOutcome: Equatable, Sendable {
  case saved(CustomEQPreset)
  case invalid(CustomEQPresetValidationError)
  case unavailable
}

struct CustomEQPreset: Equatable, Hashable, Identifiable, Sendable {
  static let maxNameLength = 32

  let id: UUID
  let name: String
  let values: [Int]

  init(id: UUID = UUID(), name: String, values: [Int]) throws {
    let normalized = Self.normalized(name)
    guard !normalized.isEmpty else {
      throw CustomEQPresetValidationError.emptyName
    }
    guard normalized.count <= Self.maxNameLength else {
      throw CustomEQPresetValidationError.nameTooLong
    }
    guard values.count == 3,
      values.allSatisfy({ BmapValidation.validEQRange.contains($0) })
    else {
      throw CustomEQPresetValidationError.invalidValues
    }
    self.id = id
    self.name = normalized
    self.values = values
  }

  static func normalized(_ raw: String) -> String {
    raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// Case-insensitive normalized key used for duplicate-name checks and
  /// corrupt-store deduplication.
  static func nameKey(_ raw: String) -> String {
    normalized(raw).lowercased()
  }

  var bass: Int { values[0] }
  var mid: Int { values[1] }
  var treble: Int { values[2] }
}

/// Clamping/matching helpers shared by preset application and presentation.
enum EQPresetLogic {
  /// Clamps one value into the device-reported range for `band` (intersected
  /// with the protocol −10…+10 range). Falls back to the protocol range if the
  /// band is unexpectedly absent.
  static func clamp(_ value: Int, band: EQBand, profile: EQProfile) -> Int {
    let protocolRange = BmapValidation.validEQRange
    let lower: Int
    let upper: Int
    if let level = profile[band] {
      lower = max(Int(level.min), protocolRange.lowerBound)
      upper = min(Int(level.max), protocolRange.upperBound)
    } else {
      lower = protocolRange.lowerBound
      upper = protocolRange.upperBound
    }
    guard lower <= upper else { return lower }
    return min(max(value, lower), upper)
  }

  /// Clamps preset values (Bass, Mid, Treble order) to the device-reported
  /// min/max before diffing/applying. Never implicitly widens the device range.
  static func clampedTargets(values: [Int], profile: EQProfile) -> [EQBand: Int] {
    var targets: [EQBand: Int] = [:]
    for (index, band) in EQBand.allCases.enumerated() {
      let raw = index < values.count ? values[index] : 0
      targets[band] = clamp(raw, band: band, profile: profile)
    }
    return targets
  }

  /// True when the confirmed profile's values exactly equal the clamped preset
  /// values for every band. Used to derive the active preset only from fresh
  /// confirmed hardware state.
  static func matches(values: [Int], profile: EQProfile) -> Bool {
    let targets = clampedTargets(values: values, profile: profile)
    for band in EQBand.allCases {
      guard let target = targets[band], let level = profile[band] else {
        return false
      }
      guard Int(level.current) == target else { return false }
    }
    return true
  }

  /// Active built-in preset for a fresh confirmed profile, or nil.
  static func activeBuiltIn(for profile: EQProfile) -> BuiltInEQPreset? {
    BuiltInEQPreset.allCases.first { matches(values: $0.values, profile: profile) }
  }

  /// Active custom preset for a fresh confirmed profile. Custom highlight is
  /// only considered when no built-in preset matches the same values.
  static func activeCustom(
    for profile: EQProfile,
    customPresets: [CustomEQPreset]
  ) -> CustomEQPreset? {
    guard activeBuiltIn(for: profile) == nil else { return nil }
    return customPresets.first { matches(values: $0.values, profile: profile) }
  }
}

// MARK: - Custom preset persistence

struct CustomEQPresetLoadResult: Equatable, Sendable {
  let presets: [CustomEQPreset]
  let droppedEntryCount: Int
  let error: String?

  init(presets: [CustomEQPreset] = [], droppedEntryCount: Int = 0, error: String? = nil) {
    self.presets = presets
    self.droppedEntryCount = droppedEntryCount
    self.error = error
  }
}

enum CustomEQPresetStoreError: Error, Equatable, Sendable, CustomStringConvertible {
  case unreadable(String)
  case corrupt(String)
  case writeFailed(String)

  var description: String {
    switch self {
    case .unreadable(let detail): "Couldn't read saved presets: \(detail)"
    case .corrupt(let detail): "Saved presets file is invalid: \(detail)"
    case .writeFailed(let detail): "Couldn't save presets: \(detail)"
    }
  }
}

/// Local-only custom preset storage. Production uses a JSON file in
/// `Application Support/QuietControl/custom-eq-presets.json`; explicit test
/// `AppModel` initializers default to `InMemoryCustomEQPresetStore` so tests
/// never read or write the real user's files.
protocol CustomEQPresetStoring: AnyObject {
  func load() -> CustomEQPresetLoadResult
  func save(_ presets: [CustomEQPreset]) throws
}

final class InMemoryCustomEQPresetStore: CustomEQPresetStoring {
  private var stored: [CustomEQPreset]

  init(initial: [CustomEQPreset] = []) {
    self.stored = initial
  }

  func load() -> CustomEQPresetLoadResult {
    CustomEQPresetLoadResult(presets: stored)
  }

  func save(_ presets: [CustomEQPreset]) throws {
    self.stored = presets
  }
}

/// JSON file store. The file is an array of
/// `{ "id": "<uuid>", "name": "...", "values": [bass, mid, treble] }`
/// objects. Loading tolerates a missing file (empty), corrupt JSON (recorded
/// error, empty list), and partially invalid entries (valid entries kept,
/// invalid/duplicate entries dropped and counted).
final class FileCustomEQPresetStore: CustomEQPresetStoring {
  let fileURL: URL

  init(fileURL: URL) {
    self.fileURL = fileURL
  }

  /// Production location: Application Support/QuietControl/custom-eq-presets.json.
  static func defaultStore(fileManager: FileManager = .default) -> FileCustomEQPresetStore {
    let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    let directory = base.appendingPathComponent("QuietControl", isDirectory: true)
    return FileCustomEQPresetStore(
      fileURL: directory.appendingPathComponent("custom-eq-presets.json"))
  }

  func load() -> CustomEQPresetLoadResult {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return CustomEQPresetLoadResult()
    }
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch {
      return CustomEQPresetLoadResult(error: "Couldn't read saved presets: \(error)")
    }
    if data.isEmpty {
      return CustomEQPresetLoadResult()
    }
    let rawObject: Any
    do {
      rawObject = try JSONSerialization.jsonObject(with: data, options: [])
    } catch {
      return CustomEQPresetLoadResult(error: "Saved presets file is invalid JSON: \(error)")
    }
    guard let rawEntries = rawObject as? [Any] else {
      return CustomEQPresetLoadResult(
        error: "Saved presets file is invalid: expected a JSON array")
    }

    var presets: [CustomEQPreset] = []
    var seenIDs = Set<UUID>()
    var seenNames = Set<String>()
    var dropped = 0

    for entry in rawEntries {
      guard let dictionary = entry as? [String: Any],
        let idString = dictionary["id"] as? String,
        let id = UUID(uuidString: idString),
        let rawName = dictionary["name"] as? String,
        let rawValues = dictionary["values"] as? [Any]
      else {
        dropped += 1
        continue
      }
      let values: [Int] = rawValues.compactMap { value in
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() {
          return nil
        }
        let doubleValue = number.doubleValue
        let intValue = number.intValue
        if Double(intValue) == doubleValue {
          return intValue
        }
        return nil
      }
      guard values.count == rawValues.count,
        let preset = try? CustomEQPreset(id: id, name: rawName, values: values)
      else {
        dropped += 1
        continue
      }
      guard seenIDs.insert(preset.id).inserted else {
        dropped += 1
        continue
      }
      let key = CustomEQPreset.nameKey(preset.name)
      guard seenNames.insert(key).inserted else {
        dropped += 1
        continue
      }
      presets.append(preset)
    }

    let error: String? =
      dropped > 0
      ? "Ignored \(dropped) invalid custom preset \(dropped == 1 ? "entry" : "entries")"
      : nil
    return CustomEQPresetLoadResult(
      presets: presets,
      droppedEntryCount: dropped,
      error: error
    )
  }

  func save(_ presets: [CustomEQPreset]) throws {
    let payload: [[String: Any]] = presets.map { preset in
      [
        "id": preset.id.uuidString,
        "name": preset.name,
        "values": preset.values,
      ]
    }
    do {
      let data = try JSONSerialization.data(
        withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
      let directory = fileURL.deletingLastPathComponent()
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true)
      try data.write(to: fileURL, options: .atomic)
    } catch {
      throw CustomEQPresetStoreError.writeFailed(String(describing: error))
    }
  }
}

/// Signed EQ value formatting (`+4`, `0`, `−2`) using localized number formats.
enum EQValueFormatter {
  static func format(_ value: Int) -> String {
    if value > 0 {
      return L10n.eqValuePositive(value)
    }
    if value < 0 {
      return L10n.eqValueNegative(-value)
    }
    return L10n.eqValueZero
  }

  static func range(min: Int, max: Int) -> String {
    "\(format(min))…\(format(max))"
  }
}
