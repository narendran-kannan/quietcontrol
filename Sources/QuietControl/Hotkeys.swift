import Foundation

// MARK: - Actions / shortcut model

enum HotkeyAction: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
  case quiet
  case aware
  case immersion
  case cycle

  var index: Int {
    switch self {
    case .quiet: 0
    case .aware: 1
    case .immersion: 2
    case .cycle: 3
    }
  }

  /// Stable Carbon hot-key ID (1-based to avoid zero IDs).
  var carbonID: UInt32 { UInt32(index + 1) }

  var defaultShortcut: HotkeyShortcut {
    switch self {
    case .quiet: HotkeyShortcut(keyCode: 18, modifiers: [.option, .command])!  // 1
    case .aware: HotkeyShortcut(keyCode: 19, modifiers: [.option, .command])!  // 2
    case .immersion: HotkeyShortcut(keyCode: 20, modifiers: [.option, .command])!  // 3
    case .cycle: HotkeyShortcut(keyCode: 29, modifiers: [.option, .command])!  // 0
    }
  }
}

/// Carbon modifier masks expressed as a pure Foundation OptionSet so the model
/// stays unit-testable without Carbon. Values match HIToolbox `cmdKey`,
/// `shiftKey`, `optionKey`, and `controlKey`.
struct HotkeyModifiers: OptionSet, Hashable, Codable, Sendable {
  let rawValue: UInt32

  init(rawValue: UInt32) {
    self.rawValue = rawValue
  }

  static let command = HotkeyModifiers(rawValue: 0x0100)
  static let shift = HotkeyModifiers(rawValue: 0x0200)
  static let option = HotkeyModifiers(rawValue: 0x0800)
  static let control = HotkeyModifiers(rawValue: 0x1000)

  static let knownMask: UInt32 = 0x0100 | 0x0200 | 0x0800 | 0x1000

  var hasUnknownBits: Bool { rawValue & ~Self.knownMask != 0 }

  var hasNonShiftModifier: Bool {
    !intersection([.command, .option, .control]).isEmpty
  }

