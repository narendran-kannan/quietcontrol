import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing

// MARK: - Activation, probing, state snapshots

@Test func activateConnectsProbesReadOnlyAndPublishesReadySnapshot() async throws {
  let harness = SessionHarness.make()
  let diagnostics = LinkDiagnostics(
    transport: "ble",
    characteristicRole: "secure",
    characteristicUUID: "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8",
    discoveryPath: "serviceScan",
    rssi: -42,
    peripheralIdentifier: UUID(),
    advertisedName: "Someone's Headphones"
  )
  let transport = SessionFakeTransport(
    productID: 0x4066, variant: 2, firmware: "4.0.1")
  harness.factory.enqueueSuccess(transport, diagnostics: diagnostics)

  #expect(SessionConfiguration().idleTimeout == .seconds(45))

  await harness.session.activate()
  try await waitForReady(harness.session)

  let snapshot = await harness.session.snapshot()
  guard case .ready(let info) = snapshot.state else {
    Issue.record("expected ready, got \(snapshot.state)")
    return
  }
  #expect(info.productID == 0x4066)
  #expect(info.variant == 2)
  #expect(info.firmware == "4.0.1")
  #expect(info.model == .qcUltraGen1)
  #expect(info.characteristic == "secure")
  #expect(info.diagnostics == diagnostics)
  #expect(snapshot.deviceInfo == info)
  #expect(snapshot.lastError == nil)

  let capabilities = try #require(snapshot.capabilities)
  #expect(capabilities.modelClass == .qcUltraGen1Headphones)
  #expect(capabilities.listeningModesSupported)
  #expect(capabilities.immersivePath == .spatialAudio5_15)
  #expect(capabilities.audioSourcesSupported)
  #expect(capabilities.pairingSupported)
  #expect(capabilities.earbudsBatteryComponents.isEmpty)
  #expect(capabilities.routing4_12 == .unknown)
  #expect(capabilities.supportsConfigurationWrites)

  // Traffic during connect/capability probing must be GET-only, minimal, and
  // never use SET/SETGET/START.
  let sent = await transport.sent
  #expect(sent.map(\.address) == [BmapRequests.productIDAddress, BmapRequests.firmwareAddress])
  #expect(sent.allSatisfy { $0.operator == .get })
  #expect(sent.allSatisfy { $0.operator.rawValue == BmapOperator.get.rawValue })
  #expect(harness.factory.callCount == 1)
  #expect(harness.factory.recordedTimeouts == [.seconds(10)])
  #expect(harness.factory.maxConcurrentCalls == 1)

  await harness.stop()
  let recorded = await harness.recorder.snapshot
  #expect(recorded.count >= 3)
  #expect(recorded.first == .connecting)
  #expect(recorded.contains(.connecting))
  #expect(recorded.contains(where: isReady))
  #expect(recorded.last == .idle)
  let streamFinished = await harness.recorder.isFinished
  #expect(streamFinished)
  #expect(await transport.closeCallCount >= 1)
}

@Test func permanentBluetoothErrorsMapToUnavailableAndStopRetries() async throws {
  let cases: [(HeadphoneConnectionError, UnavailableReason, SessionError)] = [
    (.bluetoothOff, .bluetoothOff, .bluetoothOff),
    (.bluetoothUnauthorized, .bluetoothUnauthorized, .bluetoothUnauthorized),
    (.bluetoothUnsupported, .bluetoothUnsupported, .bluetoothUnsupported),
    (
      .bluetoothUnavailable("adapter resetting"),
      .bluetoothUnavailable("adapter resetting"),
      .bluetoothUnavailable("adapter resetting")
    ),
  ]

  for (connectionError, expectedReason, expectedError) in cases {
    let harness = SessionHarness.make()
    harness.factory.enqueueFailure(connectionError)
    await harness.session.activate()

    try await waitForState(
      harness.session,
      "unavailable(\(expectedReason))"
    ) { state in
      state == .unavailable(expectedReason)
    }
    #expect(await harness.session.lastError == expectedError)
    #expect(await harness.session.deviceInfo == nil)
    #expect(await harness.session.capabilities == nil)
    #expect(harness.factory.callCount == 1)

    try await waitUntil("idle timer cancelled on unavailable") {
      harness.clock.sleeperCount == 0
    }
    harness.clock.advance(by: .seconds(120))
    await Task.yield()
    #expect(harness.factory.callCount == 1)
    #expect(await harness.session.state == .unavailable(expectedReason))

    await harness.stop()
  }
}

@Test func retryNowRecoversAfterUnavailableAndClearsLastError() async throws {
  let harness = SessionHarness.make()
  harness.factory.enqueueFailure(HeadphoneConnectionError.bluetoothOff)
  let transport = SessionFakeTransport(productID: 0x4082, firmware: "2.0.0")
  harness.factory.enqueueSuccess(transport)

  await harness.session.activate()
  try await waitForState(harness.session, "unavailable bluetoothOff") { state in
    state == .unavailable(.bluetoothOff)
  }
  #expect(await harness.session.lastError == .bluetoothOff)

  await harness.session.retryNow()
  try await waitForReady(harness.session)
  #expect(harness.factory.callCount == 2)
  #expect(await harness.session.lastError == nil)
  let info = try #require(await harness.session.deviceInfo)
  #expect(info.productID == 0x4082)
  #expect(await harness.session.capabilities?.immersivePath == .audioModesSettings31_10)

  await harness.stop()
}

