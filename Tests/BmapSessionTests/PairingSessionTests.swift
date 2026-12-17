import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

private actor PairingEventRecorder {
  private(set) var events: [PairingEvent] = []
  private var finished = false

  func run(_ stream: AsyncStream<PairingEvent>) async {
    for await event in stream {
      events.append(event)
    }
    finished = true
  }

  var snapshot: [PairingEvent] { events }
  var isFinished: Bool { finished }
}

private struct PairingHarness {
  let base: SessionHarness
  let headphone: VirtualHeadphone
  let eventRecorder: PairingEventRecorder
  let eventTask: Task<Void, Never>

  var session: HeadphoneSession { base.session }
  var clock: SessionFakeClock { base.clock }

  func stop() async {
    await base.session.shutdown()
    await base.stateTask.value
    await eventTask.value
  }
}

private func makePairingHarness(
  state: VirtualHeadphoneState = .qcUltraGen1,
  readTimeout: Duration = .seconds(1),
  commandTimeout: Duration = .seconds(1),
  confirmTimeout: Duration = .milliseconds(800),
  pollInterval: Duration = .milliseconds(500),
  capabilityOverrides: [UInt16: DeviceCapabilityOverride] = [:]
) -> PairingHarness {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      modeSwitchTimeout: .seconds(1),
      modeConfirmReadTimeout: .milliseconds(500),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      pairingReadTimeout: readTimeout,
      pairingCommandTimeout: commandTimeout,
      pairingConfirmTimeout: confirmTimeout,
      pairingPollInterval: pollInterval
    ),
    capabilityOverrides: capabilityOverrides
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  let recorder = PairingEventRecorder()
  let task = Task { await recorder.run(harness.session.pairingEvents) }
  return PairingHarness(
    base: harness, headphone: headphone, eventRecorder: recorder, eventTask: task)
}

private func expectPairingFailure<T>(
  _ body: () async throws -> T
) async -> PairingFailure? {
  do {
    _ = try await body()
    Issue.record("expected PairingFailure")
    return nil
  } catch let failure as PairingFailure {
    return failure
  } catch {
    Issue.record("expected PairingFailure, got \(error)")
    return nil
  }
}

private func pairingPackets(_ headphone: VirtualHeadphone) async -> [BmapPacket] {
  await headphone.sentPackets().filter { $0.address == BmapRequests.pairingAddress }
}

private func pairingStartPackets(
  _ headphone: VirtualHeadphone
) async -> [BmapPacket] {
  await pairingPackets(headphone).filter { $0.operator == .start }
}

private func pairingGetPackets(
  _ headphone: VirtualHeadphone
) async -> [BmapPacket] {
  await pairingPackets(headphone).filter { $0.operator == .get }
}

private func waitForPairingStart(
  _ headphone: VirtualHeadphone,
  payload: [UInt8],
  count: Int = 1
) async throws {
  try await waitUntil("pairing START \(payload) #\(count) sent") {
    await headphone.sentPackets().filter {
      $0.address == BmapRequests.pairingAddress
        && $0.operator == .start && $0.payload == payload
    }.count >= count
  }
}

private func waitForSleeper(
  _ clock: SessionFakeClock,
  at deadline: UInt64
) async throws {
  try await waitUntil("sleeper at \(deadline) (have \(clock.sleeperDeadlines))") {
    clock.hasSleeper(deadline: deadline)
  }
}

/// Gives a VirtualHeadphone response a moment to cross the link/session tasks
/// before a fake-clock advance can make a request timeout race the reply.
private func settlePairingResponse() async throws {
  try await Task.sleep(for: .milliseconds(25))
}

/// Strict QC-18 wire policy: identity probes are GET `0.3`/`0.5`, pairing traffic
/// is only `4.8` GET or START `[0x01]`/`[0x00]`. No SET/SETGET, no other
/// register (including `4.1`/`4.2`/`4.4`/`4.5`/`4.12`), no other START payload.
private func assertAllowedPairingTraffic(
  _ headphone: VirtualHeadphone,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  let sent = await headphone.sentPackets()
  let allowedIdentityGets: Set<BmapAddress> = [
    BmapRequests.productIDAddress,
    BmapRequests.firmwareAddress,
  ]
  for packet in sent {
    if packet.address == BmapRequests.pairingAddress {
      switch packet.operator {
      case .get:
        #expect(packet.payload.isEmpty, sourceLocation: sourceLocation)
      case .start:
        #expect(
          packet.payload == [0x01] || packet.payload == [0x00],
          "4.8 START payload must be [01] or [00]", sourceLocation: sourceLocation)
      default:
        Issue.record(
          "unexpected 4.8 operator \(packet.operator)", sourceLocation: sourceLocation)
      }
      continue
    }
    switch packet.operator {
    case .get where allowedIdentityGets.contains(packet.address):
      continue
    default:
      Issue.record(
        "unexpected pairing-path traffic \(packet)", sourceLocation: sourceLocation)
    }
  }
}

