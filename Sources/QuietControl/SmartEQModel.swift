import BmapCore
import CoreFoundation
import Foundation

// MARK: - Mapping model

enum SmartEQMatchField: String, Codable, CaseIterable, Equatable, Sendable {
  case appBundleID
  case genre
  case title
  case artist

  /// Shown in the mapping row; keywords are user-authored local labels.
  var displayName: String {
    switch self {
    case .appBundleID: L10n.smartEQMatchApp
    case .genre: L10n.smartEQMatchGenre
    case .title: L10n.smartEQMatchTitle
    case .artist: L10n.smartEQMatchArtist
    }
  }
}

/// Reference to a built-in preset id/name or a custom preset id/name (QC-15).
/// Built-in ids are canonical raw values; custom entries prefer the UUID and
/// fall back to the saved name if the custom preset file changed.
enum SmartEQPresetReference: Equatable, Hashable, Sendable, Codable {
  case builtIn(String)
  case custom(id: UUID?, name: String?)

  static let flat = SmartEQPresetReference.builtIn(BuiltInEQPreset.flat.rawValue)

  init(preset: EQPreset) {
    switch preset {
    case .builtIn(let builtIn):
      self = .builtIn(builtIn.rawValue)
    case .custom(let custom):
      self = .custom(id: custom.id, name: custom.name)
    }
  }

  private enum CodingKeys: String, CodingKey {
    case kind
    case id
    case name
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind).lowercased()
    let idString = try container.decodeIfPresent(String.self, forKey: .id)
    let nameString = try container.decodeIfPresent(String.self, forKey: .name)
    switch kind {
    case "builtin", "built-in":
      guard let raw = [idString, nameString]
        .compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) })
        .first(where: { !$0.isEmpty })
      else {
        throw DecodingError.dataCorrupted(
          DecodingError.Context(
            codingPath: decoder.codingPath,
            debugDescription: "built-in preset reference requires an id or name"))
      }
      self = .builtIn(raw)
    case "custom":
      let uuid = idString.flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
      let name = nameString?.trimmingCharacters(in: .whitespacesAndNewlines)
      let normalizedName = (name?.isEmpty == false) ? name : nil
      guard uuid != nil || normalizedName != nil else {
        throw DecodingError.dataCorrupted(
          DecodingError.Context(
            codingPath: decoder.codingPath,
            debugDescription: "custom preset reference requires a UUID id or name"))
      }
      self = .custom(id: uuid, name: normalizedName)
    default:
      throw DecodingError.dataCorrupted(
        DecodingError.Context(
          codingPath: decoder.codingPath,
          debugDescription: "unknown preset reference kind '\(kind)'"))
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .builtIn(let id):
      try container.encode("builtIn", forKey: .kind)
      try container.encode(id, forKey: .id)
    case .custom(let id, let name):
      try container.encode("custom", forKey: .kind)
      if let id {
        try container.encode(id.uuidString, forKey: .id)
      }
      if let name {
        try container.encode(name, forKey: .name)
      }
    }
  }

  var isStructurallyValid: Bool {
    switch self {
    case .builtIn(let raw):
      return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .custom(let id, let name):
      return id != nil || name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
  }

  /// Resolves by built-in raw id/display name, or custom preset UUID / name.
  func resolve(customPresets: [CustomEQPreset]) -> EQPreset? {
    switch self {
    case .builtIn(let raw):
      let key = SmartEQNormalizer.fold(raw)
      let compact = key.replacingOccurrences(of: " ", with: "")
      for preset in BuiltInEQPreset.allCases {
        if SmartEQNormalizer.fold(preset.rawValue) == key
          || SmartEQNormalizer.fold(preset.rawValue) == compact
          || CustomEQPreset.nameKey(preset.displayName) == key
        {
          return .builtIn(preset)
        }
      }
      return nil
    case .custom(let id, let name):
      if let id, let match = customPresets.first(where: { $0.id == id }) {
        return .custom(match)
      }
      if let name {
        let nameKey = CustomEQPreset.nameKey(name)
        if let match = customPresets.first(where: { CustomEQPreset.nameKey($0.name) == nameKey }) {
          return .custom(match)
        }
      }
      return nil
    }
  }

  func displayName(customPresets: [CustomEQPreset]) -> String? {
    if let resolved = resolve(customPresets: customPresets) {
      return resolved.displayName
    }
    switch self {
    case .builtIn(let raw):
      return raw
    case .custom(_, let name):
      return name
    }
  }
}

