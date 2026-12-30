import BmapCore
import BmapLink
import BmapSession
import Foundation
import QuietControlAutomation
import Testing
import VirtualHeadphone

@testable import QuietControl

@MainActor
final class FakeAutomationBackend: AutomationBackend {
  var automationConnection: AutomationConnectionStatus = .ready
  var automationDeviceName: String? = "Test Headphones"
  var activateCalls = 0
  var activateResultConnection: AutomationConnectionStatus = .ready

  func automationActivateSession() async {
    activateCalls += 1
    automationConnection = activateResultConnection
  }

  var automationConfirmedMode: ListeningMode? = .quiet
  var automationModeIsFresh = true
  var automationModeSwitchFailure: String?
  var refreshModeCalls = 0
  var refreshModeHandler: (() -> Void)?

  func automationRefreshMode() async {
    refreshModeCalls += 1
    refreshModeHandler?()
  }

  var switchModeCalls: [ListeningModePreset] = []
  var switchHandler: ((ListeningModePreset) -> Void)?

  func automationSwitchMode(_ preset: ListeningModePreset) async {
    switchModeCalls.append(preset)
    if let switchHandler {
      switchHandler(preset)
    } else {
      automationConfirmedMode = preset.listeningMode
      automationModeIsFresh = true
    }
  }

  var automationImmersiveAvailability: AutomationImmersiveAvailability = .available(active: .still)
  var automationImmersiveSetFailure: String?
  var setImmersiveCalls: [ImmersiveSpatialTarget] = []
  var immersiveSetHandler: ((ImmersiveSpatialTarget) -> Void)?

  func automationSetImmersive(_ target: ImmersiveSpatialTarget) async {
    setImmersiveCalls.append(target)
    if let immersiveSetHandler {
      immersiveSetHandler(target)
    } else {
      automationImmersiveAvailability = .available(active: target)
    }
  }

  var automationCustomEQPresets: [CustomEQPreset] = []
  var automationEQStatus: EQStatus = EQStatus(
    profile: makeEQProfile(),
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
    isStale: false,
    failure: nil
  )
  var automationEQSetFailure: String?
  var applyEQPresetCalls: [EQPreset] = []
  var eqApplyHandler: ((EQPreset) -> Void)?

  func automationApplyEQPreset(_ preset: EQPreset) async {
    applyEQPresetCalls.append(preset)
    if let eqApplyHandler {
      eqApplyHandler(preset)
    } else {
      let profile = makeEQProfile(levels: preset.values.map { Int8($0) })
      automationEQStatus = EQStatus(
        profile: profile,
        lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
        isStale: false,
        failure: nil
      )
    }
  }

  var automationBatterySnapshot = AutomationBatterySnapshot(
    deviceName: "Test Headphones",
    isConnected: true,
    percentage: 80,
    unavailableReason: nil
  )
  var refreshBatteryCalls = 0

  func automationRefreshBattery() async {
    refreshBatteryCalls += 1
  }

  var automationRules: [ContextRule] = []
  var automationRuleStoreError: String?
  var setRuleEnabledCalls: [(UUID, Bool)] = []
  var setRuleEnabledResult = true

  func automationSetRuleEnabled(id: UUID, enabled: Bool) -> Bool {
    setRuleEnabledCalls.append((id, enabled))
    if setRuleEnabledResult, let index = automationRules.firstIndex(where: { $0.id == id }) {
      automationRules[index].enabled = enabled
    }
    return setRuleEnabledResult
  }

  var runRuleCalls: [UUID] = []
  var runRuleOutcome: AutomationRuleRunOutcome = .applied

  func automationRunRule(id: UUID) async -> AutomationRuleRunOutcome {
    runRuleCalls.append(id)
    return runRuleOutcome
  }

  var showPanelCalls = 0

  func automationShowPanel() async {
    showPanelCalls += 1
  }
}