@Test func sessionConfigurationDocumentsPairingTimeouts() {
  let config = SessionConfiguration()
  #expect(config.pairingReadTimeout == .seconds(4))
  #expect(config.pairingCommandTimeout == .seconds(4))
  #expect(config.pairingConfirmTimeout == .seconds(5))
  #expect(config.pairingPollInterval == .milliseconds(500))
}

@Test func pairingRequiresReadySessionAndStaysReadyOnFailures() async throws {
  let harness = makePairingHarness()
  #expect(await expectPairingFailure { try await harness.session.startPairing() } == .notReady)
  #expect(await expectPairingFailure { try await harness.session.cancelPairing() } == .notReady)
  #expect(await expectPairingFailure { try await harness.session.readPairingState() } == .notReady)

  await harness.session.activate()
  try await waitForReady(harness.session)
  let snapshot = await harness.session.snapshot()
  #expect(snapshot.pairingStatus.stage == .idle)
  #expect(snapshot.pairingStatus.capability == .supported)
  #expect(snapshot.pairingStatus.connectionGeneration == snapshot.connectionGeneration)

  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.pairingAddress,
    op: .start,
    packets: [
      BmapPacket(block: 4, function: 8, operator: .result, payload: [0x01, 0x01, 0x00])
    ])
  #expect(await expectPairingFailure { try await harness.session.startPairing() } == .malformedResponse)
  #expect(await harness.session.state == snapshot.state)
  let failed = await harness.session.snapshot()
  #expect(failed.pairingStatus.stage == .failed(.malformedResponse))
  #expect(failed.pairingStatus.failedOperation == .start)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func startSuccessWithProcessingResultConfirmsAndEmitsHooks() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.snapshot().connectionGeneration
  await harness.headphone.clearWireLog()

  let result = try await harness.session.startPairing()
  #expect(result.operation == .start)
  #expect(result.outcome == .pairingStarted)
  #expect(result.phase == .pairing)
  #expect(result.confirmation == .result)
  #expect(result.connectionGeneration == generation)
  #expect(result.status.stage == .pairing)
  #expect(result.status.confirmedPhase == .pairing)
  #expect(result.status.pairingStartedAt != nil)
  #expect(result.status.lastUpdated != nil)

  let snapshot = await harness.session.snapshot()
  #expect(snapshot.pairingStatus == result.status)
  #expect(await harness.headphone.currentState().pairingState == 1)
  let starts = await pairingStartPackets(harness.headphone)
  #expect(starts.count == 1)
  #expect(starts.first?.payload == [0x01])
  #expect(starts.first?.operator == .start)
  #expect(await pairingGetPackets(harness.headphone).isEmpty)
  await assertAllowedPairingTraffic(harness.headphone)

  try await waitUntil("confirmed + source hook events") {
    let events = await harness.eventRecorder.snapshot
    let hasConfirmed = events.contains {
      if case .confirmed(.start, .pairing, .result) = $0.kind { return true }
      return false
    }
    let hasSourceHook = events.contains {
      $0.kind == .sourcesMayHaveChanged(.pairingModeStarted)
    }
    let hasPhase = events.contains {
      $0.kind == .phaseChanged(from: nil, to: .pairing)
    }
    return hasConfirmed && hasSourceHook && hasPhase
  }
  await harness.stop()
}