enum SmartEQMappingValidationError: Error, Equatable, Sendable {
  case emptyKeyword
  case keywordTooLong
  case labelTooLong
  case invalidPreset

  var message: String {
    switch self {
    case .emptyKeyword: L10n.smartEQErrorEmptyKeyword
    case .keywordTooLong: L10n.smartEQErrorKeywordTooLong
    case .labelTooLong: L10n.smartEQErrorLabelTooLong
    case .invalidPreset: L10n.smartEQErrorInvalidPreset
    }
  }
}

/// One ordered local mapping rule: match a single field (`appBundleID`,
/// `genre`, `title`, or `artist`) against a case/diacritic-insensitive keyword
/// and select an EQ preset. Lower numeric `priority` wins; ties keep declaration
/// order then UUID string. No implicit field precedence is applied.
struct SmartEQMappingRule: Equatable, Identifiable, Sendable, Codable {
  static let maxKeywordLength = 64
  static let maxLabelLength = 64

  let id: UUID
  var label: String?
  var enabled: Bool
  var priority: Int
  var field: SmartEQMatchField
  var keyword: String
  var preset: SmartEQPresetReference

  init(
    id: UUID = UUID(),
    label: String? = nil,
    enabled: Bool = true,
    priority: Int = 1,
    field: SmartEQMatchField,
    keyword: String,
    preset: SmartEQPresetReference
  ) {
    self.id = id
    self.label = SmartEQMappingRule.normalizedOptionalLabel(label)
    self.enabled = enabled
    self.priority = priority
    self.field = field
    self.keyword = SmartEQMappingRule.normalizedKeyword(keyword)
    self.preset = preset
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case label
    case enabled
    case priority
    case field
    case keyword
    case preset
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let idString = try container.decode(String.self, forKey: .id)
    guard let uuid = UUID(uuidString: idString) else {
      throw DecodingError.dataCorruptedError(
        forKey: .id, in: container, debugDescription: "mapping id is not a UUID")
    }
    self.id = uuid
    let label = try container.decodeIfPresent(String.self, forKey: .label)
    self.label = SmartEQMappingRule.normalizedOptionalLabel(label)
    self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    self.priority = try container.decodeIfPresent(Int.self, forKey: .priority) ?? 1
    self.field = try container.decode(SmartEQMatchField.self, forKey: .field)
    self.keyword = SmartEQMappingRule.normalizedKeyword(
      try container.decode(String.self, forKey: .keyword))
    self.preset = try container.decode(SmartEQPresetReference.self, forKey: .preset)
  }

  var validationError: SmartEQMappingValidationError? {
    let trimmedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedKeyword.isEmpty { return .emptyKeyword }
    if keyword.count > Self.maxKeywordLength { return .keywordTooLong }
    if let label, label.count > Self.maxLabelLength { return .labelTooLong }
    if !preset.isStructurallyValid { return .invalidPreset }
    return nil
  }

  var isValid: Bool { validationError == nil }

