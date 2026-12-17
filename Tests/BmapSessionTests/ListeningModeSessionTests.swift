import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

actor ModePushRecorder {
  private(set) var pushes: [ModePush] = []
  private(set) var finished = false

  func run(_ stream: AsyncStream<ModePush>) async {
    for await push in stream {
      pushes.append(push)
    }
    finished = true
  }

  var snapshot: [ModePush] { pushes }
}

actor ModeSwitchOutcomeRecorder {
  private(set) var result: ModeSwitchResult?
  private(set) var failure: ListeningModeFailure?
  private(set) var completed = false

  func run(_ operation: @Sendable () async throws -> ModeSwitchResult) async {
    do {
      result = try await operation()
    } catch {
      failure = ListeningModeFailure.map(error)
    }
    completed = true
  }
}

private func modeHarness(
  switchTimeout: Duration = .seconds(2),
  readTimeout: Duration = .seconds(2),
  confirmTimeout: Duration = .seconds(1),
  state: VirtualHeadphoneState = .qcUltraGen1
) -> (harness: SessionHarness, headphone: VirtualHeadphone) {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(1),
      modeReadTimeout: readTimeout,
      modeSwitchTimeout: switchTimeout,
      modeConfirmReadTimeout: confirmTimeout,
      drainWindow: .zero,
      idleTimeout: .seconds(3600)
    )
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  return (harness, headphone)
}

private let modeProcessingPacket = BmapPacket(
  block: 31, function: 3, operator: .processing, payload: []
)

private func modeResultPacket(_ index: UInt8) -> BmapPacket {
  BmapPacket(block: 31, function: 3, operator: .result, payload: [index])
}

private func modeStatusPacket(_ index: UInt8) -> BmapPacket {
  BmapPacket(block: 31, function: 3, operator: .status, payload: [index])
}

private func expectModeFailure(
  _ body: () async throws -> ModeSwitchResult
) async -> ListeningModeFailure? {
  do {
    _ = try await body()
    Issue.record("expected ListeningModeFailure")
    return nil
  } catch {
    return ListeningModeFailure.map(error)
  }
}

@Test func sessionReadModeDecodesAllIndicesAndTagsGeneration() async throws {
  let (harness, headphone) = modeHarness()
  do {
    _ = try await harness.session.readMode()
    Issue.record("expected notReady before activation")
  } catch {
    #expect(ListeningModeFailure.map(error) == .notReady)
  }

  await harness.session.activate()
  try await waitForReady(harness.session)
  let snapshot = await harness.session.snapshot()
  #expect(snapshot.connectionGeneration > 0)

  let rawValues: [UInt8] = [0, 1, 2, 3, 0xFF, 5, 200]
  for raw in rawValues {
    await headphone.updateState { $0.currentMode = raw }
    let result = try await harness.session.readMode()
    #expect(result.mode.rawValue == raw, "mode raw \(raw)")
    #expect(result.connectionGeneration == snapshot.connectionGeneration)
    #expect(await headphone.sentPackets().last?.address == BmapRequests.currentModeAddress)
    #expect(await headphone.sentPackets().last?.operator == .get)
    #expect(await headphone.sentBytes().last == [0x1F, 0x03, 0x01, 0x00])
  }

  if case .ready = await harness.session.state {
    // Read-only mode failure/success never drops a ready session.
  } else {
    Issue.record("session should remain ready after mode reads")
  }
  await harness.stop()
}

