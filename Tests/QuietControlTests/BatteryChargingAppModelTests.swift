import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let chargingTestDate = Date(timeIntervalSince1970: 1_700_000_000)

@MainActor
private func makeChargingLiveModel(
  clock: VirtualClock,
  states: [VirtualHeadphoneState],
  batteryDebounce: Duration = .milliseconds(200)
) -> (
  model: AppModel,
  factory: VirtualHeadphoneConnectionFactory,
  session: HeadphoneSession
) {
  let factory = VirtualHeadphoneConnectionFactory(clock: clock, states: states)
  let configuration = SessionConfiguration(
    probeTimeout: .seconds(1),
    batteryTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600),
    chargingReadTimeout: .seconds(1)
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
    now: { chargingTestDate }
  )
  return (model, factory, session)
}

private func earbudsBatteryPayload(
  _ records: [(percent: UInt8, minutes: UInt16, component: UInt8)]
) -> [UInt8] {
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
@Test func liveEarbudsModelExposesComponentsAggregateAndChargingOnReady() async throws {
  let clock = VirtualClock()
  var state = VirtualHeadphoneState.qcUltraEarbuds2
  state.isCharging = true
  // Deliberately shuffled wire order; grouping is by component ID.
  state.batteryRecords = [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
    BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
  ]
  let harness = makeChargingLiveModel(clock: clock, states: [state])

  await harness.model.panelDidAppear()
  try await waitUntil("earbuds battery and charging applied", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 78
      && harness.model.battery.isStale == false
      && harness.model.battery.charging == .cableConnected
  }

  #expect(harness.model.battery.components.map(\.name) == ["right", "left", "case", "combined"])
  #expect(harness.model.battery.right?.percent == 80)
  #expect(harness.model.battery.left?.percent == 75)
  #expect(harness.model.battery.chargingCase?.percent == nil)
  #expect(harness.model.battery.combined?.percent == 78)
  #expect(harness.model.battery.isCharging == true)
  #expect(harness.model.battery.charging == .cableConnected)
  #expect(harness.model.header.battery.valueText == "78%")
  #expect(harness.model.menuBar.percentageText == "78%")
  #expect(harness.model.menuBar.isLow == false)

  let header = harness.model.header
  #expect(header.battery.showsComponents)
  #expect(header.battery.components.map(\.label) == ["Right", "Left", "Case"])
  #expect(header.battery.components.map(\.valueText) == ["80%", "75%", "—"])
  #expect(header.battery.components.map(\.accessibilityIdentifier) == [
    "battery.component.right",
    "battery.component.left",
    "battery.component.case",
  ])
  #expect(header.battery.charging?.text == "Cable connected")
  #expect(header.battery.charging?.state == .cableConnected)
  #expect(header.battery.charging?.accessibilityIdentifier == "battery.cableConnected")
  #expect(header.battery.charging?.containerAccessibilityIdentifier == "battery.charging")
  #expect(header.battery.charging?.helpText.contains("charging rate not reported") == true)
  #expect(header.battery.helpText.contains("Cable connected"))
  #expect(header.battery.accessibilityLabel.contains("Right battery 80%"))
  #expect(header.battery.accessibilityLabel.contains("Case battery level unknown"))
  #expect(header.battery.accessibilityLabel.contains("Charging cable connected"))

  let headphone = try #require(harness.factory.headphone(at: 0))
  let sent = await headphone.sentPackets()
  #expect(sent.contains { $0.address == BmapRequests.batteryAddress && $0.operator == .get })
  #expect(sent.contains { $0.address == BmapRequests.chargingAddress && $0.operator == .get })
  #expect(sent.allSatisfy { $0.operator == .get })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveHeadphonesSingleBatteryPresentationUnchangedEvenWhenChargingKnown() async throws {
  let clock = VirtualClock()
  var state = VirtualHeadphoneState.qcUltraGen1
  state.isCharging = true
  let harness = makeChargingLiveModel(clock: clock, states: [state])

  await harness.model.panelDidAppear()
  try await waitUntil("headphone battery and charging applied", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 80
      && harness.model.battery.isStale == false
      && harness.model.battery.charging == .cableConnected
  }

  #expect(harness.model.battery.percent == 80)
  #expect(harness.model.battery.charging == .cableConnected)
  #expect(harness.model.header.battery.valueText == "80%")
  #expect(harness.model.header.battery.isLow == false)
  #expect(harness.model.header.battery.showsComponents == false)
  #expect(harness.model.header.battery.components.isEmpty)
  #expect(harness.model.header.battery.charging == nil)
  #expect(!harness.model.header.battery.accessibilityLabel.contains("Charging cable"))
  #expect(harness.model.menuBar.percentageText == "80%")
  #expect(harness.model.menuBar.warningSystemImage == nil)

  // Charging is still read read-only on the link for future/hardware checks.
  let headphone = try #require(harness.factory.headphone(at: 0))
  let sent = await headphone.sentPackets()
  #expect(sent.contains { $0.address == BmapRequests.chargingAddress && $0.operator == .get })
  #expect(sent.allSatisfy { $0.operator == .get })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveEarbudsCaseOnlyNeverBecomesMainBatteryAndLowIsPerComponent() async throws {
  let clock = VirtualClock()
  var caseOnlyState = VirtualHeadphoneState.qcUltraEarbuds2
  caseOnlyState.batteryRecords = [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 1),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 55, minutesRemaining: 30, component: 3),
  ]
  let caseOnlyHarness = makeChargingLiveModel(clock: clock, states: [caseOnlyState])
  await caseOnlyHarness.model.panelDidAppear()
  try await waitUntil("case-only battery read applied", timeout: .seconds(30)) {
    guard case .ready = caseOnlyHarness.model.state else { return false }
    return caseOnlyHarness.model.battery.lastUpdated != nil
      && caseOnlyHarness.model.battery.isStale == false
  }
  #expect(caseOnlyHarness.model.battery.percent == nil)
  #expect(caseOnlyHarness.model.battery.isUnknown)
  #expect(caseOnlyHarness.model.battery.isLow == false)
  #expect(caseOnlyHarness.model.battery.chargingCase?.percent == 55)
  #expect(caseOnlyHarness.model.header.battery.valueText == "—")
  #expect(caseOnlyHarness.model.header.battery.components.map(\.valueText) == ["—", "—", "55%"])
  #expect(caseOnlyHarness.model.menuBar.percentageText == nil)
  #expect(caseOnlyHarness.model.header.battery.isLow == false)
  await caseOnlyHarness.model.panelDidDisappear()
  await caseOnlyHarness.model.quit()

  // Per-component low styling (<= 20%) while aggregate uses the lower bud.
  let clock2 = VirtualClock()
  var lowState = VirtualHeadphoneState.qcUltraEarbuds2
  lowState.batteryRecords = [
    BatteryRecord(percent: 15, minutesRemaining: 30, component: 1),
    BatteryRecord(percent: 80, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 90, minutesRemaining: nil, component: 3),
  ]
  let lowHarness = makeChargingLiveModel(clock: clock2, states: [lowState])
  await lowHarness.model.panelDidAppear()
  try await waitUntil("low bud battery applied", timeout: .seconds(30)) {
    guard case .ready = lowHarness.model.state else { return false }
    return lowHarness.model.battery.percent == 15
      && lowHarness.model.battery.isStale == false
  }
  #expect(lowHarness.model.battery.isLow)
  #expect(lowHarness.model.header.battery.isLow)
  #expect(lowHarness.model.menuBar.percentageText == "15%")
  #expect(lowHarness.model.menuBar.isLow)
  #expect(lowHarness.model.menuBar.warningSystemImage == "exclamationmark.triangle")
  let header = lowHarness.model.header.battery
  #expect(header.components.map(\.label) == ["Right", "Left", "Case"])
  #expect(header.components.map(\.isLow) == [true, false, false])

  // Combined 78% controls the header/menu bar even if one bud is low.
  let headphone = try #require(lowHarness.factory.headphone(at: 0))
  await headphone.updateState { state in
    state.batteryRecords = [
      BatteryRecord(percent: 10, minutesRemaining: 10, component: 1),
      BatteryRecord(percent: 80, minutesRemaining: 120, component: 2),
      BatteryRecord(percent: 20, minutesRemaining: nil, component: 3),
      BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
    ]
  }
  await lowHarness.model.refreshBatteryAndCharging()
  #expect(lowHarness.model.battery.percent == 78)
  #expect(lowHarness.model.battery.isLow == false)
  #expect(lowHarness.model.header.battery.isLow == false)
  #expect(lowHarness.model.menuBar.percentageText == "78%")
  #expect(lowHarness.model.menuBar.isLow == false)
  #expect(lowHarness.model.header.battery.components.map(\.isLow) == [true, false, true])
  await lowHarness.model.panelDidDisappear()
  await lowHarness.model.quit()
}

