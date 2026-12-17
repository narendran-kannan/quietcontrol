import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

private struct EQHarness {
  let base: SessionHarness
  let headphone: VirtualHeadphone

  var session: HeadphoneSession { base.session }
  var clock: SessionFakeClock { base.clock }
  var stateTask: Task<Void, Never> { base.stateTask }

  func stop() async {
    await base.stop()
  }
}

private func eqHarness(
  state: VirtualHeadphoneState = .qcUltraGen1,
  readTimeout: Duration = .seconds(1),
  writeTimeout: Duration = .seconds(1)
) -> EQHarness {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(1),
      modeReadTimeout: .seconds(1),
      modeSwitchTimeout: .seconds(2),
      modeConfirmReadTimeout: .seconds(1),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      eqReadTimeout: readTimeout,
      eqWriteTimeout: writeTimeout
    )
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  return EQHarness(base: harness, headphone: headphone)
}

private func eqState(
  min: Int8 = -10,
  max: Int8 = 10,
  levels: [Int8] = [0, 0, 0],
  configure: (inout VirtualHeadphoneState) -> Void = { _ in }
) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.eqMin = min
  state.eqMax = max
  state.eqLevels = levels
  configure(&state)
  return state
}

private func eqStatus(_ payload: [UInt8]) -> BmapPacket {
  BmapPacket(block: 1, function: 7, operator: .status, payload: payload)
}

private func eqError(_ code: BmapErrorCode) -> BmapPacket {
  BmapPacket(block: 1, function: 7, operator: .error, payload: [code.rawValue])
}

private func eqPayload(levels: [Int8], min: Int8 = -10, max: Int8 = 10) -> [UInt8] {
  var payload: [UInt8] = []
  for band in 0..<3 {
    payload.append(UInt8(bitPattern: min))
    payload.append(UInt8(bitPattern: max))
    payload.append(UInt8(bitPattern: levels[band]))
    payload.append(UInt8(band))
  }
  return payload
}

private func expectEQFailure<T>(
  _ body: () async throws -> T
) async -> EQFailure? {
  do {
    _ = try await body()
    Issue.record("expected EQFailure")
    return nil
  } catch {
    return EQFailure.map(error)
  }
}

private func sentEQPackets(_ headphone: VirtualHeadphone) async -> [BmapPacket] {
  await headphone.sentPackets().filter { $0.address == BmapRequests.eqAddress }
}

@Test func sessionReadsEQProfileWithSignedValuesAndDeviceRange() async throws {
  let harness = eqHarness(state: eqState(min: -5, max: 5, levels: [-2, 3, -4]))
  let headphone = harness.headphone

  // Not ready before activation.
  #expect(await expectEQFailure { try await harness.session.readEQ() } == .notReady)

  await harness.session.activate()
  try await waitForReady(harness.session)
  let snapshot = await harness.session.snapshot()

  let result = try await harness.session.readEQ()
  #expect(result.connectionGeneration == snapshot.connectionGeneration)
  #expect(result.connectionGeneration > 0)
  #expect(result.profile.levels.count == 3)
  #expect(result.profile[.bass]?.min == -5)
  #expect(result.profile[.bass]?.max == 5)
  #expect(result.profile[.bass]?.current == -2)
  #expect(result.profile[.mid]?.current == 3)
  #expect(result.profile[.treble]?.current == -4)
  #expect(result.rawPayload.count == 12)

  let sent = await sentEQPackets(headphone)
  #expect(sent.count == 1)
  #expect(sent.first?.operator == .get)
  #expect(try sent.first?.encoded() == [0x01, 0x07, 0x01, 0x00])
  #expect(await harness.session.state.isReadyForTesting)
  await harness.stop()
}