@Test func sessionReadModeMapsTimeoutErrorAndMalformedResponse() async throws {
  let (harness, headphone) = modeHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)

  // Timeout while ready keeps the session ready.
  await headphone.injectFault(.silence, for: BmapRequests.currentModeAddress, op: .get)
  let readTask = Task { try await harness.session.readMode() }
  try await waitUntil("mode read timeout timer registered") {
    await headphone.sentPackets().last?.address == BmapRequests.currentModeAddress
      && harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(2))
  }
  harness.clock.advance(by: .seconds(2))
  do {
    _ = try await readTask.value
    Issue.record("expected mode read timeout")
  } catch {
    #expect(ListeningModeFailure.map(error) == .timeout)
  }
  if case .ready = await harness.session.state {
    // Expected.
  } else {
    Issue.record("session should remain ready after read timeout")
  }

  // Device ERROR maps to typed deviceError.
  await headphone.injectFault(.error(.busy), for: BmapRequests.currentModeAddress, op: .get)
  do {
    _ = try await harness.session.readMode()
    Issue.record("expected device error")
  } catch {
    guard case .deviceError(let detail) = ListeningModeFailure.map(error) else {
      Issue.record("unexpected failure: \(error)")
      return
    }
    #expect(detail.contains("Busy"))
  }

  // Malformed multi-byte STATUS payload maps to malformedResponse.
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress,
    op: .get,
    packet: BmapPacket(block: 31, function: 3, operator: .status, payload: [1, 2])
  )
  do {
    _ = try await harness.session.readMode()
    Issue.record("expected malformed response failure")
  } catch {
    #expect(ListeningModeFailure.map(error) == .malformedResponse)
  }

  await harness.stop()
}

@Test func sessionSelectModeConfirmsEachPresetWithMatchingResultAndSilentStartBytes() async throws {
  let (harness, headphone) = modeHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  let snapshot = await harness.session.snapshot()

  for index: UInt8 in [0, 1, 2] {
    await headphone.clearWireLog()
    let result = try await harness.session.selectMode(index: index)
    #expect(result.requestedIndex == index)
    #expect(result.mode.rawValue == index)
    #expect(result.connectionGeneration == snapshot.connectionGeneration)
    #expect(result.confirmedByFreshRead == false)
    #expect(await headphone.currentState().currentMode == index)

    let starts = await headphone.sentPackets().filter {
      $0.address == BmapRequests.currentModeAddress && $0.operator == .start
    }
    #expect(starts.count == 1)
    #expect(starts.last?.payload == [index, 0])
    #expect(
      await headphone.sentBytes().last
        == [0x1F, 0x03, 0x05, 0x02, index, 0x00])
  }
  await harness.stop()
}

@Test func sessionSelectModeAcceptsProcessingBeforeDelayedResult() async throws {
  let (harness, headphone) = modeHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  await headphone.enqueueScript(
    [
      .packet(modeProcessingPacket),
      .delay(.seconds(1)),
      .packet(modeResultPacket(2)),
    ],
    for: BmapRequests.currentModeAddress,
    op: .start
  )

  let task = Task { try await harness.session.selectMode(index: 2) }
  try await waitUntil("processing then delayed result sleeper registered") {
    harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(1))
  }
  harness.clock.advance(by: .seconds(1))
  let result = try await task.value
  #expect(result.mode == .immersion)
  #expect(result.confirmedByFreshRead == false)
  #expect(result.requestedIndex == 2)
  #expect(await headphone.sentPackets().filter { $0.operator == .start }.count == 1)
  await harness.stop()
}

@Test func sessionSelectModeTimeoutWithoutFreshGetMatchFailsUnconfirmed() async throws {
  let (harness, headphone) = modeHarness(switchTimeout: .seconds(2), confirmTimeout: .seconds(1))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  // Device is still Quiet (0) but the header claims Aware (1) is requested.
  await headphone.injectFault(.silence, for: BmapRequests.currentModeAddress, op: .start)
  let task = Task { try await harness.session.selectMode(index: 1) }
  try await waitUntil("start timeout registered") {
    guard harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(2)) else { return false }
    return await headphone.sentPackets().contains { $0.operator == .start }
  }
  harness.clock.advance(by: .seconds(2))

  let failure = await expectModeFailure { try await task.value }
  #expect(failure == .mismatchedMode(requested: 1, actual: 0))
  #expect(await headphone.currentState().currentMode == 0)
  let packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .start }.count == 1)
  #expect(
    packets.filter { $0.address == BmapRequests.currentModeAddress && $0.operator == .get }
      .count == 1)
  if case .ready = await harness.session.state {
    // Expected.
  } else {
    Issue.record("session should stay ready after unconfirmed switch")
  }
  await harness.stop()
}