@Test func startProcessingOnlyConfirmsViaGetReadback() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.pairingSendsProcessing = true
  state.behavior.pairingSendsResult = false
  state.behavior.pairingUpdatesState = true
  let harness = makePairingHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  let task = Task { try await harness.session.startPairing() }
  try await waitForPairingStart(harness.headphone, payload: [0x01])
  try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
  harness.clock.advance(by: .seconds(1))

  let result = try await task.value
  #expect(result.outcome == .pairingStarted)
  #expect(result.confirmation == .readback)
  #expect(result.phase == .pairing)
  #expect(result.status.stage == .pairing)
  #expect(result.status.confirmedPhase == .pairing)
  let starts = await pairingStartPackets(harness.headphone)
  #expect(starts.count == 1)
  #expect(starts.first?.payload == [0x01])
  let gets = await pairingGetPackets(harness.headphone)
  #expect(gets.count == 1)
  #expect(gets.first?.payload == [])
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func startProcessingOnlyWithoutConfirmationReturnsTypedUnconfirmedAndHonestState() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.pairingSendsProcessing = true
  state.behavior.pairingSendsResult = false
  state.behavior.pairingUpdatesState = false
  let harness = makePairingHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  let task = Task { try await harness.session.startPairing() }
  try await waitForPairingStart(harness.headphone, payload: [0x01])
  try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
  harness.clock.advance(by: .seconds(1))
  try await waitUntil("first pairing readback GET") {
    await pairingGetPackets(harness.headphone).count >= 1
  }
  try await waitForSleeper(
    harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(1500)))
  harness.clock.advance(by: .milliseconds(500))
  try await waitUntil("second pairing readback GET") {
    await pairingGetPackets(harness.headphone).count >= 2
  }
  // Let the second STATUS reply propagate through the link/session before
  // advancing the fake clock to the confirm deadline; otherwise the link's
  // short request timeout can fire first and the late STATUS becomes an
  // unsolicited push that overrides the failed state.
  try await settlePairingResponse()
  try await waitForSleeper(
    harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(1800)))
  harness.clock.advance(by: .milliseconds(300))

  do {
    _ = try await task.value
    Issue.record("expected unconfirmed failure")
  } catch let failure as PairingFailure {
    #expect(failure == .unconfirmed(.startNotConfirmed(lastObserved: .idle)))
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(failure))
    #expect(status.failedOperation == .start)
    #expect(status.confirmedPhase == .idle)
    #expect(status.isPairingActive == false)
  }
  let starts = await pairingStartPackets(harness.headphone)
  #expect(starts.count == 1)
  #expect(await pairingGetPackets(harness.headphone).count == 2)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func startTimeoutWithSilentReadbackReturnsTimeoutFailure() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.pairingAddress,
    op: .start,
    packets: [BmapPacket(block: 4, function: 8, operator: .processing, payload: [])]
  )
  await harness.headphone.setPersistentFault(
    .silence, for: BmapRequests.pairingAddress, op: .get)

  let task = Task { try await harness.session.startPairing() }
  try await waitForPairingStart(harness.headphone, payload: [0x01])
  try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
  harness.clock.advance(by: .seconds(1))
  try await waitUntil("readback GET sent") {
    await pairingGetPackets(harness.headphone).count >= 1
  }
  try await waitForSleeper(
    harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(1800)))
  harness.clock.advance(by: .milliseconds(800))

  do {
    _ = try await task.value
    Issue.record("expected timeout failure")
  } catch let failure as PairingFailure {
    #expect(failure == .timeout(.start))
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(.timeout(.start)))
    #expect(status.failedOperation == .start)
    #expect(status.isPairingActive == false)
  }
  #expect(await pairingStartPackets(harness.headphone).count == 1)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func startMismatchedAndMalformedResultsFailTypedWithoutReadback() async throws {
  enum Case {
    case wrongPhase
    case wrongConfirmation
    case malformed
    case unknownPhase
  }
  let cases: [(Case, [UInt8], PairingFailure)] = [
    (.wrongPhase, [0x00, 0x01], .unconfirmed(.unexpectedPhase(expected: .pairing, observed: .idle))),
    (.wrongConfirmation, [0x01, 0x00], .unconfirmed(.unexpectedConfirmation(expected: 1, observed: 0))),
    (.malformed, [0x01, 0x01, 0x00], .malformedResponse),
    (.unknownPhase, [0x02, 0x01], .unexpectedResponse("unknown pairing phase 2")),
  ]
  for (_, payload, expected) in cases {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.pairingAddress,
      op: .start,
      packets: [
        BmapPacket(
          block: 4, function: 8, operator: .result, payload: payload)
      ])
    let failure = await expectPairingFailure { try await harness.session.startPairing() }
    #expect(failure == expected)
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(expected))
    #expect(status.failedOperation == .start)
    #expect(status.isPairingActive == false)
    #expect(await pairingStartPackets(harness.headphone).count == 1)
    #expect(await pairingGetPackets(harness.headphone).isEmpty)
    await assertAllowedPairingTraffic(harness.headphone)
    await harness.stop()
  }
}

@Test func unsupportedCapabilitySendsNoPairingTrafficAndKeepsUnsupportedStage() async throws {
  let harness = makePairingHarness(
    capabilityOverrides: [
      0x4066: DeviceCapabilityOverride(pairingSupported: false)
    ])
  await harness.session.activate()
  try await waitForReady(harness.session)
  let initial = await harness.session.snapshot()
  #expect(initial.pairingStatus.stage == .unsupported)
  #expect(initial.pairingStatus.capability == .unsupported)
  #expect(await expectPairingFailure { try await harness.session.startPairing() } == .unsupported)
  let cancel = try await harness.session.cancelPairing()
  #expect(cancel.outcome == .notPairing)
  #expect(cancel.confirmation == .notPairing)
  #expect(await expectPairingFailure { try await harness.session.readPairingState() } == .unsupported)
  #expect(await expectPairingFailure { try await harness.session.refreshPairingState() } == .unsupported)
  #expect(await pairingPackets(harness.headphone).isEmpty)
  #expect(await harness.session.snapshot().pairingStatus.stage == .unsupported)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func deviceFuncNotSupportedMarksUnsupportedAndNoRepeatedWrites() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.capabilities.pairingSupported = false
  let harness = makePairingHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  let initial = await harness.session.snapshot()
  #expect(initial.pairingStatus.capability == .supported)
  await harness.headphone.clearWireLog()

  #expect(await expectPairingFailure { try await harness.session.startPairing() } == .unsupported)
  let status = await harness.session.snapshot().pairingStatus
  #expect(status.stage == .unsupported)
  #expect(status.capability == .unsupported)
  #expect(status.failure == nil)
  #expect(await pairingStartPackets(harness.headphone).count == 1)
  #expect(await pairingStartPackets(harness.headphone).first?.payload == [0x01])

  // Subsequent start/cancel/refresh must not send any repeated writes/reads.
  #expect(await expectPairingFailure { try await harness.session.startPairing() } == .unsupported)
  let cancel = try await harness.session.cancelPairing()
  #expect(cancel.outcome == .notPairing)
  #expect(await expectPairingFailure { try await harness.session.readPairingState() } == .unsupported)
  #expect(await pairingStartPackets(harness.headphone).count == 1)
  #expect(await pairingGetPackets(harness.headphone).isEmpty)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func cancelSuccessResultAndReadbackTransitionsAndEvents() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  _ = try await harness.session.startPairing()
  await harness.headphone.clearWireLog()

  let result = try await harness.session.cancelPairing()
  #expect(result.operation == .cancel)
  #expect(result.outcome == .pairingStopped)
  #expect(result.phase == .idle)
  #expect(result.confirmation == .result)
  #expect(result.status.stage == .idle)
  #expect(result.status.confirmedPhase == .idle)
  #expect(result.status.pairingStartedAt == nil)
  let starts = await pairingStartPackets(harness.headphone)
  #expect(starts.count == 1)
  #expect(starts.first?.payload == [0x00])
  #expect(await harness.headphone.currentState().pairingState == 0)
  await assertAllowedPairingTraffic(harness.headphone)

  try await waitUntil("cancel confirmed + ended hook") {
    let events = await harness.eventRecorder.snapshot
    let confirmed = events.contains {
      if case .confirmed(.cancel, .idle, .result) = $0.kind { return true }
      return false
    }
    let hook = events.contains {
      $0.kind == .sourcesMayHaveChanged(.pairingModeEnded)
    }
    let phase = events.contains {
      $0.kind == .phaseChanged(from: .pairing, to: .idle)
    }
    return confirmed && hook && phase
  }
  await harness.stop()
}

