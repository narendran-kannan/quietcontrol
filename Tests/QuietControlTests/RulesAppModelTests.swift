import BmapCore
import BmapLink
import BmapSession
import Foundation
import MacAudio
import Testing
import VirtualHeadphone

@testable import QuietControl

private func rule(
  name: String,
  priority: Int,
  enabled: Bool = true,
  triggers: [ContextTrigger] = [.microphoneInUse],
  actions: RuleActions = RuleActions(listeningMode: .aware),
  restoreOnEnd: Bool = true
) -> ContextRule {
  ContextRule(
    name: name,
    enabled: enabled,
    priority: priority,
    triggers: triggers,
    actions: actions,
    restoreOnEnd: restoreOnEnd
  )
}

@MainActor
@Test func appModelLoadsRulesNormalizedAndStartsOnlyNeededMonitors() async {
  let fake = FakeSession()
  let store = InMemoryRuleStore(initial: [
    rule(name: "Lower", priority: 9, enabled: false),
    rule(name: "Meeting", priority: 3),
  ])
  let mic = FakeMicrophoneActivityProvider()
  let front = FakeFrontmostAppMonitor()
  let model = makeRuleModel(
    fake: fake,
    ruleStore: store,
    microphoneProvider: mic,
    frontmostMonitor: front
  )
  #expect(model.rules.map(\.name) == ["Meeting", "Lower"])
  #expect(model.rules.map(\.priority) == [1, 2])
  #expect(model.ruleStoreError == nil)
  // Meeting rule uses mic only; the disabled rule needs no monitor.
  #expect(mic.listenerCount == 1)
  #expect(front.startCount == 0)
  await model.shutdown()
  #expect(mic.listenerCount == 0)
  #expect(model.ruleEngine.isRunning == false)
  await fake.finish()
}

@MainActor
@Test func appModelWithNoRulesDoesNotStartMonitorsOrWrite() async throws {
  let fake = FakeSession()
  let mic = FakeMicrophoneActivityProvider()
  let front = FakeFrontmostAppMonitor(runningApps: [
    RunningAppOption(bundleID: "com.example.app", name: "Example")
  ])
  let focus = FakeFocusContextProvider(isSupported: true)
  let model = makeRuleModel(
    fake: fake,
    rules: [],
    microphoneProvider: mic,
    frontmostMonitor: front,
    focusProvider: focus
  )
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  for _ in 0..<20 { await Task.yield() }
  #expect(model.rules.isEmpty)
  #expect(mic.listenerCount == 0)
  #expect(front.startCount == 0)
  #expect(focus.startCount == 0)
  let calls = await fake.recordedCalls()
  #expect(!calls.contains("selectMode"))
  #expect(!calls.contains("applyEQ"))
  #expect(!calls.contains("setEQBand"))
  #expect(model.rulesPresentation.rows.isEmpty)
  #expect(model.rulesPresentation.emptyText == L10n.rulesEmpty)
  await model.shutdown()
  #expect(mic.listenerCount == 0)
  await fake.finish()
}

