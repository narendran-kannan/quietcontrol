import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

// MARK: - Activation and withLink

@Test func virtualHeadphoneSessionProbesReadOnlyAndRunsWithLinkOperation() async throws {
  let harness = SessionHarness.make()
  let headphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen2)
  harness.factory.enqueueSuccess(headphone)

  await harness.session.activate()
  try await waitForReady(harness.session)

  let snapshot = await harness.session.snapshot()
  let info = try #require(snapshot.deviceInfo)
  #expect(info.productID == 0x4082)
  #expect(info.model == .qcUltraGen2)
  #expect(info.firmware == "2.0.1+virtual")
  let capabilities = try #require(snapshot.capabilities)
  #expect(capabilities.modelClass == .qcUltraGen2Headphones)
  #expect(capabilities.immersivePath == .audioModesSettings31_10)
  #expect(capabilities.routing4_12 == .unknown)

  let probePackets = await headphone.sentPackets()
  #expect(probePackets.map(\.address) == [
    BmapRequests.productIDAddress, BmapRequests.firmwareAddress,
  ])
  #expect(probePackets.allSatisfy { $0.operator == .get })
  #expect(harness.factory.callCount == 1)

  let batteryResponse = try await harness.session.withLink { link in
    try await link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  }
  let records = try BatteryRecord.decode(batteryResponse.payload)
  #expect(records.first?.percentValue == 80)
  #expect(records.first?.minutesRemaining == 120)
  #expect(await headphone.sentPackets().last?.address == BmapRequests.batteryAddress)

  // Idle timer is rescheduled after the operation completes.
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))
  await harness.stop()
}

@Test func virtualHeadphonePendingOperationTimeoutRollsBackAndRestoresIdleTimer() async throws {
  let harness = SessionHarness.make()
  let headphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1)
  harness.factory.enqueueSuccess(headphone)

  await harness.session.activate()
  try await waitForReady(harness.session)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))

  await headphone.injectFault(
    .silence, for: BmapRequests.currentModeAddress, op: .start)
  let operation = Task {
    try await harness.session.withLink { link in
      try await link.request(
        try BmapRequests.startMode(index: 2),
        expecting: .result,
        timeout: .seconds(4)
      )
    }
  }

  // While pending, the idle timer is paused and the link timeout is scheduled.
  try await waitUntil("pending operation holds idle timer off") {
    harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(4))
      && !harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(45))
  }
  harness.clock.advance(by: .seconds(4))
  do {
    _ = try await operation.value
    Issue.record("expected timeout from pending mode switch")
  } catch let error as BmapLinkError {
    if case .timeout = error {
      // Expected.
    } else {
      Issue.record("unexpected link error: \(error)")
    }
  } catch {
    Issue.record("unexpected error: \(error)")
  }

  // No optimistic state was confirmed: mode remains Quiet, session stays ready.
  #expect(await headphone.currentState().currentMode == 0)
  if case .ready = await harness.session.state {
    // Expected.
  } else {
    Issue.record("session should remain ready after failed pending operation")
  }
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(49))

  let confirmed = try await harness.session.withLink { link in
    try await link.request(
      BmapRequests.getCurrentMode(), expecting: .status, timeout: .seconds(1))
  }
  #expect(try ListeningModeState.decode(confirmed.payload) == .quiet)
  await harness.stop()
}

// MARK: - Drop / reconnect / backoff

@Test func virtualHeadphoneDropMidRequestReconnectsImmediatelyToNextFactoryTransport() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(probeTimeout: .seconds(1), idleTimeout: .seconds(3600)))
  let first = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1)
  let second = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen2)
  harness.factory.enqueueSuccess(first)
  harness.factory.enqueueSuccess(second)

  await harness.session.activate()
  try await waitForReady(harness.session)
  await first.injectFault(.dropConnection, for: BmapRequests.batteryAddress, op: .get)

  do {
    _ = try await harness.session.withLink { link in
      try await link.request(
        BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
    }
    Issue.record("expected drop to fail pending operation")
  } catch let error as BmapLinkError {
    switch error {
    case .transportClosed, .notConnected, .transportFailure:
      break
    default:
      Issue.record("unexpected link error after drop: \(error)")
    }
  } catch {
    Issue.record("unexpected error after drop: \(error)")
  }

  try await waitForState(harness.session, "ready on second transport") { state in
    if case .ready(let info) = state {
      return info.productID == 0x4082
    }
    return false
  }
  #expect(harness.factory.callCount == 2)
  #expect(harness.factory.callTimes == [0, 0])
  #expect(await first.isClosed)

  let battery = try await harness.session.withLink { link in
    try await link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  }
  #expect(try BatteryRecord.decode(battery.payload).first?.percentValue == 80)
  #expect(await second.sentPackets().last?.address == BmapRequests.batteryAddress)
  await harness.stop()
}

