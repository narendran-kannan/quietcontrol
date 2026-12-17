import BmapCore
import BmapSession
import Foundation

// MARK: - Listening mode / immersive / EQ action enums

/// Listening-mode action target for a rule. Unknown raw values are preserved
/// defensively so forward-compatible JSON never crashes decoding; validation
/// flags them as unsupported so they can be dropped/logged safely.
enum RuleListeningMode: Equatable, Hashable, Sendable {
  case quiet
  case aware
  case immersion
  case unknown(String)

  init(rawValue: String) {
    switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "quiet", "0": self = .quiet
    case "aware", "1": self = .aware
    case "immersion", "2": self = .immersion
    default: self = .unknown(rawValue)
    }
  }

  init(preset: ListeningModePreset) {
    switch preset {
    case .quiet: self = .quiet
    case .aware: self = .aware
    case .immersion: self = .immersion
    }
  }

  var rawValue: String {
    switch self {
    case .quiet: "quiet"
    case .aware: "aware"
    case .immersion: "immersion"
    case .unknown(let raw): raw
    }
  }

  var listeningModePreset: ListeningModePreset? {
    switch self {
    case .quiet: .quiet
    case .aware: .aware
    case .immersion: .immersion
    case .unknown: nil
    }
  }

  var isKnown: Bool {
    listeningModePreset != nil
  }
}

extension RuleListeningMode: Codable {
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let raw = try? container.decode(String.self) {
      self.init(rawValue: raw)
      return
    }
    if let index = try? container.decode(UInt8.self) {
      self.init(rawValue: String(index))
      return
    }
    throw DecodingError.dataCorruptedError(
      in: container, debugDescription: "Expected listening mode string or index")
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

enum RuleImmersiveTarget: Equatable, Hashable, Sendable {
  case still
  case motion
  case unknown(String)

  init(rawValue: String) {
    switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "still": self = .still
    case "motion": self = .motion
    default: self = .unknown(rawValue)
    }
  }

  init?(setting: SpatialAudioSetting) {
    switch setting {
    case .still: self = .still
    case .motion: self = .motion
    case .off, .unsupported: return nil
    }
  }

  init?(target: ImmersiveSpatialTarget) {
    switch target {
    case .still: self = .still
    case .motion: self = .motion
    }
  }

  var rawValue: String {
    switch self {
    case .still: "still"
    case .motion: "motion"
    case .unknown(let raw): raw
    }
  }

  var immersiveTarget: ImmersiveSpatialTarget? {
    switch self {
    case .still: .still
    case .motion: .motion
    case .unknown: nil
    }
  }

  var isKnown: Bool {
    immersiveTarget != nil
  }
}

extension RuleImmersiveTarget: Codable {
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let raw = try container.decode(String.self)
    self.init(rawValue: raw)
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// EQ preset target for a rule: built-in preset raw id, custom preset UUID, or
/// an unknown future variant preserved defensively.
enum RuleEQPreset: Equatable, Hashable, Sendable {
  case builtIn(String)
  case custom(UUID)
  case unknown(String)

  var id: String {
    switch self {
    case .builtIn(let raw): "builtin:\(raw)"
    case .custom(let id): "custom:\(id.uuidString)"
    case .unknown(let raw): "unknown:\(raw)"
    }
  }
}

extension RuleEQPreset: Codable {
  private enum CodingKeys: String, CodingKey {
    case kind
    case id
    case raw
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind)
    switch kind {
    case "builtIn":
      if let raw = try? container.decode(String.self, forKey: .id) {
        self = .builtIn(raw)
      } else if let raw = try? container.decode(String.self, forKey: .raw) {
        self = .builtIn(raw)
      } else {
        throw DecodingError.dataCorruptedError(
          forKey: .id, in: container, debugDescription: "Missing built-in preset id")
      }
    case "custom":
      if let idString = try? container.decode(String.self, forKey: .id),
        let id = UUID(uuidString: idString)
      {
        self = .custom(id)
      } else if let raw = try? container.decode(String.self, forKey: .raw),
        let id = UUID(uuidString: raw)
      {
        self = .custom(id)
      } else {
        throw DecodingError.dataCorruptedError(
          forKey: .id, in: container, debugDescription: "Invalid custom preset id")
      }
    default:
      let raw = (try? container.decode(String.self, forKey: .raw)) ?? kind
      self = .unknown(raw)
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .builtIn(let raw):
      try container.encode("builtIn", forKey: .kind)
      try container.encode(raw, forKey: .id)
    case .custom(let id):
      try container.encode("custom", forKey: .kind)
      try container.encode(id.uuidString, forKey: .id)
    case .unknown(let raw):
      try container.encode("unknown", forKey: .kind)
      try container.encode(raw, forKey: .raw)
    }
  }
}