@Test func initialTransientFailureRetriesOnceImmediatelyThenBacksOff() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(3600))
  let harness = SessionHarness.make(configuration: config)
  harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("transient"))
  harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("still gone"))
  let transport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(transport)

  await harness.session.activate()
  // Initial attempt (0) fails -> immediate attempt 1 (1) fails -> backoff attempt 2 (1 s).
  try await waitForState(harness.session, "reconnecting attempt 2") { state in
    state == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)
  #expect(harness.factory.callTimes == [0, 0])
  #expect(await harness.session.lastError == .connectionFailed("still gone"))
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(1))

  harness.clock.advance(by: .seconds(1))
  try await waitForReady(harness.session)
  #expect(harness.factory.callCount == 3)
  #expect(harness.factory.callTimes == [0, 0, SessionFakeClock.seconds(1)])
  #expect(await harness.session.lastError == nil)

  await harness.stop()
}

// MARK: - Backoff timing / retry policy

@Test func backoffScheduleIsOneImmediateThen1_2_4_8_16_30Capped() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(3600))
  let harness = SessionHarness.make(configuration: config)
  for _ in 0..<12 {
    harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("offline"))
  }

  await harness.session.activate()
  // Initial attempt 0 and immediate retry attempt 1 both happen at t=0.
  try await waitForState(harness.session, "reconnecting attempt 2") { state in
    state == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)
  #expect(harness.factory.callTimes == [0, 0])
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(1))

  let steps: [(advance: Double, attempt: Int, nextDelay: Double, expectedTime: Double)] = [
    (1, 3, 2, 1),
    (2, 4, 4, 3),
    (4, 5, 8, 7),
    (8, 6, 16, 15),
    (16, 7, 30, 31),
    (30, 8, 30, 61),
  ]

  for step in steps {
    harness.clock.advance(by: .seconds(step.advance))
    try await waitForState(harness.session, "reconnecting attempt \(step.attempt)") { state in
      state == .reconnecting(attempt: step.attempt)
    }
    try await waitForFactoryCallCount(harness.factory, step.attempt)
    #expect(harness.factory.callTimes.last == SessionFakeClock.seconds(step.expectedTime))
    let nextDeadline = SessionFakeClock.seconds(step.expectedTime + step.nextDelay)
    try await waitForSleeper(harness.clock, deadline: nextDeadline)
  }
  #expect(harness.factory.callTimes == [
    0,
    0,
    SessionFakeClock.seconds(1),
    SessionFakeClock.seconds(3),
    SessionFakeClock.seconds(7),
    SessionFakeClock.seconds(15),
    SessionFakeClock.seconds(31),
    SessionFakeClock.seconds(61),
  ])

  // Deactivate stops all further attempts.
  await harness.session.deactivate()
  #expect(await harness.session.state == .idle)
  harness.clock.advance(by: .seconds(300))
  await Task.yield()
  #expect(harness.factory.callCount == 8)
  await harness.stop()
}

@Test func reconnectDelayConfigurationIsCappedAndCustomizable() {
  let config = SessionConfiguration()
  #expect(config.reconnectDelay(forAttempt: 1) == .zero)
  #expect(config.reconnectDelay(forAttempt: 2) == .seconds(1))
  #expect(config.reconnectDelay(forAttempt: 3) == .seconds(2))
  #expect(config.reconnectDelay(forAttempt: 4) == .seconds(4))
  #expect(config.reconnectDelay(forAttempt: 5) == .seconds(8))
  #expect(config.reconnectDelay(forAttempt: 6) == .seconds(16))
  #expect(config.reconnectDelay(forAttempt: 7) == .seconds(30))
  #expect(config.reconnectDelay(forAttempt: 50) == .seconds(30))

  let custom = SessionConfiguration(
    reconnectBaseDelay: .milliseconds(250),
    reconnectMaxDelay: .seconds(1)
  )
  #expect(custom.reconnectDelay(forAttempt: 2) == .milliseconds(250))
  #expect(custom.reconnectDelay(forAttempt: 3) == .milliseconds(500))
  #expect(custom.reconnectDelay(forAttempt: 4) == .seconds(1))
  #expect(custom.reconnectDelay(forAttempt: 5) == .seconds(1))
}

// MARK: - Drops at each phase

