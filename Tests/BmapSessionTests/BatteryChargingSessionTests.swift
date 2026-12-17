import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

private func makeEarbudsState(
  records: [BatteryRecord],
  isCharging: Bool = false,
  chargingSupported: Bool = true
) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraEarbuds2
  state.batteryRecords = records
  state.isCharging = isCharging
  state.capabilities.chargingSupported = chargingSupported
  return state
}

private func makeBatteryHarness(
  state: VirtualHeadphoneState
) -> (harness: SessionHarness, headphone: VirtualHeadphone) {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(2),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      chargingReadTimeout: .seconds(2)
    )
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  return (harness, headphone)
}

@Test func sessionReadsGroupedEarbudsBatteryAndChargingReadOnly() async throws {
  let records = [
    BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
    BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
  ]
  let (harness, headphone) = makeBatteryHarness(
    state: makeEarbudsState(records: records, isCharging: false))
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.snapshot().connectionGeneration
  await headphone.clearWireLog()

  let battery = try await harness.session.readBattery()
  #expect(battery.connectionGeneration == generation)
  #expect(battery.records.count == 4)
  let snapshot = BatterySnapshot(records: battery.records)
  #expect(snapshot.aggregatePercent == 78)
  #expect(snapshot.right?.percent == 80)
  #expect(snapshot.left?.percent == 75)
  #expect(snapshot.chargingCase?.percent == nil)
  #expect(snapshot.combined?.percent == 78)

  let onBattery = try await harness.session.readChargingState()
  #expect(onBattery.connectionGeneration == generation)
  #expect(onBattery.failure == nil)
  #expect(onBattery.isUnsupported == false)
  #expect(onBattery.state?.isOnBattery == true)
  #expect(onBattery.charging == .onBattery)

  await headphone.updateState { $0.isCharging = true }
  let cable = try await harness.session.readChargingState()
  #expect(cable.connectionGeneration == generation)
  #expect(cable.state?.isCableConnected == true)
  #expect(cable.charging == .cableConnected)

  let sent = await headphone.sentPackets()
  #expect(sent.map(\.address) == [
    BmapRequests.batteryAddress,
    BmapRequests.chargingAddress,
    BmapRequests.chargingAddress,
  ])
  #expect(sent.allSatisfy { $0.operator == .get })
  #expect(sent.allSatisfy { $0.payload.isEmpty })
  #expect(isReady(await harness.session.state))
  await harness.stop()
}

@Test func batteryPushUpdatesGroupedEarbudsComponents() async throws {
  let (harness, headphone) = makeBatteryHarness(state: .qcUltraEarbuds2)
  let recorder = BatteryPushRecorder()
  let task = Task { await recorder.run(harness.session.batteryUpdates) }
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.snapshot().connectionGeneration
  await headphone.clearWireLog()

  let payload: [UInt8] = [
    0xFF, 0xFF, 0xFF, 3,  // case unknown, shuffled first
    65, 0x00, 0x3C, 2,  // left 65%, 60 min
    50, 0x00, 0x1E, 1,  // right 50%, 30 min
  ]
  await headphone.pushStatus(for: BmapRequests.batteryAddress, payload: payload)
  try await waitUntil("grouped battery push recorded") {
    await recorder.snapshot.count == 1
  }
  let pushes = await recorder.snapshot
  let push = try #require(pushes.first)
  #expect(push.connectionGeneration == generation)
  let snapshot = BatterySnapshot(records: push.records)
  #expect(snapshot.aggregatePercent == 50)
  #expect(snapshot.aggregateComponent == 1)
  #expect(snapshot.right?.percent == 50)
  #expect(snapshot.left?.percent == 65)
  #expect(snapshot.chargingCase?.percent == nil)
  #expect(snapshot.components.map(\.component) == [1, 2, 3])

  await harness.session.shutdown()
  await harness.stateTask.value
  await task.value
  await harness.stop()
}