  var symbolString: String {
    var result = ""
    if contains(.control) { result += "⌃" }
    if contains(.option) { result += "⌥" }
    if contains(.shift) { result += "⇧" }
    if contains(.command) { result += "⌘" }
    return result
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    self.init(rawValue: try container.decode(UInt32.self))
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

enum HotkeyValidationError: Error, Equatable, Sendable, LocalizedError {
  case invalidKeyCode(UInt32)
  case missingModifier
  case shiftOnlyNotAllowed
  case unsupportedModifier

  var errorDescription: String? {
    switch self {
    case .invalidKeyCode:
      L10n.hotkeysErrorInvalidKey
    case .missingModifier:
      L10n.hotkeysErrorMissingModifier
    case .shiftOnlyNotAllowed:
      L10n.hotkeysErrorShiftOnly
    case .unsupportedModifier:
      L10n.hotkeysErrorUnsupportedModifier
    }
  }
}

enum HotkeyKeyNames {
  static let names: [UInt32: String] = [
    0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
    11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
    18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
    27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
    36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
    45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋",
    96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
    105: "F13", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
    115: "↖", 116: "⇞", 117: "⌦", 118: "F4", 119: "↘", 120: "F2", 121: "⇟",
    122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
  ]

  static func name(for keyCode: UInt32) -> String {
    names[keyCode] ?? "Key \(keyCode)"
  }
}

/// Validated global shortcut: a virtual key code (`0...127`) plus at least one
/// non-Shift modifier (Command/Option/Control) so plain typing is never
/// hijacked. Codable validates on decode so corrupt files fall back safely.
struct HotkeyShortcut: Codable, Equatable, Hashable, Sendable {
  let keyCode: UInt32
  let modifiers: HotkeyModifiers

  static func validationError(
    keyCode: UInt32,
    modifiers: HotkeyModifiers
  ) -> HotkeyValidationError? {
    guard keyCode <= 127 else { return .invalidKeyCode(keyCode) }
    if modifiers.hasUnknownBits { return .unsupportedModifier }
    guard !modifiers.isEmpty else { return .missingModifier }
    guard modifiers.hasNonShiftModifier else { return .shiftOnlyNotAllowed }
    return nil
  }

  init?(keyCode: UInt32, modifiers: HotkeyModifiers) {
    guard Self.validationError(keyCode: keyCode, modifiers: modifiers) == nil else {
      return nil
    }
    self.keyCode = keyCode
    self.modifiers = modifiers
  }

  private enum CodingKeys: String, CodingKey {
    case keyCode
    case modifiers
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let keyCode = try container.decode(UInt32.self, forKey: .keyCode)
    let modifiers = try container.decode(HotkeyModifiers.self, forKey: .modifiers)
    guard let shortcut = HotkeyShortcut(keyCode: keyCode, modifiers: modifiers) else {
      throw DecodingError.dataCorruptedError(
        forKey: .keyCode,
        in: container,
        debugDescription: "Invalid hotkey shortcut (keyCode \(keyCode), modifiers \(modifiers.rawValue))"
      )
    }
    self = shortcut
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(keyCode, forKey: .keyCode)
    try container.encode(modifiers, forKey: .modifiers)
  }

  var displayString: String {
    modifiers.symbolString + HotkeyKeyNames.name(for: keyCode)
  }

  var carbonKeyCode: UInt32 { keyCode }
  var carbonModifiers: UInt32 { modifiers.rawValue }
}

// MARK: - Configuration

struct HotkeyConfigurationLoadResult: Equatable, Sendable {
  let configuration: HotkeyConfiguration
  let error: String?

  init(configuration: HotkeyConfiguration, error: String? = nil) {
    self.configuration = configuration
    self.error = error
  }
}

struct HotkeyConfiguration: Codable, Equatable, Sendable {
  static let currentSchemaVersion = 1

  var schemaVersion: Int
  var isEnabled: Bool
  /// Keyed by `HotkeyAction.rawValue`; unknown keys are dropped on decode.
  var bindings: [String: HotkeyShortcut]

  init(
    schemaVersion: Int = HotkeyConfiguration.currentSchemaVersion,
    isEnabled: Bool = false,
    bindings: [String: HotkeyShortcut] = HotkeyConfiguration.defaultBindings()
  ) {
    self.schemaVersion = schemaVersion
    self.isEnabled = isEnabled
    self.bindings = bindings
  }

  static func defaultBindings() -> [String: HotkeyShortcut] {
    Dictionary(
      uniqueKeysWithValues: HotkeyAction.allCases.map { action in
        (action.rawValue, action.defaultShortcut)
      })
  }

  /// Defaults are prefilled with ⌥⌘1/2/3/0 but registration is disabled until
  /// the user explicitly enables global hotkeys in Settings.
  static var defaults: HotkeyConfiguration { HotkeyConfiguration() }

  func shortcut(for action: HotkeyAction) -> HotkeyShortcut? {
    bindings[action.rawValue]
  }

  mutating func setShortcut(_ shortcut: HotkeyShortcut?, for action: HotkeyAction) {
    if let shortcut {
      bindings[action.rawValue] = shortcut
    } else {
      bindings.removeValue(forKey: action.rawValue)
    }
  }

  /// The first other action currently bound to `shortcut`, if any.
  func conflict(for shortcut: HotkeyShortcut, excluding action: HotkeyAction) -> HotkeyAction? {
    HotkeyAction.allCases.first { candidate in
      candidate != action && bindings[candidate.rawValue] == shortcut
    }
  }

  /// All shortcuts used by more than one action, in deterministic action order.
  func duplicateGroups() -> [HotkeyShortcut: [HotkeyAction]] {
    var result: [HotkeyShortcut: [HotkeyAction]] = [:]
    for action in HotkeyAction.allCases {
      guard let shortcut = bindings[action.rawValue] else { continue }
      result[shortcut, default: []].append(action)
    }
    return result.filter { $0.value.count > 1 }
  }

  private enum CodingKeys: String, CodingKey {
    case schemaVersion
    case isEnabled
    case bindings
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let version = try container.decode(Int.self, forKey: .schemaVersion)
    guard version == Self.currentSchemaVersion else {
      throw DecodingError.dataCorruptedError(
        forKey: .schemaVersion,
        in: container,
        debugDescription:
          "Unsupported hotkey configuration schema version \(version) (expected \(Self.currentSchemaVersion))"
      )
    }
    let enabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
    let rawBindings = try container.decodeIfPresent([String: HotkeyShortcut].self, forKey: .bindings)
    var filtered: [String: HotkeyShortcut] = [:]
    if let rawBindings {
      for action in HotkeyAction.allCases {
        if let shortcut = rawBindings[action.rawValue] {
          filtered[action.rawValue] = shortcut
        }
      }
      self.init(schemaVersion: version, isEnabled: enabled, bindings: filtered)
    } else {
      self.init(schemaVersion: version, isEnabled: enabled)
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(schemaVersion, forKey: .schemaVersion)
    try container.encode(isEnabled, forKey: .isEnabled)
    try container.encode(bindings, forKey: .bindings)
  }
}

protocol HotkeyConfigurationStoring: AnyObject {
  func load() -> HotkeyConfigurationLoadResult
  func save(_ configuration: HotkeyConfiguration) throws
}

final class InMemoryHotkeyConfigurationStore: HotkeyConfigurationStoring {
  private var stored: HotkeyConfiguration?

  init(initial: HotkeyConfiguration? = nil) {
    self.stored = initial
  }

  func load() -> HotkeyConfigurationLoadResult {
    HotkeyConfigurationLoadResult(configuration: stored ?? .defaults, error: nil)
  }

  func save(_ configuration: HotkeyConfiguration) throws {
    stored = configuration
  }
}

/// Local-only JSON persistence at `Application Support/QuietControl/hotkeys.json`.
/// Missing, corrupt, or version-mismatched files recover to safe defaults
/// (disabled, default bindings) and surface an error string.
final class FileHotkeyConfigurationStore: HotkeyConfigurationStoring {
  let fileURL: URL

  init(fileURL: URL) {
    self.fileURL = fileURL
  }

  static func defaultStore(fileManager: FileManager = .default) -> FileHotkeyConfigurationStore {
    let base =
      (try? fileManager.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      )) ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support")
    let directory = base.appendingPathComponent("QuietControl", isDirectory: true)
    return FileHotkeyConfigurationStore(
      fileURL: directory.appendingPathComponent("hotkeys.json"))
  }

  func load() -> HotkeyConfigurationLoadResult {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return HotkeyConfigurationLoadResult(configuration: .defaults, error: nil)
    }
    do {
      let data = try Data(contentsOf: fileURL)
      if data.isEmpty {
        return HotkeyConfigurationLoadResult(
          configuration: .defaults, error: L10n.hotkeysStoreCorrupt("empty file"))
      }
      let decoded = try JSONDecoder().decode(HotkeyConfiguration.self, from: data)
      return HotkeyConfigurationLoadResult(configuration: decoded, error: nil)
    } catch {
      return HotkeyConfigurationLoadResult(
        configuration: .defaults,
        error: L10n.hotkeysStoreCorrupt(String(describing: error))
      )
    }
  }

  func save(_ configuration: HotkeyConfiguration) throws {
    let directory = fileURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(configuration)
    try data.write(to: fileURL, options: [.atomic])
  }
}

// MARK: - Registration

enum HotkeyRegistrationError: Error, Equatable, LocalizedError, Sendable {
  case conflict
  case duplicate(otherActions: [String], shortcut: HotkeyShortcut)
  case failed(String)

