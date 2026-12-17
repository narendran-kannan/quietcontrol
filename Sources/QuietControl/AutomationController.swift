import BmapCore
import BmapLink
import BmapSession
import Foundation
import QuietControlAutomation

// MARK: - Typed automation errors

enum AutomationActionError: Error, Equatable, Sendable, LocalizedError {
  case appQuitting
  case notReady
  case modeUnconfirmed(expected: ListeningModePreset, actual: String)
  case modeSwitchFailed(String)
  case currentModeUnknown
  case currentModeNotCyclable(String)
  case immersiveUnsupported
  case immersiveWritesDisabled
  case immersiveNotInImmersion
  case immersiveFailed(String)
  case eqNameEmpty
  case eqPresetNotFound(name: String, available: [String])
  case eqUnsupported
  case eqNotReady(String)
  case eqFailed(String)
  case eqUnconfirmed(String)
  case batteryDeviceUnknown
  case ruleIdentifierEmpty
  case ruleNotFound(String)
  case ruleAmbiguous(name: String, count: Int)
  case ruleSaveFailed(String)
  case ruleRunDisabled(String)
  case ruleRunInvalid(String, String)
  case ruleRunFailed(String, String)

  var errorDescription: String? {
    switch self {
    case .appQuitting:
      L10n.automationAppQuitting
    case .notReady:
      L10n.automationNotReady
    case .modeUnconfirmed(let expected, let actual):
      L10n.automationModeUnconfirmed(
        expected: AutomationModeText.displayName(for: Self.presetMode(expected)),
        actual: actual)
    case .modeSwitchFailed(let detail):
      L10n.automationModeSwitchFailed(detail)
    case .currentModeUnknown:
      L10n.automationCurrentModeUnknown
    case .currentModeNotCyclable(let label):
      L10n.automationCurrentModeNotCyclable(label)
    case .immersiveUnsupported:
      L10n.automationImmersiveUnsupported
    case .immersiveWritesDisabled:
      L10n.automationImmersiveWritesDisabled
    case .immersiveNotInImmersion:
      L10n.automationImmersiveNotInImmersion
    case .immersiveFailed(let detail):
      L10n.automationImmersiveFailed(detail)
    case .eqNameEmpty:
      L10n.automationEQNameEmpty
    case .eqPresetNotFound(let name, let available):
      L10n.automationEQPresetNotFound(name: name, available: available.joined(separator: ", "))
    case .eqUnsupported:
      L10n.automationEQUnsupported
    case .eqNotReady(let detail):
      L10n.automationEQFailed(detail)
    case .eqFailed(let detail):
      L10n.automationEQFailed(detail)
    case .eqUnconfirmed(let presetName):
      L10n.automationEQUnconfirmed(presetName)
    case .batteryDeviceUnknown:
      L10n.automationBatteryNoDevice
    case .ruleIdentifierEmpty:
      L10n.automationRuleIdentifierEmpty
    case .ruleNotFound(let query):
      L10n.automationRuleNotFound(query)
    case .ruleAmbiguous(let name, let count):
      L10n.automationRuleAmbiguous(name: name, count: count)
    case .ruleSaveFailed(let detail):
      L10n.automationRuleSaveFailed(detail)
    case .ruleRunDisabled(let name):
      L10n.automationRuleRunDisabled(name)
    case .ruleRunInvalid(let name, let detail):
      L10n.automationRuleRunInvalid(name: name, detail: detail)
    case .ruleRunFailed(let name, let detail):
      L10n.automationRuleRunFailed(name: name, detail: detail)
    }
  }

  private static func presetMode(_ preset: ListeningModePreset) -> AutomationMode {
    switch preset {
    case .quiet: .quiet
    case .aware: .aware
    case .immersion: .immersion
    }
  }
}

enum AutomationModeText {
  static func displayName(for mode: AutomationMode) -> String {
    switch mode {
    case .quiet: L10n.listeningModeQuietTitle
    case .aware: L10n.listeningModeAwareTitle
    case .immersion: L10n.listeningModeImmersionTitle
    }
  }

  static func displayName(for preset: ListeningModePreset) -> String {
    switch preset {
    case .quiet: L10n.listeningModeQuietTitle
    case .aware: L10n.listeningModeAwareTitle
    case .immersion: L10n.listeningModeImmersionTitle
    }
  }