@MainActor
private func controllerError<T: Sendable>(
  _ body: @MainActor () async throws -> T
) async -> AutomationActionError? {
  do {
    _ = try await body()
    Issue.record("Expected AutomationActionError")
    return nil
  } catch let error as AutomationActionError {
    return error
  } catch {
    Issue.record("Unexpected error \(error)")
    return nil
  }
}

private func makeRule(
  id: UUID = UUID(),
  name: String,
  enabled: Bool = true,
  priority: Int = 1,
  actions: RuleActions = RuleActions(listeningMode: .aware)
) -> ContextRule {
  ContextRule(
    id: id,
    name: name,
    enabled: enabled,
    priority: priority,
    triggers: [.headphonesConnected],
    actions: actions,
    restoreOnEnd: false
  )
}

// MARK: - Mode mapping / confirmed switching

@Test func intentParameterEnumsMapToAutomationValues() {
  #expect(IntentListeningMode.allCases.map(\.automationMode) == [.quiet, .aware, .immersion])
  #expect(IntentImmersiveSetting.allCases.map(\.target) == [.still, .motion])
  #expect(IntentListeningMode.quiet.automationMode == .quiet)
  #expect(IntentListeningMode.aware.automationMode == .aware)
  #expect(IntentListeningMode.immersion.automationMode == .immersion)
  #expect(AutomationModeText.displayName(for: ListeningMode.liveModified) == L10n.automationModeModified)
}

@MainActor
@Test func setListeningModeUsesConfirmedSwitchAndReportsOnlyConfirmedSuccess() async throws {
  let backend = FakeAutomationBackend()
  let controller = AutomationController(backend: backend)
  let result = try await controller.setListeningMode(.aware)
  #expect(backend.switchModeCalls == [.aware])
  #expect(result.confirmedMode == .aware)
  #expect(result.message == L10n.automationModeSwitched(L10n.listeningModeAwareTitle))

  // Mismatched confirmed mode is never reported as success.
  backend.automationConfirmedMode = .quiet
  backend.automationModeIsFresh = true
  backend.switchHandler = { _ in
    backend.automationConfirmedMode = .quiet
    backend.automationModeIsFresh = true
  }
  let mismatch = await controllerError { try await controller.setListeningMode(.immersion) }
  #expect(
    mismatch
      == .modeUnconfirmed(
        expected: .immersion,
        actual: L10n.listeningModeQuietTitle))
  #expect(backend.switchModeCalls == [.aware, .immersion])

  // Stale mode is not accepted as confirmed.
  backend.switchHandler = { _ in
    backend.automationConfirmedMode = .quiet
    backend.automationModeIsFresh = false
  }
  let stale = await controllerError { try await controller.setListeningMode(.quiet) }
  #expect(stale == .modeUnconfirmed(expected: .quiet, actual: L10n.listeningModeQuietTitle))

  // Reported switch failure is surfaced with its detail.
  backend.switchHandler = { _ in
    backend.automationModeIsFresh = false
    backend.automationModeSwitchFailure = "request timed out"
  }
  let failed = await controllerError { try await controller.setListeningMode(.aware) }
  #expect(failed == .modeSwitchFailed("request timed out"))
}

@MainActor
@Test func automationActivatesSessionWhenNotReadyAndTimesOutHonestly() async throws {
  let backend = FakeAutomationBackend()
  backend.automationConnection = .notConnected
  backend.activateResultConnection = .ready
  let controller = AutomationController(backend: backend)
  let result = try await controller.setListeningMode(.quiet)
  #expect(backend.activateCalls == 1)
  #expect(result.confirmedMode == .quiet)

  let timeoutBackend = FakeAutomationBackend()
  timeoutBackend.automationConnection = .notConnected
  timeoutBackend.activateResultConnection = .notConnected
  let timeoutController = AutomationController(
    backend: timeoutBackend, readyTimeout: .milliseconds(25))
  let error = await controllerError { try await timeoutController.setListeningMode(.quiet) }
  #expect(error == .notReady)
  #expect(timeoutBackend.activateCalls == 1)
  #expect(timeoutBackend.switchModeCalls.isEmpty)

  let quittingBackend = FakeAutomationBackend()
  quittingBackend.automationConnection = .quitting
  let quittingController = AutomationController(backend: quittingBackend)
  let quittingError = await controllerError {
    try await quittingController.setListeningMode(.quiet)
  }
  #expect(quittingError == .appQuitting)
  #expect(quittingBackend.switchModeCalls.isEmpty)
}