@Test func dropDuringCapabilityProbeReconnectsImmediately() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(3600))
  let harness = SessionHarness.make(configuration: config)
  let silentProductTransport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      if packet.address == BmapRequests.productIDAddress { return [] }
      return nil
    }
  )
  let secondTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(silentProductTransport)
  harness.factory.enqueueSuccess(secondTransport)

  await harness.session.activate()
  try await waitUntil("first probe sent") {
    await silentProductTransport.sentCount == 1
  }
  await silentProductTransport.drop()

  try await waitForReady(harness.session)
  #expect(harness.factory.callCount == 2)
  #expect(harness.factory.callTimes == [0, 0])
  #expect(await silentProductTransport.closeCallCount >= 1)
  try await waitUntil("reconnecting state recorded") {
    await harness.recorder.snapshot.contains(.reconnecting(attempt: 1))
  }
  #expect(await harness.session.lastError == nil)

  await harness.stop()
}

@Test func dropWhileReadyReconnectsImmediately() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(3600))
  let harness = SessionHarness.make(configuration: config)
  let firstTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  let secondTransport = SessionFakeTransport(productID: 0x4082, firmware: "2.0.0")
  harness.factory.enqueueSuccess(firstTransport)
  harness.factory.enqueueSuccess(secondTransport)

  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(await harness.session.deviceInfo?.productID == 0x4066)

  await firstTransport.drop()
  try await waitForState(harness.session, "reconnected to second device") { state in
    if case .ready(let info) = state {
      return info.productID == 0x4082
    }
    return false
  }
  #expect(harness.factory.callCount == 2)
  #expect(harness.factory.callTimes == [0, 0])
  #expect(await firstTransport.closeCallCount >= 1)
  try await waitUntil("reconnecting state recorded") {
    await harness.recorder.snapshot.contains(.reconnecting(attempt: 1))
  }
  #expect(await harness.session.lastError == nil)

  await harness.stop()
}

@Test func dropDuringPendingRequestFailsOperationAndReconnects() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(3600))
  let harness = SessionHarness.make(configuration: config)
  let firstTransport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      if packet.address == BmapRequests.batteryAddress { return [] }
      return nil
    }
  )
  let secondTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.1")
  harness.factory.enqueueSuccess(firstTransport)
  harness.factory.enqueueSuccess(secondTransport)

  await harness.session.activate()
  try await waitForReady(harness.session)

  let operation = Task {
    try await harness.session.withLink { link in
      try await link.request(
        BmapRequests.getBattery(),
        expecting: .status,
        timeout: .seconds(30)
      )
    }
  }
  try await waitUntil("battery request sent") {
    await firstTransport.sentCount == 3
  }
  await firstTransport.drop()

  do {
    _ = try await operation.value
    Issue.record("expected pending request to fail on drop")
  } catch let error as BmapLinkError {
    #expect(error == .transportClosed || error == .notConnected)
  }

  try await waitForState(harness.session, "reconnected firmware 1.0.1") { state in
    if case .ready(let info) = state {
      return info.firmware == "1.0.1"
    }
    return false
  }
  #expect(harness.factory.callCount == 2)
  #expect(await harness.session.deviceInfo?.firmware == "1.0.1")
  #expect(await harness.session.lastError == nil)
  try await waitUntil("reconnecting state recorded") {
    await harness.recorder.snapshot.contains(.reconnecting(attempt: 1))
  }

  await harness.stop()
}

@Test func dropDuringReconnectBackoffCycleContinuesBackoff() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(3600))
  let harness = SessionHarness.make(configuration: config)
  let readyTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  let silentProbeTransport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      if packet.address == BmapRequests.firmwareAddress { return [] }
      return nil
    }
  )
  let finalTransport = SessionFakeTransport(productID: 0x4066, firmware: "2.0.0")
  harness.factory.enqueueSuccess(readyTransport)
  harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("still gone"))
  harness.factory.enqueueSuccess(silentProbeTransport)
  harness.factory.enqueueSuccess(finalTransport)

  await harness.session.activate()
  try await waitForReady(harness.session)

  // Ready drop -> immediate retry attempt 1 fails -> 1 s backoff to attempt 2.
  await readyTransport.drop()
  try await waitForState(harness.session, "reconnecting attempt 2") { state in
    state == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(1))

  // Backoff attempt 2 connects, then drops during probing: that attempt
  // failed, so the next retry is attempt 3 after a 2 s backoff (not immediate).
  harness.clock.advance(by: .seconds(1))
  try await waitUntil("probe on backoff attempt 2 sent") {
    await silentProbeTransport.sentCount == 2
  }
  await silentProbeTransport.drop()
  try await waitForState(harness.session, "reconnecting attempt 3") { state in
    state == .reconnecting(attempt: 3)
  }
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(3))
  #expect(harness.factory.callCount == 3)
  #expect(harness.factory.callTimes == [0, 0, SessionFakeClock.seconds(1)])

  harness.clock.advance(by: .seconds(2))
  try await waitForReady(harness.session)
  #expect(harness.factory.callCount == 4)
  #expect(await harness.session.deviceInfo?.firmware == "2.0.0")

  await harness.stop()
}

// MARK: - disconnectNow / cancel / concurrency