  static func displayName(for mode: ListeningMode) -> String {
    switch mode {
    case .quiet: L10n.listeningModeQuietTitle
    case .aware: L10n.listeningModeAwareTitle
    case .immersion: L10n.listeningModeImmersionTitle
    case .cinema: L10n.automationModeCinema
    case .custom(let value): L10n.automationModeCustom(Int(value))
    case .liveModified: L10n.automationModeModified
    case .unknown(let value): L10n.automationModeUnknown(Int(value))
    }
  }

  static func displayName(for snapshotMode: WidgetSnapshotMode) -> String {
    switch snapshotMode {
    case .quiet: L10n.listeningModeQuietTitle
    case .aware: L10n.listeningModeAwareTitle
    case .immersion: L10n.listeningModeImmersionTitle
    case .cinema: L10n.automationModeCinema
    case .custom(let value): L10n.automationModeCustom(Int(value))
    case .liveModified: L10n.automationModeModified
    case .unknown(let value): L10n.automationModeUnknown(Int(value))
    case .unavailable: L10n.automationCurrentModeUnknownValue
    }
  }
}

// MARK: - Pure logic helpers

enum ListeningModeCycle {
  /// Quiet → Aware → Immersion → Quiet. Unknown/custom/cinema/modified
  /// (`0xFF`) modes return nil: automation never guesses a next preset from a
  /// non-preset confirmed mode.
  static func nextPreset(from mode: ListeningMode) -> ListeningModePreset? {
    switch mode {
    case .quiet: .aware
    case .aware: .immersion
    case .immersion: .quiet
    case .cinema, .custom, .liveModified, .unknown: nil
    }
  }

  static func automationMode(for preset: ListeningModePreset) -> AutomationMode {
    switch preset {
    case .quiet: .quiet
    case .aware: .aware
    case .immersion: .immersion
    }
  }
}

enum AutomationEQPresetError: Error, Equatable, Sendable, CustomStringConvertible {
  case emptyName
  case notFound(name: String, available: [String])

  var description: String {
    switch self {
    case .emptyName: "EQ preset name is empty"
    case .notFound(let name, let available):
      "EQ preset '\(name)' not found (available: \(available.joined(separator: ", ")))"
    }
  }
}

enum AutomationEQPresetResolver {
  static func normalizedKey(_ raw: String) -> String {
    raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
  }

  static func availableNames(customPresets: [CustomEQPreset]) -> [String] {
    BuiltInEQPreset.allCases.map(\.displayName) + customPresets.map(\.name)
  }

  /// Resolves a built-in preset by raw identifier or localized display name, or
  /// a custom preset by UUID string or display name. Matching is trimmed and
  /// case-insensitive; an empty or unknown name returns a typed error listing
  /// the available presets.
  static func resolve(
    name: String,
    customPresets: [CustomEQPreset]
  ) -> Result<EQPreset, AutomationEQPresetError> {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return .failure(.emptyName) }
    let key = normalizedKey(trimmed)
    if let uuid = UUID(uuidString: trimmed),
      let custom = customPresets.first(where: { $0.id == uuid })
    {
      return .success(.custom(custom))
    }
    for builtIn in BuiltInEQPreset.allCases {
      if normalizedKey(builtIn.rawValue) == key
        || normalizedKey(builtIn.displayName) == key
      {
        return .success(.builtIn(builtIn))
      }
    }
    if let custom = customPresets.first(where: { normalizedKey($0.name) == key }) {
      return .success(.custom(custom))
    }
    return .failure(.notFound(name: trimmed, available: availableNames(customPresets: customPresets)))
  }
}

enum AutomationRuleResolver {
  static func normalizedName(_ raw: String) -> String {
    raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
  }

  /// Resolves a rule by exact UUID string first, then by trimmed
  /// case-insensitive name. Duplicate matching names are reported as ambiguous
  /// instead of silently picking one.
  static func resolve(
    query: String,
    in rules: [ContextRule]
  ) -> Result<ContextRule, AutomationActionError> {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return .failure(.ruleIdentifierEmpty) }
    if let uuid = UUID(uuidString: trimmed),
      let match = rules.first(where: { $0.id == uuid })
    {
      return .success(match)
    }
    let key = normalizedName(trimmed)
    let matches = rules.filter { normalizedName($0.name) == key }
    if matches.count == 1, let match = matches.first {
      return .success(match)
    }
    if matches.count > 1 {
      return .failure(.ruleAmbiguous(name: trimmed, count: matches.count))
    }
    return .failure(.ruleNotFound(trimmed))
  }
}

