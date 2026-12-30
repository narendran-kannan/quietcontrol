import BmapCore
import BmapLink
import BmapSession
import Foundation
import QuietControlAutomation
import Testing

@testable import QuietControl

@MainActor
private final class PanelShowRecorder {
  private(set) var showCount = 0
  func recordShow() {
    showCount += 1
  }
}

private final class LockedStringLog: @unchecked Sendable {
  private let lock = NSLock()
  private var entries: [String] = []

  func append(_ entry: String) {
    lock.lock()
    entries.append(entry)
    lock.unlock()
  }

  var all: [String] {
    lock.lock()
    defer { lock.unlock() }
    return entries
  }
}

@MainActor
private func waitUntilAsync(
  _ description: String,
  timeout: Duration = .seconds(30),
  condition: @escaping @MainActor () async -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await condition() {
      return
    }
    try await Task.sleep(for: .milliseconds(1))
  }
  throw QuietControlTestTimeout(message: description)
}

private func readyDeviceInfo(productID: UInt16 = 0x4066, name: String = "Test Headphones")
  -> DeviceInfo
{
  DeviceInfo(
    productID: productID,
    variant: 0,
    firmware: "1.0.0+test",
    diagnostics: LinkDiagnostics(advertisedName: name)
  )
}

private func readySnapshot(
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1
) -> SessionSnapshot {
  let info = readyDeviceInfo(productID: productID)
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
private func waitForInitialReadyRefresh(_ model: AppModel, expected: ListeningMode = .quiet) async throws {
  try await waitUntilAsync("model ready + fresh initial mode", timeout: .seconds(30)) {
    if case .ready = model.state {
      return model.listeningModeStatus.mode == expected
        && !model.listeningModeStatus.isStale
        && model.listeningModeStatus.failure == nil
        && !model.isRefreshingMode
        && !model.isRefreshingBattery
    }
    return false
  }
}

@MainActor
private func waitForModeSwitchCall(_ fake: FakeSession, atLeast count: Int) async throws {
  try await waitUntilAsync("selectMode called \(count)x", timeout: .seconds(30)) {
    await fake.count(of: "selectMode") >= count
  }
}

@MainActor
private func waitForPendingSwitch(_ fake: FakeSession, atLeast count: Int = 1) async throws {
  try await waitUntilAsync("pending mode switch >= \(count)", timeout: .seconds(30)) {
    await fake.pendingModeSwitchCount() >= count
  }
}

@MainActor
private func waitForPendingModeRead(_ fake: FakeSession, atLeast count: Int = 1) async throws {
  try await waitUntilAsync("pending mode read >= \(count)", timeout: .seconds(30)) {
    await fake.pendingModeReadCount() >= count
  }
}

private func successSwitch(_ index: UInt8, generation: UInt64 = 1) -> FakeModeSwitchOutcome {
  .success(
    ModeSwitchResult(
      requestedIndex: index,
      mode: ListeningModePreset(index: index)!.listeningMode,
      connectionGeneration: generation,
      confirmedByFreshRead: false
    )
  )
}

// MARK: - Invalid/unknown/unsupported URLs

@MainActor
@Test func invalidUnknownAndUnsupportedURLsAreLoggedIgnoredAndNeverTouchSession() async throws {
  let fake = FakeSession()
  let log = LockedStringLog()
  let presenter = PanelShowRecorder()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    panelPresenter: { presenter.recordShow() },
    terminator: {},
    log: { log.append($0) }
  )

  let cases: [(String, ControlURLHandlingOutcome)] = [
    ("quietcontrol://mode/cinema", .ignoredUnknown(reason: "unknown listening mode 'cinema'")),
    ("quietcontrol://mode/aware?announce=maybe", .ignoredMalformed(reason: "announce must be 0 or 1")),
    ("quietcontrol://eq/bass", .ignoredUnsupported(namespace: "eq")),
    ("quietcontrol://immersive/still", .ignoredUnsupported(namespace: "immersive")),
    ("quietcontrol://rule/meeting/enable", .ignoredUnsupported(namespace: "rule")),
    ("quietcontrol://unknown", .ignoredUnknown(reason: "unknown host 'unknown'")),
    ("quietcontrol://mode/%ZZ", .ignoredMalformed(reason: "invalid percent-encoding")),
    ("https://example.com/mode/aware", .ignoredMalformed(reason: "URL scheme must be quietcontrol://")),
    ("garbage", .ignoredMalformed(reason: "not a valid URL")),
  ]
  for (raw, expected) in cases {
    let outcome = model.handle(controlURLString: raw)
    #expect(outcome == expected, "outcome for \(raw)")
    #expect(!outcome.isHandled)
  }
  let malformedURL = URL(string: "quietcontrol://mode/aware?announce=2")!
  #expect(model.handle(controlURL: malformedURL) == .ignoredMalformed(reason: "announce must be 0 or 1"))
  #expect(model.handle(url: malformedURL).isHandled == false)

  #expect(presenter.showCount == 0)
  #expect(await fake.recordedCalls().isEmpty)
  #expect(log.all.count == cases.count + 2)
  #expect(log.all.contains { $0.contains("unsupported URL intent 'eq'") })
  #expect(log.all.contains { $0.contains("unknown listening mode 'cinema'") })
  #expect(log.all.contains { $0.contains("malformed URL") })
  await fake.finish()
}

