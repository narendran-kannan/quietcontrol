import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

// MARK: - Delay, error, silence

@Test func delayFaultDefersResponseUntilVirtualClockAdvances() async throws {
  let harness = VirtualHarness.make()
  let clock = harness.clock
  await harness.headphone.injectFault(
    .delay(.seconds(2)), for: BmapRequests.batteryAddress, op: .get)
  let task = Task {
    try await harness.link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(5))
  }
  try await waitUntil("battery delay sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(2)))
  }
  #expect(await harness.headphone.emittedEvents().isEmpty)

  clock.advance(by: .seconds(1))
  #expect(await harness.headphone.emittedEvents().isEmpty)

  clock.advance(by: .seconds(1))
  let response = try await task.value
  #expect(response.payload == [80, 0x00, 0x78, 0x00])
  let emitted = await harness.headphone.emittedEvents()
  #expect(emitted.first?.timestampNanos == VirtualClock.nanoseconds(.seconds(2)))
  await harness.stop()
}

@Test func errorFaultInjectionSupportsAllDocumentedCodesAndExtraBytes() async throws {
  let harness = VirtualHarness.make()
  let codes: [BmapErrorCode] = [
    .length, .checksum, .fblockNotSupported, .funcNotSupported, .opNotSupported,
    .invalidData, .dataUnavailable, .runtime, .timeout, .invalidState,
    .deviceNotFound, .busy, .fblockSpecific, BmapErrorCode(rawValue: 200),
  ]

  for code in codes {
    await harness.headphone.injectFault(
      .error(code, extraBytes: [0xAA]), for: BmapRequests.firmwareAddress, op: .get)
    await expectVirtualLinkError({
      _ = try await harness.link.request(BmapRequests.getFirmware(), expecting: .status)
    }) { error in
      if case .protocolError(let detail) = error {
        return detail.code == code && detail.extraBytes == [0xAA]
      }
      return false
    }
  }

  await harness.headphone.injectFault(
    .error(.funcNotSupported), for: BmapRequests.routeSourceAddress, op: .start)
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      BmapRequests.startRouteSource(address: VirtualAddress.tablet), expecting: .result)
  }

  await harness.stop()
}

@Test func silenceFaultTimesOutOnVirtualClockWithoutRealSleep() async throws {
  let harness = VirtualHarness.make()
  let clock = harness.clock
  await harness.headphone.injectFault(
    .silence, for: BmapRequests.batteryAddress, op: .get)
  let task = Task {
    try await harness.link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(4))
  }
  try await waitUntil("timeout sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(4)))
  }
  clock.advance(by: .seconds(4))
  await expectVirtualLinkError({
    _ = try await task.value
  }) { error in
    if case .timeout(let address, _, let duration) = error {
      return address == BmapRequests.batteryAddress && duration == .seconds(4)
    }
    return false
  }

  // The one-shot fault is consumed; the next request uses the default responder.
  let response = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(response.payload == [80, 0x00, 0x78, 0x00])
  await harness.stop()
}

// MARK: - Drop, duplicate, malformed

@Test func dropConnectionFaultFinishesNotificationsAndFailsLaterSends() async throws {
  let harness = VirtualHarness.make()
  await harness.headphone.injectFault(
    .dropConnection, for: BmapRequests.batteryAddress, op: .get)
  let task = Task {
    try await harness.link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  }
  await expectVirtualLinkError({
    _ = try await task.value
  }) { error in
    if case .transportClosed = error { return true }
    return false
  }
  #expect(await harness.headphone.isClosed)
  try await waitUntil("transportClosed event") {
    await harness.recorder.snapshot.contains(.transportClosed)
  }
  #expect(await harness.recorder.isFinished)

  do {
    try await harness.headphone.send(try BmapRequests.getFirmware().encoded())
    Issue.record("expected transport closed error")
  } catch let error as VirtualHeadphoneError {
    #expect(error == .closed)
  } catch {
    Issue.record("unexpected error: \(error)")
  }

  await expectVirtualLinkError({
    _ = try await harness.link.request(BmapRequests.getFirmware(), expecting: .status)
  }) { error in
    switch error {
    case .notConnected, .transportClosed:
      return true
    default:
      return false
    }
  }
  await harness.stop()
}

@Test func unsolicitedPushFaultIsForwardedToEventsAndNotConsumedAsResult() async throws {
  let harness = VirtualHarness.make()
  let pushed = BmapPacket(block: 31, function: 3, operator: .status, payload: [0xFF])
  await harness.headphone.injectFault(
    .unsolicitedPush([pushed]), for: BmapRequests.currentModeAddress, op: .start)

  let start = try BmapRequests.startMode(index: 2)
  let result = try await harness.link.request(start, expecting: .result)
  #expect(result.operator == .result)
  #expect(result.payload == [2])

  try await waitUntil("unsolicited push event") {
    await harness.recorder.snapshot.contains(.unsolicited(pushed))
  }
  await harness.stop()
}