@Test func disconnectNowCancelsInFlightConnectionAndPreventsFurtherAttempts() async throws {
  let harness = SessionHarness.make()
  harness.factory.enqueueHang()

  await harness.session.activate()
  try await waitForFactoryCallCount(harness.factory, 1)
  #expect(await harness.session.state == .connecting)
  #expect(harness.factory.concurrentCalls == 1)

  await harness.session.disconnectNow()
  #expect(await harness.session.state == .idle)
  try await waitUntil("in-flight connect cancelled") {
    harness.factory.concurrentCalls == 0 && harness.factory.cancelledHangCount == 1
  }
  try await waitUntil("idle timer cancelled") {
    harness.clock.sleeperCount == 0
  }

  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == 1)
  #expect(await harness.session.state == .idle)

  await harness.stop()
}

@Test func disconnectNowDiscardsRacingStaleConnectionAndStartsNothing() async throws {
  let harness = SessionHarness.make()
  harness.factory.enqueueHang(ignoreCancellation: true)

  await harness.session.activate()
  try await waitForFactoryCallCount(harness.factory, 1)
  await harness.session.disconnectNow()
  #expect(await harness.session.state == .idle)

  let staleTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  #expect(harness.factory.resolveHangSuccess(staleTransport))
  try await waitUntil("stale transport closed") {
    await staleTransport.isClosed
  }
  #expect(await staleTransport.closeCallCount >= 1)
  #expect(harness.factory.callCount == 1)
  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == 1)
  #expect(await harness.session.state == .idle)

  await harness.stop()
}

@Test func disconnectNowCancelsBackoffAndIdleTimer() async throws {
  let harness = SessionHarness.make()
  let firstTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(firstTransport)
  harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("gone"))

  await harness.session.activate()
  try await waitForReady(harness.session)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))
  await firstTransport.drop()
  try await waitForState(harness.session, "backoff attempt 2") { state in
    state == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(1))

  await harness.session.disconnectNow()
  #expect(await harness.session.state == .idle)
  try await waitUntil("all timers cancelled by disconnectNow") {
    harness.clock.sleeperCount == 0
  }

  harness.clock.advance(by: .seconds(300))
  await Task.yield()
  #expect(harness.factory.callCount == 2)
  #expect(await harness.session.state == .idle)
  #expect(harness.factory.maxConcurrentCalls == 1)

  await harness.stop()
}

@Test func retryNowDuringIgnoredCancellationNeverOverlapsConnections() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(3600))
  let harness = SessionHarness.make(configuration: config)
  harness.factory.enqueueHang(ignoreCancellation: true)

  await harness.session.activate()
  try await waitForFactoryCallCount(harness.factory, 1)
  #expect(harness.factory.concurrentCalls == 1)

  // retryNow cancels the old task, but the fake factory ignores cancellation:
  // the session must not start the replacement until the old call returns.
  await harness.session.retryNow()
  let secondTransport = SessionFakeTransport(productID: 0x4082, firmware: "3.0.0")
  harness.factory.enqueueSuccess(secondTransport)
  await Task.yield()
  #expect(harness.factory.callCount == 1)
  #expect(harness.factory.concurrentCalls == 1)

  let staleTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  #expect(harness.factory.resolveHangSuccess(staleTransport))
  try await waitUntil("stale transport closed") {
    await staleTransport.isClosed
  }
  try await waitForReady(harness.session)
  #expect(harness.factory.callCount == 2)
  #expect(harness.factory.maxConcurrentCalls == 1)
  #expect(harness.factory.concurrentCalls == 0)
  #expect(await harness.session.deviceInfo?.productID == 0x4082)
  #expect(await staleTransport.closeCallCount >= 1)

  await harness.stop()
}

// MARK: - Idle disconnect

@Test func idleTimeoutAfterDefault45sReleasesLinkAndStopsRetries() async throws {
  let harness = SessionHarness.make()
  let transport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(transport)

  await harness.session.activate()
  try await waitForReady(harness.session)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))

  harness.clock.advance(by: .seconds(40))
  await Task.yield()
  #expect(await harness.session.state != .idle)

  // Any activity resets the full 45 s window (40 s elapsed + 45 s = 85 s).
  await harness.session.recordActivity()
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(85))
  harness.clock.advance(by: .seconds(44))
  await Task.yield()
  #expect(await harness.session.state != .idle)

  harness.clock.advance(by: .seconds(1))
  try await waitForState(harness.session, "idle after timeout") { $0 == .idle }
  try await waitUntil("link closed on idle release") {
    await transport.closeCallCount >= 1
  }
  #expect(await harness.session.deviceInfo == nil)
  #expect(await harness.session.capabilities == nil)
  #expect(await harness.session.lastError == nil)
  #expect(harness.factory.callCount == 1)

  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == 1)
  #expect(await harness.session.state == .idle)

  await harness.stop()
}