@Test func sessionReadEQMalformedPayloadsMapToMalformedResponse() async throws {
  let harness = eqHarness()
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)

  let malformed: [[UInt8]] = [
    [],
    [0xF6, 0x0A, 0x00],
    eqPayload(levels: [0, 0, 0]) + [0x00],
    [0xF6, 0x0A, 0x00, 0x00, 0xF6, 0x0A, 0x00, 0x00, 0xF6, 0x0A, 0x00, 0x02],  // duplicate band
    [0xF6, 0x0A, 0x00, 0x00, 0xF6, 0x0A, 0x00, 0x01, 0xF6, 0x0A, 0x00, 0x03],  // invalid band id
    [0xF6, 0x0A, 0x00, 0x00, 0xF6, 0x0A, 0x00, 0x01, 0xF6, 0x0A, 0x0B, 0x02],  // current 11 out of range
    [0xF6, 0x0A, 0x00, 0x00, 0x05, 0x02, 0x01, 0x01, 0xF6, 0x0A, 0x00, 0x02],  // min > max
    [0xF6, 0x0A, 0x00, 0x00, 0x02, 0x05, 0x06, 0x01, 0xF6, 0x0A, 0x00, 0x02],  // current > max
  ]

  for payload in malformed {
    await headphone.injectFault(
      .malformedPayload(payload), for: BmapRequests.eqAddress, op: .get)
    let failure = await expectEQFailure { try await harness.session.readEQ() }
    #expect(failure == .malformedResponse, "payload \(payload)")
    // Session stays ready and recovers on the next read.
    #expect(await harness.session.state.isReadyForTesting)
  }

  let recovery = try await harness.session.readEQ()
  #expect(recovery.profile[.bass]?.current == 0)
  await harness.stop()
}

@Test func sessionReadEQUnsupportedDeviceErrorsMapToUnsupported() async throws {
  let codes: [BmapErrorCode] = [.funcNotSupported, .opNotSupported, .fblockNotSupported]
  for code in codes {
    let harness = eqHarness()
    let headphone = harness.headphone
    await harness.session.activate()
    try await waitForReady(harness.session)
    await headphone.injectFault(.error(code), for: BmapRequests.eqAddress, op: .get)
    let failure = await expectEQFailure { try await harness.session.readEQ() }
    #expect(failure == .unsupported, "code \(code)")
    #expect(await harness.session.state.isReadyForTesting)
    await harness.stop()
  }
}

@Test func sessionReadEQTimeoutKeepsReadyAndRecovers() async throws {
  let harness = eqHarness(readTimeout: .seconds(2))
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.injectFault(.silence, for: BmapRequests.eqAddress, op: .get)

  let task = Task { try await harness.session.readEQ() }
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(2))
  harness.clock.advance(by: .seconds(2))
  let failure = await expectEQFailure { try await task.value }
  #expect(failure == .timeout)
  #expect(await harness.session.state.isReadyForTesting)

  let result = try await harness.session.readEQ()
  #expect(result.profile[.bass]?.current == 0)
  await harness.stop()
}

@Test func sessionReadEQDisconnectAndShutdownMapToTypedFailures() async throws {
  let harness = eqHarness()
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.injectFault(.dropConnection, for: BmapRequests.eqAddress, op: .get)
  let failure = await expectEQFailure { try await harness.session.readEQ() }
  if case .disconnected = failure {
    // expected
  } else if failure == .notReady {
    // The session may observe the closed link before the request finishes.
  } else {
    Issue.record("unexpected failure \(String(describing: failure))")
  }

  await harness.session.shutdown()
  #expect(await expectEQFailure { try await harness.session.readEQ() } == .notReady)
  #expect(await expectEQFailure { try await harness.session.setEQBand(.bass, value: 1) } == .notReady)
  #expect(await expectEQFailure { try await harness.session.applyEQ([.bass: 1]) } == .notReady)
  await harness.stateTask.value
}

@Test func sessionInFlightEQReadFailsAcrossReconnectAndNewGenerationReadsCleanly() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      eqReadTimeout: .seconds(2)
    )
  )
  let first = VirtualHeadphone(clock: harness.clock, state: eqState(levels: [1, 2, 3]))
  let second = VirtualHeadphone(clock: harness.clock, state: eqState(levels: [4, 5, 6]))
  harness.factory.enqueueSuccess(first)
  harness.factory.enqueueSuccess(second)

  await harness.session.activate()
  try await waitForReady(harness.session)
  let firstGeneration = await harness.session.connectionGeneration

  await first.injectFault(.silence, for: BmapRequests.eqAddress, op: .get)
  let staleRead = Task { try await harness.session.readEQ() }
  try await waitUntil("stale EQ read pending") {
    await first.sentPackets().contains { $0.address == BmapRequests.eqAddress }
  }
  await first.dropConnection()
  // If the closed link has not already failed the request, advance the virtual
  // clock so the bounded read timeout fires instead of hanging the fake clock.
  harness.clock.advance(by: .seconds(3))
  let staleFailure = await expectEQFailure { try await staleRead.value }
  #expect(staleFailure == .disconnected || staleFailure == .notReady || staleFailure == .timeout)

  // Reconnect (immediate first retry) attaches a fresh link/generation.
  try await waitUntil("reconnected ready") {
    await harness.factory.callCount == 2
  }
  try await waitForReady(harness.session)
  try await waitUntil("new generation") {
    await harness.session.connectionGeneration > firstGeneration
  }
  let fresh = try await harness.session.readEQ()
  #expect(fresh.connectionGeneration > firstGeneration)
  #expect(fresh.profile[.bass]?.current == 4)
  await harness.stop()
}

