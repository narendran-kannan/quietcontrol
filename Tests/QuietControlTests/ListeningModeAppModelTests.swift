import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let modeTestDate = Date(timeIntervalSince1970: 1_700_000_000)

@MainActor
private func makeLiveModeModel(
  clock: VirtualClock,
  states: [VirtualHeadphoneState],
  batteryDebounce: Duration = .seconds(3600),
  now: @escaping @Sendable () -> Date = { modeTestDate }
) -> (
  model: AppModel,
  factory: VirtualHeadphoneConnectionFactory,
  session: HeadphoneSession,
  opener: FakeURLOpener
) {
  let factory = VirtualHeadphoneConnectionFactory(clock: clock, states: states)
  let configuration = SessionConfiguration(
    probeTimeout: .seconds(1),
    batteryTimeout: .seconds(1),
    modeReadTimeout: .seconds(1),
    modeSwitchTimeout: .seconds(2),
    modeConfirmReadTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600)
  )
  let session = HeadphoneSession(
    connectionFactory: factory,
    clock: clock,
    configuration: configuration,
    logger: NoopSessionLogger()
  )
  let model = AppModel(
    session: LiveHeadphoneSession(session: session),
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: batteryDebounce,
    now: now
  )
  return (model, factory, session, FakeURLOpener())
}

private func state(
  productID: UInt16 = 0x4066,
  firmware: String = "1.0.0+virtual",
  currentMode: UInt8
) -> VirtualHeadphoneState {
  var value = VirtualHeadphoneState.preset(productID: productID, firmware: firmware)
  value.currentMode = currentMode
  return value
}

private func row(_ presentation: ListeningModePresentation, _ preset: ListeningModePreset)
  -> ListeningModeRowPresentation
{
  presentation.rows.first { $0.preset == preset }!
}

@MainActor
private func waitForFreshMode(
  _ model: AppModel,
  _ expected: ListeningMode,
  timeout: Duration = .seconds(30)
) async throws {
  try await waitUntil("fresh mode \(expected)", timeout: timeout) {
    model.listeningModeStatus.mode == expected
      && !model.listeningModeStatus.isStale
      && model.listeningModeStatus.failure == nil
      && !model.isRefreshingMode
  }
}

@MainActor
private func waitForPendingModeReads(_ fake: FakeSession, atLeast count: Int = 1) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.pendingModeReadCount() >= count { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "pending mode read count >= \(count)")
}

@MainActor
private func waitForPendingModeSwitches(_ fake: FakeSession, atLeast count: Int = 1) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.pendingModeSwitchCount() >= count { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "pending mode switch count >= \(count)")
}

@MainActor
private func waitForModeReadCount(_ fake: FakeSession, atLeast count: Int) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.count(of: "readMode") >= count { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "readMode count >= \(count)")
}

@MainActor
private func waitForBatteryReadCount(_ fake: FakeSession, atLeast count: Int) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.count(of: "readBattery") >= count { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "readBattery count >= \(count)")
}

// MARK: - Live VirtualHeadphone flows

