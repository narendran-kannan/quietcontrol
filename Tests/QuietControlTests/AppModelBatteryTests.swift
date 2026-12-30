import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let testBatteryDate = Date(timeIntervalSince1970: 1_700_000_000)

@MainActor
private func makeLiveModel(
  clock: VirtualClock,
  states: [VirtualHeadphoneState] = [],
  batteryDebounce: Duration = .milliseconds(200),
  now: @escaping @Sendable () -> Date = { testBatteryDate }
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
    drainWindow: .zero,
    idleTimeout: .seconds(3600)
  )
  let session = HeadphoneSession(
    connectionFactory: factory,
    clock: clock,
    configuration: configuration,
    logger: NoopSessionLogger()
  )
  let opener = FakeURLOpener()
  let model = AppModel(
    session: LiveHeadphoneSession(session: session),
    urlOpener: opener,
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: batteryDebounce,
    now: now
  )
  return (model, factory, session, opener)
}

private func batteryPayload(records: [(percent: UInt8, minutes: UInt16, component: UInt8)])
  -> [UInt8]
{
  var payload: [UInt8] = []
  for record in records {
    payload.append(record.percent)
    payload.append(UInt8(record.minutes >> 8))
    payload.append(UInt8(record.minutes & 0xFF))
    payload.append(record.component)
  }
  return payload
}

@MainActor
private func waitForPendingBatteryRead(_ fake: FakeSession, atLeast count: Int = 1) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.pendingBatteryReadCount() >= count {
      return
    }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "pending battery read")
}

@MainActor
private func waitForReadBatteryCount(_ fake: FakeSession, atLeast count: Int) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.count(of: "readBattery") >= count {
      return
    }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "readBattery count >= \(count)")
}

// MARK: - Live VirtualHeadphone integration