// MARK: - Triggers / conditions / actions

enum ContextTrigger: Equatable, Hashable, Sendable {
  case microphoneInUse
  case frontmostApp(bundleIDs: [String], names: [String])
  case headphonesConnected
  case boseAudioOutput
  case focus
  case unknown(String)

  var kindIdentifier: String {
    switch self {
    case .microphoneInUse: "microphoneInUse"
    case .frontmostApp: "frontmostApp"
    case .headphonesConnected: "headphonesConnected"
    case .boseAudioOutput: "boseAudioOutput"
    case .focus: "focus"
    case .unknown(let raw): raw
    }
  }

  var normalized: ContextTrigger {
    switch self {
    case .microphoneInUse, .headphonesConnected, .boseAudioOutput, .focus:
      return self
    case .frontmostApp(let bundleIDs, let names):
      return .frontmostApp(
        bundleIDs: Self.cleaned(bundleIDs),
        names: Self.cleaned(names)
      )
    case .unknown(let raw):
      return .unknown(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }
  }

  private static func cleaned(_ values: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for value in values {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let key = trimmed.lowercased()
      guard seen.insert(key).inserted else { continue }
      result.append(trimmed)
    }
    return result
  }
}

extension ContextTrigger: Codable {
  private enum CodingKeys: String, CodingKey {
    case type
    case bundleIDs
    case names
    case raw
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let type = try container.decode(String.self, forKey: .type)
    switch type {
    case "microphoneInUse":
      self = .microphoneInUse
    case "frontmostApp":
      let bundleIDs = (try? container.decodeIfPresent([String].self, forKey: .bundleIDs)) ?? []
      let names = (try? container.decodeIfPresent([String].self, forKey: .names)) ?? []
      self = .frontmostApp(bundleIDs: bundleIDs, names: names)
    case "headphonesConnected":
      self = .headphonesConnected
    case "boseAudioOutput":
      self = .boseAudioOutput
    case "focus":
      self = .focus
    default:
      let raw = (try? container.decodeIfPresent(String.self, forKey: .raw)) ?? type
      self = .unknown(raw)
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .microphoneInUse:
      try container.encode("microphoneInUse", forKey: .type)
    case .frontmostApp(let bundleIDs, let names):
      try container.encode("frontmostApp", forKey: .type)
      try container.encode(bundleIDs, forKey: .bundleIDs)
      try container.encode(names, forKey: .names)
    case .headphonesConnected:
      try container.encode("headphonesConnected", forKey: .type)
    case .boseAudioOutput:
      try container.encode("boseAudioOutput", forKey: .type)
    case .focus:
      try container.encode("focus", forKey: .type)
    case .unknown(let raw):
      try container.encode("unknown", forKey: .type)
      try container.encode(raw, forKey: .raw)
    }
  }
}

/// Optional extra conditions. Time/day windows are deliberately deferred (not
/// represented in schema v1) and documented in docs/RULES.md. An app filter
/// requires the current frontmost app's bundle ID to match one entry.
struct RuleConditions: Equatable, Hashable, Sendable {
  var appBundleIDFilter: [String]

  init(appBundleIDFilter: [String] = []) {
    self.appBundleIDFilter = Self.cleaned(appBundleIDFilter)
  }

  static let none = RuleConditions()

  var isEmpty: Bool {
    appBundleIDFilter.isEmpty
  }