@MainActor
@Test func liveModelAutoRefreshesModeOnReadyAndShowsConfirmedSelection() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModeModel(clock: clock, states: [state(currentMode: 1)])

  await harness.model.panelDidAppear()
  try await waitForFreshMode(harness.model, .aware)

  #expect(harness.model.listeningModeStatus.lastUpdated == modeTestDate)
  let presentation = harness.model.listeningMode
  #expect(presentation.title == "Listening Mode")
  #expect(row(presentation, .quiet).isConfirmed == false)
  #expect(row(presentation, .aware).isConfirmed)
  #expect(row(presentation, .immersion).isConfirmed == false)
  #expect(presentation.rows.allSatisfy { $0.isEnabled && !$0.isPending })
  #expect(presentation.refresh.isEnabled)
  #expect(presentation.banner == nil)
  #expect(presentation.error == nil)
  #expect(presentation.statusMessage == nil)

  let headphone = try #require(harness.factory.headphone(at: 0))
  let packets = await headphone.sentPackets()
  #expect(
    packets.contains {
      $0.address == BmapRequests.currentModeAddress && $0.operator == .get
    })
  #expect(
    packets.contains { $0.address == BmapRequests.currentModeAddress && $0.operator == .start }
      == false)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelSwitchShowsPendingSpinnerAndConfirmsAfterMatchingDelayedResult() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModeModel(clock: clock, states: [state(currentMode: 0)])
  await harness.model.panelDidAppear()
  try await waitForFreshMode(harness.model, .quiet)
  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()

  await headphone.enqueueScript(
    [
      .packet(BmapPacket(block: 31, function: 3, operator: .processing, payload: [])),
      .delay(.seconds(1)),
      .packet(BmapPacket(block: 31, function: 3, operator: .result, payload: [1])),
    ],
    for: BmapRequests.currentModeAddress,
    op: .start
  )

  let switchTask = Task { await harness.model.selectListeningMode(.aware) }
  try await waitUntil("pending aware shown") {
    harness.model.listeningModeStatus.isSwitching
      && harness.model.listeningModeStatus.pendingTarget == .aware
  }
  let pending = harness.model.listeningMode
  #expect(row(pending, .aware).isPending)
  #expect(row(pending, .aware).isConfirmed == false)
  #expect(row(pending, .quiet).isConfirmed)
  #expect(pending.rows.allSatisfy { !$0.isEnabled })
  #expect(pending.isSwitching)
  #expect(pending.refresh.isEnabled == false)
  #expect(pending.statusMessage == nil)

  // The UI pending state is published before the session's START reaches the
  // wire; wait for the packet so this assertion cannot race the send task.
  var pendingPackets: [BmapPacket] = []
  let startDeadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < startDeadline {
    pendingPackets = await headphone.sentPackets()
    if pendingPackets.contains(where: { $0.operator == .start }) { break }
    try await Task.sleep(for: .milliseconds(1))
  }
  #expect(pendingPackets.filter { $0.operator == .start }.count == 1)
  #expect(
    pendingPackets.filter {
      $0.operator == .get && !isUnrelatedBackgroundReadAddress($0.address)
    }.count == 0)

  clock.advance(by: .seconds(1))
  await switchTask.value
  try await waitForFreshMode(harness.model, .aware)

  let confirmed = harness.model.listeningMode
  #expect(row(confirmed, .aware).isConfirmed)
  #expect(row(confirmed, .aware).isPending == false)
  #expect(row(confirmed, .quiet).isConfirmed == false)
  #expect(confirmed.rows.allSatisfy { $0.isEnabled })
  #expect(confirmed.error == nil)
  #expect(harness.model.listeningModeStatus.lastUpdated == modeTestDate)

  let finalPackets = await headphone.sentPackets()
  #expect(finalPackets.filter { $0.operator == .start }.count == 1)
  #expect(
    finalPackets.filter {
      $0.operator == .get && !isUnrelatedBackgroundReadAddress($0.address)
    }.count == 0)
  #expect(await headphone.currentState().currentMode == 0)  // scripted RESULT only

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelRapidDoubleTapSendsOnlyOneStart() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModeModel(clock: clock, states: [state(currentMode: 0)])
  await harness.model.panelDidAppear()
  try await waitForFreshMode(harness.model, .quiet)
  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()

  await headphone.enqueueScript(
    [
      .packet(BmapPacket(block: 31, function: 3, operator: .processing, payload: [])),
      .delay(.seconds(1)),
      .packet(BmapPacket(block: 31, function: 3, operator: .result, payload: [1])),
    ],
    for: BmapRequests.currentModeAddress,
    op: .start
  )

  let first = Task { await harness.model.selectListeningMode(.aware) }
  try await waitUntil("first switch pending") {
    harness.model.listeningModeStatus.isSwitching
      && harness.model.listeningModeStatus.pendingTarget == .aware
  }
  // Second tap while pending is ignored without issuing another START.
  await harness.model.selectListeningMode(.immersion)
  #expect(harness.model.listeningModeStatus.pendingTarget == .aware)
  #expect(harness.model.listeningModeStatus.isSwitching)
  // The pending UI state is published before the session's START reaches the
  // wire; wait for it so this count cannot race the send task under CI load.
  let startDeadline = ContinuousClock.now + .seconds(2)
  var startedPackets: [BmapPacket] = []
  while ContinuousClock.now < startDeadline {
    startedPackets = await headphone.sentPackets().filter { $0.operator == .start }
    if !startedPackets.isEmpty { break }
    try await Task.sleep(for: .milliseconds(1))
  }
  #expect(startedPackets.count == 1)

  clock.advance(by: .seconds(1))
  await first.value
  try await waitForFreshMode(harness.model, .aware)
  #expect(
    await headphone.sentPackets().filter { $0.operator == .start }.count == 1)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelTimeoutRollsBackShowsErrorAndRetryConfirms() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModeModel(clock: clock, states: [state(currentMode: 0)])
  await harness.model.panelDidAppear()
  try await waitForFreshMode(harness.model, .quiet)
  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()

  await headphone.injectFault(.silence, for: BmapRequests.currentModeAddress, op: .start)
  let switchTask = Task { await harness.model.selectListeningMode(.aware) }
  try await waitUntil("mode switch timeout timer registered") {
    harness.model.listeningModeStatus.pendingTarget == .aware
      && clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(2)))
  }
  clock.advance(by: .seconds(2))
  await switchTask.value

  // Rollback: previous confirmed Quiet remains checked, Aware is not confirmed.
  #expect(harness.model.listeningModeStatus.mode == .quiet)
  #expect(harness.model.listeningModeStatus.isStale == false)
  let failure = try #require(harness.model.listeningModeStatus.switchFailure)
  #expect(failure.target == .aware)
  #expect(failure.failure == .mismatchedMode(requested: 1, actual: 0))
  #expect(failure.isRetryable)

  let presentation = harness.model.listeningMode
  #expect(row(presentation, .quiet).isConfirmed)
  #expect(row(presentation, .aware).isConfirmed == false)
  #expect(row(presentation, .aware).isPending == false)
  let error = try #require(presentation.error)
  #expect(error.kind == .switchFailure)
  #expect(error.message == "Couldn't confirm the mode switch. Try again.")
  #expect(error.targetTitle == "Aware")
  #expect(error.detail?.contains("Aware") == true)
  #expect(error.detail?.contains("different mode") == true)
  #expect(error.showsRetry && error.isRetryEnabled && error.showsCancel)
  #expect(error.retryIdentifier == "mode.retryButton")
  #expect(error.cancelIdentifier == "mode.cancelButton")

  // One START + one read-only confirmation GET.
  let packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .start }.count == 1)
  #expect(
    packets.filter { $0.address == BmapRequests.currentModeAddress && $0.operator == .get }
      .count == 1)

  // Retry resends START and confirms with the matching RESULT.
  await harness.model.retryModeSwitch()
  try await waitForFreshMode(harness.model, .aware)
  let afterRetry = harness.model.listeningMode
  #expect(row(afterRetry, .aware).isConfirmed)
  #expect(row(afterRetry, .quiet).isConfirmed == false)
  #expect(afterRetry.error == nil)
  #expect(harness.model.listeningModeStatus.switchFailure == nil)
  #expect(await headphone.currentState().currentMode == 1)
  #expect(
    await headphone.sentPackets().filter { $0.operator == .start }.count == 2)

  // Error reply after a confirmed mode rolls back to Aware and Cancel clears row.
  await headphone.injectFault(.error(.busy), for: BmapRequests.currentModeAddress, op: .start)
  await harness.model.selectListeningMode(.immersion)
  let replyError = try #require(harness.model.listeningModeStatus.switchFailure)
  #expect(replyError.target == .immersion)
  guard case .deviceError(let detail) = replyError.failure else {
    Issue.record("expected deviceError, got \(replyError.failure)")
    await harness.model.quit()
    return
  }
  #expect(detail.contains("Busy"))
  #expect(row(harness.model.listeningMode, .aware).isConfirmed)
  #expect(row(harness.model.listeningMode, .immersion).isConfirmed == false)
  #expect(harness.model.listeningMode.error?.message == "Couldn't confirm the mode switch. Try again.")

  harness.model.dismissModeError()
  #expect(harness.model.listeningModeStatus.switchFailure == nil)
  #expect(harness.model.listeningMode.error == nil)
  #expect(row(harness.model.listeningMode, .aware).isConfirmed)
  #expect(harness.model.listeningModeStatus.isStale == false)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelModifiedUnknownCinemaAndCustomModesNeverHighlightPresets() async throws {
  let clock = VirtualClock()
  var initial = state(currentMode: 0xFF)
  initial.modeConfigs = VirtualModeConfig.defaultConfigs()
  let harness = makeLiveModeModel(clock: clock, states: [initial])
  await harness.model.panelDidAppear()
  try await waitForFreshMode(harness.model, .liveModified)

  var presentation = harness.model.listeningMode
  let modified = try #require(presentation.banner)
  #expect(modified.kind == .modified)
  #expect(modified.text == "Current mode was changed on the headphones")
  #expect(presentation.rows.allSatisfy { !$0.isConfirmed && !$0.isPending })
  #expect(presentation.error == nil)
  #expect(presentation.accessibilityLabel.contains("changed on the headphones"))
  // Presets can still be selected from a modified/unknown state.
  #expect(presentation.rows.allSatisfy { $0.isEnabled })
  #expect(presentation.refresh.isEnabled)

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.updateState { $0.currentMode = 200 }
  await harness.model.refreshMode()
  try await waitForFreshMode(harness.model, .unknown(200))
  presentation = harness.model.listeningMode
  #expect(presentation.banner?.kind == .modified)
  #expect(presentation.banner?.text == "Current mode was changed on the headphones")
  #expect(presentation.rows.allSatisfy { !$0.isConfirmed })

  // Cinema (3) and custom slots (4...10) get a neutral note, no highlight.
  await headphone.updateState { $0.currentMode = 3 }
  await harness.model.refreshMode()
  try await waitForFreshMode(harness.model, .cinema)
  presentation = harness.model.listeningMode
  #expect(presentation.banner?.kind == .otherPreset)
  #expect(presentation.banner?.text.contains("Cinema") == true)
  #expect(presentation.rows.allSatisfy { !$0.isConfirmed })

  await headphone.updateState { $0.currentMode = 5 }
  await harness.model.refreshMode()
  try await waitForFreshMode(harness.model, .custom(5))
  presentation = harness.model.listeningMode
  #expect(presentation.banner?.kind == .otherPreset)
  #expect(presentation.banner?.text.contains("Custom 5") == true)
  #expect(presentation.rows.allSatisfy { !$0.isConfirmed })

  // Explicit refresh is read-only: no START was ever sent.
  let packets = await headphone.sentPackets()
  #expect(packets.contains { $0.address == BmapRequests.currentModeAddress && $0.operator == .get })
  #expect(
    packets.contains { $0.address == BmapRequests.currentModeAddress && $0.operator == .start }
      == false)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelExplicitRefreshUpdatesAfterSimulatorModeChange() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModeModel(clock: clock, states: [state(currentMode: 0)])
  await harness.model.panelDidAppear()
  try await waitForFreshMode(harness.model, .quiet)
  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()

  await headphone.updateState { $0.currentMode = 2 }
  await harness.model.refreshMode()
  try await waitForFreshMode(harness.model, .immersion)
  #expect(row(harness.model.listeningMode, .immersion).isConfirmed)
  #expect(row(harness.model.listeningMode, .quiet).isConfirmed == false)
  let packets = await headphone.sentPackets()
  // QC-14: refreshing into Immersion also performs a read-only resolution
  // (fresh 31.3 GET + 5.15 GET), for three read-only GETs total. QC-16's
  // background Audio Sources read GETs are filtered out of this mode-focused
  // count.
  let modeAndImmersiveGETs = packets.filter {
    $0.operator == .get
      && ($0.address == BmapRequests.currentModeAddress
        || $0.address == BmapRequests.spatialGen1Address)
  }
  // Panel appearance/background refresh scheduling can queue an additional
  // read-only mode refresh on loaded CI runners; require at least the explicit
  // refresh + Immersive resolution reads.
  #expect(modeAndImmersiveGETs.count >= 3)
  #expect(packets.contains { $0.address == BmapRequests.currentModeAddress && $0.operator == .get })
  #expect(packets.contains { $0.address == BmapRequests.spatialGen1Address && $0.operator == .get })
  #expect(packets.filter { $0.operator == .start }.count == 0)
  #expect(packets.allSatisfy { $0.operator == .get })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelDisconnectReconnectMarksModeUnavailableThenRefreshes() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModeModel(
    clock: clock,
    states: [state(currentMode: 0), state(currentMode: 2)]
  )
  await harness.model.panelDidAppear()
  try await waitForFreshMode(harness.model, .quiet)

  let first = try #require(harness.factory.headphone(at: 0))
  await first.dropConnection()
  // Reconnect is immediate with VirtualHeadphone; the intermediate
  // reconnecting/unavailable transition is verified deterministically with
  // FakeSession below. Here we verify the reconnected ready link re-reads mode.
  try await waitUntil("reconnected and refreshed mode", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.factory.callCount == 2
      && harness.model.listeningModeStatus.mode == .immersion
      && !harness.model.listeningModeStatus.isStale
      && !harness.model.isRefreshingMode
  }
  #expect(harness.model.listeningModeStatus.failure == nil)
  #expect(row(harness.model.listeningMode, .immersion).isConfirmed)
  #expect(row(harness.model.listeningMode, .quiet).isConfirmed == false)
  #expect(harness.model.listeningMode.rows.allSatisfy { $0.isEnabled })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

