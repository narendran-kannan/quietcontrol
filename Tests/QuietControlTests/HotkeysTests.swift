import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

final class FakeHotkeyRegistrar: HotkeyRegistering, @unchecked Sendable {
  private let lock = NSLock()
  private var handler: (@Sendable (HotkeyAction) -> Void)?
  private var registeredStorage: [HotkeyAction: HotkeyShortcut] = [:]
  private var registerCallsStorage: [(HotkeyAction, HotkeyShortcut)] = []
  private var unregisterAllCallsStorage = 0
  private var failingStorage: [HotkeyAction: HotkeyRegistrationError] = [:]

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

  var registered: [HotkeyAction: HotkeyShortcut] {
    lock.lock()
    defer { lock.unlock() }
    return registeredStorage
  }

  var registerCalls: [(HotkeyAction, HotkeyShortcut)] {
    lock.lock()
    defer { lock.unlock() }
    return registerCallsStorage
  }

  var unregisterAllCalls: Int {
    lock.lock()
    defer { lock.unlock() }
    return unregisterAllCallsStorage
  }

  func setFailure(_ error: HotkeyRegistrationError?, for action: HotkeyAction) {
    lock.lock()
    if let error {
      failingStorage[action] = error
    } else {
      failingStorage.removeValue(forKey: action)
    }
    lock.unlock()
  }

  func register(action: HotkeyAction, shortcut: HotkeyShortcut) throws {
    lock.lock()
    registerCallsStorage.append((action, shortcut))
    if let error = failingStorage[action] {
      lock.unlock()
      throw error
    }
    registeredStorage[action] = shortcut
    lock.unlock()
  }

  func unregister(action: HotkeyAction) {
    lock.lock()
    registeredStorage.removeValue(forKey: action)
    lock.unlock()
  }

  func unregisterAll() {
    lock.lock()
    unregisterAllCallsStorage += 1
    registeredStorage.removeAll()
    lock.unlock()
  }

  func trigger(_ action: HotkeyAction) {
    let callback = onTrigger
    callback?(action)
  }
}

// MARK: - Pure model validation / display / Codable

@Test func hotkeyShortcutValidatesModifiersKeyCodesAndDisplayStrings() throws {
  let optionCommand1 = try #require(
    HotkeyShortcut(keyCode: 18, modifiers: [.option, .command]))
  #expect(optionCommand1.displayString == "⌥⌘1")
  #expect(optionCommand1.carbonKeyCode == 18)
  #expect(optionCommand1.carbonModifiers == 0x0800 | 0x0100)

  for action in HotkeyAction.allCases {
    let shortcut = action.defaultShortcut
    #expect(shortcut.modifiers == [.option, .command])
    #expect(HotkeyShortcut(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) == shortcut)
  }
  #expect(HotkeyAction.quiet.defaultShortcut.displayString == "⌥⌘1")
  #expect(HotkeyAction.aware.defaultShortcut.displayString == "⌥⌘2")
  #expect(HotkeyAction.immersion.defaultShortcut.displayString == "⌥⌘3")
  #expect(HotkeyAction.cycle.defaultShortcut.displayString == "⌥⌘0")

  let shiftCommandA = try #require(
    HotkeyShortcut(keyCode: 0, modifiers: [.shift, .command]))
  #expect(shiftCommandA.displayString == "⇧⌘A")
  let controlOptionCommandSpace = try #require(
    HotkeyShortcut(keyCode: 49, modifiers: [.control, .option, .command]))
  #expect(controlOptionCommandSpace.displayString == "⌃⌥⌘Space")

  #expect(HotkeyShortcut.validationError(keyCode: 128, modifiers: [.command])
    == .invalidKeyCode(128))
  #expect(HotkeyShortcut.validationError(keyCode: 0, modifiers: []) == .missingModifier)
  #expect(HotkeyShortcut.validationError(keyCode: 0, modifiers: [.shift]) == .shiftOnlyNotAllowed)
  #expect(HotkeyShortcut.validationError(keyCode: 0, modifiers: [HotkeyModifiers(rawValue: 0x4000)])
    == .unsupportedModifier)
  #expect(HotkeyShortcut(keyCode: 128, modifiers: [.command]) == nil)
  #expect(HotkeyShortcut(keyCode: 0, modifiers: [.shift]) == nil)
  #expect(HotkeyShortcut(keyCode: 0, modifiers: [.command]) != nil)

  let encoded = try JSONEncoder().encode(optionCommand1)
  let decoded = try JSONDecoder().decode(HotkeyShortcut.self, from: encoded)
  #expect(decoded == optionCommand1)

  let invalidJSON = Data(#"{"keyCode":0,"modifiers":512}"#.utf8)
  #expect(throws: DecodingError.self) {
    try JSONDecoder().decode(HotkeyShortcut.self, from: invalidJSON)
  }
}

