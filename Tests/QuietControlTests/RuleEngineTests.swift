import BmapCore
import BmapLink
import BmapSession
import Foundation
import MacAudio
import Testing
import VirtualHeadphone

@testable import QuietControl

private func meetingRule(priority: Int = 1, restoreOnEnd: Bool = true) -> ContextRule {
  ContextRule(
    name: "Meeting",
    priority: priority,
    triggers: [.microphoneInUse],
    actions: RuleActions(listeningMode: .aware),
    restoreOnEnd: restoreOnEnd
  )
}

private func musicRule(priority: Int = 1, restoreOnEnd: Bool = true) -> ContextRule {
  ContextRule(
    name: "Music Rule",
    priority: priority,
    triggers: [
      .frontmostApp(
        bundleIDs: ["com.apple.Music", "com.spotify.client"], names: ["Music", "Spotify"])
    ],
    actions: RuleActions(
      listeningMode: .quiet,
      eqPreset: .builtIn(BuiltInEQPreset.bassPlus.rawValue)
    ),
    restoreOnEnd: restoreOnEnd
  )
}

private func waitForClockSleeper(_ clock: VirtualClock) async throws {
  try await waitUntil("virtual clock sleeper") { clock.sleeperCount >= 1 }
}

@MainActor
@Test func meetingStartsAfterMicDebounceAppliesAwareAndRestoresAfterEndDebounce() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let rule = meetingRule()
  let model = makeRuleModel(
    fake: fake, rules: [rule], clock: clock, microphoneProvider: mic)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  #expect(model.listeningModeStatus.freshPreset == .quiet)

  mic.setActive(true)
  try await waitForClockSleeper(clock)
  // Before the 1.5 s start delay no rule action is sent.
  clock.advance(by: .milliseconds(1_000))
  for _ in 0..<10 { await Task.yield() }
  #expect(await fake.selectedModeIndices().isEmpty)
  clock.advance(by: .milliseconds(500))
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)
  #expect(await fake.selectedModeIndices() == [1])
  #expect(await fake.selectedModeAnnouncements() == [false])

  mic.setActive(false)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(2_900))
  for _ in 0..<10 { await Task.yield() }
  #expect(model.listeningModeStatus.freshPreset == .aware)
  clock.advance(by: .milliseconds(100))
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  try await waitForMode(model, .quiet)
  #expect(await fake.selectedModeIndices() == [1, 0])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func manualModeChangeDuringMeetingWinsAndCancelsRestore() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let rule = meetingRule()
  let model = makeRuleModel(
    fake: fake, rules: [rule], clock: clock, microphoneProvider: mic)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)

  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)

  // Manual panel choice while the rule is active.
  await model.selectListeningMode(.immersion)
  try await waitForMode(model, .immersion)
  #expect(model.ruleActivity.contains { entry in
    if case .manualOverride(.mode) = entry.event { return true }
    return false
  })

  mic.setActive(false)
  try await waitForClockSleeper(clock)
  clock.advance(by: .seconds(3))
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  for _ in 0..<20 { await Task.yield() }
  #expect(model.listeningModeStatus.freshPreset == .immersion)
  #expect(await fake.selectedModeIndices() == [1, 2])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func musicFrontmostRuleAppliesQuietAndBassPlusThenRestoresOnAppSwitch() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.aware)
  let front = FakeFrontmostAppMonitor()
  let rule = musicRule()
  let model = makeRuleModel(fake: fake, rules: [rule], frontmostMonitor: front)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  #expect(model.listeningModeStatus.freshPreset == .aware)
  #expect(model.eqStatus.profile != nil)

  front.emit(RuleFrontmostApp(bundleID: "com.apple.Music", name: "Music"))
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [4, 1, 2])
  #expect(await fake.selectedModeIndices() == [0])
  #expect(await fake.eqApplyTargets().count == 1)

  front.emit(RuleFrontmostApp(bundleID: "com.apple.finder", name: "Finder"))
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  try await waitForMode(model, .aware)
  try await waitForEQProfile(model, levels: [0, 0, 0])
  #expect(await fake.selectedModeIndices() == [0, 1])
  #expect(await fake.eqApplyTargets().count == 2)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func overlappingMeetingPreemptsMusicAndMusicReevaluatesWhenMeetingEnds() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.aware)
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let front = FakeFrontmostAppMonitor()
  let meeting = meetingRule(priority: 1)
  let music = musicRule(priority: 2)
  let model = makeRuleModel(
    fake: fake,
    rules: [meeting, music],
    clock: clock,
    microphoneProvider: mic,
    frontmostMonitor: front
  )
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)

  front.emit(RuleFrontmostApp(bundleID: "com.apple.Music", name: "Music"))
  try await waitForRuleStatus(model, ruleID: music.id, .active)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [4, 1, 2])
  #expect(model.ruleStatuses[meeting.id] == .inactive)

  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: meeting.id, .active)
  try await waitForMode(model, .aware)
  // Meeting wins priority; fields owned by the preempted Music rule that
  // Meeting does not target are restored while Meeting is active.
  try await waitForEQProfile(model, levels: [0, 0, 0])
  #expect(model.ruleStatuses[music.id] == .inactive)
  #expect(await fake.selectedModeIndices() == [0, 1])
  #expect(await fake.eqApplyTargets().count == 2)

  mic.setActive(false)
  try await waitForClockSleeper(clock)
  clock.advance(by: .seconds(3))
  try await waitForRuleStatus(model, ruleID: music.id, .active)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [4, 1, 2])
  try await waitForRuleStatus(model, ruleID: meeting.id, .inactive)
  #expect(await fake.selectedModeIndices() == [0, 1, 0])
  #expect(await fake.eqApplyTargets().count == 3)

  front.emit(RuleFrontmostApp(bundleID: "com.apple.finder", name: "Finder"))
  try await waitForRuleStatus(model, ruleID: music.id, .inactive)
  try await waitForMode(model, .aware)
  try await waitForEQProfile(model, levels: [0, 0, 0])
  #expect(await fake.selectedModeIndices() == [0, 1, 0, 1])
  #expect(await fake.eqApplyTargets().count == 4)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func priorityReorderWhileActiveChangesWinningRuleDeterministically() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.quiet)
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let front = FakeFrontmostAppMonitor()
  let meeting = meetingRule(priority: 1)
  let music = musicRule(priority: 2)
  let model = makeRuleModel(
    fake: fake,
    rules: [meeting, music],
    clock: clock,
    microphoneProvider: mic,
    frontmostMonitor: front
  )
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  #expect(model.listeningModeStatus.freshPreset == .quiet)

  // Meeting is highest priority: Aware.
  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: meeting.id, .active)
  try await waitForMode(model, .aware)
  // Music app is also frontmost (lower priority than Meeting for now).
  front.emit(RuleFrontmostApp(bundleID: "com.apple.Music", name: "Music"))
  for _ in 0..<20 { await Task.yield() }
  #expect(model.ruleStatuses[meeting.id] == .active)

  // Move Music above Meeting: Music becomes active and applies Quiet + Bass+.
  model.moveRuleUp(id: music.id)
  #expect(model.rules.map(\.id) == [music.id, meeting.id])
  try await waitForRuleStatus(model, ruleID: music.id, .active)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [4, 1, 2])
  #expect(model.ruleStatuses[meeting.id] == .inactive)

  // Ending the mic trigger leaves Music active; switching apps restores the
  // original Quiet/flat baseline.
  mic.setActive(false)
  try await waitForClockSleeper(clock)
  clock.advance(by: .seconds(3))
  for _ in 0..<20 { await Task.yield() }
  #expect(model.ruleStatuses[music.id] == .active)
  front.emit(RuleFrontmostApp(bundleID: "com.apple.finder", name: "Finder"))
  try await waitForRuleStatus(model, ruleID: music.id, .inactive)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [0, 0, 0])
  #expect(await fake.selectedModeIndices() == [1, 0])
  #expect(await fake.eqApplyTargets().count == 2)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func disablingAndDeletingActiveRuleRestoresAndExplicitReenableAppliesAgain() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let rule = meetingRule()
  let model = makeRuleModel(
    fake: fake, rules: [rule], clock: clock, microphoneProvider: mic)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)

  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)

  // Disabling restores the original mode; the mic monitor stops.
  model.setRuleEnabled(id: rule.id, enabled: false)
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  try await waitForMode(model, .quiet)
  #expect(await fake.selectedModeIndices() == [1, 0])
  #expect(mic.listenerCount == 0)

  // Explicit re-enable restarts mic monitoring; the still-active mic debounces
  // again and applies normally.
  model.setRuleEnabled(id: rule.id, enabled: true)
  #expect(mic.listenerCount == 1)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)
  #expect(await fake.selectedModeIndices() == [1, 0, 1])

  // Deleting the active rule also restores.
  model.deleteRule(id: rule.id)
  #expect(model.rules.isEmpty)
  try await waitForMode(model, .quiet)
  #expect(await fake.selectedModeIndices() == [1, 0, 1, 0])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func repeatedAndRapidIdenticalEventsAreDedupedWithoutReapplying() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.aware)
  let front = FakeFrontmostAppMonitor()
  let rule = musicRule()
  let model = makeRuleModel(fake: fake, rules: [rule], frontmostMonitor: front)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  let app = RuleFrontmostApp(bundleID: "com.apple.Music", name: "Music")

  front.emit(app)
  front.emit(app)
  front.emit(app)
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [4, 1, 2])
  front.emit(app)
  for _ in 0..<20 { await Task.yield() }
  #expect(await fake.selectedModeIndices() == [0])
  #expect(await fake.eqApplyTargets().count == 1)

  let appActivityCount = model.ruleActivity.filter { entry in
    if case .frontmostAppChanged = entry.event { return true }
    return false
  }.count
  #expect(appActivityCount == 1)
  let appliedActivityCount = model.ruleActivity.filter { entry in
    if case .ruleApplied = entry.event { return true }
    return false
  }.count
  #expect(appliedActivityCount == 1)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func sessionNotReadySkipsAndLogsThenAppliesOnceReady() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let rule = meetingRule()
  let model = makeRuleModel(
    fake: fake, rules: [rule], clock: clock, microphoneProvider: mic)

  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: rule.id, .failed(.notReady))
  #expect(await fake.selectedModeIndices().isEmpty)
  #expect(model.ruleActivity.contains { entry in
    if case .ruleFailed(_, .notReady) = entry.event { return true }
    return false
  })

  await emitRuleReady(fake)
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)
  #expect(await fake.selectedModeIndices() == [1])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func unsupportedEQActionFailsOnceWithoutLoopingOrWriting() async throws {
  let fake = FakeSession()
  await fake.enqueueEQReadOutcome(.failure(.unsupported))
  let rule = ContextRule(
    name: "Connect EQ",
    priority: 1,
    triggers: [.headphonesConnected],
    actions: RuleActions(eqPreset: .builtIn(BuiltInEQPreset.bassPlus.rawValue)),
    restoreOnEnd: false
  )
  let model = makeRuleModel(fake: fake, rules: [rule])
  await emitRuleReady(fake)
  try await waitForRuleStatus(model, ruleID: rule.id, .failed(.unsupported))
  #expect(await fake.eqApplyTargets().isEmpty)
  let failedCount = model.ruleActivity.filter { entry in
    if case .ruleFailed(_, .unsupported) = entry.event { return true }
    return false
  }.count
  #expect(failedCount == 1)

  // Unrelated context changes do not retry the failed action in a loop.
  model.simulateRuleContext(.boseAudioOutputChanged(true))
  model.simulateRuleContext(.boseAudioOutputChanged(false))
  for _ in 0..<20 { await Task.yield() }
  #expect(model.ruleStatuses[rule.id] == .failed(.unsupported))
  #expect(await fake.eqApplyTargets().isEmpty)
  #expect(
    model.ruleActivity.filter { entry in
      if case .ruleFailed(_, .unsupported) = entry.event { return true }
      return false
    }.count == 1)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func actionFailureLogsFailedStatusAndRetriesOnlyOnNextTriggerEpisode() async throws {
  let fake = FakeSession()
  await fake.enqueueModeSwitchOutcome(.failure(.deviceError("rejected")))
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let rule = meetingRule()
  let model = makeRuleModel(
    fake: fake, rules: [rule], clock: clock, microphoneProvider: mic)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)

  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: rule.id, .failed(.rejected))
  #expect(await fake.selectedModeIndices().count == 1)
  let failedCount = model.ruleActivity.filter { entry in
    if case .ruleFailed(_, .rejected) = entry.event { return true }
    return false
  }.count
  #expect(failedCount == 1)

  model.simulateRuleContext(.boseAudioOutputChanged(true))
  for _ in 0..<20 { await Task.yield() }
  #expect(await fake.selectedModeIndices().count == 1)
  #expect(model.ruleStatuses[rule.id] == .failed(.rejected))

  // Ending and retriggering the trigger starts a new episode and retries once.
  mic.setActive(false)
  try await waitForClockSleeper(clock)
  clock.advance(by: .seconds(3))
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)
  #expect(await fake.selectedModeIndices().count == 2)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func connectRuleAppliesOnReadyAndNonRestoringRuleDoesNotRevert() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.aware)
  let rule = ContextRule(
    name: "On connect",
    priority: 1,
    triggers: [.headphonesConnected],
    actions: RuleActions(listeningMode: .quiet),
    restoreOnEnd: false
  )
  let model = makeRuleModel(fake: fake, rules: [rule])
  await emitRuleReady(fake)
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .quiet)
  #expect(await fake.selectedModeIndices() == [0])

  model.simulateRuleContext(.headphonesConnectedChanged(false))
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  for _ in 0..<20 { await Task.yield() }
  // restoreOnEnd false: no restore mode write.
  #expect(await fake.selectedModeIndices() == [0])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func boseAudioOutputRuleTriggersFromMacAudioRefreshAndRestores() async throws {
  let fake = FakeSession()
  let bose = AudioDeviceDescriptor(
    id: AudioOutputDeviceID(rawValue: 2),
    name: "Bose QuietComfort Ultra",
    uid: "AA-BB-CC-DD-EE-FF:output",
    outputChannelCount: 2,
    inputChannelCount: 1
  )
  let audioProvider = FakeAudioDeviceProvider(
    devices: [bose], defaultOutputID: AudioOutputDeviceID(rawValue: 2))
  let rule = ContextRule(
    name: "Bose output",
    priority: 1,
    triggers: [.boseAudioOutput],
    actions: RuleActions(listeningMode: .aware),
    restoreOnEnd: true
  )
  let model = makeRuleModel(
    fake: fake, rules: [rule], audioProvider: audioProvider)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  #expect(model.listeningModeStatus.freshPreset == .quiet)
  #expect(model.ruleStatuses[rule.id] == .inactive)

  await model.refreshMacAudio()
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)

  audioProvider.setDevices([])
  audioProvider.setDefaultOutputID(nil)
  await model.refreshMacAudio()
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  try await waitForMode(model, .quiet)
  #expect(await fake.selectedModeIndices() == [1, 0])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func focusTriggerIsGatedOffByDefaultAndWorksWithSupportedProvider() async throws {
  let rule = ContextRule(
    name: "Focus Work",
    priority: 1,
    triggers: [.focus],
    actions: RuleActions(listeningMode: .aware),
    restoreOnEnd: true
  )

  let gatedFake = FakeSession()
  let gatedModel = makeRuleModel(fake: gatedFake, rules: [rule])
  await emitRuleReady(gatedFake)
  try await waitForRuleReadiness(gatedModel)
  gatedModel.simulateRuleContext(.focusChanged(.active))
  for _ in 0..<20 { await Task.yield() }
  #expect(gatedModel.ruleStatuses[rule.id] == .inactive)
  #expect(await gatedFake.selectedModeIndices().isEmpty)
  #expect(gatedModel.rulesPresentation.focusNote != nil)
  await gatedModel.shutdown()
  await gatedFake.finish()

  let fake = FakeSession()
  let focus = FakeFocusContextProvider(isSupported: true)
  let model = makeRuleModel(fake: fake, rules: [rule], focusProvider: focus)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  #expect(focus.startCount == 1)
  focus.emit(.active)
  try await waitForRuleStatus(model, ruleID: rule.id, .active)
  try await waitForMode(model, .aware)
  focus.emit(.inactive)
  try await waitForRuleStatus(model, ruleID: rule.id, .inactive)
  try await waitForMode(model, .quiet)
  #expect(await fake.selectedModeIndices() == [1, 0])
  await model.shutdown()
  #expect(focus.stopCount == 1)
  await fake.finish()
}