// MARK: - FakeSession state-machine semantics

@MainActor
@Test func initialReadFailureShowsUnavailableErrorWithRetryAndRecovers() async throws {
  let fake = FakeSession()
  await fake.enqueueModeReadOutcome(.failure(.timeout))
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { modeTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }

  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitUntil("initial mode read failure applied") {
    model.listeningModeStatus.failure == .timeout && !model.isRefreshingMode
  }

  let presentation = model.listeningMode
  #expect(presentation.isUnavailable)
  #expect(presentation.statusMessage == "Listening mode unavailable")
  #expect(presentation.showsLoading == false)
  #expect(presentation.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  #expect(presentation.refresh.isEnabled)
  let error = try #require(presentation.error)
  #expect(error.kind == .readFailure)
  #expect(error.message == "Couldn't read the listening mode. Try again.")
  #expect(error.detail == "request timed out")
  #expect(error.targetTitle == nil)
  #expect(error.showsRetry && error.isRetryEnabled && error.showsCancel)
  #expect(error.retryIdentifier == "mode.retryButton")
  #expect(await fake.count(of: "readMode") == 1)

  // Retry (no switch failure -> refresh) recovers with a confirmed mode.
  await fake.enqueueModeReadOutcome(
    .success(ModeReadResult(mode: .immersion, connectionGeneration: 1))
  )
  await model.retryListeningMode()
  try await waitUntil("mode recovery applied") {
    model.listeningModeStatus.mode == .immersion && !model.isRefreshingMode
  }
  #expect(model.listeningModeStatus.failure == nil)
  #expect(row(model.listeningMode, .immersion).isConfirmed)
  #expect(model.listeningMode.error == nil)
  #expect(await fake.count(of: "readMode") == 2)
  await fake.finish()
}