enum AutomationBatteryFormatter {
  static func message(deviceName: String, percentage: Int?) -> String {
    guard let percentage else {
      return L10n.automationBatteryUnknown(deviceName)
    }
    return L10n.automationBattery(deviceName: deviceName, percentage: percentage)
  }
}

// MARK: - Backend boundary

enum AutomationConnectionStatus: Equatable, Sendable {
  case ready
  case connecting
  case notConnected
  case quitting
}

enum AutomationImmersiveAvailability: Equatable, Sendable {
  case available(active: ImmersiveSpatialTarget?)
  case unsupportedPath
  case writesDisabled
  case notInImmersion
}

struct AutomationBatterySnapshot: Equatable, Sendable {
  let deviceName: String?
  let isConnected: Bool
  let percentage: Int?
  let unavailableReason: String?
}

enum AutomationRuleRunOutcome: Equatable, Sendable {
  case applied
  case skippedAlreadySatisfied
  case failed(String)
}

/// Injectable boundary used by the App Intents controller (and hotkey actions).
/// `AppModel` conforms in production; tests use a deterministic fake so
/// AppIntents runtime metadata/lifecycle is not required for unit coverage.
@MainActor
protocol AutomationBackend: AnyObject {
  var automationConnection: AutomationConnectionStatus { get }
  var automationDeviceName: String? { get }
  func automationActivateSession() async
  var automationConfirmedMode: ListeningMode? { get }
  var automationModeIsFresh: Bool { get }
  var automationModeSwitchFailure: String? { get }
  func automationRefreshMode() async
  func automationSwitchMode(_ preset: ListeningModePreset) async
  var automationImmersiveAvailability: AutomationImmersiveAvailability { get }
  var automationImmersiveSetFailure: String? { get }
  func automationSetImmersive(_ target: ImmersiveSpatialTarget) async
  var automationCustomEQPresets: [CustomEQPreset] { get }
  var automationEQStatus: EQStatus { get }
  var automationEQSetFailure: String? { get }
  func automationApplyEQPreset(_ preset: EQPreset) async
  var automationBatterySnapshot: AutomationBatterySnapshot { get }
  func automationRefreshBattery() async
  var automationRules: [ContextRule] { get }
  var automationRuleStoreError: String? { get }
  func automationSetRuleEnabled(id: UUID, enabled: Bool) -> Bool
  func automationRunRule(id: UUID) async -> AutomationRuleRunOutcome
  func automationShowPanel() async
}

struct AutomationActionResult: Equatable, Sendable {
  let message: String
  let confirmedMode: AutomationMode?
}

struct AutomationBatteryResult: Equatable, Sendable {
  let deviceName: String
  let percentage: Int?
  let isKnown: Bool
  let message: String
}

struct AutomationCurrentModeResult: Equatable, Sendable {
  let mode: AutomationMode?
  let modeLabel: String
  let isConfirmed: Bool
  let message: String
}

// MARK: - Controller

/// Shared validated/confirmed automation controller used by App Intents and
/// global hotkeys. Every mutation goes through the backend's normal confirmed
/// `AppModel` flows; success is reported only after the backend exposes the
/// matching confirmed state.
@MainActor
final class AutomationController {
  let backend: any AutomationBackend
  let readyTimeout: Duration
  private let clock: any BmapClock

  init(
    backend: any AutomationBackend,
    readyTimeout: Duration = .seconds(8),
    clock: any BmapClock = BmapSystemClock()
  ) {
    self.backend = backend
    self.readyTimeout = readyTimeout
    self.clock = clock
  }

  /// Activates the session as needed and waits until the backend is ready.
  /// Returns a typed error on quit/timeout instead of attempting writes.
  func ensureReady() async -> AutomationActionError? {
    switch backend.automationConnection {
    case .ready:
      return nil
    case .quitting:
      return .appQuitting
    case .connecting, .notConnected:
      break
    }
    await backend.automationActivateSession()
    let components = readyTimeout.components
    let timeoutNanos =
      UInt64(max(0, components.seconds)) &* 1_000_000_000
      &+ UInt64(max(0, components.attoseconds)) / 1_000_000_000
    let deadline = clock.now() &+ timeoutNanos
    while clock.now() < deadline {
      switch backend.automationConnection {
      case .ready:
        return nil
      case .quitting:
        return .appQuitting
      case .connecting, .notConnected:
        break
      }
      try? await clock.sleep(for: .milliseconds(10))
    }
    switch backend.automationConnection {
    case .ready:
      return nil
    case .quitting:
      return .appQuitting
    case .connecting, .notConnected:
      return .notReady
    }
  }