@Test func cancelVendorConfirmationResultConfirmsViaGetReadback() async throws {
  // Real Gen 1 hardware answers `4.8` cancel-while-pairing with PROCESSING then
  // RESULT `[00 07]` (vendor confirmation byte 7). The phase matches idle, but
  // the app must not guess that byte means success: bounded GET readback [00]
  // confirms the stop.
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  _ = try await harness.session.startPairing()
  await harness.headphone.clearWireLog()
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.pairingAddress,
    op: .start,
    packets: [
      BmapPacket(block: 4, function: 8, operator: .processing, payload: []),
      BmapPacket(block: 4, function: 8, operator: .result, payload: [0x00, 0x07]),
    ])
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.pairingAddress,
    op: .get,
    packet: BmapPacket(block: 4, function: 8, operator: .status, payload: [0x00]))

  let result = try await harness.session.cancelPairing()
  #expect(result.operation == .cancel)
  #expect(result.outcome == .pairingStopped)
  #expect(result.confirmation == .readback)
  #expect(result.phase == .idle)
  #expect(result.status.stage == .idle)
  #expect(result.status.confirmedPhase == .idle)
  let starts = await pairingStartPackets(harness.headphone)
  #expect(starts.count == 1)
  #expect(starts.first?.payload == [0x00])
  #expect(await pairingGetPackets(harness.headphone).count == 1)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()

  // Same vendor confirmation byte with a read-back that still reports
  // pairing must fail truthfully, never report stopped.
  let failing = makePairingHarness(
    confirmTimeout: .milliseconds(100), pollInterval: .milliseconds(50))
  await failing.session.activate()
  try await waitForReady(failing.session)
  _ = try await failing.session.startPairing()
  await failing.headphone.clearWireLog()
  await failing.headphone.enqueueCustomResponse(
    for: BmapRequests.pairingAddress,
    op: .start,
    packets: [
      BmapPacket(block: 4, function: 8, operator: .result, payload: [0x00, 0x07])
    ])
  let task = Task { try await failing.session.cancelPairing() }
  try await waitForPairingStart(failing.headphone, payload: [0x00])
  try await waitForSleeper(failing.clock, at: SessionFakeClock.nanoseconds(.milliseconds(50)))
  failing.clock.advance(by: .milliseconds(50))
  // Wait for the second read-back GET to be answered before advancing the
  // fake clock again; otherwise the short remaining request timeout expires
  // and the late STATUS arrives as an unsolicited push instead of a reply.
  try await waitUntil("second cancel readback GET") {
    await pairingGetPackets(failing.headphone).count >= 2
  }
  try await settlePairingResponse()
  try await waitForSleeper(failing.clock, at: SessionFakeClock.nanoseconds(.milliseconds(100)))
  failing.clock.advance(by: .milliseconds(50))
  do {
    _ = try await task.value
    Issue.record("expected cancel unconfirmed")
  } catch let failure as PairingFailure {
    #expect(failure == .unconfirmed(.cancelNotConfirmed(lastObserved: .pairing)))
    let status = await failing.session.snapshot().pairingStatus
    #expect(status.stage == .failed(failure))
    #expect(status.confirmedPhase == .pairing)
  }
  #expect(await pairingStartPackets(failing.headphone).count == 1)  // cancel after log clear
  await assertAllowedPairingTraffic(failing.headphone)
  await failing.stop()
}