  private static func cleaned(_ values: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for value in values {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let key = trimmed.lowercased()
      guard seen.insert(key).inserted else { continue }
      result.append(trimmed)
    }
    return result
  }
}

extension RuleConditions: Codable {
  private enum CodingKeys: String, CodingKey {
    case appBundleIDFilter
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let filter =
      (try? container.decodeIfPresent([String].self, forKey: .appBundleIDFilter)) ?? []
    self.init(appBundleIDFilter: filter)
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(appBundleIDFilter, forKey: .appBundleIDFilter)
  }
}

struct RuleActions: Equatable, Hashable, Sendable {
  var listeningMode: RuleListeningMode?
  var immersive: RuleImmersiveTarget?
  var eqPreset: RuleEQPreset?

  init(
    listeningMode: RuleListeningMode? = nil,
    immersive: RuleImmersiveTarget? = nil,
    eqPreset: RuleEQPreset? = nil
  ) {
    self.listeningMode = listeningMode
    self.immersive = immersive
    self.eqPreset = eqPreset
  }

  static let none = RuleActions()

  var isEmpty: Bool {
    listeningMode == nil && immersive == nil && eqPreset == nil
  }

  var targetedFields: [RuleField] {
    var fields: [RuleField] = []
    if listeningMode != nil { fields.append(.mode) }
    if immersive != nil { fields.append(.immersive) }
    if eqPreset != nil { fields.append(.eq) }
    return fields
  }
}

extension RuleActions: Codable {
  private enum CodingKeys: String, CodingKey {
    case listeningMode
    case immersive
    case eqPreset
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let mode = try? container.decodeIfPresent(RuleListeningMode.self, forKey: .listeningMode)
    let immersive = try? container.decodeIfPresent(RuleImmersiveTarget.self, forKey: .immersive)
    let eq = try? container.decodeIfPresent(RuleEQPreset.self, forKey: .eqPreset)
    self.init(listeningMode: mode ?? nil, immersive: immersive ?? nil, eqPreset: eq ?? nil)
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(listeningMode, forKey: .listeningMode)
    try container.encodeIfPresent(immersive, forKey: .immersive)
    try container.encodeIfPresent(eqPreset, forKey: .eqPreset)
  }
}

// MARK: - Rule model / validation

enum RuleValidationError: Error, Equatable, Sendable, CustomStringConvertible {
  case emptyName
  case nameTooLong
  case noTriggers
  case invalidTrigger
  case appTriggerNeedsIdentifier
  case noActions
  case invalidListeningMode
  case invalidImmersiveTarget
  case immersiveRequiresImmersion
  case invalidEQPreset
  case customPresetNotFound

  var description: String {
    switch self {
    case .emptyName: "Rule name is required"
    case .nameTooLong: "Rule name is too long"
    case .noTriggers: "Choose at least one trigger"
    case .invalidTrigger: "The rule uses an unsupported trigger"
    case .appTriggerNeedsIdentifier: "Enter an app bundle ID or app name"
    case .noActions: "Choose at least one action"
    case .invalidListeningMode: "The listening mode action is invalid"
    case .invalidImmersiveTarget: "The Immersive Audio action is invalid"
    case .immersiveRequiresImmersion: "Immersive Still/Motion requires the Immersion mode action"
    case .invalidEQPreset: "The EQ preset action is invalid"
    case .customPresetNotFound: "The selected custom EQ preset no longer exists"
    }
  }
}

struct ContextRule: Codable, Equatable, Hashable, Identifiable, Sendable {
  static let maxNameLength = 64
  static let currentSchemaVersion = 1

  var id: UUID
  var name: String
  var enabled: Bool
  var priority: Int
  var triggers: [ContextTrigger]
  var conditions: RuleConditions
  var actions: RuleActions
  var restoreOnEnd: Bool