// MARK: - Cycle

@Test func listeningModeCycleCoversEveryConfirmedAndNonPresetMode() {
  #expect(ListeningModeCycle.nextPreset(from: .quiet) == .aware)
  #expect(ListeningModeCycle.nextPreset(from: .aware) == .immersion)
  #expect(ListeningModeCycle.nextPreset(from: .immersion) == .quiet)
  #expect(ListeningModeCycle.nextPreset(from: .cinema) == nil)
  #expect(ListeningModeCycle.nextPreset(from: .custom(4)) == nil)
  #expect(ListeningModeCycle.nextPreset(from: .liveModified) == nil)
  #expect(ListeningModeCycle.nextPreset(from: .unknown(200)) == nil)
  #expect(ListeningMode(rawValue: 0xFF) == .liveModified)
}

@MainActor
@Test func cycleListeningModeAdvancesFromEachConfirmedPreset() async throws {
  let backend = FakeAutomationBackend()
  let controller = AutomationController(backend: backend)
  let cases: [(ListeningMode, ListeningModePreset, ListeningMode)] = [
    (.quiet, .aware, .aware),
    (.aware, .immersion, .immersion),
    (.immersion, .quiet, .quiet),
  ]
  for (start, expectedTarget, expectedMode) in cases {
    backend.automationConfirmedMode = start
    backend.automationModeIsFresh = true
    backend.switchModeCalls.removeAll()
    let result = try await controller.cycleListeningMode()
    #expect(backend.switchModeCalls == [expectedTarget])
    #expect(result.confirmedMode == ListeningModeCycle.automationMode(for: expectedTarget))
    #expect(backend.automationConfirmedMode == expectedMode)
  }
}

@MainActor
@Test func cycleRefusesUnknownModifiedCinemaAndCustomModes() async throws {
  let backend = FakeAutomationBackend()
  let controller = AutomationController(backend: backend)
  for (mode, label) in [
    (ListeningMode.liveModified, L10n.automationModeModified),
    (.cinema, L10n.automationModeCinema),
    (.custom(4), L10n.automationModeCustom(4)),
    (.unknown(200), L10n.automationModeUnknown(200)),
  ] {
    backend.automationConfirmedMode = mode
    backend.automationModeIsFresh = true
    backend.switchModeCalls.removeAll()
    let error = await controllerError { try await controller.cycleListeningMode() }
    #expect(error == .currentModeNotCyclable(label))
    #expect(backend.switchModeCalls.isEmpty)
  }
}

@MainActor
@Test func cycleRefreshesStaleModeAndReportsUnknownWhenNoConfirmedMode() async throws {
  let backend = FakeAutomationBackend()
  let controller = AutomationController(backend: backend)
  backend.automationConfirmedMode = .quiet
  backend.automationModeIsFresh = false
  backend.refreshModeHandler = {
    backend.automationModeIsFresh = true
    backend.automationConfirmedMode = .quiet
  }
  let result = try await controller.cycleListeningMode()
  #expect(backend.refreshModeCalls == 1)
  #expect(result.confirmedMode == .aware)

  let unknownBackend = FakeAutomationBackend()
  unknownBackend.automationConfirmedMode = nil
  unknownBackend.automationModeIsFresh = false
  unknownBackend.refreshModeHandler = {
    unknownBackend.automationConfirmedMode = nil
    unknownBackend.automationModeIsFresh = false
  }
  let unknownController = AutomationController(backend: unknownBackend)
  let error = await controllerError { try await unknownController.cycleListeningMode() }
  #expect(error == .currentModeUnknown)
  #expect(unknownBackend.switchModeCalls.isEmpty)
}

// MARK: - Immersive