@Test func sessionSelectModeTimeoutThenReadBackGetTimeoutFailsAndDoesNotRetry() async throws {
  let (harness, headphone) = modeHarness(switchTimeout: .seconds(2), confirmTimeout: .seconds(1))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  await headphone.setPersistentFault(.silence, for: BmapRequests.currentModeAddress)
  let task = Task { try await harness.session.selectMode(index: 2) }
  try await waitUntil("start timeout registered") {
    harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(2))
  }
  harness.clock.advance(by: .seconds(2))
  try await waitUntil("confirm get timeout registered") {
    harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(3))
  }
  harness.clock.advance(by: .seconds(1))

  let failure = await expectModeFailure { try await task.value }
  #expect(failure == .timeout)
  let packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .start }.count == 1)
  #expect(
    packets.filter { $0.address == BmapRequests.currentModeAddress && $0.operator == .get }
      .count == 1)
  await harness.stop()
}

@Test func sessionSelectModeTimeoutWithFreshGetMatchingConfirmsViaReadBack() async throws {
  let (harness, headphone) = modeHarness(switchTimeout: .seconds(2), confirmTimeout: .seconds(1))
  await harness.session.activate()
  try await waitForReady(harness.session)
  let snapshot = await harness.session.snapshot()
  await headphone.clearWireLog()

  // Simulate the device applying the mode without returning a RESULT.
  await headphone.updateState { $0.currentMode = 2 }
  await headphone.injectFault(.silence, for: BmapRequests.currentModeAddress, op: .start)
  let task = Task { try await harness.session.selectMode(index: 2) }
  try await waitUntil("start timeout registered") {
    harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(2))
  }
  harness.clock.advance(by: .seconds(2))

  let result = try await task.value
  #expect(result.mode == .immersion)
  #expect(result.requestedIndex == 2)
  #expect(result.confirmedByFreshRead)
  #expect(result.connectionGeneration == snapshot.connectionGeneration)
  let packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .start }.count == 1)
  #expect(
    packets.filter { $0.address == BmapRequests.currentModeAddress && $0.operator == .get }
      .count == 1)
  await harness.stop()
}

@Test func sessionSelectModeMismatchedResultIsNotConfirmed() async throws {
  let (harness, headphone) = modeHarness(switchTimeout: .seconds(2), confirmTimeout: .seconds(1))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  // Device stays at Quiet (0); a RESULT [0] arrives for a requested Aware (1)
  // switch. It must be rejected and the read-back shows 0 -> mismatch failure.
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress,
    op: .start,
    packet: modeResultPacket(0)
  )
  let task = Task { try await harness.session.selectMode(index: 1) }
  try await waitUntil("mismatched RESULT rejected and forwarded before timeout advance") {
    harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(2))
      && harness.logger.messages.contains { $0.contains("unsolicited packet 31.3") }
  }
  harness.clock.advance(by: .seconds(2))
  let failure = await expectModeFailure { try await task.value }
  #expect(failure == .mismatchedMode(requested: 1, actual: 0))
  #expect(await headphone.currentState().currentMode == 0)

  // If the device did apply the requested mode despite a throttled/mismatched
  // RESULT, the single fresh GET confirms it honestly.
  await headphone.updateState { $0.currentMode = 2 }
  await headphone.clearWireLog()
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress,
    op: .start,
    packet: modeResultPacket(0)
  )
  let second = Task { try await harness.session.selectMode(index: 2) }
  try await waitUntil("second mismatched RESULT rejected before timeout advance") {
    let forwarded = harness.logger.messages.filter { $0.contains("unsolicited packet 31.3") }
    return harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(4))
      && forwarded.count >= 2
  }
  harness.clock.advance(by: .seconds(2))
  let result = try await second.value
  #expect(result.mode == .immersion)
  #expect(result.confirmedByFreshRead)
  await harness.stop()
}