@Test func cancelProcessingOnlyConfirmsViaGetReadback() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  _ = try await harness.session.startPairing()
  await harness.headphone.clearWireLog()
  await harness.headphone.updateState {
    $0.behavior.pairingSendsProcessing = true
    $0.behavior.pairingSendsResult = false
    $0.behavior.pairingUpdatesState = true
  }

  let task = Task { try await harness.session.cancelPairing() }
  try await waitForPairingStart(harness.headphone, payload: [0x00])
  try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
  harness.clock.advance(by: .seconds(1))
  let result = try await task.value
  #expect(result.outcome == .pairingStopped)
  #expect(result.confirmation == .readback)
  #expect(result.phase == .idle)
  #expect(result.status.stage == .idle)
  #expect(await harness.headphone.currentState().pairingState == 0)
  #expect(await pairingStartPackets(harness.headphone).count == 1)
  #expect(await pairingGetPackets(harness.headphone).count == 1)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func cancelUnconfirmedKeepsPairingTruthfullyAndAllowsRetryCancelOrDismiss() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  _ = try await harness.session.startPairing()
  await harness.headphone.clearWireLog()
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.pairingAddress,
    op: .start,
    packets: [BmapPacket(block: 4, function: 8, operator: .processing, payload: [])]
  )

  let task = Task { try await harness.session.cancelPairing() }
  try await waitForPairingStart(harness.headphone, payload: [0x00])
  try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
  harness.clock.advance(by: .seconds(1))
  try await waitUntil("cancel readback GET") {
    await pairingGetPackets(harness.headphone).count >= 1
  }
  try await waitForSleeper(
    harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(1500)))
  harness.clock.advance(by: .milliseconds(500))
  try await waitUntil("second cancel readback GET") {
    await pairingGetPackets(harness.headphone).count >= 2
  }
  try await settlePairingResponse()
  try await waitForSleeper(
    harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(1800)))
  harness.clock.advance(by: .milliseconds(300))

  do {
    _ = try await task.value
    Issue.record("expected cancel unconfirmed")
  } catch let failure as PairingFailure {
    #expect(failure == .unconfirmed(.cancelNotConfirmed(lastObserved: .pairing)))
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(failure))
    #expect(status.failedOperation == .cancel)
    #expect(status.confirmedPhase == .pairing)
    #expect(status.isPairingActive == false)
  }
  #expect(await pairingStartPackets(harness.headphone).filter { $0.payload == [0x00] }.count == 1)

  // Dismiss restores the truthful active pairing stage (confirmedPhase pairing).
  let dismissed = await harness.session.dismissPairingFailure()
  #expect(dismissed.stage == .pairing)
  #expect(dismissed.confirmedPhase == .pairing)
  #expect(dismissed.failure == nil)
  #expect(await pairingStartPackets(harness.headphone).count == 1)

  // Retry cancel: a second cancel from failed/pairing sends exactly one [00].
  await harness.headphone.clearScripts()
  let retry = try await harness.session.cancelPairing()
  #expect(retry.outcome == .pairingStopped)
  #expect(retry.confirmation == .result)
  #expect(await pairingStartPackets(harness.headphone).filter { $0.payload == [0x00] }.count == 2)
  #expect(await harness.headphone.currentState().pairingState == 0)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func cancelTimeoutAndRejectedErrorsKeepHonestPairingTruth() async throws {
  // Timeout: cancel START is PROCESSING-only and 4.8 GET read-back is silent.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    _ = try await harness.session.startPairing()
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.pairingAddress,
      op: .start,
      packets: [BmapPacket(block: 4, function: 8, operator: .processing, payload: [])]
    )
    await harness.headphone.setPersistentFault(
      .silence, for: BmapRequests.pairingAddress, op: .get)
    let task = Task { try await harness.session.cancelPairing() }
    try await waitForPairingStart(harness.headphone, payload: [0x00])
    try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
    harness.clock.advance(by: .seconds(1))
    try await waitUntil("cancel readback GET sent") {
      await pairingGetPackets(harness.headphone).count >= 1
    }
    try await waitForSleeper(
      harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(1800)))
    harness.clock.advance(by: .milliseconds(800))
    do {
      _ = try await task.value
      Issue.record("expected cancel timeout")
    } catch let failure as PairingFailure {
      #expect(failure == .timeout(.cancel))
      let status = await harness.session.snapshot().pairingStatus
      #expect(status.stage == .failed(.timeout(.cancel)))
      #expect(status.failedOperation == .cancel)
      #expect(status.confirmedPhase == .pairing)
    }
    await assertAllowedPairingTraffic(harness.headphone)
    await harness.stop()
  }

  // Rejected ERROR: InvalidState on cancel keeps confirmedPhase pairing and
  // failedOperation cancel; no read-back/hidden success.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    _ = try await harness.session.startPairing()
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.pairingAddress,
      op: .start,
      packets: [
        BmapPacket(block: 4, function: 8, operator: .error, payload: [10])
      ])
    let failure = await expectPairingFailure { try await harness.session.cancelPairing() }
    guard case .rejected(let detail) = failure else {
      Issue.record("expected rejected failure, got \(String(describing: failure))")
      await harness.stop()
      return
    }
    #expect(detail.contains("InvalidState"))
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(failure!))
    #expect(status.failedOperation == .cancel)
    #expect(status.confirmedPhase == .pairing)
    #expect(await pairingGetPackets(harness.headphone).isEmpty)
    await assertAllowedPairingTraffic(harness.headphone)
    await harness.stop()
  }
}