  var errorDescription: String? {
    switch self {
    case .conflict:
      L10n.hotkeysRegistrationConflict
    case .duplicate(let otherActions, let shortcut):
      L10n.hotkeysRegistrationDuplicate(
        shortcut: shortcut.displayString,
        otherActions: otherActions.joined(separator: ", "))
    case .failed(let detail):
      L10n.hotkeysRegistrationFailed(detail)
    }
  }
}

enum HotkeyRegistrationStatus: Equatable, Sendable {
  case disabled
  case notConfigured
  case registered
  case failed(String)

  var isRegistered: Bool { self == .registered }

  var errorText: String? {
    if case .failed(let message) = self { return message }
    return nil
  }
}

struct HotkeyRegistrationReport: Equatable, Sendable {
  let statuses: [HotkeyAction: HotkeyRegistrationStatus]

  var failures: [HotkeyAction: String] {
    var result: [HotkeyAction: String] = [:]
    for action in HotkeyAction.allCases {
      if let error = statuses[action]?.errorText {
        result[action] = error
      }
    }
    return result
  }

  var hasFailures: Bool { !failures.isEmpty }
}

/// Registrar boundary. Production uses Carbon `RegisterEventHotKey`; tests use
/// an in-memory fake and never register real global hotkeys.
protocol HotkeyRegistering: AnyObject, Sendable {
  var onTrigger: (@Sendable (HotkeyAction) -> Void)? { get set }
  func register(action: HotkeyAction, shortcut: HotkeyShortcut) throws
  func unregister(action: HotkeyAction)
  func unregisterAll()
}

/// Test-safe no-op registrar used by explicit `AppModel` initializers.
final class NoopHotkeyRegistrar: HotkeyRegistering, @unchecked Sendable {
  private let lock = NSLock()
  private var handler: (@Sendable (HotkeyAction) -> Void)?