@MainActor
@Test func modeSwitchFailureRollsBackAndCancelRestoresWithoutError() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { modeTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitUntil("quiet confirmed") {
    model.listeningModeStatus.mode == .quiet && !model.isRefreshingMode
  }
  await fake.setModeSwitchesManual(true)
  let baseline = await fake.count(of: "selectMode")

  let switchTask = Task { await model.selectListeningMode(.aware) }
  try await waitUntil("switch pending") {
    model.listeningModeStatus.pendingTarget == .aware
      && model.listeningModeStatus.isSwitching
  }
  try await waitForPendingModeSwitches(fake)
  #expect(await fake.resolveNextPendingModeSwitch(
    .failure(.mismatchedMode(requested: 1, actual: 2))))
  await switchTask.value

  #expect(model.listeningModeStatus.mode == .quiet)
  #expect(model.listeningModeStatus.isSwitching == false)
  #expect(model.listeningModeStatus.pendingTarget == nil)
  #expect(model.listeningModeStatus.switchFailure?.target == .aware)
  #expect(model.listeningModeStatus.switchFailure?.failure == .mismatchedMode(requested: 1, actual: 2))
  #expect(row(model.listeningMode, .quiet).isConfirmed)
  #expect(row(model.listeningMode, .aware).isConfirmed == false)
  #expect(model.listeningMode.error?.kind == .switchFailure)
  #expect(model.listeningMode.error?.message == "Couldn't confirm the mode switch. Try again.")

  // Matching push and rollback hazards: a mismatched push during a pending
  // switch never confirms the target; a matching push may confirm it.
  await fake.setModeSwitchesManual(true)
  let secondTask = Task { await model.selectListeningMode(.aware) }
  try await waitUntil("second switch pending") {
    model.listeningModeStatus.pendingTarget == .aware
  }
  await fake.emitModePush(.immersion, generation: 1)
  for _ in 0..<20 {
    await Task.yield()
  }
  #expect(model.listeningModeStatus.pendingTarget == .aware)
  #expect(model.listeningModeStatus.mode == .quiet)
  #expect(row(model.listeningMode, .immersion).isConfirmed == false)

  await fake.emitModePush(.aware, generation: 1)
  try await waitUntil("matching push confirmed target") {
    model.listeningModeStatus.mode == .aware
      && model.listeningModeStatus.pendingTarget == nil
  }
  #expect(model.listeningModeStatus.isSwitching)
  #expect(row(model.listeningMode, .aware).isConfirmed)
  #expect(row(model.listeningMode, .aware).isPending == false)
  #expect(model.listeningMode.rows.allSatisfy { !$0.isEnabled })
  #expect(await fake.resolveNextPendingModeSwitch(
    .success(ModeSwitchResult(
      requestedIndex: 1, mode: .aware, connectionGeneration: 1, confirmedByFreshRead: false))))
  await secondTask.value
  #expect(model.listeningModeStatus.isSwitching == false)
  #expect(row(model.listeningMode, .aware).isConfirmed)

  // Non-retryable failure disables Retry and Cancel clears the inline error.
  await fake.enqueueModeSwitchOutcome(.failure(.cancelled))
  await model.selectListeningMode(.immersion)
  #expect(model.listeningModeStatus.mode == .aware)
  let cancelledError = try #require(model.listeningMode.error)
  #expect(cancelledError.kind == .switchFailure)
  #expect(cancelledError.detail?.contains("cancelled") == true)
  #expect(cancelledError.isRetryEnabled == false)
  let beforeRetry = await fake.count(of: "selectMode")
  await model.retryModeSwitch()
  #expect(await fake.count(of: "selectMode") == beforeRetry)
  #expect(beforeRetry == baseline + 3)

  model.dismissModeError()
  #expect(model.listeningModeStatus.switchFailure == nil)
  #expect(model.listeningMode.error == nil)
  #expect(row(model.listeningMode, .aware).isConfirmed)
  await fake.finish()
}