@Test func duplicateResponseFaultEmitsTwiceAndLeavesExtraAsUnsolicited() async throws {
  let harness = VirtualHarness.make()
  await harness.headphone.injectFault(
    .duplicateResponse, for: BmapRequests.batteryAddress, op: .get)

  let response = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(response.payload == [80, 0x00, 0x78, 0x00])

  let emitted = await harness.headphone.emittedEvents()
  #expect(emitted.count == 2)
  #expect(emitted[0].bytes == emitted[1].bytes)

  try await waitUntil("duplicate forwarded as unsolicited") {
    await harness.recorder.snapshot.contains { event in
      if case .unsolicited = event { return true }
      return false
    }
  }
  await harness.stop()
}

@Test func malformedPayloadFaultReturnsUndecodablePayload() async throws {
  let harness = VirtualHarness.make()
  await harness.headphone.injectFault(
    .malformedPayload([0x50]), for: BmapRequests.batteryAddress, op: .get)
  let response = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(response.payload == [0x50])

  var decodeFailed = false
  do {
    _ = try BatteryRecord.decode(response.payload)
  } catch {
    decodeFailed = true
  }
  #expect(decodeFailed)
  await harness.stop()
}

@Test func malformedBytesFaultReportsMalformedStreamAndParserRecovers() async throws {
  let harness = VirtualHarness.make(maximumPayloadLength: 4)
  let clock = harness.clock
  let malformedHeader: [UInt8] = [0x02, 0x02, 0x03, 0x09]  // declares 9 > max 4
  await harness.headphone.injectFault(
    .malformedBytes(malformedHeader), for: BmapRequests.batteryAddress, op: .get)

  let task = Task {
    try await harness.link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("malformed bytes timeout sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(1)))
  }
  clock.advance(by: .seconds(1))
  await expectVirtualLinkError({
    _ = try await task.value
  }) { error in
    if case .timeout = error { return true }
    return false
  }

  try await waitUntil("malformed stream event") {
    await harness.recorder.snapshot.contains { event in
      if case .malformedStream(.malformedLength(let declared, let maximum)) = event {
        return declared == 9 && maximum == 4
      }
      return false
    }
  }

  let response = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(response.payload == [80, 0x00, 0x78, 0x00])
  await harness.stop()
}

@Test func scriptedMalformedRawRunThenValidPacketRecovers() async throws {
  let harness = VirtualHarness.make(maximumPayloadLength: 4)
  let malformedHeader: [UInt8] = [0x02, 0x02, 0x03, 0x09]
  let reply = BmapPacket(block: 2, function: 2, operator: .status, payload: [60, 0, 0, 0])
  await harness.headphone.enqueueScript(
    [.rawBytes(malformedHeader), .packet(reply)],
    for: BmapRequests.batteryAddress,
    op: .get
  )

  let response = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(response.payload == [60, 0, 0, 0])
  try await waitUntil("malformed stream event") {
    await harness.recorder.snapshot.contains { event in
      if case .malformedStream(.malformedLength(let declared, let maximum)) = event {
        return declared == 9 && maximum == 4
      }
      return false
    }
  }
  await harness.stop()
}

// MARK: - Ignored write, persistent/global faults

@Test func ignoreWriteFaultAndPersistentIgnoredAddressEchoOldValues() async throws {
  let harness = VirtualHarness.make()
  await harness.headphone.injectFault(
    .ignoreWrite, for: BmapRequests.eqAddress, op: .setGet)

  let request = try BmapRequests.setGetEQ(value: 6, band: .bass)
  await expectVirtualLinkError({
    _ = try await harness.link.request(request, expecting: .setGet(echo: request.payload))
  }) { error in
    if case .unconfirmed(_, let expected, let actual) = error {
      return expected == [6, 0] && actual == [0, 0]
    }
    return false
  }

  await harness.headphone.setPersistentFault(
    .ignoreWrite, for: BmapRequests.spatialGen1Address, op: .setGet)
  let spatial = try BmapRequests.setGetSpatialGen1(.motion)
  for _ in 0..<2 {
    await expectVirtualLinkError({
      _ = try await harness.link.request(spatial, expecting: .setGet(echo: spatial.payload))
    }) { error in
      if case .unconfirmed(_, let expected, let actual) = error {
        return expected == [2] && actual == [0]
      }
      return false
    }
  }

  await harness.headphone.clearFaults()
  _ = try await harness.link.request(spatial, expecting: .setGet(echo: spatial.payload))
  #expect(await harness.headphone.currentState().immersive.gen1Spatial == .motion)
  await harness.stop()
}

@Test func globalAndPerAddressFaultsAndPersistentFaultsRespectPriority() async throws {
  let harness = VirtualHarness.make()
  let clock = harness.clock

  await harness.headphone.setGlobalPersistentFault(.silence)
  await harness.headphone.injectFault(
    .error(.busy, extraBytes: []), for: BmapRequests.firmwareAddress, op: .get)
  await expectProtocolErrorCode(.busy) {
    _ = try await harness.link.request(BmapRequests.getFirmware(), expecting: .status)
  }

  let silentTask = Task {
    try await harness.link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("global silence timeout sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(1)))
  }
  clock.advance(by: .seconds(1))
  await expectVirtualLinkError({
    _ = try await silentTask.value
  }) { error in
    if case .timeout = error { return true }
    return false
  }

  await harness.headphone.setGlobalPersistentFault(nil)
  await harness.headphone.setPersistentFault(
    .error(.invalidState, extraBytes: []), for: BmapRequests.batteryAddress)
  for _ in 0..<2 {
    await expectProtocolErrorCode(.invalidState) {
      _ = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
    }
  }
  await harness.headphone.clearFaults()
  let response = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(response.payload == [80, 0x00, 0x78, 0x00])
  await harness.stop()
}

// MARK: - Script API and scheduled pushes

@Test func scriptedCustomResponsesAndRawRunsAreConsumedInOrder() async throws {
  let harness = VirtualHarness.make()
  let clock = harness.clock

  let processing = BmapPacket(block: 31, function: 3, operator: .processing, payload: [])
  let result = BmapPacket(block: 31, function: 3, operator: .result, payload: [1])
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress,
    op: .start,
    packets: [processing, result],
    delay: .seconds(1)
  )

  let start = try BmapRequests.startMode(index: 1)
  let task = Task {
    try await harness.link.request(start, expecting: .result)
  }
  try await waitUntil("script delay sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(1)))
  }
  clock.advance(by: .seconds(1))
  let response = try await task.value
  #expect(response.operator == .result)
  #expect(response.payload == [1])
  // A custom script replaces default responders: state is not mutated.
  #expect(await harness.headphone.currentState().currentMode == 0)

  let customPacket = BmapPacket(
    block: 0, function: 5, operator: .status, payload: Array("9.9.9-custom".utf8))
  await harness.headphone.enqueueCustomRawResponse(
    for: BmapRequests.firmwareAddress,
    op: .get,
    byteRuns: [try customPacket.encoded()]
  )
  let firmwareResponse = try await harness.link.request(BmapRequests.getFirmware(), expecting: .status)
  #expect(try FirmwareVersion(payload: firmwareResponse.payload).string == "9.9.9-custom")

  // Scripts queue FIFO per key; clearScripts drops remaining queued entries.
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.batteryAddress,
    op: .get,
    packet: BmapPacket(block: 2, function: 2, operator: .status, payload: [11, 0, 1, 0])
  )
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.batteryAddress,
    op: .get,
    packet: BmapPacket(block: 2, function: 2, operator: .status, payload: [22, 0, 2, 0])
  )
  let first = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(first.payload == [11, 0, 1, 0])
  await harness.headphone.clearScripts()
  let fallback = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(fallback.payload == [80, 0x00, 0x78, 0x00])

  await harness.stop()
}