@MainActor
@Test func appModelNoRulesOrDisabledRulesNeverStartMonitorsOrWrite() async throws {
  let fake = FakeSession()
  let mic = FakeMicrophoneActivityProvider()
  let front = FakeFrontmostAppMonitor()
  let focus = FakeFocusContextProvider(isSupported: true)
  let model = makeRuleModel(
    fake: fake,
    rules: [
      rule(
        name: "Disabled",
        priority: 1,
        enabled: false,
        triggers: [.frontmostApp(bundleIDs: ["com.a"], names: [])],
        actions: RuleActions(listeningMode: .quiet, eqPreset: .builtIn("bassPlus"))
      )
    ],
    microphoneProvider: mic,
    frontmostMonitor: front,
    focusProvider: focus
  )
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  for _ in 0..<20 { await Task.yield() }
  #expect(mic.listenerCount == 0)
  #expect(front.startCount == 0)
  #expect(focus.startCount == 0)
  let calls = await fake.recordedCalls()
  #expect(!calls.contains("selectMode"))
  #expect(!calls.contains("applyEQ"))
  #expect(!calls.contains("setEQBand"))
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func appModelRuleCrudPersistsAndNormalizesPriorities() async throws {
  let fake = FakeSession()
  let store = InMemoryRuleStore()
  let model = makeRuleModel(fake: fake, ruleStore: store)

  let meeting = try #require(model.addRuleFromTemplate(.meeting))
  let music = try #require(model.addRuleFromTemplate(.music))
  #expect(model.rules.map(\.name) == [meeting.name, music.name])
  #expect(model.rules.map(\.priority) == [1, 2])
  #expect(store.load().rules.map(\.id) == [meeting.id, music.id])

  // Moving Music up makes it highest priority and persists contiguous ordering.
  model.moveRuleUp(id: music.id)
  #expect(model.rules.map(\.id) == [music.id, meeting.id])
  #expect(model.rules.map(\.priority) == [1, 2])
  #expect(store.load().rules.map(\.id) == [music.id, meeting.id])

  // Cannot move the first rule up or the last rule down.
  model.moveRuleUp(id: music.id)
  #expect(model.rules.map(\.id) == [music.id, meeting.id])
  model.moveRuleDown(id: meeting.id)
  #expect(model.rules.map(\.id) == [music.id, meeting.id])

  // Toggle persists.
  model.setRuleEnabled(id: meeting.id, enabled: false)
  #expect(model.rules.first(where: { $0.id == meeting.id })?.enabled == false)
  #expect(store.load().rules.first(where: { $0.id == meeting.id })?.enabled == false)

  // Edit through the editor draft + save persists.
  model.presentRulesEditor(ruleID: music.id)
  #expect(model.ruleEditorDraft?.editingRuleID == music.id)
  model.setRuleEditorName("  Edited   Music ")
  model.setRuleEditorListeningMode(RuleListeningMode.aware)
  model.setRuleEditorEQPreset(.builtIn("vocal"))
  model.setRuleEditorRestoreOnEnd(false)
  model.saveRuleEditor()
  #expect(model.ruleEditorDraft == nil)
  let edited = try #require(model.rules.first(where: { $0.id == music.id }))
  #expect(edited.name == "Edited Music")
  #expect(edited.actions == RuleActions(listeningMode: .aware, eqPreset: .builtIn("vocal")))
  #expect(edited.restoreOnEnd == false)
  #expect(store.load().rules.first(where: { $0.id == music.id })?.name == "Edited Music")

  // Delete persists and renumbers priorities.
  model.deleteRule(id: meeting.id)
  #expect(model.rules.map(\.id) == [music.id])
  #expect(model.rules.first?.priority == 1)
  #expect(store.load().rules.map(\.id) == [music.id])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func appModelRuleStoreFailureKeepsStateAndReportsError() async {
  let fake = FakeSession()
  let existing = rule(name: "Existing", priority: 1)
  let store = FailingRuleStore(initial: [existing])
  let model = makeRuleModel(fake: fake, ruleStore: store)
  #expect(model.rules.map(\.id) == [existing.id])

  let added = model.addRuleFromTemplate(.music)
  #expect(added == nil)
  #expect(model.rules.map(\.id) == [existing.id])
  #expect(model.ruleStoreError != nil)
  #expect(model.rulesPresentation.storeErrorText != nil)

  model.setRuleEnabled(id: existing.id, enabled: false)
  #expect(model.rules.first?.enabled == true)

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func appModelRuleEditorValidationRunningAppPickerAndDryRun() async throws {
  let fake = FakeSession()
  let store = InMemoryRuleStore()
  let running = [
    RunningAppOption(bundleID: "com.apple.Music", name: "Music"),
    RunningAppOption(bundleID: "com.example.notes", name: "Notes"),
  ]
  let front = FakeFrontmostAppMonitor(runningApps: running)
  let model = makeRuleModel(fake: fake, ruleStore: store, frontmostMonitor: front)

  model.showRules()
  #expect(model.showingRules)
  model.presentNewRuleEditor()
  #expect(model.runningApps == running)
  model.setRuleEditorName("   ")
  model.saveRuleEditor()
  #expect(model.ruleEditorError == .emptyName)
  #expect(model.rules.isEmpty)

  model.setRuleEditorName("Notes Profile")
  model.setRuleEditorTriggerKind(.frontmostApp)
  model.setRuleEditorRunningApp(running[1])
  model.setRuleEditorListeningMode(RuleListeningMode.immersion)
  model.setRuleEditorImmersive(.motion)
  model.setRuleEditorEQPreset(.builtIn("bright"))
  #expect(model.ruleEditorDraft?.appBundleID == "com.example.notes")
  #expect(model.ruleEditorDraft?.appName == "Notes")

  // Dry-run from the editor logs a plan without saving or writing.
  model.testRuleEditor()
  #expect(model.rules.isEmpty)
  #expect(model.ruleActivity.last?.outcome == .dryRun)
  if case .dryRun(let name, _, let actions, _) = model.ruleActivity.last?.event {
    #expect(name == "Notes Profile")
    #expect(actions == RuleActions(
      listeningMode: .immersion, immersive: .motion, eqPreset: .builtIn("bright")))
  } else {
    Issue.record("Expected dryRun activity")
  }

  model.saveRuleEditor()
  #expect(model.ruleEditorError == nil)
  let saved = try #require(model.rules.first)
  #expect(saved.triggers == [.frontmostApp(bundleIDs: ["com.example.notes"], names: ["Notes"])])
  #expect(saved.actions == RuleActions(
    listeningMode: .immersion, immersive: .motion, eqPreset: .builtIn("bright")))
  #expect(store.load().rules.map(\.id) == [saved.id])

  let callsBefore = await fake.recordedCalls()
  model.testRule(id: saved.id)
  #expect(model.ruleActivity.last?.outcome == .dryRun)
  let callsAfter = await fake.recordedCalls()
  #expect(callsAfter == callsBefore)
  #expect(!callsAfter.contains("selectMode"))
  #expect(!callsAfter.contains("applyEQ"))

  model.clearRuleActivity()
  #expect(model.ruleActivity.isEmpty)
  model.dismissRules()
  #expect(!model.showingRules)
  #expect(model.ruleEditorDraft == nil)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func appModelTogglingMonitorsFollowsEnabledRuleTriggers() async {
  let fake = FakeSession()
  let store = InMemoryRuleStore(initial: [
    rule(
      name: "Music",
      priority: 1,
      triggers: [.frontmostApp(bundleIDs: ["com.apple.Music"], names: [])],
      actions: RuleActions(listeningMode: .quiet)
    )
  ])
  let mic = FakeMicrophoneActivityProvider()
  let front = FakeFrontmostAppMonitor()
  let focus = FakeFocusContextProvider(isSupported: true)
  let model = makeRuleModel(
    fake: fake,
    ruleStore: store,
    microphoneProvider: mic,
    frontmostMonitor: front,
    focusProvider: focus
  )
  #expect(front.startCount == 1)
  #expect(mic.listenerCount == 0)
  #expect(focus.startCount == 0)

  let ruleID = model.rules[0].id
  model.setRuleEnabled(id: ruleID, enabled: false)
  #expect(front.startCount == 1)
  #expect(front.stopCount == 1)

  model.setRuleEnabled(id: ruleID, enabled: true)
  #expect(front.startCount == 2)
  #expect(front.stopCount == 1)

  // Switching the enabled rule to a microphone trigger stops frontmost and
  // starts the CoreAudio-backed mic monitor.
  model.presentRulesEditor(ruleID: ruleID)
  model.setRuleEditorTriggerKind(.microphoneInUse)
  model.saveRuleEditor()
  #expect(front.stopCount == 2)
  #expect(mic.listenerCount == 1)

  await model.shutdown()
  #expect(mic.listenerCount == 0)
  await fake.finish()
}