  init(
    id: UUID = UUID(),
    name: String,
    enabled: Bool = true,
    priority: Int,
    triggers: [ContextTrigger],
    conditions: RuleConditions = .none,
    actions: RuleActions,
    restoreOnEnd: Bool = true
  ) {
    self.id = id
    self.name = ContextRule.normalizedName(name)
    self.enabled = enabled
    self.priority = priority
    self.triggers = triggers.map(\.normalized)
    self.conditions = RuleConditions(appBundleIDFilter: conditions.appBundleIDFilter)
    self.actions = actions
    self.restoreOnEnd = restoreOnEnd
  }

  static func normalizedName(_ raw: String) -> String {
    raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  var normalized: ContextRule {
    var copy = self
    copy.name = Self.normalizedName(name)
    copy.triggers = triggers.map(\.normalized)
    copy.conditions = RuleConditions(appBundleIDFilter: conditions.appBundleIDFilter)
    return copy
  }

  /// Structural validation independent of runtime availability (Focus gating
  /// and custom-preset existence are handled by the engine/UI). `customPresetIDs`
  /// lets editor saves reject references to deleted custom presets.
  func validationError(customPresetIDs: Set<UUID>? = nil) -> RuleValidationError? {
    let trimmedName = ContextRule.normalizedName(name)
    if trimmedName.isEmpty { return .emptyName }
    if trimmedName.count > Self.maxNameLength { return .nameTooLong }
    if triggers.isEmpty { return .noTriggers }
    for trigger in triggers {
      switch trigger {
      case .microphoneInUse, .headphonesConnected, .boseAudioOutput, .focus:
        break
      case .frontmostApp(let bundleIDs, let names):
        let ids = bundleIDs.map {
          $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        let appNames = names.map {
          $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        if ids.isEmpty && appNames.isEmpty { return .appTriggerNeedsIdentifier }
      case .unknown:
        return .invalidTrigger
      }
    }
    if actions.isEmpty { return .noActions }
    if let mode = actions.listeningMode, !mode.isKnown {
      return .invalidListeningMode
    }
    if let immersive = actions.immersive {
      guard immersive.isKnown else { return .invalidImmersiveTarget }
      guard actions.listeningMode == .immersion else { return .immersiveRequiresImmersion }
    }
    if let eqPreset = actions.eqPreset {
      switch eqPreset {
      case .builtIn(let raw):
        guard BuiltInEQPreset(rawValue: raw) != nil else { return .invalidEQPreset }
      case .custom(let id):
        if let customPresetIDs, !customPresetIDs.contains(id) {
          return .customPresetNotFound
        }
      case .unknown:
        return .invalidEQPreset
      }
    }
    return nil
  }

  var isValid: Bool {
    validationError() == nil
  }

  // MARK: Codable (tolerant of missing optional keys)

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case enabled
    case priority
    case triggers
    case conditions
    case actions
    case restoreOnEnd
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let id = try container.decode(UUID.self, forKey: .id)
    let name = try container.decode(String.self, forKey: .name)
    let enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    let priority = (try? container.decodeIfPresent(Int.self, forKey: .priority)) ?? 0
    let triggers = try container.decode([ContextTrigger].self, forKey: .triggers)
    let conditions =
      (try? container.decodeIfPresent(RuleConditions.self, forKey: .conditions)) ?? .none
    let actions = try container.decode(RuleActions.self, forKey: .actions)
    let restoreOnEnd =
      (try? container.decodeIfPresent(Bool.self, forKey: .restoreOnEnd)) ?? true
    self.init(
      id: id,
      name: name,
      enabled: enabled,
      priority: priority,
      triggers: triggers,
      conditions: conditions,
      actions: actions,
      restoreOnEnd: restoreOnEnd
    )
  }
}

// MARK: - Priority normalization

enum RulePriority {
  /// Sorts by ascending numeric priority (1 = highest), then stable declaration
  /// order, then UUID string as a final deterministic tie-break, and reassigns
  /// unique contiguous priorities 1...n preserving that order.
  static func normalize(_ rules: [ContextRule]) -> [ContextRule] {
    let indexed = rules.enumerated().map { (index, rule) in
      (index: index, rule: rule)
    }
    let sorted = indexed.sorted { lhs, rhs in
      if lhs.rule.priority != rhs.rule.priority {
        return lhs.rule.priority < rhs.rule.priority
      }
      if lhs.index != rhs.index { return lhs.index < rhs.index }
      return lhs.rule.id.uuidString < rhs.rule.id.uuidString
    }
    return sorted.enumerated().map { position, entry in
      var rule = entry.rule
      rule.priority = position + 1
      return rule
    }
  }
}

// MARK: - Templates

enum RuleTemplate: String, CaseIterable, Equatable, Hashable, Sendable {
  case meeting
  case music
  case podcasts
  case connect

  var defaultName: String {
    switch self {
    case .meeting: L10n.ruleTemplateMeetingName
    case .music: L10n.ruleTemplateMusicName
    case .podcasts: L10n.ruleTemplatePodcastsName
    case .connect: L10n.ruleTemplateConnectName
    }
  }

  var templateDescription: String {
    switch self {
    case .meeting: L10n.ruleTemplateMeetingDescription
    case .music: L10n.ruleTemplateMusicDescription
    case .podcasts: L10n.ruleTemplatePodcastsDescription
    case .connect: L10n.ruleTemplateConnectDescription
    }
  }

  var systemImage: String {
    switch self {
    case .meeting: "mic"
    case .music: "music.note"
    case .podcasts: "waveform.badge.mic"
    case .connect: "headphones"
    }
  }

  var accessibilityIdentifier: String {
    "rules.template.\(rawValue)"
  }

  func makeRule(priority: Int, id: UUID = UUID()) -> ContextRule {
    switch self {
    case .meeting:
      return ContextRule(
        id: id,
        name: defaultName,
        enabled: true,
        priority: priority,
        triggers: [.microphoneInUse],
        actions: RuleActions(listeningMode: .aware),
        restoreOnEnd: true
      )
    case .music:
      return ContextRule(
        id: id,
        name: defaultName,
        enabled: true,
        priority: priority,
        triggers: [
          .frontmostApp(
            bundleIDs: ["com.apple.Music", "com.spotify.client"],
            names: ["Music", "Spotify"]
          )
        ],
        actions: RuleActions(
          listeningMode: .quiet,
          eqPreset: .builtIn(BuiltInEQPreset.bassPlus.rawValue)
        ),
        restoreOnEnd: true
      )
    case .podcasts:
      return ContextRule(
        id: id,
        name: defaultName,
        enabled: true,
        priority: priority,
        triggers: [
          .frontmostApp(
            bundleIDs: [
              "com.apple.podcasts",
              "com.overcastradio.Overcast",
              "org.videolan.vlc",
            ],
            names: ["Podcasts", "Overcast", "VLC"]
          )
        ],
        actions: RuleActions(
          listeningMode: .quiet,
          eqPreset: .builtIn(BuiltInEQPreset.vocal.rawValue)
        ),
        restoreOnEnd: true
      )
    case .connect:
      return ContextRule(
        id: id,
        name: defaultName,
        enabled: true,
        priority: priority,
        triggers: [.headphonesConnected],
        actions: RuleActions(listeningMode: .quiet),
        restoreOnEnd: false
      )
    }
  }
}

// MARK: - Store

struct RuleLoadResult: Equatable, Sendable {
  let rules: [ContextRule]
  let droppedEntryCount: Int
  let error: String?

  init(rules: [ContextRule] = [], droppedEntryCount: Int = 0, error: String? = nil) {
    self.rules = rules
    self.droppedEntryCount = droppedEntryCount
    self.error = error
  }
}

enum RuleStoreError: Error, Equatable, Sendable, CustomStringConvertible {
  case unreadable(String)
  case corrupt(String)
  case unsupportedVersion(Int)
  case writeFailed(String)

  var description: String {
    switch self {
    case .unreadable(let detail): "Couldn't read saved rules: \(detail)"
    case .corrupt(let detail): "Saved rules file is invalid: \(detail)"
    case .unsupportedVersion(let version):
      "Saved rules file uses unsupported schema version \(version)"
    case .writeFailed(let detail): "Couldn't save rules: \(detail)"
    }
  }
}

/// Local-only rule storage. Production uses JSON at
/// `Application Support/QuietControl/rules.json`; explicit test initializers
/// default to `InMemoryRuleStore` so tests never touch real user files.
protocol RuleStoring: AnyObject {
  func load() -> RuleLoadResult
  func save(_ rules: [ContextRule]) throws
}

final class InMemoryRuleStore: RuleStoring {
  private var stored: [ContextRule]
  private var loadError: String?
  private var loadDropped: Int

  init(initial: [ContextRule] = [], loadError: String? = nil, droppedEntryCount: Int = 0) {
    self.stored = RulePriority.normalize(initial)
    self.loadError = loadError
    self.loadDropped = droppedEntryCount
  }

  func load() -> RuleLoadResult {
    RuleLoadResult(
      rules: stored,
      droppedEntryCount: loadDropped,
      error: loadError
    )
  }

  func save(_ rules: [ContextRule]) throws {
    stored = RulePriority.normalize(rules)
  }
}

/// Versioned JSON file store:
/// `{ "schemaVersion": 1, "rules": [ ... ] }`.
///
/// Loading tolerates a missing file (empty), corrupt JSON or unsupported schema
/// version (recorded error, empty list), and partially invalid entries (valid
/// entries kept; invalid/duplicate entries dropped and counted). Priorities are
/// normalized deterministically to 1...n on load and save.
final class FileRuleStore: RuleStoring {
  let fileURL: URL

  init(fileURL: URL) {
    self.fileURL = fileURL
  }

  /// Production location: Application Support/QuietControl/rules.json.
  static func defaultStore(fileManager: FileManager = .default) -> FileRuleStore {
    let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support")
    let directory = base.appendingPathComponent("QuietControl", isDirectory: true)
    return FileRuleStore(fileURL: directory.appendingPathComponent("rules.json"))
  }

  func load() -> RuleLoadResult {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return RuleLoadResult()
    }
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch {
      return RuleLoadResult(error: RuleStoreError.unreadable(String(describing: error)).description)
    }
    if data.isEmpty {
      return RuleLoadResult()
    }
    let rawObject: Any
    do {
      rawObject = try JSONSerialization.jsonObject(with: data, options: [])
    } catch {
      return RuleLoadResult(error: RuleStoreError.corrupt("invalid JSON").description)
    }
    guard let dictionary = rawObject as? [String: Any] else {
      return RuleLoadResult(
        error: RuleStoreError.corrupt("expected a JSON object").description)
    }

    let rawVersion = dictionary["schemaVersion"]
    let version: Int
    if let number = rawVersion as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
      version = number.intValue
    } else if rawVersion == nil {
      version = 1
    } else {
      return RuleLoadResult(
        error: RuleStoreError.corrupt("schemaVersion must be a number").description)
    }
    if version > ContextRule.currentSchemaVersion {
      return RuleLoadResult(
        error: RuleStoreError.unsupportedVersion(version).description)
    }
    // Migration placeholder: future versions can migrate v1 -> vN here before
    // decoding. v1 is the only schema currently defined.
    guard version >= 1 else {
      return RuleLoadResult(
        error: RuleStoreError.unsupportedVersion(version).description)
    }
    guard let rawEntries = dictionary["rules"] as? [Any] else {
      return RuleLoadResult(
        error: RuleStoreError.corrupt("missing rules array").description)
    }

    var rules: [ContextRule] = []
    var seenIDs = Set<UUID>()
    var dropped = 0
    let decoder = JSONDecoder()

    for entry in rawEntries {
      guard JSONSerialization.isValidJSONObject(entry),
        let entryData = try? JSONSerialization.data(withJSONObject: entry),
        let rule = try? decoder.decode(ContextRule.self, from: entryData)
      else {
        dropped += 1
        continue
      }
      guard rule.validationError() == nil else {
        dropped += 1
        continue
      }
      guard seenIDs.insert(rule.id).inserted else {
        dropped += 1
        continue
      }
      rules.append(rule)
    }

    let normalized = RulePriority.normalize(rules)
    let error: String? =
      dropped > 0
      ? "Ignored \(dropped) invalid rule \(dropped == 1 ? "entry" : "entries")"
      : nil
    return RuleLoadResult(rules: normalized, droppedEntryCount: dropped, error: error)
  }

