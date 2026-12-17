import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

private struct NowPlayingHarness {
  let base: SessionHarness
  let headphone: VirtualHeadphone

  var session: HeadphoneSession { base.session }
  var clock: SessionFakeClock { base.clock }

  func stop() async {
    await base.stop()
  }
}

private let nowPlayingQuietWindow = Duration.milliseconds(100)
private let nowPlayingTimeout = Duration.seconds(1)

private func nowPlayingHarness(
  state: VirtualHeadphoneState = .qcUltraGen1,
  timeout: Duration = nowPlayingTimeout,
  quietWindow: Duration = nowPlayingQuietWindow,
  maxAttributes: Int = 32
) -> NowPlayingHarness {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(1),
      modeReadTimeout: .seconds(1),
      modeSwitchTimeout: .seconds(2),
      modeConfirmReadTimeout: .seconds(1),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      nowPlayingReadTimeout: timeout,
      nowPlayingQuietWindow: quietWindow,
      nowPlayingMaxAttributes: maxAttributes
    )
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  return NowPlayingHarness(base: harness, headphone: headphone)
}

private func nowPlayingState(records: [VirtualNowPlayingRecord]) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.nowPlayingRecords = records
  return state
}

private func expectNowPlayingFailure<T>(
  _ body: () async throws -> T
) async -> NowPlayingFailure? {
  do {
    _ = try await body()
    Issue.record("expected NowPlayingFailure")
    return nil
  } catch {
    return NowPlayingFailure.map(error)
  }
}

private func waitForQuietWindow(
  _ clock: SessionFakeClock,
  duration: Duration = nowPlayingQuietWindow
) async throws {
  let deadline = clock.currentTimeNanos + SessionFakeClock.nanoseconds(duration)
  try await waitUntil("now-playing quiet sleeper \(deadline)") {
    clock.hasSleeper(deadline: deadline)
  }
  clock.advance(by: duration)
}

private func collectStatusStream(
  _ harness: NowPlayingHarness,
  quiet: Duration = nowPlayingQuietWindow
) async throws -> NowPlayingReadResult {
  let task = Task { try await harness.session.readNowPlaying() }
  try await waitForQuietWindow(harness.clock, duration: quiet)
  return try await task.value
}

@Test func sessionReadsNowPlayingRecordsWithQuietWindowStream() async throws {
  let record = VirtualNowPlayingRecord(
    title: "Synthetic Song",
    artist: "Synthetic Artist",
    album: "Synthetic Album",
    trackNumber: 2,
    totalTracks: 9,
    genre: "Jazz"
  )
  let harness = nowPlayingHarness(state: nowPlayingState(records: [record]))
  let headphone = harness.headphone

  #expect(await expectNowPlayingFailure { try await harness.session.readNowPlaying() } == .notReady)

  await harness.session.activate()
  try await waitForReady(harness.session)
  let snapshot = await harness.session.snapshot()
  let result = try await collectStatusStream(harness)
  #expect(result.connectionGeneration == snapshot.connectionGeneration)
  #expect(result.connectionGeneration > 0)
  #expect(result.didCollectAttributes)
  #expect(result.attributePayloadCount == 6)
  #expect(result.malformedAttributeCount == 0)
  let track = try #require(result.track)
  #expect(track.title == "Synthetic Song")
  #expect(track.artist == "Synthetic Artist")
  #expect(track.album == "Synthetic Album")
  #expect(track.trackNumber == 2)
  #expect(track.totalTracks == 9)
  #expect(track.genre == "Jazz")
  #expect(isReady(await harness.session.state))

  // Wire policy: only the 5.6 START enumeration (plus identity GET probes);
  // no EQ writes or SET/SETGET anywhere.
  let sent = await headphone.sentPackets()
  let nowPlayingSent = sent.filter { $0.address == BmapRequests.nowPlayingAddress }
  #expect(nowPlayingSent.count == 1)
  #expect(nowPlayingSent.first?.operator == .start)
  #expect(nowPlayingSent.first?.payload == [0])
  #expect(sent.filter { $0.address == BmapRequests.eqAddress }.isEmpty)
  #expect(sent.allSatisfy { $0.operator == .get || $0.operator == .start })
  #expect(!sent.contains { $0.address == BmapRequests.audioSourcesMetadataAddress })
  await harness.stop()
}