@Test func sessionSetEQBandWritesExactSignedBytesVerifiesEchoAndReadBack() async throws {
  let harness = eqHarness()
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.connectionGeneration

  let bass = try await harness.session.setEQBand(.bass, value: -10)
  #expect(bass.band == .bass)
  #expect(bass.requestedValue == -10)
  #expect(bass.didWrite)
  #expect(bass.connectionGeneration == generation)
  #expect(bass.profileBefore[.bass]?.current == 0)
  #expect(bass.profileAfter[.bass]?.current == -10)
  #expect(bass.profileAfter[.mid]?.current == 0)
  #expect(bass.profileAfter[.treble]?.current == 0)

  let sent = await sentEQPackets(headphone)
  #expect(sent.map(\.operator) == [.get, .setGet, .get])
  let setGet = try #require(sent.first { $0.operator == .setGet })
  #expect(setGet.payload == [0xF6, 0x00])
  #expect(try setGet.encoded() == [0x01, 0x07, 0x02, 0x02, 0xF6, 0x00])

  await headphone.clearWireLog()
  let treble = try await harness.session.setEQBand(.treble, value: 7)
  #expect(treble.profileAfter[.treble]?.current == 7)
  #expect(treble.profileAfter[.bass]?.current == -10)
  let sentTreble = await sentEQPackets(headphone)
  let trebleSet = try #require(sentTreble.first { $0.operator == .setGet })
  #expect(trebleSet.payload == [0x07, 0x02])
  #expect(try trebleSet.encoded() == [0x01, 0x07, 0x02, 0x02, 0x07, 0x02])

  let state = await headphone.currentState()
  #expect(state.eqLevels == [-10, 0, 7])
  #expect(await harness.session.state.isReadyForTesting)
  await harness.stop()
}

@Test func sessionSetEQBandValidatesProtocolAndDeviceRangeBeforeWrites() async throws {
  let harness = eqHarness(state: eqState(min: -5, max: 5, levels: [0, 0, 0]))
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  #expect(await expectEQFailure { try await harness.session.setEQBand(.bass, value: 11) }
    == .invalidValue(11))
  #expect(await sentEQPackets(headphone).isEmpty)

  let failure = await expectEQFailure { try await harness.session.setEQBand(.bass, value: 6) }
  #expect(failure == .outOfRange(band: .bass, value: 6, min: -5, max: 5))
  let sent = await sentEQPackets(headphone)
  #expect(sent.map(\.operator) == [.get])
  #expect(await headphone.currentState().eqLevels == [0, 0, 0])

  let mappedBand = EQFailure.map(BmapValidationError.invalidEQBand(3))
  #expect(mappedBand == .invalidBand(3))
  await harness.stop()
}

@Test func sessionSetEQBandNoOpWhenCurrentAlreadyEqualsTarget() async throws {
  let harness = eqHarness(state: eqState(levels: [4, 1, 2]))
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  let result = try await harness.session.setEQBand(.bass, value: 4)
  #expect(result.didWrite == false)
  #expect(result.profileBefore == result.profileAfter)
  #expect(result.profileAfter[.bass]?.current == 4)
  let sent = await sentEQPackets(headphone)
  #expect(sent.map(\.operator) == [.get])
  await harness.stop()
}