// MARK: - Ready mode switch / announce / no redundant START

@MainActor
@Test func readyModeURLUsesPendingConfirmedPathAndNeverOptimisticallyConfirms() async throws {
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let log = LockedStringLog()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    log: { log.append($0) }
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)
  await fake.setModeSwitchesManual(true)

  let outcome = model.handle(controlURL: ControlURLBuilder.modeURL(.aware))
  #expect(outcome == .handledMode(.aware, announce: false))
  try await waitForPendingSwitch(fake)

  // Same pending pended/confirmed flow as a UI tap: target pending, Quiet stays
  // confirmed until the session RESULT arrives.
  #expect(model.listeningModeStatus.isSwitching)
  #expect(model.listeningModeStatus.pendingTarget == .aware)
  #expect(model.listeningModeStatus.freshPreset == .quiet)
  #expect(model.listeningModeStatus.switchFailure == nil)
  #expect(await fake.selectedModeIndices() == [1])
  #expect(await fake.selectedModeAnnouncements() == [false])

  #expect(await fake.resolveNextPendingModeSwitch(successSwitch(1)))
  try await waitUntilAsync("aware confirmed after URL switch", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset == .aware && !model.listeningModeStatus.isSwitching
  }
  #expect(model.listeningModeStatus.mode == .aware)
  #expect(log.all.contains { $0.contains("Queued URL mode intent: aware") })
  await fake.finish()
}

@MainActor
@Test func urlAnnounceParameterIsPassedThroughToSession() async throws {
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)
  await fake.setModeSwitchesManual(true)

  let outcome = model.handle(controlURL: ControlURLBuilder.modeURL(.immersion, announce: true))
  #expect(outcome == .handledMode(.immersion, announce: true))
  try await waitForPendingSwitch(fake)
  #expect(await fake.selectedModeIndices() == [2])
  #expect(await fake.selectedModeAnnouncements() == [true])
  #expect(await fake.resolveNextPendingModeSwitch(successSwitch(2)))
  try await waitUntilAsync("immersion confirmed", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset == .immersion && !model.listeningModeStatus.isSwitching
  }
  await fake.finish()
}

@MainActor
@Test func urlModeMatchesAlreadyConfirmedPresetIsNoOpWithoutStart() async throws {
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)

  let outcome = model.handle(controlURL: ControlURLBuilder.modeURL(.quiet))
  #expect(outcome == .handledMode(.quiet, announce: false))
  try await Task.sleep(for: .milliseconds(30))
  #expect(await fake.count(of: "selectMode") == 0)
  #expect(model.listeningModeStatus.freshPreset == .quiet)
  await fake.finish()
}

// MARK: - Idle launch / pending until ready / auto-refresh in flight

@MainActor
@Test func idleModeURLActivatesAndAppliesAfterReadyEvenWhileAutoRefreshIsInFlight() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitUntilAsync("initial idle mirrored") { model.state == .idle }
  await fake.setModeReadsManual(true)

  let outcome = model.handle(controlURL: ControlURLBuilder.modeURL(.aware))
  #expect(outcome == .handledMode(.aware, announce: false))
  try await waitUntilAsync("session activated by URL mode intent", timeout: .seconds(30)) {
    await fake.count(of: "activate") == 1
  }
  // Not ready yet: no premature START or refresh.
  #expect(await fake.count(of: "selectMode") == 0)
  #expect(model.listeningModeStatus.mode == nil)

  await fake.emit(
    state: .ready(readyDeviceInfo()),
    deviceInfo: readyDeviceInfo(),
    capabilities: DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: "1.0.0+test"),
    connectionGeneration: 1
  )
  try await waitForPendingModeRead(fake)
  // The ready auto-refresh is in flight; the pending URL intent must wait and
  // not be dropped by the refresh guard.
  #expect(await fake.count(of: "selectMode") == 0)

  #expect(
    await fake.resolveNextPendingModeRead(
      .success(ModeReadResult(mode: .quiet, connectionGeneration: 1))))
  try await waitForModeSwitchCall(fake, atLeast: 1)
  #expect(await fake.selectedModeIndices() == [1])
  #expect(await fake.selectedModeAnnouncements() == [false])
  try await waitUntilAsync("pending URL aware confirmed", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset == .aware && !model.listeningModeStatus.isSwitching
  }
  await fake.finish()
}