@Test func doubleStartAndCancelWhileIdleAreNoOpsOrBusyWithoutDuplicateWrites() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  // Cancel while idle is a zero-write no-op.
  let idleCancel = try await harness.session.cancelPairing()
  #expect(idleCancel.outcome == .notPairing)
  #expect(idleCancel.confirmation == .notPairing)
  #expect(await pairingPackets(harness.headphone).isEmpty)

  // Start with a delayed RESULT keeps the operation in `.starting`; overlapping
  // start/cancel/refresh are rejected `.busy` with no extra traffic.
  await harness.headphone.updateState {
    $0.behavior.pairingSendsProcessing = true
    $0.behavior.pairingSendsResult = true
    $0.behavior.pairingResultDelay = .milliseconds(800)
  }
  let task = Task { try await harness.session.startPairing() }
  try await waitForPairingStart(harness.headphone, payload: [0x01])
  try await waitUntil("starting stage") {
    let status = await harness.session.pairingStatus
    return status.stage == .starting && status.isBusy
  }
  #expect(await expectPairingFailure { try await harness.session.startPairing() } == .busy)
  #expect(await expectPairingFailure { try await harness.session.cancelPairing() } == .busy)
  #expect(await expectPairingFailure { try await harness.session.readPairingState() } == .busy)
  #expect(await pairingStartPackets(harness.headphone).count == 1)
  #expect(await pairingGetPackets(harness.headphone).isEmpty)
  try await waitForSleeper(
    harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(800)))
  harness.clock.advance(by: .milliseconds(800))
  let started = try await task.value
  #expect(started.outcome == .pairingStarted)
  #expect(started.confirmation == .result)
  #expect(await pairingStartPackets(harness.headphone).count == 1)

  // Double start while confirmed pairing is a zero-write `.alreadyPairing` no-op.
  let again = try await harness.session.startPairing()
  #expect(again.outcome == .alreadyPairing)
  #expect(again.confirmation == .alreadyPairing)
  #expect(again.phase == .pairing)
  #expect(await pairingStartPackets(harness.headphone).count == 1)
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func taskCancellationStopsPollingAndRestoresLastConfirmedStageHonestly() async throws {
  // Cancel during a delayed START.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.updateState {
      $0.behavior.pairingSendsResult = true
      $0.behavior.pairingResultDelay = .seconds(2)
    }
    let task = Task { try await harness.session.startPairing() }
    try await waitForPairingStart(harness.headphone, payload: [0x01])
    try await waitUntil("starting") {
      await harness.session.pairingStatus.stage == .starting
    }
    task.cancel()
    let failure = await expectPairingFailure { try await task.value }
    #expect(failure == .cancelled)
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .idle)
    #expect(status.confirmedPhase == nil)
    #expect(await pairingStartPackets(harness.headphone).count == 1)
    #expect(await pairingStartPackets(harness.headphone).filter { $0.payload == [0x00] }.isEmpty)
    await assertAllowedPairingTraffic(harness.headphone)
    await harness.stop()
  }

  // Cancel during START read-back polling: no further polls after cancellation.
  do {
    var state = VirtualHeadphoneState.qcUltraGen1
    state.behavior.pairingSendsProcessing = true
    state.behavior.pairingSendsResult = false
    state.behavior.pairingUpdatesState = false
    let harness = makePairingHarness(state: state)
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    let task = Task { try await harness.session.startPairing() }
    try await waitForPairingStart(harness.headphone, payload: [0x01])
    try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
    harness.clock.advance(by: .seconds(1))
    try await waitUntil("first readback GET") {
      await pairingGetPackets(harness.headphone).count == 1
    }
    try await waitForSleeper(
      harness.clock, at: SessionFakeClock.nanoseconds(.milliseconds(1500)))
    task.cancel()
    let failure = await expectPairingFailure { try await task.value }
    #expect(failure == .cancelled)
    harness.clock.advance(by: .seconds(5))
    #expect(await pairingGetPackets(harness.headphone).count == 1)
    #expect(await harness.session.snapshot().pairingStatus.stage == .idle)
    await assertAllowedPairingTraffic(harness.headphone)
    await harness.stop()
  }
}