  static func normalizedKeyword(_ raw: String) -> String {
    raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  static func normalizedOptionalLabel(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let normalized = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return normalized.isEmpty ? nil : normalized
  }
}

enum SmartEQNormalizer {
  /// Case/diacritic/width-insensitive fold with collapsed whitespace used for
  /// deterministic keyword and track matching.
  static func fold(_ raw: String) -> String {
    raw.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
      locale: Locale(identifier: "en_US_POSIX")
    )
    .split(whereSeparator: \.isWhitespace)
    .joined(separator: " ")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

enum SmartEQPriority {
  /// Sorts by ascending priority, then declaration order, then UUID string, and
  /// renumbers unique contiguous `1...n`.
  static func normalize(_ rules: [SmartEQMappingRule]) -> [SmartEQMappingRule] {
    let indexed = Array(rules.enumerated())
    let sorted = indexed.sorted { lhs, rhs in
      if lhs.element.priority != rhs.element.priority {
        return lhs.element.priority < rhs.element.priority
      }
      if lhs.offset != rhs.offset {
        return lhs.offset < rhs.offset
      }
      return lhs.element.id.uuidString < rhs.element.id.uuidString
    }
    return sorted.enumerated().map { index, pair in
      var rule = pair.element
      rule.priority = index + 1
      return rule
    }
  }
}

struct SmartEQMatchContext: Equatable, Sendable {
  let track: NowPlayingTrack?
  let appBundleID: String?

  init(track: NowPlayingTrack?, appBundleID: String? = nil) {
    self.track = track
    self.appBundleID = appBundleID
  }
}

enum SmartEQEvaluationResult: Equatable, Sendable {
  case matched(rule: SmartEQMappingRule, preset: EQPreset)
  case presetUnavailable(rule: SmartEQMappingRule)
  case noMatch
}

enum SmartEQMappingEvaluator {
  static func ruleMatches(_ rule: SmartEQMappingRule, context: SmartEQMatchContext) -> Bool {
    guard rule.enabled, rule.isValid else { return false }
    guard let track = context.track else { return false }
    let keyword = SmartEQNormalizer.fold(rule.keyword)
    guard !keyword.isEmpty else { return false }
    switch rule.field {
    case .appBundleID:
      guard let appBundleID = context.appBundleID else { return false }
      return SmartEQNormalizer.fold(appBundleID) == keyword
    case .genre:
      guard let genre = track.genre else { return false }
      return SmartEQNormalizer.fold(genre).contains(keyword)
    case .title:
      return SmartEQNormalizer.fold(track.title).contains(keyword)
    case .artist:
      guard let artist = track.artist else { return false }
      return SmartEQNormalizer.fold(artist).contains(keyword)
    }
  }

  /// Evaluates rules in normalized priority/declaration order; the first match
  /// wins. A matching rule whose preset is missing reports `.presetUnavailable`
  /// instead of silently falling through to a lower-priority rule.
  static func evaluate(
    context: SmartEQMatchContext,
    rules: [SmartEQMappingRule],
    customPresets: [CustomEQPreset]
  ) -> SmartEQEvaluationResult {
    guard context.track != nil else { return .noMatch }
    for rule in SmartEQPriority.normalize(rules) {
      guard ruleMatches(rule, context: context) else { continue }
      if let preset = rule.preset.resolve(customPresets: customPresets) {
        return .matched(rule: rule, preset: preset)
      }
      return .presetUnavailable(rule: rule)
    }
    return .noMatch
  }
}

/// Opt-in suggested mappings appended only when the user explicitly taps
/// "Add Suggested Rules" in the mappings sheet; never applied automatically on
/// enable. Labels are localized when the template is created.
enum SmartEQDefaultMappings {
  static func templateRules(startingPriority: Int = 1) -> [SmartEQMappingRule] {
    let specs: [(String, SmartEQMatchField, String, SmartEQPresetReference)] = [
      (L10n.smartEQTemplateElectronic, .genre, "electronic", .builtIn(BuiltInEQPreset.bassPlus.rawValue)),
      (L10n.smartEQTemplateDance, .genre, "dance", .builtIn(BuiltInEQPreset.bassPlus.rawValue)),
      (L10n.smartEQTemplateJazz, .genre, "jazz", .builtIn(BuiltInEQPreset.vocal.rawValue)),
      (L10n.smartEQTemplateClassical, .genre, "classical", .builtIn(BuiltInEQPreset.vocal.rawValue)),
      (L10n.smartEQTemplatePodcast, .genre, "podcast", .builtIn(BuiltInEQPreset.podcast.rawValue)),
      (L10n.smartEQTemplatePodcastTitle, .title, "podcast", .builtIn(BuiltInEQPreset.podcast.rawValue)),
      (L10n.smartEQTemplateRock, .genre, "rock", .builtIn(BuiltInEQPreset.bright.rawValue)),
    ]
    return specs.enumerated().map { index, spec in
      SmartEQMappingRule(
        label: spec.0,
        priority: startingPriority + index,
        field: spec.1,
        keyword: spec.2,
        preset: spec.3
      )
    }
  }
}

// MARK: - Configuration and local persistence

struct SmartEQConfiguration: Equatable, Sendable {
  static let schemaVersion = 1