@Test func virtualHeadphoneFactoryReconnectBackoffOneImmediateThen1To30Capped() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(idleTimeout: .seconds(3600)))
  for _ in 0..<8 {
    harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("offline"))
  }
  let headphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1)
  harness.factory.enqueueSuccess(headphone)

  await harness.session.activate()
  try await waitForState(harness.session, "reconnecting attempt 2") {
    $0 == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)
  #expect(harness.factory.callTimes == [0, 0])
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(1))

  let steps: [(advance: Double, nextAttempt: Int, checkCallTime: Double, nextDelay: Double)] = [
    (1, 3, 1, 2),
    (2, 4, 3, 4),
    (4, 5, 7, 8),
    (8, 6, 15, 16),
    (16, 7, 31, 30),
    (30, 8, 61, 30),
  ]
  for step in steps {
    harness.clock.advance(by: .seconds(step.advance))
    try await waitForState(harness.session, "reconnecting attempt \(step.nextAttempt)") {
      $0 == .reconnecting(attempt: step.nextAttempt)
    }
    try await waitForFactoryCallCount(harness.factory, step.nextAttempt)
    #expect(harness.factory.callTimes.last == SessionFakeClock.seconds(step.checkCallTime))
    try await waitForSleeper(
      harness.clock,
      deadline: SessionFakeClock.seconds(step.checkCallTime + step.nextDelay))
  }

  // Attempt 8 lands at t=91s after the 30 s cap and succeeds with VirtualHeadphone.
  harness.clock.advance(by: .seconds(30))
  try await waitForReady(harness.session)
  #expect(harness.factory.callCount == 9)
  #expect(harness.factory.callTimes == [
    0, 0,
    SessionFakeClock.seconds(1),
    SessionFakeClock.seconds(3),
    SessionFakeClock.seconds(7),
    SessionFakeClock.seconds(15),
    SessionFakeClock.seconds(31),
    SessionFakeClock.seconds(61),
    SessionFakeClock.seconds(91),
  ])
  let probePackets = await headphone.sentPackets()
  #expect(probePackets.map(\.address) == [
    BmapRequests.productIDAddress, BmapRequests.firmwareAddress,
  ])
  await harness.stop()
}

// MARK: - Idle disconnect

@Test func virtualHeadphoneIdleDisconnectCancelsInFlightCapabilityProbe() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(60),
      idleTimeout: .seconds(45)
    ))
  let headphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1)
  await headphone.injectFault(.silence, for: BmapRequests.productIDAddress, op: .get)
  harness.factory.enqueueSuccess(headphone)

  await harness.session.activate()
  try await waitUntil("probe request in flight with idle and timeout sleepers") {
    await headphone.sentPackets().count == 1
      && harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(45))
      && harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(60))
  }
  harness.clock.advance(by: .seconds(45))
  try await waitForState(harness.session, "idle after idle timeout") { $0 == .idle }
  try await waitUntil("transport closed by idle release") { await headphone.isClosed }
  #expect(harness.factory.callCount == 1)

  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == 1)
  #expect(await harness.session.state == .idle)
  await harness.stop()
}

@Test func virtualHeadphoneIdleDisconnectCancelsBackoffRetries() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      idleTimeout: .seconds(45),
      reconnectBaseDelay: .seconds(60),
      reconnectMaxDelay: .seconds(120)
    ))
  for _ in 0..<4 {
    harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("offline"))
  }
  await harness.session.activate()
  try await waitForState(harness.session, "reconnecting attempt 2 with long backoff") {
    $0 == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(60))
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))

  harness.clock.advance(by: .seconds(45))
  try await waitForState(harness.session, "idle releases backoff") { $0 == .idle }
  harness.clock.advance(by: .seconds(240))
  await Task.yield()
  #expect(harness.factory.callCount == 2)
  #expect(await harness.session.state == .idle)
  await harness.stop()
}

// MARK: - Events

@Test func virtualHeadphoneUnsolicitedPushIsLoggedAndSessionStaysReady() async throws {
  let harness = SessionHarness.make()
  let headphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1)
  harness.factory.enqueueSuccess(headphone)

  await harness.session.activate()
  try await waitForReady(harness.session)

  await headphone.pushStatus(for: BmapRequests.currentModeAddress, payload: [0xFF])
  try await waitUntil("unsolicited packet logged") {
    harness.logger.messages.contains { $0.contains("unsolicited packet 31.3") }
  }
  if case .ready = await harness.session.state {
    // Unsolicited pushes are events, not session failures.
  } else {
    Issue.record("unsolicited push should not change ready state")
  }

  let response = try await harness.session.withLink { link in
    try await link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  }
  #expect(try BatteryRecord.decode(response.payload).first?.percentValue == 80)
  await harness.stop()
}