@MainActor
@Test func staleOutOfOrderModeReadAndOldGenerationPushAreIgnored() async throws {
  let fake = FakeSession()
  await fake.setModeReadsManual(true)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { modeTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")

  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitUntil("generation 1 mode read pending") {
    model.isRefreshingMode
  }
  try await waitForPendingModeReads(fake)

  // Reconnect while the generation 1 read is still in flight.
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting") { model.state == .reconnecting(attempt: 1) }
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 2)
  try await waitUntil("ready generation 2 mirrored") {
    if case .ready = model.state { return model.listeningModeStatus.isStale }
    return false
  }
  // Old generation result arrives late: must not overwrite state.
  #expect(await fake.resolveNextPendingModeRead(
    .success(ModeReadResult(mode: .aware, connectionGeneration: 1))))
  try await waitForPendingModeReads(fake)
  #expect(model.listeningModeStatus.mode != .aware)
  #expect(row(model.listeningMode, .aware).isConfirmed == false)

  #expect(await fake.resolveNextPendingModeRead(
    .success(ModeReadResult(mode: .immersion, connectionGeneration: 2))))
  try await waitUntil("generation 2 mode applied") {
    model.listeningModeStatus.mode == .immersion && !model.isRefreshingMode
  }
  #expect(row(model.listeningMode, .immersion).isConfirmed)
  #expect(model.listeningModeStatus.lastUpdated == modeTestDate)

  // Old-generation push ignored; current-generation pushes apply.
  await fake.emitModePush(.aware, generation: 1)
  for _ in 0..<20 {
    await Task.yield()
  }
  #expect(model.listeningModeStatus.mode == .immersion)

  await fake.emitModePush(.quiet, generation: 2)
  try await waitUntil("current generation push applied") {
    model.listeningModeStatus.mode == .quiet
  }
  #expect(model.listeningModeStatus.lastUpdated == modeTestDate)
  #expect(row(model.listeningMode, .quiet).isConfirmed)

  await fake.emitModePush(.liveModified, generation: 2)
  try await waitUntil("live modified push applied") {
    model.listeningModeStatus.mode == .liveModified
  }
  #expect(model.listeningMode.banner?.kind == .modified)
  #expect(model.listeningMode.rows.allSatisfy { !$0.isConfirmed })
  await fake.finish()
}