@Test func hotkeyConfigurationDefaultsDuplicatesConflictsRoundTripAndRecovery() throws {
  let defaults = HotkeyConfiguration.defaults
  #expect(!defaults.isEnabled)
  #expect(defaults.bindings.count == HotkeyAction.allCases.count)
  #expect(defaults.shortcut(for: .quiet) == HotkeyAction.quiet.defaultShortcut)
  #expect(defaults.duplicateGroups().isEmpty)

  var config = defaults
  config.isEnabled = true
  config.setShortcut(HotkeyAction.quiet.defaultShortcut, for: .aware)
  #expect(config.conflict(for: HotkeyAction.quiet.defaultShortcut, excluding: .quiet) == .aware)
  #expect(config.duplicateGroups().count == 1)
  #expect(config.duplicateGroups()[HotkeyAction.quiet.defaultShortcut] == [.quiet, .aware])

  let encoded = try JSONEncoder().encode(defaults)
  let decoded = try JSONDecoder().decode(HotkeyConfiguration.self, from: encoded)
  #expect(decoded == defaults)

  // Unknown action keys are dropped on decode; schema mismatch throws.
  let unknownKeyJSON = Data(
    #"{"schemaVersion":1,"isEnabled":false,"bindings":{"quiet":{"keyCode":18,"modifiers":2304},"future":{"keyCode":0,"modifiers":256}}}"#.utf8
  )
  let filtered = try JSONDecoder().decode(HotkeyConfiguration.self, from: unknownKeyJSON)
  #expect(filtered.bindings.keys.sorted() == ["quiet"])
  let wrongVersion = Data(#"{"schemaVersion":99,"isEnabled":true,"bindings":{}}"#.utf8)
  #expect(throws: DecodingError.self) {
    try JSONDecoder().decode(HotkeyConfiguration.self, from: wrongVersion)
  }
}

