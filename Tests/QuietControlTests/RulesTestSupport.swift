import BmapCore
import BmapLink
import BmapSession
import Foundation
import MacAudio
import Testing
import VirtualHeadphone

@testable import QuietControl

let rulesTestDate = Date(timeIntervalSince1970: 1_700_000_000)

@MainActor
final class FakeFrontmostAppMonitor: FrontmostAppMonitoring {
  var currentApp: RuleFrontmostApp?
  var runningApps: [RunningAppOption] = []
  private var handler: (@Sendable (RuleFrontmostApp?) -> Void)?
  private(set) var startCount = 0
  private(set) var stopCount = 0

  init(currentApp: RuleFrontmostApp? = nil, runningApps: [RunningAppOption] = []) {
    self.currentApp = currentApp
    self.runningApps = runningApps
  }

  func start(onChange: @escaping @Sendable (RuleFrontmostApp?) -> Void) {
    startCount += 1
    handler = onChange
    if let currentApp {
      onChange(currentApp)
    }
  }

  func stop() {
    stopCount += 1
    handler = nil
  }

  func runningApplications() -> [RunningAppOption] {
    runningApps
  }

  func emit(_ app: RuleFrontmostApp?) {
    currentApp = app
    handler?(app)
  }
}

@MainActor
final class FakeFocusContextProvider: FocusContextProviding {
  var isSupported: Bool
  var currentState: FocusRuleState
  private var handler: (@Sendable (FocusRuleState) -> Void)?
  private(set) var startCount = 0
  private(set) var stopCount = 0

  init(isSupported: Bool = true, currentState: FocusRuleState = .inactive) {
    self.isSupported = isSupported
    self.currentState = currentState
  }

  func start(onChange: @escaping @Sendable (FocusRuleState) -> Void) {
    startCount += 1
    handler = onChange
    onChange(currentState)
  }

  func stop() {
    stopCount += 1
    handler = nil
  }

  func emit(_ state: FocusRuleState) {
    currentState = state
    handler?(state)
  }
}

final class FakeMicrophoneActivityProvider: MicrophoneActivityProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var active = false
  private var failure: MacAudioFailure?
  private var listeners: [UUID: @Sendable () -> Void] = [:]
  private(set) var addListenerCount = 0
  private(set) var removeListenerCount = 0

  init(initialActive: Bool = false) {
    self.active = initialActive
  }

  var listenerCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return listeners.count
  }

  func setActive(_ newValue: Bool, notify: Bool = true) {
    lock.lock()
    active = newValue
    let handlers = Array(listeners.values)
    lock.unlock()
    guard notify else { return }
    for handler in handlers { handler() }
  }

  func setFailure(_ failure: MacAudioFailure?) {
    lock.lock()
    self.failure = failure
    lock.unlock()
  }

  func isAnyInputDeviceRunning() throws -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if let failure { throw failure }
    return active
  }

  func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    let token = UUID()
    lock.lock()
    addListenerCount += 1
    listeners[token] = handler
    lock.unlock()
    return token
  }

  func removeChangeListener(_ id: UUID) {
    lock.lock()
    if listeners.removeValue(forKey: id) != nil {
      removeListenerCount += 1
    }
    lock.unlock()
  }
}

final class FailingRuleStore: RuleStoring {
  private(set) var saved: [ContextRule] = []
  let error: RuleStoreError

  init(initial: [ContextRule] = [], error: RuleStoreError = .writeFailed("disk full")) {
    self.saved = initial
    self.error = error
  }

  func load() -> RuleLoadResult {
    RuleLoadResult(rules: saved)
  }

  func save(_ rules: [ContextRule]) throws {
    throw error
  }
}

@MainActor
func emitRuleReady(
  _ fake: FakeSession,
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1
) async {
  let info = DeviceInfo(productID: productID, variant: 1, firmware: "1.0.0+virtual")
  let capabilities = DeviceCapabilityResolver.resolve(
    productID: productID, firmware: info.firmware)
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    connectionGeneration: generation
  )
}

@MainActor
func makeRuleModel(
  fake: FakeSession,
  rules: [ContextRule] = [],
  ruleStore: (any RuleStoring)? = nil,
  clock: any BmapClock = VirtualClock(),
  now: @escaping @Sendable () -> Date = { rulesTestDate },
  microphoneProvider: (any MicrophoneActivityProviding)? = nil,
  frontmostMonitor: (any FrontmostAppMonitoring)? = nil,
  focusProvider: (any FocusContextProviding)? = nil,
  microphoneConfiguration: MicrophoneActivityConfiguration = .default,
  audioProvider: (any AudioDeviceProviding)? = nil,
  customPresetStore: any CustomEQPresetStoring = InMemoryCustomEQPresetStore(),
  log: @escaping @Sendable (String) -> Void = { _ in }
) -> AppModel {
  let store = ruleStore ?? InMemoryRuleStore(initial: rules)
  return AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    customPresetStore: customPresetStore,
    terminator: {},
    clock: clock,
    macAudioProvider: audioProvider ?? NoopAudioDeviceProvider(),
    macAudioConfiguration: MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(500), timeout: .zero),
    batteryDebounce: .seconds(3600),
    now: now,
    log: log,
    ruleStore: store,
    microphoneProvider: microphoneProvider ?? NoopMicrophoneActivityProvider(),
    frontmostAppMonitor: frontmostMonitor ?? NoopFrontmostAppMonitor(),
    focusProvider: focusProvider ?? GatedFocusMonitor(),
    microphoneConfiguration: microphoneConfiguration
  )
}

@MainActor
func waitForRuleStatus(
  _ model: AppModel,
  ruleID: UUID,
  _ expected: RuleExecutionStatus,
  timeout: Duration = .seconds(30)
) async throws {
  try await waitUntil("rule status \(expected)", timeout: timeout) {
    model.ruleStatuses[ruleID] == expected
  }
}

@MainActor
func waitForRuleReadiness(_ model: AppModel, timeout: Duration = .seconds(30)) async throws {
  try await waitUntil("rule device readiness", timeout: timeout) {
    !model.isRefreshingMode
      && !model.isRefreshingEQ
      && model.listeningModeStatus.mode != nil
      && !model.listeningModeStatus.isStale
      && (model.eqStatus.isUnsupported || model.eqStatus.profile != nil)
  }
}

@MainActor
func waitForMode(_ model: AppModel, _ preset: ListeningModePreset, timeout: Duration = .seconds(30))
  async throws
{
  try await waitUntil("mode \(preset)", timeout: timeout) {
    model.listeningModeStatus.freshPreset == preset
      && !model.listeningModeStatus.isSwitching
      && !model.isRefreshingMode
  }
}

@MainActor
func waitForEQProfile(
  _ model: AppModel,
  levels: [Int],
  timeout: Duration = .seconds(30)
) async throws {
  try await waitUntil("EQ profile \(levels)", timeout: timeout) {
    guard let profile = model.eqStatus.profile, !model.eqStatus.isStale,
      !model.eqStatus.isApplying
    else { return false }
    return EQBand.allCases.enumerated().allSatisfy { index, band in
      guard let level = profile[band] else { return false }
      return Int(level.current) == levels[index]
    }
  }
}