@MainActor
@Test func immersiveRequiresSupportWritesAndConfirmedImmersion() async throws {
  let backend = FakeAutomationBackend()
  let controller = AutomationController(backend: backend)
  let success = try await controller.setImmersive(.motion)
  #expect(backend.setImmersiveCalls == [.motion])
  #expect(success.message == L10n.automationImmersiveSet(L10n.immersiveMotion))

  for (availability, expected) in [
    (AutomationImmersiveAvailability.unsupportedPath, AutomationActionError.immersiveUnsupported),
    (.writesDisabled, .immersiveWritesDisabled),
    (.notInImmersion, .immersiveNotInImmersion),
  ] {
    backend.automationImmersiveAvailability = availability
    backend.setImmersiveCalls.removeAll()
    let error = await controllerError { try await controller.setImmersive(.still) }
    #expect(error == expected)
    #expect(backend.setImmersiveCalls.isEmpty)
  }

  backend.automationImmersiveAvailability = .available(active: .still)
  backend.automationImmersiveSetFailure = "read-back mismatch"
  backend.immersiveSetHandler = { _ in
    backend.automationImmersiveAvailability = .available(active: .still)
  }
  let failed = await controllerError { try await controller.setImmersive(.motion) }
  #expect(failed == .immersiveFailed("read-back mismatch"))
}

// MARK: - EQ preset

@Test func eqPresetResolverValidatesBuiltInCustomAndUnknownNames() throws {
  let custom = try CustomEQPreset(name: "Voice Boost", values: [0, 2, 1])
  let customPresets = [custom]
  let builtInCases: [(String, BuiltInEQPreset)] = [
    ("flat", .flat),
    ("Flat", .flat),
    ("Bass+", .bassPlus),
    ("bassplus", .bassPlus),
    ("Vocal", .vocal),
    ("podcast", .podcast),
    ("BRIGHT", .bright),
  ]
  for (name, expected) in builtInCases {
    #expect(
      AutomationEQPresetResolver.resolve(name: name, customPresets: customPresets)
        == .success(.builtIn(expected)), "resolving \(name)")
  }
  #expect(
    AutomationEQPresetResolver.resolve(name: "  voice   boost ", customPresets: customPresets)
      == .success(.custom(custom)))
  #expect(
    AutomationEQPresetResolver.resolve(
      name: custom.id.uuidString, customPresets: customPresets)
      == .success(.custom(custom)))
  #expect(
    AutomationEQPresetResolver.resolve(name: "  ", customPresets: customPresets)
      == .failure(.emptyName))
  let missing = AutomationEQPresetResolver.resolve(name: "Missing", customPresets: customPresets)
  guard case .failure(.notFound(let name, let available)) = missing else {
    Issue.record("Expected notFound, got \(missing)")
    return
  }
  #expect(name == "Missing")
  #expect(available.contains(L10n.eqPresetFlat))
  #expect(available.contains("Voice Boost"))
}