@Test func sessionChargingUnsupportedMalformedFaultAndTimeoutReturnNilAndStayReady() async throws {
  #expect(SessionConfiguration().chargingReadTimeout == .seconds(4))
  let (harness, headphone) = makeBatteryHarness(
    state: makeEarbudsState(
      records: VirtualHeadphoneState.qcUltraEarbuds2.batteryRecords,
      chargingSupported: false))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  // Unsupported 2.5: silent nil result, session stays ready, read-only GET.
  let unsupported = try await harness.session.readChargingState()
  #expect(unsupported.state == nil)
  #expect(unsupported.isUnsupported)
  #expect(unsupported.failure == nil)
  #expect(unsupported.charging == .unsupported)
  #expect(isReady(await harness.session.state))
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })

  // Enable 2.5 then return a malformed payload ([2]).
  await headphone.updateState { $0.capabilities.chargingSupported = true }
  await headphone.enqueueCustomResponse(
    for: BmapRequests.chargingAddress,
    op: .get,
    packet: BmapPacket(
      block: BmapRequests.chargingAddress.block,
      function: BmapRequests.chargingAddress.function,
      operator: .status,
      payload: [2]
    )
  )
  let malformed = try await harness.session.readChargingState()
  #expect(malformed.state == nil)
  #expect(malformed.isUnsupported == false)
  #expect(malformed.failure == .malformedResponse)
  #expect(malformed.charging == .unknown)
  #expect(isReady(await harness.session.state))

  // Device ERROR fault maps to failure with no indicator and stays ready.
  await headphone.injectFault(
    .error(.busy), for: BmapRequests.chargingAddress, op: .get)
  let fault = try await harness.session.readChargingState()
  #expect(fault.state == nil)
  #expect(fault.isUnsupported == false)
  if case .protocolError = fault.failure {
    // Expected mapped protocol failure.
  } else {
    Issue.record("expected protocol failure, got \(String(describing: fault.failure))")
  }
  #expect(isReady(await harness.session.state))

  // Timeout: bounded by chargingReadTimeout and returns nil failure.
  await headphone.setPersistentFault(
    .silence, for: BmapRequests.chargingAddress, op: .get)
  let timeoutTask = Task {
    try await harness.session.readChargingState(timeout: .seconds(2))
  }
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(2))
  harness.clock.advance(by: .seconds(2))
  let timeout = try await timeoutTask.value
  #expect(timeout.state == nil)
  #expect(timeout.failure == .timeout)
  #expect(timeout.charging == .unknown)
  #expect(isReady(await harness.session.state))

  // Recovery: clear the fault and get a known state again.
  await headphone.setPersistentFault(nil, for: BmapRequests.chargingAddress, op: .get)
  await headphone.updateState { $0.isCharging = true }
  let recovered = try await harness.session.readChargingState()
  #expect(recovered.state?.isCableConnected == true)
  #expect(recovered.charging == .cableConnected)
  #expect(recovered.failure == nil)
  #expect(isReady(await harness.session.state))
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })
  await harness.stop()
}

@Test func sessionChargingReadRequiresReadyAndGuardsShutdownAndDisconnect() async throws {
  let (harness, headphone) = makeBatteryHarness(state: .qcUltraEarbuds2)
  do {
    _ = try await harness.session.readChargingState()
    Issue.record("expected notReady before activation")
  } catch let error as SessionError {
    #expect(error == .notReady)
  }

  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.setPersistentFault(
    .silence, for: BmapRequests.chargingAddress, op: .get)
  let readTask = Task {
    try await harness.session.readChargingState(timeout: .seconds(2))
  }
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(2))
  await harness.session.disconnectNow()
  do {
    _ = try await readTask.value
    Issue.record("expected notReady after disconnect")
  } catch let error as SessionError {
    #expect(error == .notReady)
  }
  #expect(await harness.session.state == .idle)

  // After shutdown a charging read is rejected without touching the wire.
  await harness.session.shutdown()
  await harness.stateTask.value
  await headphone.clearWireLog()
  do {
    _ = try await harness.session.readChargingState()
    Issue.record("expected notReady after shutdown")
  } catch let error as SessionError {
    #expect(error == .notReady)
  }
  #expect(await headphone.sentPackets().isEmpty)
}