  var onTrigger: (@Sendable (HotkeyAction) -> Void)? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return handler
    }
    set {
      lock.lock()
      handler = newValue
      lock.unlock()
    }
  }

  func register(action: HotkeyAction, shortcut: HotkeyShortcut) throws {}
  func unregister(action: HotkeyAction) {}
  func unregisterAll() {}
}

@MainActor
final class HotkeyManager {
  private let registrar: any HotkeyRegistering
  private let log: @Sendable (String) -> Void
  private(set) var statuses: [HotkeyAction: HotkeyRegistrationStatus] = [:]
  private var registeredActions = Set<HotkeyAction>()
  var onTrigger: ((HotkeyAction) -> Void)?

  init(
    registrar: any HotkeyRegistering,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.registrar = registrar
    self.log = log
    registrar.onTrigger = { [weak self] action in
      Task { @MainActor [weak self] in
        self?.onTrigger?(action)
      }
    }
  }

  /// Reconciles the registrar with `configuration`: previous registrations are
  /// removed first, duplicates are reported instead of silently dropped, and
  /// every OS registration failure is preserved per action.
  @discardableResult
  func apply(_ configuration: HotkeyConfiguration) -> HotkeyRegistrationReport {
    stopRegistrations()
    var next: [HotkeyAction: HotkeyRegistrationStatus] = [:]
    guard configuration.isEnabled else {
      for action in HotkeyAction.allCases {
        next[action] = configuration.shortcut(for: action) == nil ? .notConfigured : .disabled
      }
      statuses = next
      return HotkeyRegistrationReport(statuses: next)
    }
    let duplicates = configuration.duplicateGroups()
    var conflicted = Set<HotkeyAction>()
    for action in HotkeyAction.allCases {
      if let shortcut = configuration.shortcut(for: action),
        (duplicates[shortcut]?.count ?? 0) > 1
      {
        conflicted.insert(action)
      }
    }
    for action in HotkeyAction.allCases {
      guard let shortcut = configuration.shortcut(for: action) else {
        next[action] = .notConfigured
        continue
      }
      if conflicted.contains(action) {
        let others = HotkeyAction.allCases
          .filter { $0 != action && configuration.shortcut(for: $0) == shortcut }
          .map(\.rawValue)
        let error = HotkeyRegistrationError.duplicate(
          otherActions: others, shortcut: shortcut)
        let message = error.errorDescription ?? "Duplicate shortcut"
        next[action] = .failed(message)
        log("Hotkey \(action.rawValue) not registered: \(message)")
        continue
      }
      do {
        try registrar.register(action: action, shortcut: shortcut)
        registeredActions.insert(action)
        next[action] = .registered
      } catch let error as HotkeyRegistrationError {
        let message = error.errorDescription ?? "Registration failed"
        next[action] = .failed(message)
        log("Hotkey \(action.rawValue) registration failed: \(message)")
      } catch {
        let message = HotkeyRegistrationError.failed(String(describing: error)).errorDescription
          ?? "Registration failed"
        next[action] = .failed(message)
        log("Hotkey \(action.rawValue) registration failed: \(message)")
      }
    }
    statuses = next
    return HotkeyRegistrationReport(statuses: next)
  }

  /// Removes all registered hotkeys (toggle off, configuration change, quit).
  func unregisterAll() {
    stopRegistrations()
    for action in HotkeyAction.allCases {
      if statuses[action]?.isRegistered == true {
        statuses[action] = .disabled
      }
    }
  }

  private func stopRegistrations() {
    guard !registeredActions.isEmpty else { return }
    registrar.unregisterAll()
    registeredActions.removeAll()
  }

  /// Internal visibility for tests/inspection.
  var hasRegisteredHotkeys: Bool { !registeredActions.isEmpty }
}