@MainActor
@Test func reconnectAndDisconnectMarkModeUnavailableThenReconnectRefreshes() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { modeTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitUntil("quiet confirmed") {
    model.listeningModeStatus.mode == .quiet && !model.isRefreshingMode
  }

  await fake.emit(state: .reconnecting(attempt: 2), connectionGeneration: 0)
  try await waitUntil("reconnecting mirrored") {
    model.state == .reconnecting(attempt: 2)
  }
  #expect(model.listeningModeStatus.isStale)
  #expect(model.listeningModeStatus.failure == .notReady)
  #expect(model.listeningModeStatus.switchFailure == nil)
  #expect(model.listeningModeStatus.pendingTarget == nil)
  #expect(model.listeningModeStatus.isSwitching == false)
  let unavailable = model.listeningMode
  #expect(unavailable.isUnavailable)
  #expect(unavailable.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  #expect(unavailable.refresh.isEnabled == false)
  #expect(unavailable.statusMessage == "Connect to your headphones to change the listening mode.")

  // Reconnect with a new generation refreshes the mode to the new reading.
  await fake.enqueueModeReadOutcome(
    .success(ModeReadResult(mode: .immersion, connectionGeneration: 2))
  )
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 2)
  try await waitUntil("reconnected immersion mode fresh") {
    model.listeningModeStatus.mode == .immersion
      && !model.listeningModeStatus.isStale
      && !model.isRefreshingMode
  }
  #expect(model.listeningModeStatus.failure == nil)
  #expect(row(model.listeningMode, .immersion).isConfirmed)
  #expect(model.listeningMode.rows.allSatisfy { $0.isEnabled })

  // Explicit disconnect clears the confirmed highlight and pending/error UI.
  await model.disconnect()
  #expect(await fake.count(of: "deactivate") == 1)
  #expect(model.listeningModeStatus.isStale)
  #expect(model.listeningModeStatus.pendingTarget == nil)
  #expect(model.listeningModeStatus.switchFailure == nil)
  #expect(model.listeningMode.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  await fake.finish()
}