@Test func hotkeyFileStoreRoundTripsAndRecoversFromCorruptAndInvalidFiles() throws {
  let tempDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-hotkeys-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: tempDirectory) }
  let url = tempDirectory.appendingPathComponent("hotkeys.json")
  let store = FileHotkeyConfigurationStore(fileURL: url)

  let missing = store.load()
  #expect(missing.configuration == .defaults)
  #expect(missing.error == nil)

  var config = HotkeyConfiguration.defaults
  config.isEnabled = true
  let custom = try #require(HotkeyShortcut(keyCode: 0, modifiers: [.shift, .command]))
  config.setShortcut(custom, for: .quiet)
  config.setShortcut(nil, for: .cycle)
  try store.save(config)
  let loaded = store.load()
  #expect(loaded.configuration == config)
  #expect(loaded.error == nil)

  try Data("not json".utf8).write(to: url)
  let corrupt = store.load()
  #expect(corrupt.configuration == .defaults)
  #expect(corrupt.error != nil)

  try Data(#"{"schemaVersion":99,"isEnabled":true,"bindings":{}}"#.utf8).write(to: url)
  let versionMismatch = store.load()
  #expect(versionMismatch.configuration == .defaults)
  #expect(versionMismatch.error != nil)

  try Data(#"{"schemaVersion":1,"isEnabled":true,"bindings":{"quiet":{"keyCode":0,"modifiers":512}}}"#.utf8)
    .write(to: url)
  let invalidShortcut = store.load()
  #expect(invalidShortcut.configuration == .defaults)
  #expect(invalidShortcut.error != nil)
}

// MARK: - Manager lifecycle

@MainActor
@Test func hotkeyManagerRegistersReappliesReportsConflictsAndCleansUp() async throws {
  let registrar = FakeHotkeyRegistrar()
  let manager = HotkeyManager(registrar: registrar)
  let defaults = HotkeyConfiguration.defaults

  let disabledReport = manager.apply(defaults)
  #expect(registrar.registerCalls.isEmpty)
  #expect(disabledReport.statuses[.quiet] == .disabled)
  #expect(!disabledReport.hasFailures)

  var enabled = defaults
  enabled.isEnabled = true
  registrar.setFailure(.conflict, for: .aware)
  let conflictReport = manager.apply(enabled)
  #expect(registrar.registerCalls.count == 4)
  #expect(conflictReport.statuses[.quiet] == .registered)
  #expect(conflictReport.statuses[.aware] == .failed(L10n.hotkeysRegistrationConflict))
  #expect(conflictReport.statuses[.immersion] == .registered)
  #expect(conflictReport.statuses[.cycle] == .registered)
  #expect(conflictReport.failures.keys.sorted { $0.rawValue < $1.rawValue } == [.aware])
  #expect(registrar.registered.keys.contains(.aware) == false)
  #expect(manager.hasRegisteredHotkeys)

  // Re-apply unregisters first, then registers the fixed configuration.
  registrar.setFailure(nil, for: .aware)
  let beforeReapply = registrar.unregisterAllCalls
  let recovered = manager.apply(enabled)
  #expect(registrar.unregisterAllCalls == beforeReapply + 1)
  #expect(recovered.failures.isEmpty)
  #expect(registrar.registered.count == HotkeyAction.allCases.count)

  // Duplicate config marks both conflicting actions failed and does not register them.
  var duplicate = enabled
  duplicate.setShortcut(HotkeyAction.quiet.defaultShortcut, for: .cycle)
  let beforeDuplicate = registrar.registerCalls.count
  let duplicateReport = manager.apply(duplicate)
  #expect(registrar.registerCalls.count == beforeDuplicate + 2)  // aware, immersion only
  if case .failed(let message)? = duplicateReport.statuses[.quiet] {
    #expect(message.contains(HotkeyAction.quiet.defaultShortcut.displayString))
  } else {
    Issue.record("Expected quiet duplicate failure")
  }
  if case .failed? = duplicateReport.statuses[.cycle] {
  } else {
    Issue.record("Expected cycle duplicate failure")
  }
  #expect(duplicateReport.statuses[.aware] == .registered)
  #expect(duplicateReport.statuses[.immersion] == .registered)

  // Disable unregisters all.
  var disabled = enabled
  disabled.isEnabled = false
  let beforeDisable = registrar.unregisterAllCalls
  let disabledAgain = manager.apply(disabled)
  #expect(registrar.unregisterAllCalls == beforeDisable + 1)
  #expect(registrar.registered.isEmpty)
  #expect(disabledAgain.statuses[.quiet] == .disabled)

  // Trigger forwards asynchronously to the main-actor callback.
  var received: [HotkeyAction] = []
  manager.onTrigger = { received.append($0) }
  manager.apply(enabled)
  registrar.trigger(.quiet)
  try await waitUntil("manager forwards trigger") { received == [.quiet] }

  let beforeQuit = registrar.unregisterAllCalls
  manager.unregisterAll()
  #expect(registrar.unregisterAllCalls == beforeQuit + 1)
  #expect(registrar.registered.isEmpty)
  manager.unregisterAll()  // idempotent when nothing is registered
  #expect(registrar.unregisterAllCalls == beforeQuit + 1)
}

// MARK: - Presentation & strings

@Test func hotkeysPresentationCoversStatesErrorsAndIdentifiers() throws {
  let config = HotkeyConfiguration.defaults
  let presentation = HotkeysPresentation.make(
    configuration: config,
    statuses: [
      .quiet: .disabled,
      .aware: .disabled,
      .immersion: .disabled,
      .cycle: .disabled,
    ],
    recordingAction: .aware,
    storeError: "saved file corrupt",
    actionError: "conflict"
  )
  #expect(presentation.title == L10n.hotkeysTitle)
  #expect(presentation.accessibilityIdentifier == "hotkeys.panel")
  #expect(presentation.toggleIdentifier == "hotkeys.enabledToggle")
  #expect(presentation.rows.map(\.action) == HotkeyAction.allCases)
  #expect(presentation.rows.map(\.recordIdentifier) == [
    "hotkeys.record.quiet", "hotkeys.record.aware", "hotkeys.record.immersion", "hotkeys.record.cycle",
  ])
  #expect(presentation.rows.map(\.clearIdentifier) == [
    "hotkeys.clear.quiet", "hotkeys.clear.aware", "hotkeys.clear.immersion", "hotkeys.clear.cycle",
  ])
  #expect(presentation.rows[0].shortcutText == "⌥⌘1")
  #expect(presentation.rows[0].statusText == L10n.hotkeysStatusDisabled)
  #expect(presentation.rows[1].isRecording)
  #expect(presentation.rows[1].recordTitle == L10n.hotkeysRecording)
  #expect(presentation.recordingPrompt == L10n.hotkeysRecordingPrompt)
  #expect(presentation.recordingPromptIdentifier == "hotkeys.recordingPrompt")
  #expect(presentation.storeErrorText == "saved file corrupt")
  #expect(presentation.actionErrorText == "conflict")
  #expect(presentation.summaryText == L10n.hotkeysSummaryDisabled)
  #expect(!presentation.summaryIsError)

  var enabled = config
  enabled.isEnabled = true
  let active = HotkeysPresentation.make(
    configuration: enabled,
    statuses: [
      .quiet: .registered,
      .aware: .registered,
      .immersion: .registered,
      .cycle: .registered,
    ],
    recordingAction: nil,
    storeError: nil,
    actionError: nil
  )
  #expect(active.summaryText == L10n.hotkeysSummaryActive)
  #expect(!active.summaryIsError)
  #expect(active.rows.allSatisfy { $0.statusText == L10n.hotkeysStatusRegistered })
  #expect(active.recordingPrompt == nil)

  var partialConfig = enabled
  partialConfig.setShortcut(nil, for: .cycle)
  let partial = HotkeysPresentation.make(
    configuration: partialConfig,
    statuses: [
      .quiet: .registered,
      .aware: .failed("Shortcut in use"),
      .immersion: .registered,
      .cycle: .notConfigured,
    ],
    recordingAction: nil,
    storeError: nil,
    actionError: nil
  )
  #expect(partial.summaryText == L10n.hotkeysSummaryPartial(1))
  #expect(partial.summaryIsError)
  #expect(partial.rows[1].statusText == "Shortcut in use")
  #expect(partial.rows[1].statusIsError)
  #expect(partial.rows[3].statusText == L10n.hotkeysStatusNotSet)
  #expect(partial.rows[3].shortcutText == L10n.hotkeysNotSet)

  // Localized strings resolve for all new hotkey/automation copy.
  #expect(L10n.hotkeysTitle != "hotkeys.title")
  #expect(L10n.footerHotkeysButton == "Hotkeys")
  #expect(L10n.automationNotReady != "automation.notReady")
}