@MainActor
@Test func pendingURLIntentSurvivesConnectingAndReconnectingUntilReady() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitUntilAsync("initial idle mirrored") { model.state == .idle }
  await fake.setModeSwitchesManual(true)

  #expect(model.handle(controlURL: ControlURLBuilder.modeURL(.immersion)).isHandled)
  try await waitUntilAsync("activate called") { await fake.count(of: "activate") == 1 }

  await fake.emit(state: .connecting)
  try await waitUntilAsync("connecting mirrored") { model.state == .connecting }
  await fake.emit(state: .reconnecting(attempt: 1))
  try await waitUntilAsync("reconnecting mirrored") {
    model.state == .reconnecting(attempt: 1)
  }
  #expect(await fake.count(of: "selectMode") == 0)

  await fake.emit(
    state: .ready(readyDeviceInfo()),
    deviceInfo: readyDeviceInfo(),
    capabilities: DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: "1.0.0+test"),
    connectionGeneration: 3
  )
  try await waitForPendingSwitch(fake)
  #expect(await fake.selectedModeIndices() == [2])
  #expect(await fake.resolveNextPendingModeSwitch(successSwitch(2, generation: 3)))
  try await waitUntilAsync("immersion confirmed after reconnect", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset == .immersion && !model.listeningModeStatus.isSwitching
  }
  await fake.finish()
}

@MainActor
@Test func pendingURLIntentIsClearedOnFailureAndDisconnect() async throws {
  // Failure before ready clears the pending intent.
  let failFake = FakeSession()
  let failModel = AppModel(
    session: failFake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitUntilAsync("idle") { failModel.state == .idle }
  #expect(failModel.handle(controlURL: ControlURLBuilder.modeURL(.aware)).isHandled)
  try await waitUntilAsync("activate") { await failFake.count(of: "activate") == 1 }
  await failFake.emit(state: .connecting)
  try await waitUntilAsync("connecting") { failModel.state == .connecting }
  await failFake.emit(
    state: .failed(.connectionFailed("boom")),
    lastError: .connectionFailed("boom"))
  try await waitUntilAsync("failed state mirrored") {
    failModel.state == .failed(.connectionFailed("boom"))
  }
  await failFake.emit(
    state: .ready(readyDeviceInfo()),
    deviceInfo: readyDeviceInfo(),
    capabilities: DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: "1.0.0+test"),
    connectionGeneration: 2
  )
  try await waitUntilAsync("ready after failed") {
    if case .ready = failModel.state { return true }
    return false
  }
  try await Task.sleep(for: .milliseconds(40))
  #expect(await failFake.count(of: "selectMode") == 0)
  await failFake.finish()

  // Explicit disconnect clears a pending intent queued during auto-refresh.
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)
  await fake.setModeReadsManual(true)
  let refreshTask = Task { await model.refreshMode() }
  try await waitForPendingModeRead(fake)
  #expect(model.isRefreshingMode)

  #expect(model.handle(controlURL: ControlURLBuilder.modeURL(.aware)).isHandled)
  try await Task.sleep(for: .milliseconds(20))
  #expect(await fake.count(of: "selectMode") == 0)

  await model.disconnect()
  #expect(await fake.count(of: "deactivate") == 1)
  #expect(
    await fake.resolveNextPendingModeRead(
      .success(ModeReadResult(mode: .quiet, connectionGeneration: 1))))
  await refreshTask.value
  try await Task.sleep(for: .milliseconds(40))
  #expect(await fake.count(of: "selectMode") == 0)
  await fake.finish()
}

@MainActor
@Test func reconnectAfterReadyDropClearsPendingIntent() async throws {
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)
  await fake.setModeReadsManual(true)
  let refreshTask = Task { await model.refreshMode() }
  try await waitForPendingModeRead(fake)
  #expect(model.handle(controlURL: ControlURLBuilder.modeURL(.immersion)).isHandled)
  try await Task.sleep(for: .milliseconds(20))

  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 1)
  try await waitUntilAsync("reconnecting") { model.state == .reconnecting(attempt: 1) }
  #expect(
    await fake.resolveNextPendingModeRead(
      .success(ModeReadResult(mode: .quiet, connectionGeneration: 1))))
  await refreshTask.value
  await fake.emit(
    state: .ready(readyDeviceInfo()),
    deviceInfo: readyDeviceInfo(),
    capabilities: DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: "1.0.0+test"),
    connectionGeneration: 2
  )
  try await waitUntilAsync("ready again") {
    if case .ready = model.state { return true }
    return false
  }
  try await Task.sleep(for: .milliseconds(40))
  #expect(await fake.count(of: "selectMode") == 0)
  await fake.finish()
}