@MainActor
@Test func productIDChangeClearsOldModeUntilFreshRead() async throws {
  let fake = FakeSession()
  await fake.setModeReadsManual(true)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { modeTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let firstInfo = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(firstInfo), deviceInfo: firstInfo, connectionGeneration: 1)
  try await waitForPendingModeReads(fake)
  #expect(await fake.resolveNextPendingModeRead(
    .success(ModeReadResult(mode: .quiet, connectionGeneration: 1))))
  try await waitUntil("first product mode fresh") {
    model.listeningModeStatus.mode == .quiet && !model.isRefreshingMode
  }

  let secondInfo = DeviceInfo(productID: 0x4082, variant: 1, firmware: "2.0.0")
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting") { model.state == .reconnecting(attempt: 1) }
  await fake.emit(state: .ready(secondInfo), deviceInfo: secondInfo, connectionGeneration: 2)
  try await waitUntil("second product ready and old mode cleared") {
    if case .ready(let info) = model.state {
      return info.productID == 0x4082 && model.listeningModeStatus.mode == nil
    }
    return false
  }
  #expect(model.listeningMode.rows.allSatisfy { !$0.isConfirmed })

  try await waitForPendingModeReads(fake)
  #expect(await fake.resolveNextPendingModeRead(
    .success(ModeReadResult(mode: .immersion, connectionGeneration: 2))))
  try await waitUntil("second product mode fresh") {
    model.listeningModeStatus.mode == .immersion && !model.isRefreshingMode
  }
  #expect(row(model.listeningMode, .immersion).isConfirmed)
  #expect(row(model.listeningMode, .quiet).isConfirmed == false)
  await fake.finish()
}