@Test func disconnectDuringPairingStartingCancelingAndShutdownNeverPretendPairingActive() async throws {
  // Disconnect while confirmed pairing.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    _ = try await harness.session.startPairing()
    #expect(await harness.session.snapshot().pairingStatus.stage == .pairing)

    await harness.headphone.dropConnection()
    try await waitUntil("pairing marked disconnected") {
      let status = await harness.session.pairingStatus
      return status.stage == .failed(.disconnected) && status.confirmedPhase == nil
    }
    let snapshot = await harness.session.snapshot()
    #expect(snapshot.pairingStatus.stage == .failed(.disconnected))
    #expect(snapshot.pairingStatus.isPairingActive == false)
    #expect(snapshot.pairingStatus.failure == .disconnected)
    let sessionState = await harness.session.state
    if case .ready = sessionState {
      Issue.record("session must not remain ready after drop")
    }
    await harness.stop()
  }

  // Disconnect while `.starting` (delayed RESULT).
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.updateState {
      $0.behavior.pairingResultDelay = .seconds(2)
    }
    let task = Task { try await harness.session.startPairing() }
    try await waitForPairingStart(harness.headphone, payload: [0x01])
    try await waitUntil("starting") {
      await harness.session.pairingStatus.stage == .starting
    }
    await harness.headphone.dropConnection()
    let failure = await expectPairingFailure { try await task.value }
    #expect(failure == .disconnected || failure == .notReady)
    try await waitUntil("starting marked disconnected") {
      let status = await harness.session.pairingStatus
      return status.stage == .failed(.disconnected) || status.stage == .idle
    }
    let status = await harness.session.pairingStatus
    #expect(status.stage != .starting && status.stage != .pairing)
    #expect(status.confirmedPhase == nil)
    await assertAllowedPairingTraffic(harness.headphone)
    await harness.stop()
  }

  // Disconnect while `.canceling` (delayed cancel START).
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    _ = try await harness.session.startPairing()
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.pairingAddress,
      op: .start,
      packets: [BmapPacket(block: 4, function: 8, operator: .processing, payload: [])]
    )
    let task = Task { try await harness.session.cancelPairing() }
    try await waitForPairingStart(harness.headphone, payload: [0x00])
    try await waitUntil("canceling") {
      await harness.session.pairingStatus.stage == .canceling
    }
    await harness.headphone.dropConnection()
    let failure = await expectPairingFailure { try await task.value }
    #expect(failure == .disconnected || failure == .notReady)
    try await waitUntil("canceling marked disconnected") {
      let status = await harness.session.pairingStatus
      return status.stage == .failed(.disconnected) || status.stage == .idle
    }
    let status = await harness.session.pairingStatus
    #expect(status.stage != .canceling && status.stage != .pairing)
    #expect(status.confirmedPhase == nil)
    await harness.stop()
  }

  // Deactivate/shutdown while pairing marks unavailable and finishes stream.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    _ = try await harness.session.startPairing()
    await harness.session.deactivate()
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(.disconnected))
    #expect(status.isPairingActive == false)
    #expect(status.confirmedPhase == nil)

    harness.base.factory.enqueueSuccess(
      VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1))
    await harness.session.activate()
    try await waitForReady(harness.session)
    let reset = await harness.session.snapshot().pairingStatus
    #expect(reset.stage == .idle)
    #expect(reset.capability == .supported)
    #expect(reset.confirmedPhase == nil)
    await harness.stop()
    try await waitUntil("pairing events finished") {
      await harness.eventRecorder.isFinished
    }
  }
}

@Test func readAndRefreshPairingStateReportsTruthAndPhaseChangeHooks() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.pairingState = 1
  let harness = makePairingHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.snapshot().connectionGeneration
  await harness.headphone.clearWireLog()

  let pairingRead = try await harness.session.readPairingState()
  #expect(pairingRead.phase == .pairing)
  #expect(pairingRead.rawPayload == [0x01])
  #expect(pairingRead.connectionGeneration == generation)
  #expect(pairingRead.status.stage == .pairing)
  #expect(pairingRead.status.confirmedPhase == .pairing)
  #expect(await pairingGetPackets(harness.headphone).count == 1)
  #expect(await pairingStartPackets(harness.headphone).isEmpty)

  await harness.headphone.updateState { $0.pairingState = 0 }
  let idleRead = try await harness.session.refreshPairingState()
  #expect(idleRead.phase == .idle)
  #expect(idleRead.rawPayload == [0x00])
  #expect(idleRead.status.stage == .idle)
  #expect(idleRead.status.confirmedPhase == .idle)
  #expect(await pairingGetPackets(harness.headphone).count == 2)
  try await waitUntil("refresh phase change source hook") {
    let events = await harness.eventRecorder.snapshot
    return events.contains { $0.kind == .phaseChanged(from: .pairing, to: .idle) }
      && events.contains { $0.kind == .sourcesMayHaveChanged(.pairingModeEnded) }
  }
  await assertAllowedPairingTraffic(harness.headphone)
  await harness.stop()
}