@MainActor
@Test func setEQPresetUsesValidatedApplyAndReportsUnconfirmed() async throws {
  let backend = FakeAutomationBackend()
  let custom = try CustomEQPreset(name: "Voice", values: [0, 2, 1])
  backend.automationCustomEQPresets = [custom]
  let controller = AutomationController(backend: backend)

  let builtIn = try await controller.setEQPreset(named: "Bass+")
  #expect(backend.applyEQPresetCalls == [.builtIn(.bassPlus)])
  #expect(builtIn.message == L10n.automationEQPresetSet(BuiltInEQPreset.bassPlus.displayName))

  let customResult = try await controller.setEQPreset(named: "voice")
  #expect(backend.applyEQPresetCalls.last == .custom(custom))
  #expect(customResult.message == L10n.automationEQPresetSet(custom.name))

  let empty = await controllerError { try await controller.setEQPreset(named: " ") }
  #expect(empty == .eqNameEmpty)
  let missing = await controllerError { try await controller.setEQPreset(named: "Nope") }
  guard case .eqPresetNotFound(let name, let available) = missing else {
    Issue.record("Expected eqPresetNotFound, got \(String(describing: missing))")
    return
  }
  #expect(name == "Nope")
  #expect(available.contains(custom.name))

  backend.automationEQStatus = EQStatus.unsupported()
  let unsupported = await controllerError { try await controller.setEQPreset(named: "flat") }
  #expect(unsupported == .eqUnsupported)

  backend.automationEQStatus = EQStatus(
    profile: nil, lastUpdated: nil, isStale: true, failure: nil)
  let notReady = await controllerError { try await controller.setEQPreset(named: "flat") }
  #expect(notReady == .eqNotReady(L10n.automationEQNotReadyValue))

  backend.automationEQStatus = EQStatus(
    profile: makeEQProfile(),
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
    isStale: false,
    failure: nil
  )
  backend.eqApplyHandler = { _ in
    // No confirmed change: controller must not claim success.
  }
  let unconfirmed = await controllerError { try await controller.setEQPreset(named: "Bass+") }
  #expect(unconfirmed == .eqUnconfirmed(BuiltInEQPreset.bassPlus.displayName))

  backend.eqApplyHandler = { _ in
    backend.automationEQStatus = EQStatus(
      profile: makeEQProfile(),
      lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
      isStale: false,
      failure: nil,
      setFailure: EQSetFailure(operation: .preset(.builtIn(.bassPlus)), failure: .timeout)
    )
  }
  let failed = await controllerError { try await controller.setEQPreset(named: "Bass+") }
  #expect(failed == .eqFailed(EQFailure.timeout.description))
}

// MARK: - Battery / current mode

@MainActor
@Test func batteryReportsKnownUnknownAndUnavailableHonestly() async throws {
  let backend = FakeAutomationBackend()
  let controller = AutomationController(backend: backend)
  let known = try await controller.battery()
  #expect(known.isKnown)
  #expect(known.percentage == 80)
  #expect(known.deviceName == "Test Headphones")
  #expect(known.message == "Test Headphones battery is 80%")
  #expect(backend.refreshBatteryCalls == 1)

  backend.automationBatterySnapshot = AutomationBatterySnapshot(
    deviceName: "Test Headphones", isConnected: true, percentage: nil, unavailableReason: nil)
  let unknown = try await controller.battery()
  #expect(!unknown.isKnown)
  #expect(unknown.percentage == nil)
  #expect(unknown.message == "Test Headphones battery level is unknown.")

  backend.automationBatterySnapshot = AutomationBatterySnapshot(
    deviceName: "Test Headphones",
    isConnected: true,
    percentage: nil,
    unavailableReason: "request timed out")
  let unavailable = try await controller.battery()
  #expect(!unavailable.isKnown)
  #expect(unavailable.message == L10n.automationBatteryUnavailable("request timed out"))

  backend.automationBatterySnapshot = AutomationBatterySnapshot(
    deviceName: nil, isConnected: false, percentage: nil, unavailableReason: nil)
  let disconnected = await controllerError { try await controller.battery() }
  #expect(disconnected == .batteryDeviceUnknown)
  #expect(AutomationBatteryFormatter.message(deviceName: "X", percentage: 0) == "X battery is 0%")
  #expect(AutomationBatteryFormatter.message(deviceName: "X", percentage: 100) == "X battery is 100%")
}