@Test func panelOpenPausesIdleTimerAndPanelCloseRestartsIt() async throws {
  let harness = SessionHarness.make()
  let transport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(transport)

  await harness.session.activate()
  try await waitForReady(harness.session)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))

  await harness.session.panelDidOpen()
  try await waitUntil("panel open pauses idle timer") {
    harness.clock.sleeperCount == 0
  }
  harness.clock.advance(by: .seconds(100))
  await Task.yield()
  #expect(await harness.session.state != .idle)
  #expect(await transport.closeCallCount == 0)

  await harness.session.panelDidClose()
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(145))
  harness.clock.advance(by: .seconds(44))
  await Task.yield()
  #expect(await harness.session.state != .idle)
  harness.clock.advance(by: .seconds(1))
  try await waitForState(harness.session, "idle after panel close timeout") { $0 == .idle }
  #expect(await transport.closeCallCount >= 1)

  await harness.stop()
}

@Test func operationResetsIdleTimerAndHoldsItOffWhilePending() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(45))
  let harness = SessionHarness.make(configuration: config)
  let transport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      // Battery stays silent so the operation can be held pending.
      if packet.address == BmapRequests.batteryAddress { return [] }
      return nil
    }
  )
  harness.factory.enqueueSuccess(transport)

  await harness.session.activate()
  try await waitForReady(harness.session)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))

  let operation = Task {
    try await harness.session.withLink { link in
      try await link.request(
        BmapRequests.getBattery(),
        expecting: .status,
        timeout: .seconds(100)
      )
    }
  }
  try await waitUntil("battery request pending") {
    await transport.sentCount == 3
  }
  // The idle timer is paused while the operation is pending; only the request
  // timeout (100 s) should remain.
  try await waitUntil("idle timer paused during operation") {
    harness.clock.sleeperDeadlines == [SessionFakeClock.seconds(100)]
  }

  harness.clock.advance(by: .seconds(90))
  await Task.yield()
  #expect(await harness.session.state != .idle)

  harness.clock.advance(by: .seconds(10))
  do {
    _ = try await operation.value
    Issue.record("expected request timeout")
  } catch let error as BmapLinkError {
    guard case .timeout = error else {
      Issue.record("expected timeout, got \(error)")
      return
    }
  }
  #expect(await harness.session.state != .idle)
  // Operation completion resets the idle window from t=100 s -> 145 s.
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(145))
  harness.clock.advance(by: .seconds(45))
  try await waitForState(harness.session, "idle after operation timeout") { $0 == .idle }

  await harness.stop()
}

@Test func idleDisconnectCancelsInFlightConnection() async throws {
  let config = SessionConfiguration(idleTimeout: .seconds(45))
  let harness = SessionHarness.make(configuration: config)
  harness.factory.enqueueHang()

  await harness.session.activate()
  try await waitForFactoryCallCount(harness.factory, 1)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(45))

  harness.clock.advance(by: .seconds(45))
  try await waitForState(harness.session, "idle timeout cancels in-flight connect") {
    $0 == .idle
  }
  try await waitUntil("factory cancellation observed") {
    harness.factory.concurrentCalls == 0 && harness.factory.cancelledHangCount == 1
  }
  #expect(harness.factory.callCount == 1)
  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == 1)
  #expect(await harness.session.state == .idle)

  await harness.stop()
}

@Test func idleDisconnectCancelsBackoffRetries() async throws {
  let harness = SessionHarness.make()
  let firstTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(firstTransport)
  for _ in 0..<8 {
    harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("gone"))
  }

  await harness.session.activate()
  try await waitForReady(harness.session)
  await firstTransport.drop()
  try await waitForState(harness.session, "reconnecting attempt 2") { state in
    state == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(1))

  // Walk backoff to t=31 s (reconnecting attempt 7 waits until t=61 s). The
  // idle timer from ready (t=0, 45 s) is still pending and fires before it.
  let advances: [(Double, Int, Double)] = [
    (1, 3, 3),
    (2, 4, 7),
    (4, 5, 15),
    (8, 6, 31),
    (16, 7, 61),
  ]
  for (advance, attempt, deadline) in advances {
    harness.clock.advance(by: .seconds(advance))
    try await waitForState(harness.session, "reconnecting attempt \(attempt)") { state in
      state == .reconnecting(attempt: attempt)
    }
    try await waitForFactoryCallCount(harness.factory, attempt)
    try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(deadline))
  }
  #expect(harness.factory.callCount == 7)
  #expect(harness.clock.currentTimeNanos == SessionFakeClock.seconds(31))

  harness.clock.advance(by: .seconds(14))
  try await waitForState(harness.session, "idle cancels backoff") { $0 == .idle }
  try await waitUntil("backoff sleeper cancelled") {
    harness.clock.sleeperCount == 0
  }
  #expect(harness.factory.callCount == 7)
  harness.clock.advance(by: .seconds(300))
  await Task.yield()
  #expect(harness.factory.callCount == 7)
  #expect(await harness.session.state == .idle)

  await harness.stop()
}

// MARK: - Capability matrix / overrides / model detection