  var enabled: Bool
  var fallbackPreset: SmartEQPresetReference
  var mappings: [SmartEQMappingRule]

  init(
    enabled: Bool = false,
    fallbackPreset: SmartEQPresetReference = .flat,
    mappings: [SmartEQMappingRule] = []
  ) {
    self.enabled = enabled
    self.fallbackPreset = fallbackPreset
    self.mappings = SmartEQPriority.normalize(mappings)
  }

  static let `default` = SmartEQConfiguration()
}

struct SmartEQLoadResult: Equatable, Sendable {
  let configuration: SmartEQConfiguration
  let droppedEntryCount: Int
  let error: String?

  init(
    configuration: SmartEQConfiguration = .default,
    droppedEntryCount: Int = 0,
    error: String? = nil
  ) {
    self.configuration = configuration
    self.droppedEntryCount = droppedEntryCount
    self.error = error
  }
}

enum SmartEQStoreError: Error, Equatable, Sendable, CustomStringConvertible {
  case unreadable(String)
  case corrupt(String)
  case writeFailed(String)

  var description: String {
    switch self {
    case .unreadable(let detail): "Couldn't read Smart EQ settings: \(detail)"
    case .corrupt(let detail): "Smart EQ settings file is invalid: \(detail)"
    case .writeFailed(let detail): "Couldn't save Smart EQ settings: \(detail)"
    }
  }
}

/// Local-only Smart EQ settings storage (enabled toggle, fallback preset,
/// mappings). Production uses `Application Support/QuietControl/smart-eq.json`;
/// explicit test `AppModel` initializers default to an in-memory store so tests
/// never touch the real user's files. No track metadata is ever persisted here.
protocol SmartEQStoring: AnyObject {
  func load() -> SmartEQLoadResult
  func save(_ configuration: SmartEQConfiguration) throws
}

final class InMemorySmartEQStore: SmartEQStoring {
  private(set) var stored: SmartEQConfiguration

  init(initial: SmartEQConfiguration = .default) {
    self.stored = initial
  }

  func load() -> SmartEQLoadResult {
    SmartEQLoadResult(configuration: stored)
  }

  func save(_ configuration: SmartEQConfiguration) throws {
    stored = configuration
  }
}

private struct SmartEQStoredDocument: Codable {
  let schemaVersion: Int
  let enabled: Bool
  let fallbackPreset: SmartEQPresetReference
  let mappings: [SmartEQMappingRule]
}

final class FileSmartEQStore: SmartEQStoring {
  let fileURL: URL

  init(fileURL: URL) {
    self.fileURL = fileURL
  }

  /// Production location: Application Support/QuietControl/smart-eq.json.
  static func defaultStore(fileManager: FileManager = .default) -> FileSmartEQStore {
    let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    let directory = base.appendingPathComponent("QuietControl", isDirectory: true)
    return FileSmartEQStore(
      fileURL: directory.appendingPathComponent("smart-eq.json"))
  }