  func save(_ rules: [ContextRule]) throws {
    let normalized = RulePriority.normalize(rules)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let document = RuleFileDocument(
      schemaVersion: ContextRule.currentSchemaVersion,
      rules: normalized
    )
    do {
      let data = try encoder.encode(document)
      let directory = fileURL.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try data.write(to: fileURL, options: .atomic)
    } catch {
      throw RuleStoreError.writeFailed(String(describing: error))
    }
  }
}

enum RuleTriggerKind: String, CaseIterable, Equatable, Hashable, Sendable {
  case microphoneInUse
  case frontmostApp
  case headphonesConnected
  case boseAudioOutput
  case focus

  init?(trigger: ContextTrigger) {
    switch trigger {
    case .microphoneInUse: self = .microphoneInUse
    case .frontmostApp: self = .frontmostApp
    case .headphonesConnected: self = .headphonesConnected
    case .boseAudioOutput: self = .boseAudioOutput
    case .focus: self = .focus
    case .unknown: return nil
    }
  }

  var editorAccessibilityIdentifier: String {
    "rules.editor.trigger.\(rawValue)"
  }
}

/// AppModel-owned editor draft (CLT builds lack SwiftUI `@State` macro support;
/// drafts live in the observable model instead of view-local state).
struct RuleEditorDraft: Equatable, Sendable {
  var editingRuleID: UUID?
  var name: String
  var enabled: Bool
  var triggerKind: RuleTriggerKind
  var appBundleID: String
  var appName: String
  var listeningMode: RuleListeningMode?
  var immersive: RuleImmersiveTarget?
  var eqPreset: RuleEQPreset?
  var restoreOnEnd: Bool