@Test func capabilityMatrixForKnownAndUnknownProductsAndReadOnlyProbes() async throws {
  struct Case {
    let productID: UInt16
    let modelClass: DeviceModelClass
    let immersivePath: ImmersivePath
    let earbudsComponents: [EarbudsBatteryComponent]
    let writes: Bool
  }

  let cases: [Case] = [
    Case(
      productID: 0x4066,
      modelClass: .qcUltraGen1Headphones,
      immersivePath: .spatialAudio5_15,
      earbudsComponents: [],
      writes: true
    ),
    Case(
      productID: 0x4082,
      modelClass: .qcUltraGen2Headphones,
      immersivePath: .audioModesSettings31_10,
      earbudsComponents: [],
      writes: true
    ),
    Case(
      productID: 0x4062,
      modelClass: .qcUltraEarbuds2,
      immersivePath: .audioModesSettings31_10,
      earbudsComponents: [.right, .left, .chargingCase, .combined],
      writes: true
    ),
    Case(
      productID: 0x1234,
      modelClass: .unknown,
      immersivePath: .none,
      earbudsComponents: [],
      writes: false
    ),
  ]

  for testCase in cases {
    let harness = SessionHarness.make()
    // Deliberately misleading advertised name: model detection must come from
    // BMAP product ID only.
    let transport = SessionFakeTransport(
      productID: testCase.productID, variant: 1, firmware: "1.2.3")
    harness.factory.enqueueSuccess(
      transport,
      diagnostics: LinkDiagnostics(
        transport: "ble",
        characteristicRole: "unsecure",
        advertisedName: "Bose QuietComfort Ultra Gen 2"
      )
    )
    await harness.session.activate()
    try await waitForReady(harness.session)
    let capabilities = try #require(await harness.session.capabilities)

    #expect(capabilities.productID == testCase.productID)
    #expect(capabilities.modelClass == testCase.modelClass)
    #expect(capabilities.immersivePath == testCase.immersivePath)
    #expect(capabilities.earbudsBatteryComponents == testCase.earbudsComponents)
    #expect(capabilities.routing4_12 == .unknown)
    #expect(capabilities.supportsConfigurationWrites == testCase.writes)
    if testCase.modelClass == .unknown {
      #expect(capabilities.listeningModesSupported == false)
      #expect(capabilities.audioSourcesSupported == false)
      #expect(capabilities.pairingSupported == false)
      #expect(capabilities.immersivePath == .none)
    } else {
      #expect(capabilities.listeningModesSupported)
      #expect(capabilities.audioSourcesSupported)
      #expect(capabilities.pairingSupported)
    }

    let sent = await transport.sent
    #expect(sent.count == 2)
    #expect(sent.allSatisfy { $0.operator == .get })
    #expect(sent.map(\.address) == [BmapRequests.productIDAddress, BmapRequests.firmwareAddress])
    #expect(await harness.session.deviceInfo?.characteristic == "unsecure")

    await harness.stop()
  }
}

@Test func capabilityOverrideCanSupplyRouting412AndImmersivePath() async throws {
  let override = DeviceCapabilityOverride(
    immersivePath: .audioModesSettings31_10,
    pairingSupported: false,
    routing4_12: .supported
  )
  let harness = SessionHarness.make(capabilityOverrides: [0x4066: override])
  let transport = SessionFakeTransport(productID: 0x4066, firmware: "9.9.9")
  harness.factory.enqueueSuccess(transport)
  await harness.session.activate()
  try await waitForReady(harness.session)
  let capabilities = try #require(await harness.session.capabilities)
  #expect(capabilities.productID == 0x4066)
  #expect(capabilities.modelClass == .qcUltraGen1Headphones)
  #expect(capabilities.immersivePath == .audioModesSettings31_10)
  #expect(capabilities.pairingSupported == false)
  #expect(capabilities.listeningModesSupported)
  #expect(capabilities.audioSourcesSupported)
  #expect(capabilities.routing4_12 == .supported)
  #expect(capabilities.supportsConfigurationWrites)
  await harness.stop()
}

@Test func unknownProductOverrideCanStillBeConservativeByDefault() {
  let base = DeviceCapabilityResolver.resolve(productID: 0x9999, firmware: "1.0")
  #expect(base.modelClass == .unknown)
  #expect(base.immersivePath == .none)
  #expect(base.routing4_12 == .unknown)
  #expect(base.supportsConfigurationWrites == false)
  let overridden = DeviceCapabilityResolver.resolve(
    productID: 0x9999,
    firmware: "1.0",
    override: DeviceCapabilityOverride(routing4_12: .unsupported)
  )
  #expect(overridden.routing4_12 == .unsupported)
  #expect(overridden.supportsConfigurationWrites == false)
}

// MARK: - Failure mapping / probe errors