  func setListeningMode(_ mode: AutomationMode) async throws -> AutomationActionResult {
    if let error = await ensureReady() { throw error }
    let preset: ListeningModePreset
    switch mode {
    case .quiet: preset = .quiet
    case .aware: preset = .aware
    case .immersion: preset = .immersion
    }
    return try await switchToConfirmedPreset(preset, mode: mode)
  }

  private func switchToConfirmedPreset(
    _ preset: ListeningModePreset,
    mode: AutomationMode
  ) async throws -> AutomationActionResult {
    await backend.automationSwitchMode(preset)
    let confirmedFresh = backend.automationModeIsFresh
    let confirmedMode = backend.automationConfirmedMode
    if confirmedFresh, confirmedMode == preset.listeningMode {
      return AutomationActionResult(
        message: L10n.automationModeSwitched(AutomationModeText.displayName(for: mode)),
        confirmedMode: mode
      )
    }
    if let detail = backend.automationModeSwitchFailure, !detail.isEmpty {
      throw AutomationActionError.modeSwitchFailed(detail)
    }
    let actual =
      confirmedMode.map { AutomationModeText.displayName(for: $0) }
      ?? L10n.automationCurrentModeUnknownValue
    throw AutomationActionError.modeUnconfirmed(expected: preset, actual: actual)
  }

  func cycleListeningMode() async throws -> AutomationActionResult {
    if let error = await ensureReady() { throw error }
    if !backend.automationModeIsFresh || backend.automationConfirmedMode == nil {
      await backend.automationRefreshMode()
    }
    guard backend.automationModeIsFresh, let current = backend.automationConfirmedMode else {
      throw AutomationActionError.currentModeUnknown
    }
    guard let next = ListeningModeCycle.nextPreset(from: current) else {
      throw AutomationActionError.currentModeNotCyclable(
        AutomationModeText.displayName(for: current))
    }
    return try await switchToConfirmedPreset(next, mode: ListeningModeCycle.automationMode(for: next))
  }

  func setImmersive(_ target: ImmersiveSpatialTarget) async throws -> AutomationActionResult {
    if let error = await ensureReady() { throw error }
    switch backend.automationImmersiveAvailability {
    case .unsupportedPath:
      throw AutomationActionError.immersiveUnsupported
    case .writesDisabled:
      throw AutomationActionError.immersiveWritesDisabled
    case .notInImmersion:
      throw AutomationActionError.immersiveNotInImmersion
    case .available:
      break
    }
    await backend.automationSetImmersive(target)
    if case .available(let active) = backend.automationImmersiveAvailability, active == target {
      let name = target == .still ? L10n.immersiveStill : L10n.immersiveMotion
      return AutomationActionResult(
        message: L10n.automationImmersiveSet(name),
        confirmedMode: nil
      )
    }
    if let detail = backend.automationImmersiveSetFailure, !detail.isEmpty {
      throw AutomationActionError.immersiveFailed(detail)
    }
    throw AutomationActionError.immersiveFailed(L10n.automationModeUnknownValue)
  }

  func setEQPreset(named name: String) async throws -> AutomationActionResult {
    if let error = await ensureReady() { throw error }
    let status = backend.automationEQStatus
    if status.isUnsupported {
      throw AutomationActionError.eqUnsupported
    }
    let resolved = AutomationEQPresetResolver.resolve(
      name: name,
      customPresets: backend.automationCustomEQPresets
    )
    let preset: EQPreset
    switch resolved {
    case .success(let value):
      preset = value
    case .failure(.emptyName):
      throw AutomationActionError.eqNameEmpty
    case .failure(.notFound(let name, let available)):
      throw AutomationActionError.eqPresetNotFound(name: name, available: available)
    }
    guard let profile = status.profile, !status.isStale, status.failure == nil,
      !status.isApplying
    else {
      let detail = backend.automationEQSetFailure ?? L10n.automationEQNotReadyValue
      throw AutomationActionError.eqNotReady(detail)
    }
    await backend.automationApplyEQPreset(preset)
    let after = backend.automationEQStatus
    if let failure = after.setFailure?.failure.description ?? after.failure?.description,
      !failure.isEmpty
    {
      throw AutomationActionError.eqFailed(failure)
    }
    if let updatedProfile = after.profile, !after.isStale, after.failure == nil,
      after.setFailure == nil,
      EQPresetLogic.matches(values: preset.values, profile: updatedProfile)
    {
      _ = profile
      return AutomationActionResult(
        message: L10n.automationEQPresetSet(preset.displayName),
        confirmedMode: nil
      )
    }
    throw AutomationActionError.eqUnconfirmed(preset.displayName)
  }