@MainActor
@Test func liveEarbudsBatteryPushUpdatesComponentsAndRefreshesCharging() async throws {
  let clock = VirtualClock()
  var state = VirtualHeadphoneState.qcUltraEarbuds2
  state.isCharging = false
  let harness = makeChargingLiveModel(clock: clock, states: [state])

  await harness.model.panelDidAppear()
  try await waitUntil("initial earbuds battery and charging", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 78
      && harness.model.battery.isStale == false
      && harness.model.battery.charging == .onBattery
  }

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()
  await headphone.updateState { state in
    state.isCharging = true
    state.batteryRecords = [
      BatteryRecord(percent: 40, minutesRemaining: 30, component: 1),
      BatteryRecord(percent: 35, minutesRemaining: 20, component: 2),
      BatteryRecord(percent: 20, minutesRemaining: nil, component: 3),
      BatteryRecord(percent: 38, minutesRemaining: 10, component: 4),
    ]
  }
  await headphone.pushStatus(
    for: BmapRequests.batteryAddress,
    payload: earbudsBatteryPayload([
      (20, 0xFFFF, 3),
      (38, 10, 4),
      (35, 20, 2),
      (40, 30, 1),
    ])
  )
  try await waitUntil("battery push applied and charging refreshed", timeout: .seconds(30)) {
    harness.model.battery.percent == 38
      && harness.model.battery.right?.percent == 40
      && harness.model.battery.left?.percent == 35
      && harness.model.battery.chargingCase?.percent == 20
      && harness.model.battery.charging == .cableConnected
      && harness.model.battery.isStale == false
  }
  #expect(harness.model.header.battery.components.map(\.valueText) == ["40%", "35%", "20%"])
  #expect(harness.model.header.battery.charging?.text == "Cable connected")
  let sent = await headphone.sentPackets()
  #expect(sent.contains { $0.address == BmapRequests.chargingAddress && $0.operator == .get })
  #expect(sent.allSatisfy { $0.operator == .get })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveEarbudsUnsupportedChargingOmitsIndicatorSilently() async throws {
  let clock = VirtualClock()
  var state = VirtualHeadphoneState.qcUltraEarbuds2
  state.capabilities.chargingSupported = false
  let harness = makeChargingLiveModel(clock: clock, states: [state])

  await harness.model.panelDidAppear()
  try await waitUntil("earbuds battery read with unsupported charging", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.model.battery.percent == 78
      && harness.model.battery.isStale == false
      && harness.model.battery.charging == .unsupported
  }

  #expect(harness.model.battery.charging == .unsupported)
  #expect(harness.model.battery.isCharging == nil)
  #expect(harness.model.battery.isStale == false)
  #expect(harness.model.header.battery.showsComponents)
  #expect(harness.model.header.battery.charging == nil)
  #expect(harness.model.header.battery.caption == nil)
  #expect(harness.model.header.battery.isFresh)
  #expect(!harness.model.header.battery.accessibilityLabel.contains("Charging cable"))
  #expect(!harness.model.header.battery.accessibilityLabel.contains("Running on battery"))
  #expect(harness.model.menuBar.percentageText == "78%")
  let sessionState = await harness.session.state
  if case .ready = sessionState {
    // Expected: unsupported charging never drops the ready session.
  } else {
    Issue.record("session should stay ready after unsupported charging")
  }

  let headphone = try #require(harness.factory.headphone(at: 0))
  let sent = await headphone.sentPackets()
  #expect(sent.contains { $0.address == BmapRequests.chargingAddress && $0.operator == .get })
  #expect(sent.allSatisfy { $0.operator == .get })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

// MARK: - FakeSession charging/read guards

@MainActor
@Test func panelOpenDebounceRefreshesBatteryAndChargingOnce() async throws {
  let clock = VirtualClock()
  let fake = FakeSession()
  let info = DeviceInfo(productID: 0x4062, variant: 1, firmware: "1.2.0")
  let capabilities = DeviceCapabilityResolver.resolve(
    productID: 0x4062, firmware: "1.2.0")
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: .milliseconds(200),
    now: { chargingTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    connectionGeneration: 1
  )
  try await waitUntil("ready battery and charging read", timeout: .seconds(30)) {
    guard case .ready = model.state else { return false }
    return model.battery.percent == 80 && !model.battery.isStale
      && model.battery.charging == .unsupported
  }
  let batteryBaseline = await fake.count(of: "readBattery")
  let chargingBaseline = await fake.count(of: "readChargingState")
  #expect(batteryBaseline == 1)
  #expect(chargingBaseline == 1)

  await model.panelDidAppear()
  #expect(await fake.count(of: "readBattery") == batteryBaseline)
  #expect(await fake.count(of: "readChargingState") == chargingBaseline)
  let debounceNanos = VirtualClock.nanoseconds(.milliseconds(200))
  try await waitUntil("debounce sleeper registered") {
    clock.sleeperCount == 1 && clock.hasSleeper(deadline: debounceNanos)
  }
  clock.advance(by: .milliseconds(200))
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.count(of: "readBattery") >= batteryBaseline + 1,
      await fake.count(of: "readChargingState") >= chargingBaseline + 1
    {
      break
    }
    try await Task.sleep(for: .milliseconds(1))
  }
  #expect(await fake.count(of: "readBattery") == batteryBaseline + 1)
  #expect(await fake.count(of: "readChargingState") == chargingBaseline + 1)

  await model.panelDidDisappear()
  await fake.finish()
}