@MainActor
@Test func liveModelRefreshesBatteryOnReadyAndShowsHeaderAndMenuBar() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModel(clock: clock, states: [.qcUltraGen1])

  // Launching does not connect and shows no menu-bar percentage.
  #expect(harness.factory.callCount == 0)
  #expect(harness.model.menuBar.percentageText == nil)

  await harness.model.panelDidAppear()
  try await waitUntil("ready with fresh battery", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 80 && !harness.model.battery.isStale
      && harness.model.battery.lastUpdated != nil
  }

  #expect(harness.model.battery.percent == 80)
  #expect(harness.model.battery.remainingMinutes == 120)
  #expect(harness.model.battery.lastUpdated == testBatteryDate)
  #expect(harness.model.battery.failure == nil)
  #expect(harness.model.header.battery.valueText == "80%")
  #expect(harness.model.header.battery.isLow == false)
  #expect(harness.model.header.battery.caption == nil)
  #expect(harness.model.menuBar.percentageText == "80%")
  #expect(harness.model.menuBar.isLow == false)
  #expect(harness.model.menuBar.warningSystemImage == nil)

  let headphone = try #require(harness.factory.headphone(at: 0))
  let sent = await headphone.sentPackets()
  #expect(
    sent.contains { $0.address == BmapRequests.batteryAddress && $0.operator == .get }
  )

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelShowsUnknownBatteryAsDashNeverZero() async throws {
  let clock = VirtualClock()
  let unknownState = VirtualHeadphoneState(
    productID: 0x4066,
    variant: 1,
    firmware: "1.0.0+virtual",
    batteryRecords: [
      BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0)
    ]
  )
  let harness = makeLiveModel(clock: clock, states: [unknownState])

  await harness.model.panelDidAppear()
  try await waitUntil("unknown battery read applied", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.lastUpdated != nil && !harness.model.battery.isStale
  }

  #expect(harness.model.battery.percent == nil)
  #expect(harness.model.battery.isUnknown)
  #expect(harness.model.battery.isLow == false)
  #expect(harness.model.header.battery.valueText == "—")
  #expect(harness.model.header.battery.isUnknown)
  #expect(harness.model.menuBar.percentageText == nil)
  #expect(harness.model.menuBar.showsPercentage == false)
  #expect(!harness.model.header.battery.valueText.contains("0%"))

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelMarksLowBatteryAtTwentyAndBelow() async throws {
  let clock = VirtualClock()
  let lowState = VirtualHeadphoneState(
    productID: 0x4066,
    variant: 1,
    firmware: "1.0.0+virtual",
    batteryRecords: [
      BatteryRecord(percent: 15, minutesRemaining: 30, component: 0)
    ]
  )
  let harness = makeLiveModel(clock: clock, states: [lowState])

  await harness.model.panelDidAppear()
  try await waitUntil("low battery read applied", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 15 && !harness.model.battery.isStale
  }

  #expect(harness.model.battery.isLow)
  #expect(harness.model.header.battery.isLow)
  #expect(harness.model.header.battery.valueText == "15%")
  #expect(harness.model.menuBar.percentageText == "15%")
  #expect(harness.model.menuBar.isLow)
  #expect(harness.model.menuBar.warningSystemImage == "exclamationmark.triangle")

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelRefreshUpdatesAfterSimulatorBatteryChanges() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModel(clock: clock, states: [.qcUltraGen1])

  await harness.model.panelDidAppear()
  try await waitUntil("initial battery", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 80 && !harness.model.battery.isStale
  }

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.updateState { state in
    state.batteryRecords = [
      BatteryRecord(percent: 42, minutesRemaining: 10, component: 0)
    ]
  }

  await harness.model.refreshBattery()
  #expect(harness.model.battery.percent == 42)
  #expect(harness.model.battery.remainingMinutes == 10)
  #expect(harness.model.battery.isStale == false)
  #expect(harness.model.isRefreshingBattery == false)
  #expect(harness.model.header.battery.valueText == "42%")
  #expect(harness.model.menuBar.percentageText == "42%")

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelRequestFailureKeepsLastValueStaleWithError() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModel(clock: clock, states: [.qcUltraGen1])

  await harness.model.panelDidAppear()
  try await waitUntil("initial battery", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 80 && !harness.model.battery.isStale
  }

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.setPersistentFault(
    .error(.busy), for: BmapRequests.batteryAddress, op: .get)

  await harness.model.refreshBattery()
  #expect(harness.model.battery.percent == 80)
  #expect(harness.model.battery.lastUpdated == testBatteryDate)
  #expect(harness.model.battery.isStale)
  #expect(harness.model.battery.failure != nil)
  #expect(harness.model.header.battery.valueText == "80%")
  #expect(harness.model.header.battery.caption == "Battery unavailable")
  #expect(harness.model.header.battery.isLow == false)
  #expect(harness.model.menuBar.percentageText == nil)
  #expect(harness.model.menuBar.accessibilityLabel.contains("unavailable"))

  // A later successful refresh clears the failure and freshness returns.
  await headphone.setPersistentFault(nil, for: BmapRequests.batteryAddress, op: .get)
  await harness.model.refreshBattery()
  #expect(harness.model.battery.percent == 80)
  #expect(harness.model.battery.isStale == false)
  #expect(harness.model.battery.failure == nil)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelRequestTimeoutKeepsLastValueStaleWithTimeoutReason() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModel(clock: clock, states: [.qcUltraGen1])

  await harness.model.panelDidAppear()
  try await waitUntil("initial battery", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 80 && !harness.model.battery.isStale
  }

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.setPersistentFault(.silence, for: BmapRequests.batteryAddress, op: .get)

  let refreshTask = Task { await harness.model.refreshBattery() }
  try await waitUntil("battery timeout timer registered", timeout: .seconds(30)) {
    harness.model.isRefreshingBattery
      && clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(1)))
  }
  clock.advance(by: .seconds(1))
  await refreshTask.value

  #expect(harness.model.battery.percent == 80)
  #expect(harness.model.battery.lastUpdated == testBatteryDate)
  #expect(harness.model.battery.isStale)
  #expect(harness.model.battery.failure == .timeout)
  #expect(harness.model.header.battery.caption == "Battery unavailable")
  #expect(harness.model.menuBar.percentageText == nil)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelReconnectRefreshesBatteryToNewReading() async throws {
  let clock = VirtualClock()
  let secondState = VirtualHeadphoneState(
    productID: 0x4066,
    variant: 1,
    firmware: "1.0.0+virtual",
    batteryRecords: [
      BatteryRecord(percent: 55, minutesRemaining: 90, component: 0)
    ]
  )
  let harness = makeLiveModel(clock: clock, states: [.qcUltraGen1, secondState])

  await harness.model.panelDidAppear()
  try await waitUntil("first battery", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 80 && !harness.model.battery.isStale
  }

  let first = try #require(harness.factory.headphone(at: 0))
  await first.dropConnection()

  try await waitUntil("reconnected with refreshed battery", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.factory.callCount == 2
      && harness.model.battery.percent == 55
      && !harness.model.battery.isStale
  }
  #expect(harness.model.battery.remainingMinutes == 90)
  #expect(harness.model.menuBar.percentageText == "55%")

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModelBatteryPushUpdatesAppModelAndIgnoresMalformedOrUnrelated() async throws {
  let clock = VirtualClock()
  let harness = makeLiveModel(clock: clock, states: [.qcUltraGen1])

  await harness.model.panelDidAppear()
  try await waitUntil("initial battery", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 80 && !harness.model.battery.isStale
  }

  let headphone = try #require(harness.factory.headphone(at: 0))

  // Valid unsolicited 2.2 STATUS push: 65 %, 60 minutes.
  await headphone.pushStatus(
    for: BmapRequests.batteryAddress,
    payload: batteryPayload(records: [(65, 60, 0)])
  )
  try await waitUntil("battery push applied", timeout: .seconds(30)) {
    harness.model.battery.percent == 65 && !harness.model.battery.isStale
  }
  #expect(harness.model.battery.remainingMinutes == 60)
  #expect(harness.model.battery.lastUpdated == testBatteryDate)
  #expect(harness.model.header.battery.valueText == "65%")

  // Malformed 2.2 payload and unrelated address are ignored.
  await headphone.pushStatus(for: BmapRequests.batteryAddress, payload: [1, 2, 3])
  await headphone.pushStatus(for: BmapRequests.currentModeAddress, payload: [2])
  for _ in 0..<20 {
    await Task.yield()
  }
  #expect(harness.model.battery.percent == 65)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

// MARK: - FakeSession state/battery semantics

@MainActor
@Test func disconnectAndReconnectingMarkBatteryStaleAndReconnectRefreshes() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { testBatteryDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }

  let info = DeviceInfo(
    productID: 0x4066,
    variant: 1,
    firmware: "1.0.0",
    diagnostics: LinkDiagnostics(advertisedName: "Desk Headphones")
  )
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 7)
  try await waitUntil("ready with battery", timeout: .seconds(30)) {
    guard case .ready = model.state else { return false }
    return model.battery.percent == 80 && !model.battery.isStale
  }
  #expect(model.battery.lastUpdated == testBatteryDate)
  #expect(model.menuBar.percentageText == "80%")

  await fake.emit(state: .reconnecting(attempt: 2), connectionGeneration: 0)
  try await waitUntil("reconnecting mirrored") {
    model.state == .reconnecting(attempt: 2)
  }
  // Keeps last known value + timestamp, but never presents it as current.
  #expect(model.battery.percent == 80)
  #expect(model.battery.lastUpdated == testBatteryDate)
  #expect(model.battery.isStale)
  #expect(model.battery.failure == .notReady)
  #expect(model.header.battery.caption == "Battery unavailable")
  #expect(model.menuBar.percentageText == nil)

  // Reconnect with a new generation and new reading becomes fresh again.
  await fake.enqueueBatteryOutcome(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 55, minutesRemaining: 90, component: 0)],
        connectionGeneration: 8
      )
    )
  )
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 8)
  try await waitUntil("reconnected battery fresh", timeout: .seconds(30)) {
    guard case .ready = model.state else { return false }
    return model.battery.percent == 55 && !model.battery.isStale
  }
  #expect(model.menuBar.percentageText == "55%")

  // Explicit disconnect marks the retained reading stale.
  await model.disconnect()
  #expect(await fake.count(of: "deactivate") == 1)
  #expect(model.battery.percent == 55)
  #expect(model.battery.isStale)
  #expect(model.menuBar.percentageText == nil)
  await fake.finish()
}