@Test func probeProtocolErrorFailsWithoutRetrying() async throws {
  let harness = SessionHarness.make()
  let transport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      if packet.address == BmapRequests.productIDAddress {
        return [
          BmapPacket(block: 0, function: 3, operator: .error, payload: [4])
        ]
      }
      return nil
    }
  )
  harness.factory.enqueueSuccess(transport)

  await harness.session.activate()
  try await waitForState(harness.session, "failed capability probe") { state in
    if case .failed(.capabilityProbeFailed) = state { return true }
    return false
  }
  let lastError = try #require(await harness.session.lastError)
  guard case .protocolError(let detail) = lastError else {
    Issue.record("expected protocolError, got \(lastError)")
    return
  }
  #expect(detail.code.protocolErrorKind == .functionNotSupported)
  #expect(await transport.sent.count == 1)
  #expect(await transport.closeCallCount >= 1)
  #expect(await harness.session.deviceInfo == nil)
  #expect(await harness.session.capabilities == nil)

  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == 1)
  #expect(await harness.session.state != .idle)

  await harness.stop()
}

@Test func probeTimeoutAndMalformedIdentityFailWithoutRetrying() async throws {
  // Timeout case.
  let timeoutHarness = SessionHarness.make(
    configuration: SessionConfiguration(probeTimeout: .seconds(2), idleTimeout: .seconds(600))
  )
  let silentTransport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      if packet.address == BmapRequests.productIDAddress { return [] }
      return nil
    }
  )
  timeoutHarness.factory.enqueueSuccess(silentTransport)
  await timeoutHarness.session.activate()
  try await waitUntil("product ID request sent") {
    await silentTransport.sentCount == 1
  }
  try await waitForSleeper(timeoutHarness.clock, deadline: SessionFakeClock.seconds(2))
  timeoutHarness.clock.advance(by: .seconds(2))
  try await waitForState(timeoutHarness.session, "probe timeout failed") { state in
    if case .failed(.capabilityProbeFailed) = state { return true }
    return false
  }
  if case .capabilityProbeFailed(let detail)? = await timeoutHarness.session.lastError {
    #expect(detail.contains("timed out"))
  } else {
    Issue.record("expected capabilityProbeFailed timeout")
  }
  timeoutHarness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(timeoutHarness.factory.callCount == 1)
  await timeoutHarness.stop()

  // Malformed identity payload case.
  let malformedHarness = SessionHarness.make()
  let malformedTransport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      if packet.address == BmapRequests.productIDAddress {
        return [BmapPacket(block: 0, function: 3, operator: .status, payload: [0x40])]
      }
      return nil
    }
  )
  malformedHarness.factory.enqueueSuccess(malformedTransport)
  await malformedHarness.session.activate()
  try await waitForState(malformedHarness.session, "malformed identity failed") { state in
    if case .failed(.capabilityProbeFailed) = state { return true }
    return false
  }
  if case .capabilityProbeFailed(let detail)? = await malformedHarness.session.lastError {
    #expect(detail.contains("malformed"))
  } else {
    Issue.record("expected capabilityProbeFailed malformed")
  }
  await malformedHarness.stop()
}

@Test func withLinkRequiresReadyAndFactoryTimeoutIsForwarded() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(connectTimeout: .seconds(7))
  )
  do {
    _ = try await harness.session.withLink { _ in 42 }
    Issue.record("expected notReady")
  } catch let error as SessionError {
    #expect(error == .notReady)
  }

  let transport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(transport)
  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(harness.factory.recordedTimeouts == [.seconds(7)])

  let value = try await harness.session.withLink { link in
    let response = try await link.request(
      BmapRequests.getBattery(),
      expecting: .status,
      timeout: .seconds(1)
    )
    return response.payload
  }
  #expect(value == [80, 0xFF, 0xFF, 0])

  await harness.stop()
  do {
    _ = try await harness.session.withLink { _ in true }
    Issue.record("expected notReady after shutdown")
  } catch let error as SessionError {
    #expect(error == .notReady)
  }
}

// MARK: - Clean shutdown / shutdown while in-flight

@Test func shutdownClosesLinkFailsPendingOperationAndFinishesStateStream() async throws {
  let harness = SessionHarness.make()
  let transport = SessionFakeTransport(
    productID: 0x4066,
    firmware: "1.0.0",
    responseOverride: { packet in
      if packet.address == BmapRequests.batteryAddress { return [] }
      return nil
    }
  )
  harness.factory.enqueueSuccess(transport)
  await harness.session.activate()
  try await waitForReady(harness.session)

  let pendingOperation = Task {
    try await harness.session.withLink { link in
      try await link.request(
        BmapRequests.getBattery(),
        expecting: .status,
        timeout: .seconds(100)
      )
    }
  }
  try await waitUntil("pending battery request sent") {
    await transport.sentCount == 3
  }

  await harness.session.shutdown()
  #expect(await harness.session.state == .idle)
  #expect(await transport.closeCallCount >= 1)
  #expect(await transport.isClosed)
  do {
    _ = try await pendingOperation.value
    Issue.record("expected pending operation to fail on shutdown")
  } catch let error as BmapLinkError {
    #expect(error == .notConnected || error == .transportClosed || error == .cancelled)
  }
  try await waitUntil("session timers cancelled on shutdown") {
    harness.clock.sleeperCount == 0
  }

  // The state stream is finished (no stuck listener).
  await harness.stateTask.value
  #expect(await harness.recorder.isFinished)
  let finalStates = await harness.recorder.snapshot
  #expect(finalStates.last == .idle)

  // Post-shutdown calls are no-ops.
  let callsAfterShutdown = harness.factory.callCount
  await harness.session.activate()
  await harness.session.retryNow()
  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == callsAfterShutdown)
  await harness.session.shutdown()
  #expect(await harness.session.state == .idle)
}