@Test func refreshMalformedUnknownTimeoutAndUnsupportedReadsFailTyped() async throws {
  // Malformed GET payload.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.pairingAddress,
      op: .get,
      packets: [BmapPacket(block: 4, function: 8, operator: .status, payload: [])]
    )
    #expect(await expectPairingFailure { try await harness.session.readPairingState() } == .malformedResponse)
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(.malformedResponse))
    #expect(status.failedOperation == .refresh)
    await assertAllowedPairingTraffic(harness.headphone)
    await harness.stop()
  }

  // Unknown phase byte is rejected defensively.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.pairingAddress,
      op: .get,
      packets: [BmapPacket(block: 4, function: 8, operator: .status, payload: [0x02])]
    )
    #expect(await expectPairingFailure { try await harness.session.readPairingState() } == .unexpectedResponse("unknown pairing phase 2"))
    await harness.stop()
  }

  // Silence -> timeout(.refresh).
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.setPersistentFault(
      .silence, for: BmapRequests.pairingAddress, op: .get)
    let task = Task { try await harness.session.readPairingState() }
    try await waitForSleeper(harness.clock, at: SessionFakeClock.nanoseconds(.seconds(1)))
    harness.clock.advance(by: .seconds(1))
    do {
      _ = try await task.value
      Issue.record("expected refresh timeout")
    } catch let failure as PairingFailure {
      #expect(failure == .timeout(.refresh))
    }
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .failed(.timeout(.refresh)))
    #expect(status.failedOperation == .refresh)
    await harness.stop()
  }

  // Unsupported ERROR on GET marks capability unsupported.
  do {
    let harness = makePairingHarness()
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.pairingAddress,
      op: .get,
      packets: [BmapPacket(block: 4, function: 8, operator: .error, payload: [5])]
    )
    #expect(await expectPairingFailure { try await harness.session.readPairingState() } == .unsupported)
    let status = await harness.session.snapshot().pairingStatus
    #expect(status.stage == .unsupported)
    #expect(status.capability == .unsupported)
    await harness.stop()
  }
}

@Test func reconnectResetsPairingTruthAndCapability() async throws {
  let harness = makePairingHarness()
  let secondHeadphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1)
  harness.base.factory.enqueueSuccess(secondHeadphone)
  await harness.session.activate()
  try await waitForReady(harness.session)
  let firstGeneration = await harness.session.snapshot().connectionGeneration
  _ = try await harness.session.startPairing()
  #expect(await harness.session.snapshot().pairingStatus.connectionGeneration == firstGeneration)

  await harness.headphone.dropConnection()
  try await waitUntil("second ready generation") {
    let snapshot = await harness.session.snapshot()
    guard snapshot.connectionGeneration > firstGeneration else { return false }
    if case .ready = snapshot.state { return true }
    return false
  }
  let snapshot = await harness.session.snapshot()
  #expect(snapshot.pairingStatus.stage == .idle)
  #expect(snapshot.pairingStatus.confirmedPhase == nil)
  #expect(snapshot.pairingStatus.capability == .supported)
  #expect(snapshot.pairingStatus.failure == nil)
  #expect(snapshot.pairingStatus.connectionGeneration == snapshot.connectionGeneration)
  #expect(await harness.session.snapshot().pairingStatus.isPairingActive == false)
  await harness.stop()
}

@Test func unsolicitedPairingPushUpdatesTruthAndIgnoresMalformedOrStalePushes() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  _ = try await harness.session.startPairing()
  await harness.headphone.clearWireLog()

  await harness.headphone.pushPairingChange(0)
  try await waitUntil("pairing push idle") {
    let status = await harness.session.pairingStatus
    return status.stage == .idle && status.confirmedPhase == .idle
  }
  let status = await harness.session.snapshot().pairingStatus
  #expect(status.stage == .idle)
  #expect(status.confirmedPhase == .idle)
  #expect(status.isPairingActive == false)
  try await waitUntil("push phase change source hook") {
    let events = await harness.eventRecorder.snapshot
    return events.contains { $0.kind == .phaseChanged(from: .pairing, to: .idle) }
      && events.contains { $0.kind == .sourcesMayHaveChanged(.pairingModeEnded) }
  }

  // Malformed push and unknown phase push are ignored without changing state.
  await harness.headphone.pushStatus(for: BmapRequests.pairingAddress, payload: [])
  await harness.headphone.pushStatus(for: BmapRequests.pairingAddress, payload: [0x02])
  await harness.headphone.pushStatus(for: BmapRequests.pairingAddress, payload: [0x01, 0x01, 0x00])
  await Task.yield()
  let unchanged = await harness.session.snapshot().pairingStatus
  #expect(unchanged.stage == .idle)
  #expect(unchanged.confirmedPhase == .idle)

  // A valid push can set pairing stage truthfully too.
  await harness.headphone.pushPairingChange(1)
  try await waitUntil("pairing push pairing") {
    await harness.session.pairingStatus.stage == .pairing
  }
  #expect(await harness.session.snapshot().pairingStatus.confirmedPhase == .pairing)
  // No writes were generated by pushes.
  #expect(await pairingStartPackets(harness.headphone).isEmpty)
  await harness.stop()
}

@Test func completePairingFlowWirePolicyAndFailureDescriptionsStayPrivacySafe() async throws {
  let harness = makePairingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  _ = try await harness.session.startPairing()
  _ = try await harness.session.readPairingState()
  _ = try await harness.session.startPairing()
  _ = try await harness.session.cancelPairing()
  _ = try await harness.session.cancelPairing()
  _ = try await harness.session.readPairingState()

  let starts = await pairingStartPackets(harness.headphone)
  #expect(starts.map(\.payload) == [[0x01], [0x00]])
  let gets = await pairingGetPackets(harness.headphone)
  #expect(gets.count == 2)
  #expect(gets.allSatisfy { $0.payload.isEmpty })
  await assertAllowedPairingTraffic(harness.headphone)
  #expect(!PairingFailure.unconfirmed(.startNotConfirmed(lastObserved: .idle)).description.contains(":"))
  await harness.stop()
}