@MainActor
@Test func deviceIdentityChangeClearsOldBatteryUntilFreshRead() async throws {
  let fake = FakeSession()
  await fake.setBatteryReadsManual(true)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { testBatteryDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }

  let firstInfo = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(firstInfo), deviceInfo: firstInfo, connectionGeneration: 1)
  try await waitForPendingBatteryRead(fake)
  #expect(await fake.resolveNextPendingBatteryRead(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)],
        connectionGeneration: 1
      )
    )))
  try await waitUntil("first product battery") {
    model.battery.percent == 80 && !model.battery.isStale
  }

  let secondInfo = DeviceInfo(productID: 0x4082, variant: 1, firmware: "2.0.1")
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting") {
    model.state == .reconnecting(attempt: 1)
  }
  await fake.emit(state: .ready(secondInfo), deviceInfo: secondInfo, connectionGeneration: 2)
  try await waitUntil("new product ready") {
    if case .ready(let info) = model.state { return info.productID == 0x4082 }
    return false
  }
  // Old product's battery is cleared rather than shown as current.
  #expect(model.battery.isEmpty)
  #expect(model.battery.percent == nil)
  #expect(model.menuBar.percentageText == nil)

  try await waitForPendingBatteryRead(fake)
  #expect(await fake.resolveNextPendingBatteryRead(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 60, minutesRemaining: 30, component: 0)],
        connectionGeneration: 2
      )
    )))
  try await waitUntil("second product battery fresh") {
    model.battery.percent == 60 && !model.battery.isStale
  }
  #expect(model.header.title == "QuietComfort Ultra Headphones (Gen 2)")
  await fake.finish()
}