// MARK: - AppModel integration

@MainActor
private func hotkeysReadySnapshot() -> SessionSnapshot {
  let info = DeviceInfo(
    productID: 0x4066,
    variant: 0,
    firmware: "1.0.0+test",
    diagnostics: LinkDiagnostics(advertisedName: "Test Headphones")
  )
  let capabilities = DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: info.firmware)
  return SessionSnapshot(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    lastError: nil,
    connectionGeneration: 1
  )
}

@MainActor
private func waitForHotkeyMode(_ model: AppModel, _ expected: ListeningMode) async throws {
  try await waitUntil("hotkey mode \(expected)", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset?.listeningMode == expected
      && !model.listeningModeStatus.isSwitching
      && !model.isRefreshingMode
  }
}

@MainActor
@Test func appModelHotkeyTogglePersistenceAndConflictValidation() async throws {
  let fake = FakeSession()
  let store = InMemoryHotkeyConfigurationStore()
  let registrar = FakeHotkeyRegistrar()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    hotkeyStore: store,
    hotkeyRegistrar: registrar
  )
  #expect(model.hotkeyConfiguration.isEnabled == false)
  #expect(registrar.registerCalls.isEmpty)
  #expect(model.hotkeyRegistrationStatuses[.quiet] == .disabled)
  #expect(model.hotkeysPresentation.rows.count == 4)

  model.setHotkeysEnabled(true)
  #expect(model.hotkeyConfiguration.isEnabled)
  #expect(registrar.registerCalls.count == 4)
  #expect(model.hotkeyRegistrationStatuses[.quiet] == .registered)
  #expect(store.load().configuration.isEnabled)
  #expect(model.hotkeyStoreError == nil)

  // Duplicate shortcut is rejected with a visible error and not persisted.
  model.beginHotkeyRecording(.aware)
  #expect(model.recordingHotkeyAction == .aware)
  model.captureHotkey(keyCode: 18, modifiers: [.option, .command])
  #expect(model.hotkeyActionError?.contains("⌥⌘1") == true)
  #expect(model.recordingHotkeyAction == nil)
  #expect(model.hotkeyConfiguration.shortcut(for: .aware) == HotkeyAction.aware.defaultShortcut)
  #expect(store.load().configuration.shortcut(for: .aware) == HotkeyAction.aware.defaultShortcut)

  // Invalid shortcut combinations surface typed validation errors.
  model.beginHotkeyRecording(.aware)
  model.captureHotkey(keyCode: 0, modifiers: [.shift])
  #expect(model.hotkeyActionError == L10n.hotkeysErrorShiftOnly)
  model.beginHotkeyRecording(.aware)
  model.captureHotkey(keyCode: 500, modifiers: [.command])
  #expect(model.hotkeyActionError == L10n.hotkeysErrorInvalidKey)
  #expect(model.hotkeyActionError != nil)

  // Valid recapture re-registers via the manager and persists.
  let newShortcut = try #require(HotkeyShortcut(keyCode: 0, modifiers: [.shift, .command]))
  let registrationsBefore = registrar.unregisterAllCalls
  model.beginHotkeyRecording(.aware)
  model.captureHotkey(keyCode: 0, modifiers: [.shift, .command])
  #expect(model.hotkeyActionError == nil)
  #expect(model.hotkeyConfiguration.shortcut(for: .aware) == newShortcut)
  #expect(store.load().configuration.shortcut(for: .aware) == newShortcut)
  #expect(registrar.registered[.aware] == newShortcut)
  #expect(registrar.unregisterAllCalls == registrationsBefore + 1)

  // Clear removes a binding and persists; reset restores defaults.
  model.clearHotkey(.aware)
  #expect(model.hotkeyConfiguration.shortcut(for: .aware) == nil)
  #expect(model.hotkeyRegistrationStatuses[.aware] == .notConfigured)
  #expect(store.load().configuration.shortcut(for: .aware) == nil)
  model.resetHotkeyDefaults()
  #expect(model.hotkeyConfiguration.shortcut(for: .aware) == HotkeyAction.aware.defaultShortcut)
  #expect(model.hotkeyConfiguration.isEnabled)

  model.dismissHotkeys()
  model.showHotkeys()
  #expect(model.showingHotkeys)
  model.setHotkeysPresented(false)
  #expect(!model.showingHotkeys)

  model.setHotkeysEnabled(false)
  #expect(registrar.registered.isEmpty)
  #expect(model.hotkeyRegistrationStatuses[.quiet] == .disabled)
  #expect(!store.load().configuration.isEnabled)

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func appModelLoadsEnabledHotkeysOnLaunchAndCleansUpOnQuit() async throws {
  let fake = FakeSession()
  var enabled = HotkeyConfiguration.defaults
  enabled.isEnabled = true
  let store = InMemoryHotkeyConfigurationStore(initial: enabled)
  let registrar = FakeHotkeyRegistrar()
  let terminator = TerminatorRecorder()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: { terminator.terminate() },
    hotkeyStore: store,
    hotkeyRegistrar: registrar
  )
  #expect(registrar.registerCalls.count == 4)
  #expect(registrar.registered.count == 4)
  #expect(model.hotkeyRegistrationStatuses.values.allSatisfy { $0 == .registered })

  await model.quit()
  #expect(terminator.count == 1)
  #expect(registrar.registered.isEmpty)
  #expect(registrar.unregisterAllCalls >= 1)
  await fake.finish()
}