@Test func sessionSelectModeDeviceErrorFailsWithoutReadBackOrConfirmation() async throws {
  let (harness, headphone) = modeHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  await headphone.injectFault(.error(.busy), for: BmapRequests.currentModeAddress, op: .start)
  let failure = await expectModeFailure {
    try await harness.session.selectMode(index: 1)
  }
  guard case .deviceError(let detail) = failure else {
    Issue.record("expected deviceError, got \(String(describing: failure))")
    await harness.stop()
    return
  }
  #expect(detail.contains("Busy"))
  #expect(await headphone.currentState().currentMode == 0)
  let packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .start }.count == 1)
  #expect(
    packets.contains { $0.address == BmapRequests.currentModeAddress && $0.operator == .get }
      == false)
  if case .ready = await harness.session.state {
    // Expected.
  } else {
    Issue.record("session should stay ready after ERROR reply")
  }
  await harness.stop()
}

@Test func sessionSelectModeIgnoresInterleavedStatusAndOnlyMatchingResultConfirms() async throws {
  let (harness, headphone) = modeHarness(switchTimeout: .seconds(2))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  // Interleaved unrelated/same-address pushes plus a delayed matching RESULT.
  let batteryPush = BmapPacket(
    block: 2, function: 2, operator: .status, payload: [65, 0, 60, 0])
  await headphone.enqueueScript(
    [
      .packet(modeStatusPacket(2)),
      .packet(batteryPush),
      .delay(.seconds(1)),
      .packet(modeResultPacket(1)),
    ],
    for: BmapRequests.currentModeAddress,
    op: .start
  )

  let recorder = ModeSwitchOutcomeRecorder()
  let task = Task {
    await recorder.run { try await harness.session.selectMode(index: 1) }
  }
  try await waitUntil("script delay sleeper registered") {
    harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(1))
  }
  for _ in 0..<20 {
    await Task.yield()
  }
  // Same-address STATUS [2] and battery STATUS must not complete the switch.
  #expect(await recorder.completed == false)
  harness.clock.advance(by: .seconds(1))
  await task.value
  #expect(await recorder.completed)
  #expect(await recorder.failure == nil)
  #expect(await recorder.result?.mode == .aware)
  #expect(await recorder.result?.confirmedByFreshRead == false)
  #expect(await headphone.sentPackets().filter { $0.operator == .start }.count == 1)
  await harness.stop()
}

@Test func sessionSelectModeRejectsInvalidIndicesAndConcurrentSwitches() async throws {
  let (harness, headphone) = modeHarness(switchTimeout: .seconds(2))
  // Not ready -> notReady with no START.
  let notReady = await expectModeFailure { try await harness.session.selectMode(index: 1) }
  #expect(notReady == .notReady)

  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  // Only 0/1/2 are allowed from this UI; 3/custom/0xFF/unknown send nothing.
  for invalid: UInt8 in [3, 4, 10, 0xFF, 200] {
    let failure = await expectModeFailure { try await harness.session.selectMode(index: invalid) }
    #expect(failure == .invalidMode(invalid))
  }
  #expect(await headphone.sentPackets().isEmpty)

  // Slow first switch; concurrent second call rejects without a second START.
  await headphone.injectFault(.delay(.seconds(1)), for: BmapRequests.currentModeAddress, op: .start)
  let first = Task { try await harness.session.selectMode(index: 1) }
  try await waitUntil("first START sent and delayed") {
    let starts = await headphone.sentPackets().filter { $0.operator == .start }
    return starts.count == 1 && harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(1))
  }
  let busy = await expectModeFailure { try await harness.session.selectMode(index: 2) }
  #expect(busy == .modeSwitchInProgress)
  #expect(
    await headphone.sentPackets().filter { $0.operator == .start }.count == 1)

  harness.clock.advance(by: .seconds(1))
  let firstResult = try await first.value
  #expect(firstResult.mode == .aware)
  #expect(firstResult.requestedIndex == 1)

  // Single-flight token is cleared after completion.
  let next = try await harness.session.selectMode(index: 2)
  #expect(next.mode == .immersion)
  await harness.stop()
}