@MainActor
@Test func staleOutOfOrderBatteryResponseIsIgnored() async throws {
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  let fake = FakeSession(
    initialSnapshot: SessionSnapshot(
      state: .ready(info),
      deviceInfo: info,
      capabilities: nil,
      lastError: nil,
      connectionGeneration: 1
    )
  )
  await fake.setBatteryReadsManual(true)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { testBatteryDate }
  )
  try await waitForPendingBatteryRead(fake)

  // Connection generation advances while the first read is still pending.
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting mirrored") {
    model.state == .reconnecting(attempt: 1)
  }
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 2)
  try await waitUntil("ready generation 2 mirrored") {
    if case .ready = model.state { return model.state == .ready(info) }
    return false
  }
  // Give the ready transition task a chance to queue the follow-up refresh.
  for _ in 0..<20 {
    await Task.yield()
  }

  // Old generation response arrives late: it must not overwrite anything.
  #expect(await fake.resolveNextPendingBatteryRead(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 10, minutesRemaining: nil, component: 0)],
        connectionGeneration: 1
      )
    )))
  try await waitForPendingBatteryRead(fake)
  #expect(model.battery.percent != 10)

  #expect(await fake.resolveNextPendingBatteryRead(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 90, minutesRemaining: 180, component: 0)],
        connectionGeneration: 2
      )
    )))
  try await waitUntil("generation 2 battery applied") {
    model.battery.percent == 90 && !model.battery.isStale
  }
  #expect(model.menuBar.percentageText == "90%")
  await fake.finish()
}

@MainActor
@Test func batteryPushesRequireReadyCurrentGenerationAndAreAppliedFresh() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { testBatteryDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 5)
  try await waitUntil("ready battery fresh", timeout: .seconds(30)) {
    guard case .ready = model.state else { return false }
    return model.battery.percent == 80 && !model.battery.isStale
  }

  // Current generation push applies immediately.
  await fake.emitBatteryPush(
    [BatteryRecord(percent: 44, minutesRemaining: 15, component: 0)],
    generation: 5
  )
  try await waitUntil("push applied") {
    model.battery.percent == 44 && !model.battery.isStale
  }
  #expect(model.battery.remainingMinutes == 15)
  #expect(model.header.battery.valueText == "44%")

  // A push from an older link generation is ignored.
  await fake.emitBatteryPush(
    [BatteryRecord(percent: 33, minutesRemaining: 5, component: 0)],
    generation: 4
  )
  for _ in 0..<30 {
    await Task.yield()
  }
  #expect(model.battery.percent == 44)
  #expect(model.battery.isStale == false)

  // A push while reconnecting is ignored as well.
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting") {
    model.state == .reconnecting(attempt: 1)
  }
  await fake.emitBatteryPush(
    [BatteryRecord(percent: 22, minutesRemaining: nil, component: 0)],
    generation: 5
  )
  for _ in 0..<30 {
    await Task.yield()
  }
  #expect(model.battery.percent == 44)
  #expect(model.battery.isStale)
  await fake.finish()
}

// MARK: - Panel open debounce / coalescing