@MainActor
@Test func panelOpenDebouncesBothBatteryAndModeRefreshAndCancelsOnClose() async throws {
  let clock = VirtualClock()
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: .milliseconds(200),
    now: { modeTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitUntil("ready battery and mode fresh") {
    guard case .ready = model.state else { return false }
    return model.battery.percent == 80 && !model.battery.isStale
      && model.listeningModeStatus.mode == .quiet && !model.isRefreshingMode
  }
  let batteryBaseline = await fake.count(of: "readBattery")
  let modeBaseline = await fake.count(of: "readMode")
  #expect(batteryBaseline == 1)
  #expect(modeBaseline == 1)

  await model.panelDidAppear()
  #expect(await fake.count(of: "readBattery") == batteryBaseline)
  #expect(await fake.count(of: "readMode") == modeBaseline)
  let debounceNanos = VirtualClock.nanoseconds(.milliseconds(200))
  try await waitUntil("single shared debounce sleeper registered") {
    clock.sleeperCount == 1 && clock.hasSleeper(deadline: debounceNanos)
  }
  clock.advance(by: .milliseconds(200))
  try await waitForBatteryReadCount(fake, atLeast: batteryBaseline + 1)
  try await waitForModeReadCount(fake, atLeast: modeBaseline + 1)
  #expect(await fake.count(of: "readBattery") == batteryBaseline + 1)

  // Closing before the debounce fires cancels both pending refreshes.
  await model.panelDidDisappear()
  await model.panelDidAppear()
  await model.panelDidDisappear()
  clock.advance(by: .seconds(2))
  for _ in 0..<20 {
    await Task.yield()
  }
  #expect(await fake.count(of: "readBattery") == batteryBaseline + 1)
  #expect(await fake.count(of: "readMode") == modeBaseline + 1)
  await fake.finish()
}

@MainActor
@Test func switchNotReadyInvalidIndexAndAlreadyConfirmedAreIgnored() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  #expect(model.listeningMode.isUnavailable)
  #expect(model.listeningMode.statusMessage == "Connect to your headphones to change the listening mode.")
  #expect(model.listeningMode.rows.allSatisfy { !$0.isEnabled && !$0.isConfirmed })
  #expect(model.listeningMode.refresh.isEnabled == false)

  await model.selectListeningMode(.aware)
  await model.selectListeningMode(index: 3)
  await model.selectListeningMode(index: 0xFF)
  #expect(await fake.count(of: "selectMode") == 0)

  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitUntil("quiet confirmed") {
    model.listeningModeStatus.mode == .quiet && !model.isRefreshingMode
  }
  // Selecting the already confirmed preset or an unsupported index is a no-op.
  await model.selectListeningMode(.quiet)
  await model.selectListeningMode(index: 3)
  await model.selectListeningMode(index: 4)
  await model.selectListeningMode(index: 0xFF)
  #expect(await fake.count(of: "selectMode") == 0)
  #expect(await fake.selectedModeIndices() == [])
  #expect(model.listeningModeStatus.mode == .quiet)
  await fake.finish()
}

@MainActor
@Test func modePushUpdatesConfirmedStateAndScrollsGenerationRules() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { modeTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 5)
  try await waitUntil("quiet confirmed") {
    model.listeningModeStatus.mode == .quiet && !model.isRefreshingMode
  }

  // Current generation push updates the confirmed row.
  await fake.emitModePush(.aware, generation: 5)
  try await waitUntil("aware push applied") {
    model.listeningModeStatus.mode == .aware
  }
  #expect(row(model.listeningMode, .aware).isConfirmed)
  #expect(model.listeningModeStatus.lastUpdated == modeTestDate)
  #expect(model.listeningModeStatus.failure == nil)

  // Old-generation push ignored while ready; push while reconnecting ignored too.
  await fake.emitModePush(.immersion, generation: 4)
  for _ in 0..<20 {
    await Task.yield()
  }
  #expect(model.listeningModeStatus.mode == .aware)

  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting") { model.state == .reconnecting(attempt: 1) }
  await fake.emitModePush(.immersion, generation: 5)
  for _ in 0..<20 {
    await Task.yield()
  }
  #expect(model.listeningModeStatus.mode == .aware)
  #expect(model.listeningModeStatus.isStale)
  #expect(model.listeningMode.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  await fake.finish()
}


/// Read-only background refreshes (battery, charging, audio sources) are
/// unrelated to mode-switch wire assertions.
private func isUnrelatedBackgroundReadAddress(_ address: BmapAddress) -> Bool {
  isAudioSourcesReadAddress(address) || address == BmapRequests.eqAddress
    || address == BmapRequests.spatialGen1Address
}

private func isAudioSourcesReadAddress(_ address: BmapAddress) -> Bool {
  address == BmapRequests.batteryAddress
    || address == BmapRequests.chargingAddress
    || address == BmapRequests.hostListAddress
    || address == BmapRequests.hostInfoAddress
    || address == BmapRequests.localAddressAddress
    || address == BmapRequests.activeSourceAddress
}