@MainActor
@Test func currentModeReportsConfirmedAndUnknownValuesHonestly() async throws {
  let backend = FakeAutomationBackend()
  let controller = AutomationController(backend: backend)
  for (mode, expectedMode, label) in [
    (ListeningMode.quiet, AutomationMode.quiet, L10n.listeningModeQuietTitle),
    (.aware, .aware, L10n.listeningModeAwareTitle),
    (.immersion, .immersion, L10n.listeningModeImmersionTitle),
    (.cinema, nil, L10n.automationModeCinema),
    (.custom(4), nil, L10n.automationModeCustom(4)),
    (.liveModified, nil, L10n.automationModeModified),
    (.unknown(200), nil, L10n.automationModeUnknown(200)),
  ] {
    backend.automationConfirmedMode = mode
    backend.automationModeIsFresh = true
    let result = try await controller.currentMode()
    #expect(result.isConfirmed)
    #expect(result.mode == expectedMode)
    #expect(result.modeLabel == label)
    #expect(result.message == L10n.automationCurrentMode(label))
  }

  backend.automationConfirmedMode = nil
  backend.automationModeIsFresh = false
  backend.refreshModeCalls = 0
  backend.refreshModeHandler = {
    backend.automationConfirmedMode = nil
    backend.automationModeIsFresh = false
  }
  let unknown = try await controller.currentMode()
  #expect(!unknown.isConfirmed)
  #expect(unknown.mode == nil)
  #expect(unknown.message == L10n.automationCurrentModeUnknownResult)
  #expect(backend.refreshModeCalls == 1)

  backend.automationConnection = .notConnected
  backend.activateResultConnection = .quitting
  let quitting = await controllerError { try await controller.currentMode() }
  #expect(quitting == .appQuitting)
}

// MARK: - Rules

@Test func ruleResolverMatchesIDAndCaseInsensitiveNameAndRejectsAmbiguous() {
  let firstID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
  let first = makeRule(id: firstID, name: "Meeting  Mode")
  let second = makeRule(name: "Duplicate")
  let third = makeRule(name: "Duplicate")
  let rules = [first, second, third]
  #expect(
    AutomationRuleResolver.resolve(query: firstID.uuidString, in: rules)
      == .success(first))
  #expect(
    AutomationRuleResolver.resolve(query: "  meeting   MODE ", in: rules)
      == .success(first))
  #expect(
    AutomationRuleResolver.resolve(query: "missing", in: rules)
      == .failure(.ruleNotFound("missing")))
  #expect(AutomationRuleResolver.resolve(query: "  ", in: rules) == .failure(.ruleIdentifierEmpty))
  #expect(
    AutomationRuleResolver.resolve(query: "Duplicate", in: rules)
      == .failure(.ruleAmbiguous(name: "Duplicate", count: 2)))
}

@MainActor
@Test func ruleEnableDisableAndRunValidateAndUseBackend() async throws {
  let backend = FakeAutomationBackend()
  let rule = makeRule(name: "Meeting Mode", enabled: true)
  backend.automationRules = [rule]
  let controller = AutomationController(backend: backend)

  let disabled = try await controller.setRuleEnabled(query: "meeting mode", enabled: false)
  #expect(backend.setRuleEnabledCalls.count == 1)
  #expect(backend.setRuleEnabledCalls[0].0 == rule.id)
  #expect(backend.setRuleEnabledCalls[0].1 == false)
  #expect(disabled.message == L10n.automationRuleDisabled("Meeting Mode"))

  let enabled = try await controller.setRuleEnabled(query: rule.id.uuidString, enabled: true)
  #expect(enabled.message == L10n.automationRuleEnabled("Meeting Mode"))

  backend.setRuleEnabledResult = false
  backend.automationRuleStoreError = "disk full"
  let saveFailure = await controllerError {
    try await controller.setRuleEnabled(query: "Meeting Mode", enabled: true)
  }
  #expect(saveFailure == .ruleSaveFailed("disk full"))
  backend.setRuleEnabledResult = true
  backend.automationRuleStoreError = nil

  let missing = await controllerError {
    try await controller.setRuleEnabled(query: "Nope", enabled: true)
  }
  #expect(missing == .ruleNotFound("Nope"))
  let empty = await controllerError {
    try await controller.setRuleEnabled(query: "", enabled: true)
  }
  #expect(empty == .ruleIdentifierEmpty)

  backend.runRuleOutcome = .applied
  let run = try await controller.runRule(query: "Meeting Mode")
  #expect(run.message == L10n.automationRuleRunApplied("Meeting Mode"))
  #expect(backend.runRuleCalls == [rule.id])

  backend.runRuleOutcome = .skippedAlreadySatisfied
  let skipped = try await controller.runRule(query: "Meeting Mode")
  #expect(skipped.message == L10n.automationRuleRunSkipped("Meeting Mode"))

  backend.runRuleOutcome = .failed("request timed out")
  let failed = await controllerError { try await controller.runRule(query: "Meeting Mode") }
  #expect(failed == .ruleRunFailed("Meeting Mode", "request timed out"))

  let disabledRule = makeRule(name: "Disabled", enabled: false)
  backend.automationRules = [disabledRule]
  let disabledRun = await controllerError { try await controller.runRule(query: "Disabled") }
  #expect(disabledRun == .ruleRunDisabled("Disabled"))

  let invalidRule = makeRule(name: "Invalid", actions: RuleActions())
  backend.automationRules = [invalidRule]
  let invalid = await controllerError { try await controller.runRule(query: "Invalid") }
  guard case .ruleRunInvalid(let name, _) = invalid else {
    Issue.record("Expected ruleRunInvalid, got \(String(describing: invalid))")
    return
  }
  #expect(name == "Invalid")
  // invalid/disabled rules never reach the backend; the three valid runs did.
  #expect(backend.runRuleCalls == [rule.id, rule.id, rule.id])

  let shown = await controller.showPanel()
  #expect(shown == L10n.automationPanelShown)
  #expect(backend.showPanelCalls == 1)
}