@Test func shutdownWhileConnectingCancelsFactoryAndFinishesStream() async throws {
  let harness = SessionHarness.make()
  harness.factory.enqueueHang()
  await harness.session.activate()
  try await waitForFactoryCallCount(harness.factory, 1)

  await harness.session.shutdown()
  try await waitUntil("factory cancelled on shutdown") {
    harness.factory.concurrentCalls == 0
  }
  #expect(await harness.session.state == .idle)
  #expect(harness.factory.callCount == 1)
  await harness.stateTask.value
  #expect(await harness.recorder.isFinished)
}

// MARK: - Logging / redaction

@Test func logsStateTransitionsAndRedactsIdentifiers() async throws {
  let harness = SessionHarness.make()
  let peripheralID = UUID(uuidString: "12345678-1234-1234-1234-123456789ABC")!
  let advertisedName = "Someone's QuietComfort Ultra"
  let transport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.factory.enqueueSuccess(
    transport,
    diagnostics: LinkDiagnostics(
      transport: "ble",
      characteristicRole: "secure",
      characteristicUUID: "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8",
      discoveryPath: "serviceScan",
      rssi: -50,
      peripheralIdentifier: peripheralID,
      advertisedName: advertisedName
    )
  )

  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.session.deactivate()

  let messages = harness.logger.snapshot.map(\.message)
  #expect(!messages.isEmpty)
  #expect(messages.contains(where: { $0.contains("state -> connecting") }))
  #expect(messages.contains(where: { $0.contains("state -> ready(") }))
  #expect(messages.contains(where: { $0.contains("state -> idle") }))
  let combined = messages.joined(separator: "\n").lowercased()
  #expect(!combined.contains(peripheralID.uuidString.lowercased()))
  #expect(!combined.contains("12345678-1234-1234-1234-123456789abc"))
  #expect(!combined.contains(advertisedName.lowercased()))
  #expect(!combined.contains("someone's quietcomfort"))
  // Characteristic role is safe and useful in hardware logs.
  #expect(combined.contains("characteristic=secure"))

  await harness.stop()
}

private struct RawTestError: Error, CustomStringConvertible, Sendable {
  let detail: String
  var description: String { detail }
}

@Test func logRedactionScrubsUUIDAndMACInFailureDetails() async throws {
  let harness = SessionHarness.make()
  harness.factory.enqueueFailure(
    RawTestError(
      detail: "device 12345678-1234-1234-1234-123456789ABC at AA:BB:CC:DD:EE:FF failed"
    )
  )
  await harness.session.activate()
  try await waitForState(harness.session, "failed state") { state in
    if case .failed = state { return true }
    return false
  }
  let messages = harness.logger.messages.joined(separator: "\n").lowercased()
  #expect(!messages.contains("12345678-1234-1234-1234-123456789abc"))
  #expect(!messages.contains("aa:bb:cc:dd:ee:ff"))
  #expect(messages.contains("<redacted-uuid>"))
  #expect(messages.contains("<redacted-mac>"))
  let entries = harness.logger.snapshot
  #expect(entries.allSatisfy { $0.subsystem == OSLogSessionLogger.defaultSubsystem })
  #expect(entries.allSatisfy { $0.category == OSLogSessionLogger.defaultCategory })

  await harness.stop()
}

// MARK: - Deactivate restarts

@Test func deactivateStopsRetriesAndLaterActivateReconnectsCleanly() async throws {
  let harness = SessionHarness.make()
  let firstTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  let secondTransport = SessionFakeTransport(productID: 0x4082, firmware: "2.0.0")
  harness.factory.enqueueSuccess(firstTransport)
  harness.factory.enqueueFailure(HeadphoneConnectionError.connectionFailed("gone"))
  harness.factory.enqueueSuccess(secondTransport)

  await harness.session.activate()
  try await waitForReady(harness.session)
  await firstTransport.drop()
  try await waitForState(harness.session, "reconnecting attempt 2") { state in
    state == .reconnecting(attempt: 2)
  }
  try await waitForFactoryCallCount(harness.factory, 2)

  await harness.session.deactivate()
  #expect(await harness.session.state == .idle)
  #expect(await harness.session.lastError == nil)
  try await waitUntil("deactivate cancels timers") {
    harness.clock.sleeperCount == 0
  }
  harness.clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(harness.factory.callCount == 2)

  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(harness.factory.callCount == 3)
  #expect(await harness.session.deviceInfo?.productID == 0x4082)

  await harness.stop()
}