@Test func scheduledUnsolicitedPushUsesVirtualClockAndResetCancelsIt() async throws {
  let harness = VirtualHarness.make()
  let clock = harness.clock
  let pushed = BmapPacket(block: 31, function: 3, operator: .status, payload: [0xFF])
  await harness.headphone.scheduleUnsolicitedPush(pushed, after: .seconds(3))
  try await waitUntil("scheduled push sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(3)))
  }
  #expect(await harness.headphone.emittedEvents().isEmpty)

  clock.advance(by: .seconds(2))
  #expect(await harness.headphone.emittedEvents().isEmpty)

  clock.advance(by: .seconds(1))
  try await waitUntil("scheduled push emitted") {
    await harness.headphone.emittedEvents().count == 1
  }
  #expect(
    await harness.headphone.emittedEvents().first?.timestampNanos
      == VirtualClock.nanoseconds(.seconds(3)))
  try await waitUntil("scheduled push event") {
    await harness.recorder.snapshot.contains(.unsolicited(pushed))
  }

  // reset cancels a second scheduled push and clears the log.
  await harness.headphone.scheduleUnsolicitedPush(pushed, after: .seconds(2))
  try await waitUntil("second push sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(5)))
  }
  await harness.headphone.reset()
  clock.advance(by: .seconds(2))
  await Task.yield()
  #expect(await harness.headphone.emittedEvents().isEmpty)

  await harness.headphone.pushModeChange(1)
  try await waitUntil("mode change push emitted") {
    await harness.headphone.emittedPackets().contains { $0.first?.payload == [1] }
  }
  #expect(await harness.headphone.currentState().currentMode == 1)

  await harness.stop()
}