  init() {
    self.editingRuleID = nil
    self.name = ""
    self.enabled = true
    self.triggerKind = .microphoneInUse
    self.appBundleID = ""
    self.appName = ""
    self.listeningMode = .quiet
    self.immersive = nil
    self.eqPreset = nil
    self.restoreOnEnd = true
  }

  init(rule: ContextRule) {
    self.editingRuleID = rule.id
    self.name = rule.name
    self.enabled = rule.enabled
    let firstTrigger = rule.triggers.first ?? .microphoneInUse
    self.triggerKind = RuleTriggerKind(trigger: firstTrigger) ?? .microphoneInUse
    if case .frontmostApp(let ids, let names) = firstTrigger {
      self.appBundleID = ids.first ?? ""
      self.appName = names.first ?? ""
    } else {
      self.appBundleID = ""
      self.appName = ""
    }
    self.listeningMode = rule.actions.listeningMode
    self.immersive = rule.actions.immersive
    self.eqPreset = rule.actions.eqPreset
    self.restoreOnEnd = rule.restoreOnEnd
  }

  func makeRule(id: UUID, priority: Int) -> ContextRule {
    let trigger: ContextTrigger
    switch triggerKind {
    case .microphoneInUse:
      trigger = .microphoneInUse
    case .frontmostApp:
      trigger = .frontmostApp(
        bundleIDs: appBundleID.isEmpty ? [] : [appBundleID],
        names: appName.isEmpty ? [] : [appName]
      )
    case .headphonesConnected:
      trigger = .headphonesConnected
    case .boseAudioOutput:
      trigger = .boseAudioOutput
    case .focus:
      trigger = .focus
    }
    let mode = listeningMode
    let immersiveTarget = mode == .immersion ? immersive : nil
    return ContextRule(
      id: id,
      name: name,
      enabled: enabled,
      priority: priority,
      triggers: [trigger],
      actions: RuleActions(
        listeningMode: mode,
        immersive: immersiveTarget,
        eqPreset: eqPreset
      ),
      restoreOnEnd: restoreOnEnd
    )
  }
}

private struct RuleFileDocument: Codable {
  let schemaVersion: Int
  let rules: [ContextRule]
}
