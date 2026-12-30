import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing

@testable import QuietControl

@MainActor
private final class FakeRuleRunDelegate: RuleActionExecuting {
  var snapshot = RuleDeviceSnapshot(isReady: true, mode: .quiet)
  var applyModeCalls: [RuleListeningMode] = []
  var modeOutcome: RuleFieldOutcome = .applied

  func ruleDeviceSnapshot() -> RuleDeviceSnapshot { snapshot }

  func ruleApplyMode(_ mode: RuleListeningMode) async -> RuleFieldOutcome {
    applyModeCalls.append(mode)
    return modeOutcome
  }

  func ruleApplyImmersive(_ target: RuleImmersiveTarget) async -> RuleFieldOutcome { .applied }

  func ruleApplyEQ(_ target: RuleEQTarget) async -> RuleFieldOutcome { .applied }
}

private func manualRule(
  id: UUID = UUID(),
  name: String = "Manual Rule",
  enabled: Bool = true,
  actions: RuleActions = RuleActions(listeningMode: .aware)
) -> ContextRule {
  ContextRule(
    id: id,
    name: name,
    enabled: enabled,
    priority: 1,
    triggers: [.microphoneInUse],
    actions: actions,
    restoreOnEnd: false
  )
}

@MainActor
@Test func ruleEngineRunRuleNowAppliesDisabledMissingAndInvalidRulesHonestly() async throws {
  let delegate = FakeRuleRunDelegate()
  let engine = RuleEngine()
  engine.delegate = delegate
  let rule = manualRule()
  let disabledRule = manualRule(name: "Disabled", enabled: false)
  let invalidRule = manualRule(name: "Invalid", actions: RuleActions())
  engine.updateRules([rule, disabledRule, invalidRule])
  engine.start()
  try await Task.sleep(for: .milliseconds(20))

  let missing = await engine.runRuleNow(id: UUID())
  #expect(missing == .failed("Rule not found"))

  let disabled = await engine.runRuleNow(id: disabledRule.id)
  #expect(disabled == .failed("Rule is disabled"))

  let invalid = await engine.runRuleNow(id: invalidRule.id)
  #expect(invalid == .failed("Rule is invalid"))

  delegate.snapshot = RuleDeviceSnapshot(isReady: false)
  let notReady = await engine.runRuleNow(id: rule.id)
  #expect(notReady == .failed(RuleFailureReason.notReady.description))
  #expect(delegate.applyModeCalls.isEmpty)

  delegate.snapshot = RuleDeviceSnapshot(isReady: true, mode: .quiet)
  delegate.modeOutcome = .applied
  let applied = await engine.runRuleNow(id: rule.id)
  #expect(applied == .applied)
  #expect(delegate.applyModeCalls == [.aware])
  #expect(engine.activity.last?.outcome == .applied)

  delegate.modeOutcome = .skippedAlreadySatisfied
  let skipped = await engine.runRuleNow(id: rule.id)
  #expect(skipped == .skippedAlreadySatisfied)
  #expect(engine.activity.last?.outcome == .skipped)

  delegate.modeOutcome = .failed(.timeout)
  let failed = await engine.runRuleNow(id: rule.id)
  #expect(failed == .failed(RuleFailureReason.timeout.description))
  #expect(engine.activity.last?.outcome == .failed)

  engine.stop()
}

@MainActor
@Test func appModelAutomationRuleBackendResolvesAndAppliesByConfirmedFlow() async throws {
  let fake = FakeSession(initialSnapshot: widgetReadySnapshotForRules())
  let rule = manualRule(name: "Meeting Mode")
  let store = InMemoryRuleStore(initial: [rule])
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    batteryDebounce: .seconds(3600),
    ruleStore: store,
    automationReadyTimeout: .milliseconds(50)
  )
  try await waitUntil("rule model ready", timeout: .seconds(30)) {
    if case .ready = model.state {
      return model.listeningModeStatus.freshPreset == .quiet
        && !model.listeningModeStatus.isStale
        && !model.isRefreshingMode
        && !model.isRefreshingEQ
    }
    return false
  }
  try await Task.sleep(for: .milliseconds(20))
  let controller = model.makeAutomationController()

  let disable = try await controller.setRuleEnabled(query: "meeting mode", enabled: false)
  #expect(disable.message == L10n.automationRuleDisabled("Meeting Mode"))
  #expect(model.rules.first?.enabled == false)
  #expect(store.load().rules.first?.enabled == false)

  let enable = try await controller.setRuleEnabled(query: rule.id.uuidString, enabled: true)
  #expect(enable.message == L10n.automationRuleEnabled("Meeting Mode"))
  #expect(model.rules.first?.enabled == true)

  try await Task.sleep(for: .milliseconds(20))
  let run = try await controller.runRule(query: "Meeting Mode")
  #expect(run.message == L10n.automationRuleRunApplied("Meeting Mode"))
  #expect(await fake.selectedModeIndices() == [1])
  #expect(model.listeningModeStatus.freshPreset == .aware)

  // Unknown/ambiguous references never silently pick a rule.
  let missing = await controllerErrorForRuleRun {
    try await controller.runRule(query: "Missing Rule")
  }
  #expect(missing == .ruleNotFound("Missing Rule"))

  await model.shutdown()
  await fake.finish()
}

private func widgetReadySnapshotForRules() -> SessionSnapshot {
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
private func controllerErrorForRuleRun<T: Sendable>(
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