@MainActor
@Test func manualEQAndURLModeOverridesClearPendingRestore() async throws {
  // Manual EQ override during a Music rule: EQ stays Vocal after app switch,
  // mode still restores Aware.
  let fake = FakeSession()
  await fake.setDefaultMode(.aware)
  let front = FakeFrontmostAppMonitor()
  let music = musicRule()
  let model = makeRuleModel(fake: fake, rules: [music], frontmostMonitor: front)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)

  front.emit(RuleFrontmostApp(bundleID: "com.apple.Music", name: "Music"))
  try await waitForRuleStatus(model, ruleID: music.id, .active)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [4, 1, 2])

  await model.setEQPreset(.builtIn(.vocal))
  try await waitForEQProfile(model, levels: [0, 3, 1])
  front.emit(RuleFrontmostApp(bundleID: "com.apple.finder", name: "Finder"))
  try await waitForRuleStatus(model, ruleID: music.id, .inactive)
  try await waitForMode(model, .aware)
  for _ in 0..<20 { await Task.yield() }
  try await waitForEQProfile(model, levels: [0, 3, 1])
  #expect(await fake.eqApplyTargets().count == 2)
  await model.shutdown()
  await fake.finish()

  // URL mode override during a Meeting rule cancels the mode restore.
  let urlFake = FakeSession()
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let meeting = meetingRule()
  let urlModel = makeRuleModel(
    fake: urlFake, rules: [meeting], clock: clock, microphoneProvider: mic)
  await emitRuleReady(urlFake)
  try await waitForRuleReadiness(urlModel)
  mic.setActive(true)
  try await waitForClockSleeper(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitForRuleStatus(urlModel, ruleID: meeting.id, .active)
  try await waitForMode(urlModel, .aware)

  #expect(urlModel.handle(controlURLString: "quietcontrol://mode/immersion") == .handledMode(.immersion, announce: false))
  try await waitForMode(urlModel, .immersion)
  mic.setActive(false)
  try await waitForClockSleeper(clock)
  clock.advance(by: .seconds(3))
  try await waitForRuleStatus(urlModel, ruleID: meeting.id, .inactive)
  for _ in 0..<20 { await Task.yield() }
  #expect(urlModel.listeningModeStatus.freshPreset == .immersion)
  #expect(await urlFake.selectedModeIndices() == [1, 2])
  await urlModel.shutdown()
  await urlFake.finish()
}