  func battery() async throws -> AutomationBatteryResult {
    if let error = await ensureReady() { throw error }
    await backend.automationRefreshBattery()
    let snapshot = backend.automationBatterySnapshot
    guard snapshot.isConnected, let deviceName = snapshot.deviceName, !deviceName.isEmpty else {
      throw AutomationActionError.batteryDeviceUnknown
    }
    if let percentage = snapshot.percentage {
      return AutomationBatteryResult(
        deviceName: deviceName,
        percentage: percentage,
        isKnown: true,
        message: AutomationBatteryFormatter.message(deviceName: deviceName, percentage: percentage)
      )
    }
    let message: String
    if let reason = snapshot.unavailableReason, !reason.isEmpty {
      message = L10n.automationBatteryUnavailable(reason)
    } else {
      message = AutomationBatteryFormatter.message(deviceName: deviceName, percentage: nil)
    }
    return AutomationBatteryResult(
      deviceName: deviceName,
      percentage: nil,
      isKnown: false,
      message: message
    )
  }

  func currentMode() async throws -> AutomationCurrentModeResult {
    if let error = await ensureReady() { throw error }
    if !backend.automationModeIsFresh || backend.automationConfirmedMode == nil {
      await backend.automationRefreshMode()
    }
    guard backend.automationModeIsFresh, let mode = backend.automationConfirmedMode else {
      return AutomationCurrentModeResult(
        mode: nil,
        modeLabel: L10n.automationCurrentModeUnknownValue,
        isConfirmed: false,
        message: L10n.automationCurrentModeUnknownResult
      )
    }
    let modeLabel = AutomationModeText.displayName(for: mode)
    let automationMode: AutomationMode?
    switch mode {
    case .quiet: automationMode = .quiet
    case .aware: automationMode = .aware
    case .immersion: automationMode = .immersion
    default: automationMode = nil
    }
    return AutomationCurrentModeResult(
      mode: automationMode,
      modeLabel: modeLabel,
      isConfirmed: true,
      message: L10n.automationCurrentMode(modeLabel)
    )
  }

  func setRuleEnabled(query: String, enabled: Bool) async throws -> AutomationActionResult {
    let rule = try resolveRule(query)
    let saved = backend.automationSetRuleEnabled(id: rule.id, enabled: enabled)
    guard saved else {
      let detail = backend.automationRuleStoreError ?? L10n.automationModeUnknownValue
      throw AutomationActionError.ruleSaveFailed(detail)
    }
    let message =
      enabled
      ? L10n.automationRuleEnabled(rule.name)
      : L10n.automationRuleDisabled(rule.name)
    return AutomationActionResult(message: message, confirmedMode: nil)
  }

  func runRule(query: String) async throws -> AutomationActionResult {
    if let error = await ensureReady() { throw error }
    let rule = try resolveRule(query)
    guard rule.enabled else {
      throw AutomationActionError.ruleRunDisabled(rule.name)
    }
    if let validation = rule.validationError(
      customPresetIDs: Set(backend.automationCustomEQPresets.map(\.id)))
    {
      throw AutomationActionError.ruleRunInvalid(rule.name, validation.description)
    }
    switch await backend.automationRunRule(id: rule.id) {
    case .applied:
      return AutomationActionResult(
        message: L10n.automationRuleRunApplied(rule.name),
        confirmedMode: nil
      )
    case .skippedAlreadySatisfied:
      return AutomationActionResult(
        message: L10n.automationRuleRunSkipped(rule.name),
        confirmedMode: nil
      )
    case .failed(let detail):
      throw AutomationActionError.ruleRunFailed(rule.name, detail)
    }
  }

  private func resolveRule(_ query: String) throws -> ContextRule {
    switch AutomationRuleResolver.resolve(query: query, in: backend.automationRules) {
    case .success(let rule):
      return rule
    case .failure(let error):
      throw error
    }
  }

  func showPanel() async -> String {
    await backend.automationShowPanel()
    return L10n.automationPanelShown
  }
}