@Test func sessionSetEQBandIgnoredWriteAndEchoOverrideAreUnconfirmedWithOneWrite() async throws {
  // Ignored write via behavior: echo returns the old value.
  var state = eqState(levels: [0, 1, 2])
  state.behavior.ignoredWriteAddresses = [BmapRequests.eqAddress]
  let ignoredHarness = eqHarness(state: state)
  await ignoredHarness.session.activate()
  try await waitForReady(ignoredHarness.session)
  await ignoredHarness.headphone.clearWireLog()

  let ignoredFailure = await expectEQFailure {
    try await ignoredHarness.session.setEQBand(.bass, value: 5)
  }
  #expect(ignoredFailure == .echoMismatch(expected: [0x05, 0x00], actual: [0x00, 0x00]))
  let ignoredSent = await sentEQPackets(ignoredHarness.headphone)
  #expect(ignoredSent.map(\.operator) == [.get, .setGet])
  #expect(ignoredSent.filter { $0.operator == .setGet }.count == 1)
  #expect(await ignoredHarness.headphone.currentState().eqLevels == [0, 1, 2])
  await ignoredHarness.stop()

  // Echo override via scripted SETGET response: one write, no fallback.
  let scriptedHarness = eqHarness(state: eqState(levels: [0, 0, 0]))
  await scriptedHarness.session.activate()
  try await waitForReady(scriptedHarness.session)
  await scriptedHarness.headphone.clearWireLog()
  await scriptedHarness.headphone.enqueueCustomResponse(
    for: BmapRequests.eqAddress,
    op: .setGet,
    packet: eqStatus([0x00, 0x00])
  )
  let scriptedFailure = await expectEQFailure {
    try await scriptedHarness.session.setEQBand(.bass, value: 5)
  }
  #expect(scriptedFailure == .echoMismatch(expected: [0x05, 0x00], actual: [0x00, 0x00]))
  let scriptedSent = await sentEQPackets(scriptedHarness.headphone)
  #expect(scriptedSent.filter { $0.operator == .setGet }.count == 1)
  #expect(await scriptedHarness.session.state.isReadyForTesting)
  await scriptedHarness.stop()
}

@Test func sessionSetEQBandAcceptsUpdatedProfileSetGetReplyFromHardware() async throws {
  // Real Gen 1 hardware answers 1.7 SETGET with the updated 12-byte EQ profile
  // (not the two-byte echo). Negative values use signed two's complement.
  let harness = eqHarness(state: eqState(levels: [0, 0, 0]))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()
  await harness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [0, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.eqAddress,
    op: .setGet,
    packet: eqStatus(eqPayload(levels: [-4, 0, 0]))
  )
  await harness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [-4, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)

  let result = try await harness.session.setEQBand(.bass, value: -4)
  #expect(result.didWrite)
  #expect(result.requestedValue == -4)
  #expect(result.profileBefore[.bass]?.current == 0)
  #expect(result.profileAfter[.bass]?.current == -4)
  #expect(result.profileAfter[.mid]?.current == 0)
  #expect(result.profileAfter[.treble]?.current == 0)
  let sent = await sentEQPackets(harness.headphone)
  #expect(sent.map(\.operator) == [.get, .setGet, .get])
  let setGet = try #require(sent.first { $0.operator == .setGet })
  #expect(setGet.payload == [0xFC, 0x00])
  await harness.stop()
}