@MainActor
@Test func manualChoiceWithNoActiveRuleDoesNotBlockFutureTrigger() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.quiet)
  let front = FakeFrontmostAppMonitor()
  let music = musicRule()
  let model = makeRuleModel(fake: fake, rules: [music], frontmostMonitor: front)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)

  await model.selectListeningMode(.aware)
  try await waitForMode(model, .aware)
  front.emit(RuleFrontmostApp(bundleID: "com.apple.Music", name: "Music"))
  try await waitForRuleStatus(model, ruleID: music.id, .active)
  try await waitForMode(model, .quiet)
  try await waitForEQProfile(model, levels: [4, 1, 2])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func activityLogRedactsAppNamesAndKeepsRingBufferBounded() async throws {
  let fake = FakeSession()
  let front = FakeFrontmostAppMonitor()
  let rule = ContextRule(
    name: "Secret App Rule",
    priority: 1,
    triggers: [.frontmostApp(bundleIDs: ["com.example.secret"], names: [])],
    actions: RuleActions(listeningMode: .aware),
    restoreOnEnd: true
  )
  let model = makeRuleModel(fake: fake, rules: [rule], frontmostMonitor: front)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  front.emit(
    RuleFrontmostApp(
      bundleID: "com.example.secret", name: "Secret Private Document App"))
  try await waitForRuleStatus(model, ruleID: rule.id, .active)

  let presentation = model.rulesPresentation
  let joined = presentation.activityRows.map(\.message).joined(separator: "\n")
  #expect(joined.contains("com.example.secret"))
  #expect(!joined.contains("Secret Private Document App"))
  #expect(!joined.contains("/Applications"))
  await model.shutdown()
  await fake.finish()

  // Ring buffer bound with direct engine events (no rules/delegate needed).
  let engine = RuleEngine(now: { rulesTestDate })
  engine.handle(.boseAudioOutputChanged(true))
  engine.handle(.deviceReadyChanged(true))
  for index in 0..<100 {
    engine.handle(.headphonesConnectedChanged(index % 2 == 0))
  }
  #expect(engine.activity.count == RuleEngine.maxActivityEntries)
  #expect(engine.activity.last?.event == .headphonesConnected(false))
  engine.clearActivity()
  #expect(engine.activity.isEmpty)
}