@MainActor
@Test func chargingResultGuardsGenerationFailureAndProductChange() async throws {
  let fake = FakeSession()
  await fake.setChargingReadsManual(true)
  let earbudsInfo = DeviceInfo(productID: 0x4062, variant: 1, firmware: "1.2.0")
  let earbudsCaps = DeviceCapabilityResolver.resolve(productID: 0x4062, firmware: "1.2.0")
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { chargingTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await fake.emit(
    state: .ready(earbudsInfo),
    deviceInfo: earbudsInfo,
    capabilities: earbudsCaps,
    connectionGeneration: 1
  )

  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.pendingChargingReadCount() >= 1 { break }
    await Task.yield()
  }
  #expect(await fake.resolveNextPendingChargingRead(
    .success(
      ChargingReadResult(
        state: try ChargingState(payload: [1]),
        connectionGeneration: 1
      )
    )))
  try await waitUntil("charging cable connected applied", timeout: .seconds(30)) {
    model.battery.charging == .cableConnected && !model.battery.isStale
  }
  #expect(model.header.battery.charging?.text == "Cable connected")
  #expect(model.header.battery.charging?.accessibilityIdentifier == "battery.cableConnected")

  // A failed charging read clears the indicator without staling battery.
  let refreshTask = Task { await model.refreshCharging() }
  while ContinuousClock.now < deadline {
    if await fake.pendingChargingReadCount() >= 1 { break }
    try await Task.sleep(for: .milliseconds(1))
  }
  #expect(await fake.resolveNextPendingChargingRead(.failure(.timeout)))
  await refreshTask.value
  try await waitUntil("charging failure clears indicator", timeout: .seconds(30)) {
    model.battery.charging == .unknown
  }
  #expect(model.battery.percent == 80)
  #expect(model.battery.isStale == false)
  #expect(model.header.battery.charging == nil)
  #expect(model.header.battery.caption == nil)

  // Reconnect (new generation) clears stale cable state and ignores old results.
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting") { model.state == .reconnecting(attempt: 1) }
  #expect(model.battery.charging == .unknown)
  #expect(model.header.battery.charging == nil)
  await fake.emit(
    state: .ready(earbudsInfo),
    deviceInfo: earbudsInfo,
    capabilities: earbudsCaps,
    connectionGeneration: 2
  )
  while ContinuousClock.now < deadline {
    if await fake.pendingChargingReadCount() >= 1 { break }
    await Task.yield()
  }
  try await waitUntil("ready generation 2") {
    model.state == .ready(earbudsInfo)
  }
  // Trigger a pending read on generation 2, then supersede with generation 3.
  let pendingBefore = await fake.pendingChargingReadCount()
  if pendingBefore == 0 {
    await model.refreshCharging()
    while ContinuousClock.now < deadline {
      if await fake.pendingChargingReadCount() >= 1 { break }
      await Task.yield()
    }
  }
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting before generation 3") {
    model.state == .reconnecting(attempt: 1)
  }
  await fake.emit(
    state: .ready(earbudsInfo),
    deviceInfo: earbudsInfo,
    capabilities: earbudsCaps,
    connectionGeneration: 3
  )
  try await waitUntil("ready generation 3", timeout: .seconds(30)) {
    model.state == .ready(earbudsInfo)
  }
  // Stale generation 2 result must not apply; the queued generation 3 read
  // takes over after it resolves.
  #expect(await fake.resolveNextPendingChargingRead(
    .success(
      ChargingReadResult(
        state: try ChargingState(payload: [1]),
        connectionGeneration: 2
      )
    )))
  let nextDeadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < nextDeadline {
    if await fake.pendingChargingReadCount() >= 1 { break }
    await Task.yield()
  }
  #expect(model.battery.charging == .unknown)
  #expect(model.header.battery.charging == nil)
  #expect(await fake.resolveNextPendingChargingRead(
    .success(
      ChargingReadResult(
        state: try ChargingState(payload: [0]),
        connectionGeneration: 3
      )
    )))
  try await waitUntil("generation 3 charging applied", timeout: .seconds(30)) {
    model.battery.charging == .onBattery
  }
  #expect(model.header.battery.charging?.text == "On battery")
  #expect(model.header.battery.charging?.accessibilityIdentifier == "battery.onBattery")
  #expect(model.header.battery.charging?.accessibilityLabel == "Running on battery")

  // Product change clears the old device's battery + charging state.
  let headphoneInfo = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.6.7")
  let headphoneCaps = DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: "1.6.7")
  await fake.setBatteryReadsManual(true)
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting before product change") {
    model.state == .reconnecting(attempt: 1)
  }
  await fake.emit(
    state: .ready(headphoneInfo),
    deviceInfo: headphoneInfo,
    capabilities: headphoneCaps,
    connectionGeneration: 4
  )
  try await waitUntil("product change ready", timeout: .seconds(30)) {
    model.state == .ready(headphoneInfo)
  }
  #expect(model.battery.isEmpty)
  #expect(model.battery.percent == nil)
  #expect(model.battery.charging == .unknown)
  #expect(model.header.battery.charging == nil)
  #expect(model.header.battery.showsComponents == false)

  // Resolve the remaining pending reads so cleanup is deterministic.
  await fake.finish()
}