@MainActor
@Test func panelOpenDebouncesRefreshAndCancelsOnPanelClose() async throws {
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
    now: { testBatteryDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitUntil("ready battery fresh", timeout: .seconds(30)) {
    guard case .ready = model.state else { return false }
    return model.battery.percent == 80 && !model.battery.isStale
  }
  let baseline = await fake.count(of: "readBattery")
  #expect(baseline == 1)

  // Panel open schedules a short debounced refresh; it fires on the clock.
  await model.panelDidAppear()
  #expect(await fake.count(of: "readBattery") == baseline)
  let debounceNanos = VirtualClock.nanoseconds(.milliseconds(200))
  try await waitUntil("debounce sleeper registered") {
    clock.hasSleeper(deadline: debounceNanos)
  }
  clock.advance(by: .milliseconds(200))
  try await waitForReadBatteryCount(fake, atLeast: baseline + 1)

  // Rapid open/close toggling coalesces into a single debounced refresh.
  await model.panelDidDisappear()
  await model.panelDidAppear()
  await model.panelDidDisappear()
  await model.panelDidAppear()
  await model.panelDidDisappear()
  await model.panelDidAppear()
  #expect(await fake.count(of: "readBattery") == baseline + 1)
  // Wait for the final scheduled task to register its VirtualClock sleeper
  // before advancing time; otherwise the advance can land first and the
  // sleeper's deadline shifts by another debounce interval.
  let secondDebounceDeadline = VirtualClock.nanoseconds(.milliseconds(200)) * 2
  try await waitUntil("second debounce sleeper registered") {
    clock.sleeperCount == 1
      && clock.hasSleeper(deadline: secondDebounceDeadline)
  }
  clock.advance(by: .milliseconds(200))
  try await waitForReadBatteryCount(fake, atLeast: baseline + 2)
  #expect(await fake.count(of: "readBattery") == baseline + 2)

  // Closing before the debounce fires cancels the pending refresh.
  await model.panelDidDisappear()
  await model.panelDidAppear()
  await model.panelDidDisappear()
  clock.advance(by: .seconds(2))
  for _ in 0..<20 {
    await Task.yield()
  }
  #expect(await fake.count(of: "readBattery") == baseline + 2)
  await fake.finish()
}

@MainActor
@Test func overlappingBatteryRefreshesCoalesceToSingleFollowUp() async throws {
  let clock = VirtualClock()
  let fake = FakeSession()
  await fake.setBatteryReadsManual(true)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    now: { testBatteryDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")
  await fake.emit(state: .ready(info), deviceInfo: info, connectionGeneration: 1)
  try await waitForPendingBatteryRead(fake)
  #expect(await fake.resolveNextPendingBatteryRead(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)],
        connectionGeneration: 1
      )
    )))
  try await waitUntil("initial battery fresh") {
    model.battery.percent == 80 && !model.battery.isStale
  }
  let baseline = await fake.count(of: "readBattery")

  let refreshTask = Task { await model.refreshBattery() }
  try await waitForPendingBatteryRead(fake)
  // Overlapping refresh requests queue a single follow-up rather than
  // launching concurrent reads.
  await model.refreshBattery()
  await model.refreshBattery()
  #expect(await fake.count(of: "readBattery") == baseline + 1)
  #expect(await fake.pendingBatteryReadCount() == 1)

  #expect(await fake.resolveNextPendingBatteryRead(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 50, minutesRemaining: nil, component: 0)],
        connectionGeneration: 1
      )
    )))
  try await waitForPendingBatteryRead(fake)
  #expect(await fake.count(of: "readBattery") == baseline + 2)
  #expect(await fake.resolveNextPendingBatteryRead(
    .success(
      BatteryReadResult(
        records: [BatteryRecord(percent: 60, minutesRemaining: 30, component: 0)],
        connectionGeneration: 1
      )
    )))
  await refreshTask.value
  #expect(model.battery.percent == 60)
  #expect(model.battery.isStale == false)
  #expect(await fake.count(of: "readBattery") == baseline + 2)
  await fake.finish()
}

// MARK: - Header action dispatch through AppModel

@MainActor
@Test func headerActionsInvokeExpectedSessionAndOpenerMethods() async throws {
  let opener = FakeURLOpener()
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: opener,
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  try await waitUntil("idle mirrored") { model.state == .idle }

  await model.connect()
  #expect(await fake.count(of: "activate") == 1)

  await fake.emit(state: .connecting)
  try await waitUntil("connecting") { model.state == .connecting }
  #expect(model.header.actions.map(\.kind) == [.cancel])
  await model.cancelConnection()
  #expect(await fake.count(of: "deactivate") == 1)

  await fake.emit(state: .unavailable(.bluetoothOff))
  try await waitUntil("bluetooth off") {
    model.state == .unavailable(.bluetoothOff)
  }
  #expect(model.header.actions.map(\.kind) == [.retry, .openBluetoothSettings])
  await model.retry()
  #expect(await fake.count(of: "retryNow") == 1)
  model.openBluetoothSettings()
  #expect(
    opener.openedURLs.map(\.absoluteString)
      == ["x-apple.systempreferences:com.apple.BluetoothSettings"]
  )

  await fake.emit(state: .failed(.connectionFailed("boom")))
  try await waitUntil("failed") {
    model.state == .failed(.connectionFailed("boom"))
  }
  #expect(model.header.actions.map(\.kind) == [.retry])
  await model.retry()
  #expect(await fake.count(of: "retryNow") == 2)
  await fake.finish()
}