@Test func sessionNowPlayingRuntimeEmptySilenceAndUnsupportedMapTyped() async throws {
  // Runtime "nothing playing" => successful empty result, no track.
  let runtimeRecord = nowPlayingState(records: [])
  let runtimeHarness = nowPlayingHarness(state: runtimeRecord)
  await runtimeHarness.session.activate()
  try await waitForReady(runtimeHarness.session)
  let emptyResult = try await runtimeHarness.session.readNowPlaying()
  #expect(emptyResult.track == nil)
  #expect(!emptyResult.didCollectAttributes)
  #expect(emptyResult.connectionGeneration > 0)
  #expect(isReady(await runtimeHarness.session.state))
  await runtimeHarness.stop()

  // No response at all (non-Runtime empty mode) => bounded timeout.
  var silentState = nowPlayingState(records: [])
  silentState.behavior.emptyNowPlayingReturnsRuntimeError = false
  let timeoutHarness = nowPlayingHarness(state: silentState)
  await timeoutHarness.session.activate()
  try await waitForReady(timeoutHarness.session)
  let silentTask = Task { try await timeoutHarness.session.readNowPlaying() }
  let timeoutDeadline =
    timeoutHarness.clock.currentTimeNanos + SessionFakeClock.nanoseconds(nowPlayingTimeout)
  try await waitUntil("now-playing timeout sleeper") {
    timeoutHarness.clock.hasSleeper(deadline: timeoutDeadline)
  }
  timeoutHarness.clock.advance(by: nowPlayingTimeout)
  let timeoutFailure = await expectNowPlayingFailure { try await silentTask.value }
  #expect(timeoutFailure == .timeout)
  #expect(isReady(await timeoutHarness.session.state))
  await timeoutHarness.stop()

  // Unsupported capability => ERROR FuncNotSupported maps .unsupported.
  var unsupportedState = VirtualHeadphoneState.qcUltraGen1
  unsupportedState.capabilities.nowPlayingSupported = false
  let unsupportedHarness = nowPlayingHarness(state: unsupportedState)
  await unsupportedHarness.session.activate()
  try await waitForReady(unsupportedHarness.session)
  #expect(
    await expectNowPlayingFailure { try await unsupportedHarness.session.readNowPlaying() }
      == .unsupported)
  #expect(isReady(await unsupportedHarness.session.state))
  await unsupportedHarness.stop()
}

@Test func sessionNowPlayingProcessingThenInvalidDataMapsUnavailableAndStaysReady() async throws {
  // Observed Gen 1 firmware behavior with no AVRCP metadata: START 5.6 [0]
  // answers PROCESSING then ERROR InvalidData (code 6). It must not surface as
  // an unexpected PROVIDER response or retry loop.
  let harness = nowPlayingHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)
  let key = VirtualOperationKey(address: BmapRequests.nowPlayingAddress, op: .start)
  await harness.headphone.enqueueScript(
    [
      .packet(BmapPacket(block: 5, function: 6, operator: .processing, payload: [])),
      .packet(BmapPacket(block: 5, function: 6, operator: .error, payload: [0x06])),
    ],
    for: key)
  let failure = await expectNowPlayingFailure { try await harness.session.readNowPlaying() }
  #expect(failure == .unavailable)
  #expect(failure?.isRetryable == false)
  #expect(isReady(await harness.session.state))
  await harness.stop()
}