@MainActor
@Test func appModelHotkeyTriggerUsesConfirmedModeSwitchAndCycle() async throws {
  let fake = FakeSession(initialSnapshot: hotkeysReadySnapshot())
  let store = InMemoryHotkeyConfigurationStore()
  let registrar = FakeHotkeyRegistrar()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    hotkeyStore: store,
    hotkeyRegistrar: registrar,
    automationReadyTimeout: .milliseconds(50)
  )
  try await waitUntil("initial mode ready", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset == .quiet
      && !model.listeningModeStatus.isStale
      && !model.isRefreshingMode
  }
  model.setHotkeysEnabled(true)
  registrar.trigger(.aware)
  try await waitForHotkeyMode(model, .aware)
  #expect(await fake.selectedModeIndices() == [1])

  registrar.trigger(.cycle)
  try await waitForHotkeyMode(model, .immersion)
  #expect(await fake.selectedModeIndices() == [1, 2])

  // Mismatched switch result never confirms or reports success; hotkey stays honest.
  await fake.enqueueModeSwitchOutcome(.failure(.timeout))
  await model.handleHotkeyAction(.quiet)
  #expect(model.listeningModeStatus.switchFailure?.failure == .timeout)
  #expect(model.listeningModeStatus.mode == .immersion)

  await model.shutdown()
  #expect(registrar.registered.isEmpty)
  await fake.finish()
}

@MainActor
@Test func appModelCorruptHotkeyStoreRecoversDefaultsWithError() async throws {
  let tempDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-hotkeys-model-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: tempDirectory) }
  try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
  let url = tempDirectory.appendingPathComponent("hotkeys.json")
  try Data("corrupt".utf8).write(to: url)
  let fake = FakeSession()
  let registrar = FakeHotkeyRegistrar()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    hotkeyStore: FileHotkeyConfigurationStore(fileURL: url),
    hotkeyRegistrar: registrar
  )
  #expect(model.hotkeyConfiguration == .defaults)
  #expect(!model.hotkeyConfiguration.isEnabled)
  #expect(model.hotkeyStoreError != nil)
  #expect(model.hotkeysPresentation.storeErrorText != nil)
  #expect(registrar.registerCalls.isEmpty)
  await model.shutdown()
  await fake.finish()
}