@Test func sessionSetEQBandRejectsMismatchedUpdatedProfileReplyWithoutReadBack() async throws {
  // Updated-profile reply that does not confirm the target: one SETGET, no
  // retry, no read-back, typed echo mismatch.
  let mismatchHarness = eqHarness(state: eqState(levels: [0, 0, 0]))
  await mismatchHarness.session.activate()
  try await waitForReady(mismatchHarness.session)
  await mismatchHarness.headphone.clearWireLog()
  let unchanged = eqStatus(eqPayload(levels: [0, 0, 0]))
  await mismatchHarness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [0, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  await mismatchHarness.headphone.enqueueCustomResponse(
    for: BmapRequests.eqAddress, op: .setGet, packet: unchanged)
  let mismatch = await expectEQFailure {
    try await mismatchHarness.session.setEQBand(.bass, value: 5)
  }
  #expect(
    mismatch
      == .echoMismatch(
        expected: [0x05, 0x00], actual: eqPayload(levels: [0, 0, 0])))
  let mismatchSent = await sentEQPackets(mismatchHarness.headphone)
  #expect(mismatchSent.map(\.operator) == [.get, .setGet])
  await mismatchHarness.stop()

  // Updated-profile reply that confirms the target but mutates a sibling.
  let siblingHarness = eqHarness(state: eqState(levels: [0, 0, 0]))
  await siblingHarness.session.activate()
  try await waitForReady(siblingHarness.session)
  await siblingHarness.headphone.clearWireLog()
  await siblingHarness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [0, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  await siblingHarness.headphone.enqueueCustomResponse(
    for: BmapRequests.eqAddress,
    op: .setGet,
    packet: eqStatus(eqPayload(levels: [5, 2, 0]))
  )
  let sibling = await expectEQFailure {
    try await siblingHarness.session.setEQBand(.bass, value: 5)
  }
  #expect(sibling == .siblingBandChanged(band: .mid, expected: 0, actual: 2))
  let siblingSent = await sentEQPackets(siblingHarness.headphone)
  #expect(siblingSent.map(\.operator) == [.get, .setGet])
  await siblingHarness.stop()
}

@Test func sessionSetEQBandReadBackMismatchAndSiblingChangeAreTypedErrors() async throws {
  // Read-back mismatch: initial GET and read-back GET both report bass 0.
  let mismatchHarness = eqHarness(state: eqState(levels: [0, 0, 0]))
  await mismatchHarness.session.activate()
  try await waitForReady(mismatchHarness.session)
  await mismatchHarness.headphone.clearWireLog()
  await mismatchHarness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [0, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  await mismatchHarness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [0, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  let mismatch = await expectEQFailure {
    try await mismatchHarness.session.setEQBand(.bass, value: 5)
  }
  #expect(mismatch == .readBackMismatch(band: .bass, expected: 5, actual: 0))
  let mismatchSent = await sentEQPackets(mismatchHarness.headphone)
  #expect(mismatchSent.map(\.operator) == [.get, .setGet, .get])
  #expect(mismatchSent.filter { $0.operator == .setGet }.count == 1)
  await mismatchHarness.stop()

  // Sibling band changed on read-back: bass reaches 5 but mid changes 0 -> 2.
  let siblingHarness = eqHarness(state: eqState(levels: [0, 0, 0]))
  await siblingHarness.session.activate()
  try await waitForReady(siblingHarness.session)
  await siblingHarness.headphone.clearWireLog()
  await siblingHarness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [0, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  await siblingHarness.headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [5, 2, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  let sibling = await expectEQFailure {
    try await siblingHarness.session.setEQBand(.bass, value: 5)
  }
  #expect(sibling == .siblingBandChanged(band: .mid, expected: 0, actual: 2))
  let siblingSent = await sentEQPackets(siblingHarness.headphone)
  #expect(siblingSent.filter { $0.operator == .setGet }.count == 1)
  await siblingHarness.stop()
}

@Test func sessionSetEQBandDeviceErrorUnsupportedAndTimeoutDoNotRetry() async throws {
  // Device InvalidData error -> typed deviceError, one SETGET, no read-back.
  let errorHarness = eqHarness()
  await errorHarness.session.activate()
  try await waitForReady(errorHarness.session)
  await errorHarness.headphone.clearWireLog()
  await errorHarness.headphone.injectFault(
    .error(.invalidData), for: BmapRequests.eqAddress, op: .setGet)
  let errorFailure = await expectEQFailure {
    try await errorHarness.session.setEQBand(.bass, value: 4)
  }
  if case .deviceError(let detail) = errorFailure {
    #expect(detail.contains("InvalidData") || detail.contains("error 6") || !detail.isEmpty)
  } else {
    Issue.record("expected deviceError, got \(String(describing: errorFailure))")
  }
  let errorSent = await sentEQPackets(errorHarness.headphone)
  #expect(errorSent.map(\.operator) == [.get, .setGet])
  #expect(await errorHarness.session.state.isReadyForTesting)
  await errorHarness.stop()

  // Unsupported SETGET (FuncNotSupported) -> .unsupported, no retry/read-back.
  let unsupportedHarness = eqHarness()
  await unsupportedHarness.session.activate()
  try await waitForReady(unsupportedHarness.session)
  await unsupportedHarness.headphone.clearWireLog()
  await unsupportedHarness.headphone.injectFault(
    .error(.funcNotSupported), for: BmapRequests.eqAddress, op: .setGet)
  let unsupportedFailure = await expectEQFailure {
    try await unsupportedHarness.session.setEQBand(.mid, value: 2)
  }
  #expect(unsupportedFailure == .unsupported)
  let unsupportedSent = await sentEQPackets(unsupportedHarness.headphone)
  #expect(unsupportedSent.map(\.operator) == [.get, .setGet])
  #expect(await unsupportedHarness.headphone.currentState().eqLevels == [0, 0, 0])
  await unsupportedHarness.stop()

  // Timeout on SETGET: session stays ready and recovers.
  let timeoutHarness = eqHarness(writeTimeout: .seconds(1))
  await timeoutHarness.session.activate()
  try await waitForReady(timeoutHarness.session)
  await timeoutHarness.headphone.injectFault(
    .silence, for: BmapRequests.eqAddress, op: .setGet)
  let task = Task { try await timeoutHarness.session.setEQBand(.treble, value: 3) }
  // Wait for the SETGET to be on the wire before advancing to its timeout so
  // the clock wake-up cannot race the initial read-only GET's timeout timer.
  try await waitUntil("EQ SETGET sent") {
    await timeoutHarness.headphone.sentPackets().contains { packet in
      packet.address == BmapRequests.eqAddress && packet.operator == .setGet
    }
  }
  try await waitForSleeper(timeoutHarness.clock, deadline: SessionFakeClock.seconds(1))
  timeoutHarness.clock.advance(by: .seconds(1))
  let timeoutFailure = await expectEQFailure { try await task.value }
  #expect(timeoutFailure == .timeout)
  #expect(await timeoutHarness.session.state.isReadyForTesting)
  let recovered = try await timeoutHarness.session.readEQ()
  #expect(recovered.profile[.treble]?.current == 0)
  await timeoutHarness.stop()
}

@Test func sessionConcurrentEQWritesAreRejectedBusyWithOneWrite() async throws {
  let harness = eqHarness(writeTimeout: .seconds(1))
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.setPersistentFault(.silence, for: BmapRequests.eqAddress, op: .setGet)

  let first = Task { try await harness.session.setEQBand(.bass, value: 3) }
  // Wait until the first write's SETGET is actually in flight.
  try await waitUntil("first EQ SETGET sent") {
    await headphone.sentPackets().contains { packet in
      packet.address == BmapRequests.eqAddress && packet.operator == .setGet
    }
  }
  let second = await expectEQFailure {
    try await harness.session.setEQBand(.mid, value: 2)
  }
  #expect(second == .busy)
  let apply = await expectEQFailure {
    try await harness.session.applyEQ([.treble: 4])
  }
  #expect(apply == .busy)
  let sentWhilePending = await sentEQPackets(headphone)
  #expect(sentWhilePending.filter { $0.operator == .setGet }.count == 1)

  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(1))
  harness.clock.advance(by: .seconds(1))
  let firstFailure = await expectEQFailure { try await first.value }
  #expect(firstFailure == .timeout)
  #expect(await harness.session.state.isReadyForTesting)
  await harness.stop()
}

@Test func sessionApplyEQDiffsAndWritesSequentiallyInBassMidTrebleOrder() async throws {
  let harness = eqHarness(state: eqState(levels: [0, 1, 0]))
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  // Mid already equals 1 so only Bass then Treble are written.
  let result = try await harness.session.applyEQ([.bass: 4, .mid: 1, .treble: 2])
  #expect(result.didWrite)
  #expect(result.appliedBands == [.bass, .treble])
  #expect(result.profileBefore[.bass]?.current == 0)
  #expect(result.profileAfter[.bass]?.current == 4)
  #expect(result.profileAfter[.mid]?.current == 1)
  #expect(result.profileAfter[.treble]?.current == 2)

  let sent = await sentEQPackets(headphone)
  #expect(sent.map(\.operator) == [.get, .setGet, .get, .setGet, .get])
  let setGets = sent.filter { $0.operator == .setGet }
  #expect(setGets.map(\.payload) == [[0x04, 0x00], [0x02, 0x02]])
  #expect(await headphone.currentState().eqLevels == [4, 1, 2])

  // All targets already match: one read, zero SETGET writes.
  await headphone.clearWireLog()
  let noop = try await harness.session.applyEQ([.bass: 4, .mid: 1, .treble: 2])
  #expect(noop.didWrite == false)
  #expect(noop.bandResults.isEmpty)
  #expect(noop.profileBefore == noop.profileAfter)
  let noopSent = await sentEQPackets(headphone)
  #expect(noopSent.map(\.operator) == [.get])

  // All three differ: sequential Bass -> Mid -> Treble with read-back each.
  await headphone.clearWireLog()
  let all = try await harness.session.applyEQ([.bass: 1, .mid: 2, .treble: 3])
  #expect(all.appliedBands == [.bass, .mid, .treble])
  let allSent = await sentEQPackets(headphone)
  #expect(allSent.map(\.operator) == [.get, .setGet, .get, .setGet, .get, .setGet, .get])
  #expect(allSent.filter { $0.operator == .setGet }.map(\.payload) == [
    [0x01, 0x00], [0x02, 0x01], [0x03, 0x02],
  ])
  await harness.stop()
}

@Test func sessionApplyEQRejectsOutOfRangeTargetsBeforeAnyWrite() async throws {
  let harness = eqHarness(state: eqState(min: -5, max: 5, levels: [0, 0, 0]))
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  #expect(await expectEQFailure { try await harness.session.applyEQ([.bass: 11]) }
    == .invalidValue(11))
  #expect(await sentEQPackets(headphone).isEmpty)

  let failure = await expectEQFailure {
    try await harness.session.applyEQ([.bass: 8, .mid: 0, .treble: -6])
  }
  #expect(failure == .outOfRange(band: .bass, value: 8, min: -5, max: 5))
  let sent = await sentEQPackets(headphone)
  #expect(sent.map(\.operator) == [.get])
  #expect(await headphone.currentState().eqLevels == [0, 0, 0])
  await harness.stop()
}

@Test func sessionApplyEQPartialFailureStopsRemainingWritesWithContext() async throws {
  let harness = eqHarness(state: eqState(levels: [0, 0, 0]))
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()

  // Initial GET [0,0,0], Bass SETGET echoes [1,0], Bass read-back [1,0,0],
  // Mid SETGET fails InvalidData; Treble must never be written.
  await headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [0, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  await headphone.enqueueScript(
    [.packet(eqStatus(eqPayload(levels: [1, 0, 0])))],
    for: BmapRequests.eqAddress, op: .get)
  await headphone.enqueueScript(
    [.packet(eqStatus([0x01, 0x00]))],
    for: BmapRequests.eqAddress, op: .setGet)
  await headphone.enqueueScript(
    [.packet(eqError(.invalidData))],
    for: BmapRequests.eqAddress, op: .setGet)

  let failure = await expectEQFailure {
    try await harness.session.applyEQ([.bass: 1, .mid: 2, .treble: 3])
  }
  guard case .partialApply(let failedBand, let applied, let inner)? = failure else {
    Issue.record("expected partialApply, got \(String(describing: failure))")
    return
  }
  #expect(failedBand == .mid)
  #expect(applied == [.bass: 1])
  if case .deviceError = inner {
    // expected
  } else {
    Issue.record("expected deviceError inner failure, got \(inner)")
  }

  let sent = await sentEQPackets(headphone)
  #expect(sent.map(\.operator) == [.get, .setGet, .get, .setGet])
  let setGets = sent.filter { $0.operator == .setGet }
  #expect(setGets.map(\.payload) == [[0x01, 0x00], [0x02, 0x01]])
  #expect(await harness.session.state.isReadyForTesting)
  await harness.stop()
}

@Test func sessionEQConfigurationDefaultsAndStaleGuards() async {
  let config = SessionConfiguration()
  #expect(config.eqReadTimeout == .seconds(4))
  #expect(config.eqWriteTimeout == .seconds(4))
  #expect(EQFailure.map(CancellationError()) == .cancelled)
  #expect(EQFailure.unsupported.isRetryable == false)
  #expect(EQFailure.timeout.isRetryable)
  #expect(EQFailure.partialApply(failedBand: .mid, applied: [:], failure: .timeout).isRetryable)
  #expect(EQFailure.partialApply(failedBand: .mid, applied: [:], failure: .unsupported).isUnsupported)
}

private extension SessionState {
  var isReadyForTesting: Bool {
    if case .ready = self { return true }
    return false
  }
}