@Test func sessionNowPlayingDecodesMalformedAndHostileStatusPayloadsDefensively() async throws {
  let harness = nowPlayingHarness()
  let headphone = harness.headphone
  await harness.session.activate()
  try await waitForReady(harness.session)

  let key = VirtualOperationKey(address: BmapRequests.nowPlayingAddress, op: .start)
  let statuses: [BmapPacket] = [
    BmapPacket(block: 5, function: 6, operator: .status, payload: []),
    BmapPacket(block: 5, function: 6, operator: .status, payload: [0x00]),
    BmapPacket(block: 5, function: 6, operator: .status, payload: [0x01, 0xFF, 0xFE]),
    BmapPacket(block: 5, function: 6, operator: .status, payload: [0x00] + Array("Clean Title\0junk".utf8)),
    BmapPacket(block: 5, function: 6, operator: .status, payload: [0x08, 0x01, 0x02]),
    BmapPacket(block: 5, function: 6, operator: .status, payload: [0x03] + Array("bad".utf8)),
    BmapPacket(block: 5, function: 6, operator: .status, payload: [0x06] + Array("Rock".utf8)),
  ]
  await headphone.enqueueScript(statuses.map { .packet($0) }, for: key)

  let result = try await collectStatusStream(harness)
  #expect(result.didCollectAttributes)
  #expect(result.attributePayloadCount == statuses.count)
  #expect(result.malformedAttributeCount == 4)
  #expect(result.unknownAttributeIDs == [0x08])
  let track = try #require(result.track)
  #expect(track.title == "Clean Title")
  #expect(track.genre == "Rock")
  #expect(track.artist == nil)
  #expect(track.trackNumber == nil)
  #expect(isReady(await harness.session.state))
  await harness.stop()
}

@Test func sessionNowPlayingCancellationDisconnectAndShutdownAreTypedAndBounded() async throws {
  // Cancellation while waiting for a silent start.
  let cancelHarness = nowPlayingHarness()
  await cancelHarness.session.activate()
  try await waitForReady(cancelHarness.session)
  await cancelHarness.headphone.injectFault(
    .silence, for: BmapRequests.nowPlayingAddress, op: .start)
  let cancelTask = Task { try await cancelHarness.session.readNowPlaying() }
  let timeoutDeadline =
    cancelHarness.clock.currentTimeNanos + SessionFakeClock.nanoseconds(nowPlayingTimeout)
  try await waitUntil("cancel timeout sleeper") {
    cancelHarness.clock.hasSleeper(deadline: timeoutDeadline)
  }
  cancelTask.cancel()
  #expect(await expectNowPlayingFailure { try await cancelTask.value } == .cancelled)
  #expect(isReady(await cancelHarness.session.state))
  await cancelHarness.stop()

  // Disconnect during enumeration maps .disconnected and leaves session not ready.
  let dropHarness = nowPlayingHarness()
  await dropHarness.session.activate()
  try await waitForReady(dropHarness.session)
  await dropHarness.headphone.injectFault(
    .dropConnection, for: BmapRequests.nowPlayingAddress, op: .start)
  let disconnectFailure = await expectNowPlayingFailure {
    try await dropHarness.session.readNowPlaying()
  }
  #expect(disconnectFailure == .disconnected)
  try await waitUntil("session leaves ready after disconnect") {
    !isReady(await dropHarness.session.state)
  }
  await dropHarness.stop()

  // Shutdown rejects further reads with notReady.
  let shutdownHarness = nowPlayingHarness()
  await shutdownHarness.session.activate()
  try await waitForReady(shutdownHarness.session)
  await shutdownHarness.session.shutdown()
  #expect(
    await expectNowPlayingFailure { try await shutdownHarness.session.readNowPlaying() }
      == .notReady)
  await shutdownHarness.stop()
}

@Test func sessionNowPlayingTimeoutStaysReadyAndRecoversOnNextRead() async throws {
  let record = VirtualNowPlayingRecord(title: "Recovered Song", genre: "Jazz")
  let harness = nowPlayingHarness(state: nowPlayingState(records: [record]))
  await harness.session.activate()
  try await waitForReady(harness.session)

  await harness.headphone.injectFault(.silence, for: BmapRequests.nowPlayingAddress, op: .start)
  let failedTask = Task { try await harness.session.readNowPlaying() }
  let timeoutDeadline =
    harness.clock.currentTimeNanos + SessionFakeClock.nanoseconds(nowPlayingTimeout)
  try await waitUntil("timeout sleeper") {
    harness.clock.hasSleeper(deadline: timeoutDeadline)
  }
  harness.clock.advance(by: nowPlayingTimeout)
  #expect(await expectNowPlayingFailure { try await failedTask.value } == .timeout)
  #expect(isReady(await harness.session.state))

  // Clear fault and read again without advancing (quiet window only).
  await harness.headphone.clearFaults()
  let task = Task { try await harness.session.readNowPlaying() }
  try await waitForQuietWindow(harness.clock)
  let recovered = try await task.value
  #expect(recovered.track?.title == "Recovered Song")
  #expect(isReady(await harness.session.state))
  await harness.stop()
}