@MainActor
@Test func dryRunLogsPlanWithoutApplyingOrChangingStatus() async throws {
  let fake = FakeSession()
  let front = FakeFrontmostAppMonitor()
  let rule = musicRule()
  let model = makeRuleModel(fake: fake, rules: [rule], frontmostMonitor: front)
  await emitRuleReady(fake)
  try await waitForRuleReadiness(model)
  #expect(model.ruleStatuses[rule.id] == .inactive)

  // No Music app is frontmost, so the dry-run reports no match and still logs
  // the planned actions without touching the headphones or rule status.
  model.testRule(id: rule.id)
  let entry = try #require(model.ruleActivity.last)
  guard case .dryRun(let name, let matched, let actions, let ready) = entry.event else {
    Issue.record("Expected dryRun activity")
    return
  }
  #expect(name == "Music Rule")
  #expect(!matched)
  #expect(ready)
  #expect(actions == rule.actions)
  #expect(entry.outcome == .dryRun)
  #expect(model.rulesPresentation.activityRows.first?.outcome == .dryRun)
  #expect(model.ruleStatuses[rule.id] == .inactive)
  #expect(await fake.selectedModeIndices().isEmpty)
  #expect(await fake.eqApplyTargets().isEmpty)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func engineStartStopCleansUpMonitorsTimersAndDoesNotLeakTasks() async throws {
  let clock = VirtualClock()
  let mic = FakeMicrophoneActivityProvider()
  let front = FakeFrontmostAppMonitor()
  let focus = FakeFocusContextProvider(isSupported: true)
  let engine = RuleEngine(
    clock: clock,
    microphoneProvider: mic,
    frontmostMonitor: front,
    focusProvider: focus,
    now: { rulesTestDate }
  )
  // No delegate needed: the rule triggers but never gets ready (status failed
  // notReady), while monitor lifecycle still runs.
  let rules = [
    meetingRule(),
    ContextRule(
      name: "Focus",
      priority: 2,
      triggers: [.focus],
      actions: RuleActions(listeningMode: .quiet)
    ),
  ]
  engine.updateRules(rules)
  engine.start()
  #expect(engine.isRunning)
  #expect(mic.listenerCount == 1)
  #expect(front.startCount == 0)
  #expect(focus.startCount == 1)

  mic.setActive(true)
  try await waitForClockSleeper(clock)
  engine.stop()
  #expect(!engine.isRunning)
  #expect(mic.listenerCount == 0)
  #expect(front.stopCount == 0)
  #expect(focus.stopCount == 1)
  try await waitUntil("timer cancelled on engine stop") { clock.sleeperCount == 0 }
  let activityCountAfterStop = engine.activity.count
  mic.setActive(false)
  for _ in 0..<10 { await Task.yield() }
  #expect(engine.activity.count == activityCountAfterStop)
  // Restart remains clean.
  engine.start()
  #expect(mic.listenerCount == 1)
  #expect(focus.startCount == 2)
  engine.stop()
  #expect(mic.listenerCount == 0)
  #expect(focus.stopCount == 2)
}