// MARK: - AppModel / FakeSession integration

private func automationReadySnapshot(
  productID: UInt16 = 0x4066,
  name: String = "Test Headphones",
  generation: UInt64 = 1
) -> SessionSnapshot {
  let info = DeviceInfo(
    productID: productID,
    variant: 0,
    firmware: "1.0.0+test",
    diagnostics: LinkDiagnostics(advertisedName: name)
  )
  let capabilities = DeviceCapabilityResolver.resolve(productID: productID, firmware: info.firmware)
  return SessionSnapshot(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    lastError: nil,
    connectionGeneration: generation
  )
}

@MainActor
private func waitForAutomationReady(
  _ model: AppModel,
  expectedMode: ListeningMode = .quiet
) async throws {
  try await waitUntil("automation model ready", timeout: .seconds(30)) {
    if case .ready = model.state {
      return model.listeningModeStatus.mode == expectedMode
        && !model.listeningModeStatus.isStale
        && model.listeningModeStatus.failure == nil
        && !model.isRefreshingMode
        && !model.isRefreshingBattery
    }
    return false
  }
}

@MainActor
@Test func appModelBackendUsesValidatedConfirmedSessionFlows() async throws {
  let fake = FakeSession(initialSnapshot: automationReadySnapshot())
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    automationReadyTimeout: .milliseconds(50)
  )
  try await waitForAutomationReady(model)
  let controller = model.makeAutomationController()

  let setResult = try await controller.setListeningMode(.aware)
  #expect(setResult.confirmedMode == .aware)
  #expect(await fake.selectedModeIndices() == [1])
  #expect(await fake.selectedModeAnnouncements() == [false])
  #expect(model.listeningModeStatus.freshPreset == .aware)

  let cycleResult = try await controller.cycleListeningMode()
  #expect(cycleResult.confirmedMode == .immersion)
  #expect(await fake.selectedModeIndices() == [1, 2])

  let battery = try await controller.battery()
  #expect(battery.isKnown)
  #expect(battery.deviceName == "Test Headphones")
  #expect(battery.percentage == 80)

  let mode = try await controller.currentMode()
  #expect(mode.mode == .immersion)
  #expect(mode.isConfirmed)

  // A rejected/mismatched mode switch never reports success.
  await fake.enqueueModeSwitchOutcome(
    .success(
      ModeSwitchResult(
        requestedIndex: 0,
        mode: .aware,
        connectionGeneration: 1,
        confirmedByFreshRead: false
      )))
  let error = await controllerError { try await controller.setListeningMode(.quiet) }
  #expect(error != nil)
  #expect(model.listeningModeStatus.freshPreset == .immersion)

  await model.shutdown()
  await fake.finish()
}