@Test func sessionSelectModeDoesNotConfirmAfterDisconnect() async throws {
  let (harness, headphone) = modeHarness(switchTimeout: .seconds(2))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  await headphone.injectFault(.silence, for: BmapRequests.currentModeAddress, op: .start)
  let recorder = ModeSwitchOutcomeRecorder()
  let task = Task {
    await recorder.run { try await harness.session.selectMode(index: 1) }
  }
  try await waitUntil("START sent") {
    await headphone.sentPackets().contains { $0.operator == .start }
  }
  await harness.session.deactivate()
  await task.value
  #expect(await recorder.completed)
  #expect(await recorder.result == nil)
  #expect(await recorder.failure == .disconnected)
  #expect(await harness.session.state == .idle)
  await harness.stop()
}

@Test func sessionModeUpdatesSurfaceOnlyValidCurrentGenerationStatusAndFinishOnShutdown() async throws {
  let (harness, headphone) = modeHarness()
  let secondHeadphone = VirtualHeadphone(
    clock: harness.clock,
    state: VirtualHeadphoneState(
      productID: 0x4066,
      variant: 1,
      firmware: "1.0.0+virtual",
      currentMode: 2
    )
  )
  harness.factory.enqueueSuccess(secondHeadphone)
  let recorder = ModePushRecorder()
  let modeTask = Task { await recorder.run(harness.session.modeUpdates) }

  await harness.session.activate()
  try await waitForReady(harness.session)
  let firstGeneration = await harness.session.snapshot().connectionGeneration

  // Valid 31.3 STATUS push.
  await headphone.pushModeChange(1)
  try await waitUntil("aware mode push recorded") {
    await recorder.snapshot.count == 1
  }
  #expect(await recorder.snapshot.first?.mode == .aware)
  #expect(await recorder.snapshot.first?.connectionGeneration == firstGeneration)

  // Malformed same-address payload, wrong operator, and unrelated address are ignored.
  await headphone.pushStatus(for: BmapRequests.currentModeAddress, payload: [1, 2])
  await headphone.push(
    BmapPacket(block: 31, function: 3, operator: .result, payload: [2]))
  await headphone.pushStatus(for: BmapRequests.batteryAddress, payload: [65, 0, 60, 0])
  await headphone.pushStatus(for: BmapRequests.productIDAddress, payload: [0x40, 0x66, 1])
  try await waitUntil("malformed mode push logged") {
    harness.logger.messages.contains { $0.contains("ignored malformed mode push") }
  }
  #expect(await recorder.snapshot.count == 1)

  // 0xFF and unknown 1-byte indices are surfaced honestly.
  await headphone.pushStatus(for: BmapRequests.currentModeAddress, payload: [0xFF])
  try await waitUntil("live-modified push recorded") {
    await recorder.snapshot.count == 2
  }
  #expect(await recorder.snapshot.last?.mode == .liveModified)
  await headphone.pushStatus(for: BmapRequests.currentModeAddress, payload: [200])
  try await waitUntil("unknown push recorded") {
    await recorder.snapshot.count == 3
  }
  #expect(await recorder.snapshot.last?.mode == .unknown(200))

  // Reconnect generates a new generation; pushes carry the new generation.
  await headphone.dropConnection()
  try await waitForState(harness.session, "ready on second transport") { state in
    if case .ready(let info) = state {
      return info.firmware == "1.0.0+virtual"
    }
    return false
  }
  let secondGeneration = await harness.session.snapshot().connectionGeneration
  #expect(secondGeneration > firstGeneration)
  await secondHeadphone.pushModeChange(2)
  try await waitUntil("second generation mode push recorded") {
    await recorder.snapshot.count == 4
  }
  #expect(await recorder.snapshot.last?.mode == .immersion)
  #expect(await recorder.snapshot.last?.connectionGeneration == secondGeneration)

  // Shutdown finishes the push stream.
  await harness.session.shutdown()
  await modeTask.value
  #expect(await recorder.finished)
  await harness.stateTask.value
}