// MARK: - Rapid URL switches / single flight

@MainActor
@Test func rapidURLSwitchesAreSingleFlightAndLatestWins() async throws {
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)
  await fake.setModeSwitchesManual(true)

  #expect(model.handle(controlURL: ControlURLBuilder.modeURL(.aware)) == .handledMode(.aware, announce: false))
  try await waitForPendingSwitch(fake)
  #expect(await fake.selectedModeIndices() == [1])
  #expect(await fake.count(of: "selectMode") == 1)

  // Second URL while the first switch is in flight: latest wins, no overlap.
  #expect(
    model.handle(controlURL: ControlURLBuilder.modeURL(.immersion)) == .handledMode(.immersion, announce: false))
  try await Task.sleep(for: .milliseconds(20))
  #expect(await fake.count(of: "selectMode") == 1)
  #expect(await fake.pendingModeSwitchCount() == 1)

  #expect(await fake.resolveNextPendingModeSwitch(successSwitch(1)))
  try await waitForModeSwitchCall(fake, atLeast: 2)
  #expect(await fake.selectedModeIndices() == [1, 2])
  #expect(await fake.selectedModeAnnouncements() == [false, false])
  try await waitForPendingSwitch(fake)
  #expect(await fake.resolveNextPendingModeSwitch(successSwitch(2)))
  try await waitUntilAsync("latest URL intent confirmed", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset == .immersion && !model.listeningModeStatus.isSwitching
  }
  await fake.finish()
}

@MainActor
@Test func URLIntentsQueuedDuringRefreshUseLatestOnly() async throws {
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)
  await fake.setModeReadsManual(true)
  let refreshTask = Task { await model.refreshMode() }
  try await waitForPendingModeRead(fake)

  #expect(model.handle(controlURL: ControlURLBuilder.modeURL(.aware)).isHandled)
  #expect(model.handle(controlURL: ControlURLBuilder.modeURL(.immersion)).isHandled)
  try await Task.sleep(for: .milliseconds(20))
  #expect(await fake.count(of: "selectMode") == 0)

  #expect(
    await fake.resolveNextPendingModeRead(
      .success(ModeReadResult(mode: .quiet, connectionGeneration: 1))))
  await refreshTask.value
  try await waitForModeSwitchCall(fake, atLeast: 1)
  #expect(await fake.selectedModeIndices() == [2])
  try await waitUntilAsync("immersion selected from latest queued URL", timeout: .seconds(30)) {
    model.listeningModeStatus.freshPreset == .immersion && !model.listeningModeStatus.isSwitching
  }
  await fake.finish()
}

// MARK: - Status intent / panel presenter

@MainActor
@Test func statusURLShowsPanelRefreshesReadyStateAndFlushesPendingPresenter() async throws {
  let fake = FakeSession(initialSnapshot: readySnapshot())
  let presenter = PanelShowRecorder()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitForInitialReadyRefresh(model, expected: .quiet)
  let batteryReadsBefore = await fake.count(of: "readBattery")
  let modeReadsBefore = await fake.count(of: "readMode")

  // No presenter installed yet: status request is remembered and flushed once
  // the menu-bar controller installs the presenter.
  #expect(model.handle(controlURL: ControlURLBuilder.statusURL()) == .handledStatus)
  #expect(presenter.showCount == 0)
  model.setPanelPresenter { presenter.recordShow() }
  #expect(presenter.showCount == 1)

  try await waitUntilAsync("status refresh read battery + mode", timeout: .seconds(30)) {
    let batteryOK = await fake.count(of: "readBattery") > batteryReadsBefore
    let modeOK = await fake.count(of: "readMode") > modeReadsBefore
    return batteryOK && modeOK
  }
  await fake.finish()

  // Idle status still shows the panel without touching the session directly.
  let idleFake = FakeSession()
  let idlePresenter = PanelShowRecorder()
  let idleModel = AppModel(
    session: idleFake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    panelPresenter: { idlePresenter.recordShow() },
    terminator: {}
  )
  try await waitUntilAsync("idle") { idleModel.state == .idle }
  #expect(idleModel.handle(controlURL: ControlURLBuilder.statusURL()) == .handledStatus)
  #expect(idlePresenter.showCount == 1)
  try await Task.sleep(for: .milliseconds(20))
  #expect(await idleFake.recordedCalls().isEmpty)
  await idleFake.finish()
}

// MARK: - About acknowledgements action

@MainActor
@Test func openAcknowledgementsUsesThirdPartyNoticesURL() async throws {
  let opener = FakeURLOpener()
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: opener,
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  model.openAcknowledgements()
  #expect(
    opener.openedURLs.map(\.absoluteString)
      == ["https://github.com/narendran-kannan/quietcontrol/blob/main/THIRD_PARTY_NOTICES.md"])
  await fake.finish()
}