  func load() -> SmartEQLoadResult {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return SmartEQLoadResult()
    }
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch {
      return SmartEQLoadResult(error: "Couldn't read Smart EQ settings: \(error)")
    }
    if data.isEmpty {
      return SmartEQLoadResult()
    }
    let rawObject: Any
    do {
      rawObject = try JSONSerialization.jsonObject(with: data, options: [])
    } catch {
      return SmartEQLoadResult(error: "Smart EQ settings file is invalid JSON: \(error)")
    }
    guard let dictionary = rawObject as? [String: Any] else {
      return SmartEQLoadResult(error: "Smart EQ settings file is invalid: expected a JSON object")
    }
    guard let schemaVersion = intValue(dictionary["schemaVersion"]) else {
      return SmartEQLoadResult(error: "Smart EQ settings file is invalid: missing schemaVersion")
    }
    guard schemaVersion == SmartEQConfiguration.schemaVersion else {
      return SmartEQLoadResult(
        error: "Smart EQ settings schema version \(schemaVersion) is not supported")
    }
    guard let enabled = boolValue(dictionary["enabled"]) else {
      return SmartEQLoadResult(error: "Smart EQ settings file is invalid: enabled must be a boolean")
    }

    var notices: [String] = []
    var dropped = 0
    var fallback = SmartEQPresetReference.flat
    if let rawFallback = dictionary["fallbackPreset"] {
      if let parsed = decodeEntry(SmartEQPresetReference.self, from: rawFallback),
        parsed.isStructurallyValid
      {
        fallback = parsed
      } else {
        notices.append("Ignored invalid Smart EQ fallback preset")
      }
    }

    var mappings: [SmartEQMappingRule] = []
    if let rawMappings = dictionary["mappings"] {
      guard let entries = rawMappings as? [Any] else {
        return SmartEQLoadResult(
          error: "Smart EQ settings file is invalid: mappings must be an array")
      }
      var seenIDs = Set<UUID>()
      for entry in entries {
        guard let decoded = decodeEntry(SmartEQMappingRule.self, from: entry),
          decoded.isValid,
          seenIDs.insert(decoded.id).inserted
        else {
          dropped += 1
          continue
        }
        mappings.append(decoded)
      }
    }
    if dropped > 0 {
      notices.append(
        "Ignored \(dropped) invalid Smart EQ mapping \(dropped == 1 ? "entry" : "entries")")
    }
    let configuration = SmartEQConfiguration(
      enabled: enabled,
      fallbackPreset: fallback,
      mappings: mappings
    )
    return SmartEQLoadResult(
      configuration: configuration,
      droppedEntryCount: dropped,
      error: notices.isEmpty ? nil : notices.joined(separator: " ")
    )
  }

  func save(_ configuration: SmartEQConfiguration) throws {
    let normalized = SmartEQConfiguration(
      enabled: configuration.enabled,
      fallbackPreset: configuration.fallbackPreset,
      mappings: SmartEQPriority.normalize(configuration.mappings)
    )
    let document = SmartEQStoredDocument(
      schemaVersion: SmartEQConfiguration.schemaVersion,
      enabled: normalized.enabled,
      fallbackPreset: normalized.fallbackPreset,
      mappings: normalized.mappings
    )
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      let data = try encoder.encode(document)
      let directory = fileURL.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try data.write(to: fileURL, options: .atomic)
    } catch {
      throw SmartEQStoreError.writeFailed(String(describing: error))
    }
  }

  private func decodeEntry<T: Decodable>(_ type: T.Type, from rawObject: Any) -> T? {
    guard JSONSerialization.isValidJSONObject(rawObject) || rawObject is String
      || rawObject is NSNumber
    else { return nil }
    guard let data = try? JSONSerialization.data(withJSONObject: rawObject, options: []) else {
      return nil
    }
    return try? JSONDecoder().decode(type, from: data)
  }

  private func intValue(_ raw: Any?) -> Int? {
    guard let number = raw as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID()
    else { return nil }
    let doubleValue = number.doubleValue
    let intValue = number.intValue
    guard Double(intValue) == doubleValue else { return nil }
    return intValue
  }

  private func boolValue(_ raw: Any?) -> Bool? {
    guard let number = raw as? NSNumber,
      CFGetTypeID(number) == CFBooleanGetTypeID()
    else { return nil }
    return number.boolValue
  }
}
