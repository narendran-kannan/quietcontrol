import BmapCore
@testable import BmapLink
import Foundation
import Testing

private func responsePacket(
  _ address: BmapAddress,
  _ operatorValue: BmapOperator,
  _ payload: [UInt8] = []
) -> BmapPacket {
  BmapPacket(
    block: address.block,
    function: address.function,
    operator: operatorValue,
    payload: payload
  )
}

// MARK: - GET → STATUS

@Test func getStatusReturnsMatchedResponseAndSendsExactRequestBytes() async throws {
  let harness = await TestHarness.make()
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(
      request, expecting: .status, timeout: .seconds(1), tag: "battery")
  }
  try await waitUntil("request sent") {
    await harness.transport.sentCount == 1
  }
  let sent = await harness.transport.sent
  #expect(sent == [try request.encoded()])
  #expect(sent[0] == [0x02, 0x02, 0x01, 0x00])

  let reply = responsePacket(
    BmapAddress(block: 2, function: 2), .status, [60, 0xFF, 0xFF, 0])
  try await harness.transport.emit(reply)

  let response = try await task.value
  #expect(response == BmapResponse(packet: reply))
  #expect(response.address == BmapRequests.batteryAddress)
  #expect(response.operator == .status)
  #expect(response.payload == [60, 0xFF, 0xFF, 0])
  #expect(await harness.recorder.snapshot().isEmpty)
}

// MARK: - Error mapping

@Test func errorResponsesMapToTypedProtocolErrorsLosslessly() async throws {
  let harness = await TestHarness.make()
  let address = BmapRequests.firmwareAddress

  let cases: [(UInt8, BmapProtocolErrorKind)] = [
    (1, .length),
    (2, .checksum),
    (3, .blockNotSupported),
    (4, .functionNotSupported),
    (5, .operationNotSupportedOrAuthRequired),
    (6, .invalidData),
    (7, .dataUnavailable),
    (8, .runtime),
    (9, .timeout),
    (10, .invalidState),
    (11, .deviceNotFound),
    (12, .busy),
    (255, .blockSpecific),
    (200, .unknown(200)),
  ]

  var expectedSent = 0
  for (code, kind) in cases {
    expectedSent += 1
    let targetSent = expectedSent
    let task = Task {
      try await harness.link.request(
        BmapRequests.getFirmware(), expecting: .status, timeout: .seconds(1))
    }
    try await waitUntil("send \(targetSent)") {
      await harness.transport.sentCount == targetSent
    }
    let errorPacket = responsePacket(
      address, .error, [code, 0xAA, 0xBB])
    try await harness.transport.emit(errorPacket)
    do {
      _ = try await task.value
      Issue.record("expected protocolError for code \(code)")
    } catch let error as BmapLinkError {
      let expectedDetail = BmapResponseError(
        code: BmapErrorCode(rawValue: code), extraBytes: [0xAA, 0xBB])
      #expect(error == .protocolError(expectedDetail))
      #expect(error.protocolErrorDetail == expectedDetail)
      #expect(error.protocolErrorKind == kind)
    }
  }
}

@Test func emptyErrorPayloadIsMalformedResponse() async throws {
  let harness = await TestHarness.make()
  let request = BmapRequests.getFirmware()
  let task = Task {
    try await harness.link.request(request, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("request sent") {
    await harness.transport.sentCount == 1
  }
  try await harness.transport.emit(
    responsePacket(request.address, .error, []))
  do {
    _ = try await task.value
    Issue.record("expected malformedResponse")
  } catch let error as BmapLinkError {
    guard case .malformedResponse(let detail) = error else {
      Issue.record("unexpected error \(error)")
      return
    }
    #expect(detail.contains("empty payload"))
  }
}

// MARK: - SETGET echo

@Test func setGetEchoMatchReturnsStatusAndMismatchIsUnconfirmed() async throws {
  let harness = await TestHarness.make()
  let matchRequest = try BmapRequests.setGetEQ(value: 3, band: .bass)
  let matchTask = Task {
    try await harness.link.request(
      matchRequest,
      expecting: .setGet(echo: matchRequest.payload),
      timeout: .seconds(1)
    )
  }
  try await waitUntil("match request sent") {
    await harness.transport.sentCount == 1
  }
  let matchReply = responsePacket(
    matchRequest.address, .status, matchRequest.payload)
  try await harness.transport.emit(matchReply)
  let matchResponse = try await matchTask.value
  #expect(matchResponse == BmapResponse(packet: matchReply))

  let mismatchRequest = try BmapRequests.setGetEQ(value: 5, band: .mid)
  let mismatchTask = Task {
    try await harness.link.request(
      mismatchRequest,
      expecting: .setGet(echo: mismatchRequest.payload),
      timeout: .seconds(1)
    )
  }
  try await waitUntil("mismatch request sent") {
    await harness.transport.sentCount == 2
  }
  // Firmware acknowledged but returned a different stored value.
  let mismatchReply = responsePacket(
    mismatchRequest.address, .status, [4, 1])
  try await harness.transport.emit(mismatchReply)
  do {
    _ = try await mismatchTask.value
    Issue.record("expected unconfirmed error")
  } catch let error as BmapLinkError {
    #expect(
      error
        == .unconfirmed(
          address: mismatchRequest.address,
          expectedPayload: [5, 1],
          actualPayload: [4, 1]
        ))
  }
}

@Test func setGetStatusReturnsUpdatedProfileReplyForCallerValidation() async throws {
  let harness = await TestHarness.make()
  let request = try BmapRequests.setGetEQ(value: 4, band: .bass)
  let task = Task {
    try await harness.link.request(
      request, expecting: .setGetStatus, timeout: .seconds(1))
  }
  try await waitUntil("setget request sent") {
    await harness.transport.sentCount == 1
  }
  let updatedProfile: [UInt8] = [
    0xF6, 0x0A, 0x04, 0x00,
    0xF6, 0x0A, 0x00, 0x01,
    0xF6, 0x0A, 0x00, 0x02,
  ]
  let reply = responsePacket(request.address, .status, updatedProfile)
  try await harness.transport.emit(reply)
  let response = try await task.value
  #expect(response == BmapResponse(packet: reply))
  #expect(response.payload == updatedProfile)

  // A matching-address ERROR still fails the request (no silent success).
  let errorTask = Task {
    try await harness.link.request(
      request, expecting: .setGetStatus, timeout: .seconds(1))
  }
  try await waitUntil("second setget request sent") {
    await harness.transport.sentCount == 2
  }
  try await harness.transport.emit(
    responsePacket(request.address, .error, [BmapErrorCode.funcNotSupported.rawValue]))
  do {
    _ = try await errorTask.value
    Issue.record("expected protocolError")
  } catch let error as BmapLinkError {
    guard case .protocolError(let detail) = error else {
      Issue.record("unexpected error \(error)")
      return
    }
    #expect(detail.code == .funcNotSupported)
  }
}

// MARK: - START expectations

@Test func resultAcceptsOptionalProcessingThenReturnsResult() async throws {
  let harness = await TestHarness.make()
  let address = BmapRequests.currentModeAddress

  let processingThenResult = Task {
    try await harness.link.request(
      try BmapRequests.startMode(index: 2),
      expecting: .result,
      timeout: .seconds(1)
    )
  }
  try await waitUntil("first start sent") {
    await harness.transport.sentCount == 1
  }
  try await harness.transport.emit(responsePacket(address, .processing, [2, 0]))
  try await harness.transport.emit(responsePacket(address, .result, [2]))
  let resultResponse = try await processingThenResult.value
  #expect(resultResponse.operator == .result)
  #expect(resultResponse.payload == [2])

  let resultOnly = Task {
    try await harness.link.request(
      try BmapRequests.startMode(index: 0),
      expecting: .result,
      timeout: .seconds(1)
    )
  }
  try await waitUntil("second start sent") {
    await harness.transport.sentCount == 2
  }
  try await harness.transport.emit(responsePacket(address, .result, [0]))
  let resultOnlyResponse = try await resultOnly.value
  #expect(resultOnlyResponse.operator == .result)
  #expect(resultOnlyResponse.payload == [0])
}

@Test func resultTimesOutIfOnlyProcessingArrives() async throws {
  let harness = await TestHarness.make()
  let address = BmapRequests.currentModeAddress
  let task = Task {
    try await harness.link.request(
      try BmapRequests.startMode(index: 1),
      expecting: .result,
      timeout: .milliseconds(100)
    )
  }
  try await waitUntil("start sent and timer armed") {
    await harness.transport.sentCount == 1 && harness.clock.sleeperCount >= 1
  }
  try await harness.transport.emit(responsePacket(address, .processing, [1, 0]))
  await Task.yield()
  harness.clock.advance(by: .milliseconds(100))
  do {
    _ = try await task.value
    Issue.record("expected timeout")
  } catch let error as BmapLinkError {
    #expect(
      error
        == .timeout(
          address: address,
          expectation: .result,
          duration: .milliseconds(100)
        ))
  }
}

@Test func processingOrResultReturnsOnProcessingOnlyOrResult() async throws {
  let harness = await TestHarness.make()
  let connectAddress = BmapRequests.hostConnectAddress

  let processingOnly = Task {
    try await harness.link.request(
      BmapRequests.startHostConnect(address: try DeviceAddress(parsing: "AA:BB:CC:DD:EE:FF")),
      expecting: .processingOrResult,
      timeout: .seconds(1)
    )
  }
  try await waitUntil("connect sent") {
    await harness.transport.sentCount == 1
  }
  try await harness.transport.emit(
    responsePacket(connectAddress, .processing, [0]))
  let processingResponse = try await processingOnly.value
  #expect(processingResponse.operator == .processing)
  #expect(processingResponse.payload == [0])

  let resultDirect = Task {
    try await harness.link.request(
      BmapRequests.setPairing(true),
      expecting: .processingOrResult,
      timeout: .seconds(1)
    )
  }
  try await waitUntil("pairing sent") {
    await harness.transport.sentCount == 2
  }
  try await harness.transport.emit(
    responsePacket(BmapRequests.pairingAddress, .result, [1, 1]))
  let resultResponse = try await resultDirect.value
  #expect(resultResponse.operator == .result)
  #expect(resultResponse.payload == [1, 1])
}

// MARK: - STATUS stream

@Test func statusStreamCollectsMultipleRecordsWithQuietWindowReset() async throws {
  let harness = await TestHarness.make()
  let packet = BmapRequests.getHosts()
  let task = Task {
    try await harness.link.collect(
      packet,
      expecting: .statusStream(quietWindow: .milliseconds(200), stopAfter: nil),
      timeout: .seconds(2)
    )
  }
  try await waitUntil("stream request sent and timer armed") {
    await harness.transport.sentCount == 1 && harness.clock.sleeperCount >= 1
  }
  try await harness.transport.emit(
    responsePacket(packet.address, .status, [0, 0x01]))
  let firstQuietDeadline = FakeClock.nanoseconds(.milliseconds(200))
  try await waitUntil("first record quiet timer armed") {
    harness.clock.sleeperDeadlines.contains(firstQuietDeadline)
  }

  // Advance partway through the quiet window, then deliver a second record;
  // the quiet window must restart from the second record.
  harness.clock.advance(by: .milliseconds(100))
  try await harness.transport.emit(
    responsePacket(packet.address, .status, [0, 0x02]))
  let secondQuietDeadline = FakeClock.nanoseconds(.milliseconds(300))
  try await waitUntil("second record quiet timer rearmed") {
    harness.clock.sleeperDeadlines.contains(secondQuietDeadline)
      && !harness.clock.sleeperDeadlines.contains(firstQuietDeadline)
  }
  harness.clock.advance(by: .milliseconds(199))
  #expect(harness.clock.sleeperDeadlines.contains(secondQuietDeadline))
  harness.clock.advance(by: .milliseconds(1))

  let responses = try await task.value
  #expect(responses.count == 2)
  #expect(responses.map(\.payload) == [[0, 0x01], [0, 0x02]])
  #expect(responses.allSatisfy { $0.address == packet.address && $0.operator == .status })
}

@Test func statusStreamToleratesInterimProcessingBeforeRecords() async throws {
  let harness = await TestHarness.make()
  let packet = BmapRequests.getHosts()
  let task = Task {
    try await harness.link.collect(
      packet,
      expecting: .statusStream(quietWindow: .seconds(5), stopAfter: 2),
      timeout: .seconds(10)
    )
  }
  try await waitUntil("stream request sent") {
    await harness.transport.sentCount == 1
  }
  // Real START enumerations may answer PROCESSING before the STATUS records.
  try await harness.transport.emit(responsePacket(packet.address, .processing, []))
  try await harness.transport.emit(responsePacket(packet.address, .status, [1]))
  try await harness.transport.emit(responsePacket(packet.address, .status, [2]))
  let responses = try await task.value
  #expect(responses.map(\.payload) == [[1], [2]])
  #expect(responses.allSatisfy { $0.operator == .status })
}

@Test func statusStreamStopsAfterRequestedCountWithoutQuietWait() async throws {
  let harness = await TestHarness.make()
  let packet = BmapRequests.getHosts()
  let task = Task {
    try await harness.link.collect(
      packet,
      expecting: .statusStream(quietWindow: .seconds(5), stopAfter: 2),
      timeout: .seconds(10)
    )
  }
  try await waitUntil("stream request sent") {
    await harness.transport.sentCount == 1
  }
  try await harness.transport.emit(responsePacket(packet.address, .status, [1]))
  try await harness.transport.emit(responsePacket(packet.address, .status, [2]))
  let responses = try await task.value
  #expect(responses.map(\.payload) == [[1], [2]])
}

@Test func statusStreamWithNoRecordsTimesOut() async throws {
  let harness = await TestHarness.make()
  let packet = BmapRequests.getHosts()
  let task = Task {
    try await harness.link.collect(
      packet,
      expecting: .statusStream(quietWindow: .milliseconds(100), stopAfter: nil),
      timeout: .milliseconds(300)
    )
  }
  try await waitUntil("stream request sent and timer armed") {
    await harness.transport.sentCount == 1 && harness.clock.sleeperCount >= 1
  }
  harness.clock.advance(by: .milliseconds(300))
  do {
    _ = try await task.value
    Issue.record("expected timeout before any record")
  } catch let error as BmapLinkError {
    #expect(error == .timeout(
      address: packet.address,
      expectation: .statusStream(quietWindow: .milliseconds(100), stopAfter: nil),
      duration: .milliseconds(300)
    ))
  }
}

// MARK: - Unsolicited and unrelated packets

@Test func unsolicitedSameFunctionStatusIsForwardedNotConsumedByResult() async throws {
  let harness = await TestHarness.make()
  let startAddress = BmapRequests.currentModeAddress
  let task = Task {
    try await harness.link.request(
      try BmapRequests.startMode(index: 2),
      expecting: .result,
      timeout: .seconds(1),
      tag: "mode"
    )
  }
  try await waitUntil("start sent") {
    await harness.transport.sentCount == 1
  }
  let unsolicitedModeStatus = responsePacket(startAddress, .status, [1])
  let unrelatedBattery = responsePacket(
    BmapRequests.batteryAddress, .status, [42])
  let processing = responsePacket(startAddress, .processing, [2, 0])
  let result = responsePacket(startAddress, .result, [2])
  try await harness.transport.emit(unsolicitedModeStatus)
  try await harness.transport.emit(unrelatedBattery)
  try await harness.transport.emit(processing)
  try await harness.transport.emit(result)

  let response = try await task.value
  #expect(response == BmapResponse(packet: result))
  try await eventuallyEvents(harness.recorder, count: 2)
  let events = await harness.recorder.snapshot()
  #expect(events == [
    .unsolicited(unsolicitedModeStatus),
    .unsolicited(unrelatedBattery),
  ])
}

@Test func payloadMatchesDistinguishesUnsolicitedSameAddressStatus() async throws {
  let harness = await TestHarness.make()
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(
      request,
      expecting: .status,
      timeout: .seconds(1),
      payloadMatches: { $0.payload.first == 60 }
    )
  }
  try await waitUntil("get sent") {
    await harness.transport.sentCount == 1
  }
  let lowBatteryPush = responsePacket(request.address, .status, [20, 0, 0, 0])
  let actualReply = responsePacket(request.address, .status, [60, 0, 0, 0])
  try await harness.transport.emit(lowBatteryPush)
  try await eventuallyEvents(harness.recorder, count: 1)
  #expect(await harness.recorder.snapshot() == [.unsolicited(lowBatteryPush)])
  try await harness.transport.emit(actualReply)
  let response = try await task.value
  #expect(response == BmapResponse(packet: actualReply))
}

// MARK: - Timeouts and late responses

@Test func timeoutReturnsTypedErrorAndLateResponseDoesNotSatisfyNextRequest() async throws {
  let harness = await TestHarness.make()
  let first = BmapRequests.getBattery()
  let firstTask = Task {
    try await harness.link.request(
      first, expecting: .status, timeout: .milliseconds(100))
  }
  try await waitUntil("first request sent and deadline armed") {
    await harness.transport.sentCount == 1 && harness.clock.sleeperCount >= 1
  }
  harness.clock.advance(by: .milliseconds(100))
  do {
    _ = try await firstTask.value
    Issue.record("expected timeout")
  } catch let error as BmapLinkError {
    #expect(
      error == .timeout(
        address: first.address,
        expectation: .status,
        duration: .milliseconds(100)
      ))
  }

  let second = BmapRequests.getCurrentMode()
  let secondTask = Task {
    try await harness.link.request(
      second, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("second request sent") {
    await harness.transport.sentCount == 2
  }

  // Late response from the timed-out request arrives while the next request is
  // active: it must be routed to events and must not satisfy the second one.
  let lateFirst = responsePacket(first.address, .status, [55, 0, 0, 0])
  try await harness.transport.emit(lateFirst)
  try await eventuallyEvents(harness.recorder, count: 1)
  #expect(await harness.recorder.snapshot() == [.unsolicited(lateFirst)])

  let secondReply = responsePacket(second.address, .status, [1])
  try await harness.transport.emit(secondReply)
  let secondResponse = try await secondTask.value
  #expect(secondResponse == BmapResponse(packet: secondReply))
  #expect(secondResponse.address == second.address)
}

// MARK: - Cancellation and queueing

@Test func cancellationOfActiveRequestDoesNotConsumeNextResponse() async throws {
  let harness = await TestHarness.make()
  let first = BmapRequests.getBattery()
  let firstTask = Task {
    try await harness.link.request(first, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("first request sent") {
    await harness.transport.sentCount == 1
  }
  firstTask.cancel()
  do {
    _ = try await firstTask.value
    Issue.record("expected cancellation")
  } catch let error as BmapLinkError {
    #expect(error == .cancelled)
  }

  let second = BmapRequests.getCurrentMode()
  let secondTask = Task {
    try await harness.link.request(second, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("second request sent") {
    await harness.transport.sentCount == 2
  }
  let reply = responsePacket(second.address, .status, [2])
  try await harness.transport.emit(reply)
  let response = try await secondTask.value
  #expect(response == BmapResponse(packet: reply))
}

@Test func cancellationOfQueuedRequestRemovesItWithoutSending() async throws {
  let harness = await TestHarness.make()
  let first = BmapRequests.getBattery()
  let firstTask = Task {
    try await harness.link.request(first, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("first request sent") {
    await harness.transport.sentCount == 1
  }

  let second = BmapRequests.getCurrentMode()
  let secondTask = Task {
    try await harness.link.request(second, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("second request queued") {
    await harness.link.pendingRequestCount == 1
  }
  secondTask.cancel()
  do {
    _ = try await secondTask.value
    Issue.record("expected cancellation")
  } catch let error as BmapLinkError {
    #expect(error == .cancelled)
  }
  #expect(await harness.link.pendingRequestCount == 0)

  let firstReply = responsePacket(first.address, .status, [70, 0, 0, 0])
  try await harness.transport.emit(firstReply)
  let firstResponse = try await firstTask.value
  #expect(firstResponse == BmapResponse(packet: firstReply))
  #expect(await harness.transport.sentCount == 1)
}

@Test func queuedRequestsSerializeInOrderAndEachGetsItsOwnResponse() async throws {
  let harness = await TestHarness.make()
  let first = BmapRequests.getBattery()
  let second = BmapRequests.getCurrentMode()

  let firstTask = Task {
    try await harness.link.request(first, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("first request sent") {
    await harness.transport.sentCount == 1
  }
  let secondTask = Task {
    try await harness.link.request(second, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("second request queued") {
    await harness.link.pendingRequestCount == 1
  }
  // Only one write may be in flight at a time.
  #expect(await harness.transport.sentCount == 1)

  let firstReply = responsePacket(first.address, .status, [65, 0, 0, 0])
  try await harness.transport.emit(firstReply)
  let firstResponse = try await firstTask.value
  #expect(firstResponse == BmapResponse(packet: firstReply))

  try await waitUntil("second request sent after first completed") {
    await harness.transport.sentCount == 2
  }
  let sent = await harness.transport.sent
  #expect(sent[0] == (try first.encoded()))
  #expect(sent[1] == (try second.encoded()))

  let secondReply = responsePacket(second.address, .status, [2])
  try await harness.transport.emit(secondReply)
  let secondResponse = try await secondTask.value
  #expect(secondResponse == BmapResponse(packet: secondReply))
}

// MARK: - Disconnect, close, malformed, concatenated

@Test func streamFinishMidRequestFailsActiveAndQueuedPromptly() async throws {
  let harness = await TestHarness.make()
  let first = BmapRequests.getBattery()
  let second = BmapRequests.getCurrentMode()
  let firstTask = Task {
    try await harness.link.request(first, expecting: .status, timeout: .seconds(10))
  }
  try await waitUntil("first request sent") {
    await harness.transport.sentCount == 1
  }
  let secondTask = Task {
    try await harness.link.request(second, expecting: .status, timeout: .seconds(10))
  }
  try await waitUntil("second request queued") {
    await harness.link.pendingRequestCount == 1
  }

  await harness.transport.finish()

  do {
    _ = try await firstTask.value
    Issue.record("expected transportClosed for active request")
  } catch let error as BmapLinkError {
    #expect(error == .transportClosed)
  }
  do {
    _ = try await secondTask.value
    Issue.record("expected transportClosed for queued request")
  } catch let error as BmapLinkError {
    #expect(error == .transportClosed)
  }

  try await eventuallyEvents(harness.recorder, count: 1)
  #expect(await harness.recorder.snapshot() == [.transportClosed])
  try await waitUntil("events stream finished") {
    await harness.recorder.isFinished
  }
  await expectLinkError {
    _ = try await harness.link.request(first, expecting: .status)
  } matches: { error in
    error == .transportClosed
  }
}

@Test func explicitCloseFailsPendingAndEmitsClosedEvent() async throws {
  let harness = await TestHarness.make()
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(request, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("request sent") {
    await harness.transport.sentCount == 1
  }
  await harness.link.close()
  do {
    _ = try await task.value
    Issue.record("expected notConnected after close")
  } catch let error as BmapLinkError {
    #expect(error == .notConnected)
  }
  try await eventuallyEvents(harness.recorder, count: 1)
  #expect(await harness.recorder.snapshot() == [.closed])
  try await waitUntil("events stream finished") {
    await harness.recorder.isFinished
  }
  #expect(await harness.transport.closeCalls == 1)
  await expectLinkError {
    _ = try await harness.link.request(request, expecting: .status)
  } matches: { error in
    error == .notConnected
  }
  // close is idempotent
  await harness.link.close()
  #expect(await harness.transport.closeCalls == 2)
}

@Test func malformedStreamBytesAreReportedAndParserRecoversForValidReply() async throws {
  let harness = await TestHarness.make(maximumPayloadLength: 4)
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(request, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("request sent") {
    await harness.transport.sentCount == 1
  }
  let malformedHeader: [UInt8] = [0x02, 0x02, 0x03, 0x09]  // declares 9 > max 4
  let reply = responsePacket(request.address, .status, [60, 0, 0, 0])
  let replyBytes = try reply.encoded()
  await harness.transport.emit(malformedHeader + replyBytes)

  try await eventuallyEvents(harness.recorder, count: 1)
  let expectedError = PacketStreamParserError.malformedLength(declared: 9, maximum: 4)
  #expect(await harness.recorder.snapshot() == [.malformedStream(expectedError)])
  let response = try await task.value
  #expect(response == BmapResponse(packet: reply))
}

@Test func concatenatedNotificationPacketsRouteUnsolicitedAndReplySeparately() async throws {
  let harness = await TestHarness.make()
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(request, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("request sent") {
    await harness.transport.sentCount == 1
  }
  let unsolicited = responsePacket(
    BmapRequests.currentModeAddress, .status, [1])
  let reply = responsePacket(request.address, .status, [60, 0, 0, 0])
  await harness.transport.emit(
    try unsolicited.encoded() + reply.encoded())

  let response = try await task.value
  #expect(response == BmapResponse(packet: reply))
  try await eventuallyEvents(harness.recorder, count: 1)
  #expect(await harness.recorder.snapshot() == [.unsolicited(unsolicited)])
}

// MARK: - drainBefore and send race

@Test func drainBeforeRoutesStalePacketsToEventsWithoutLosingReply() async throws {
  let harness = await TestHarness.make(drainWindow: .milliseconds(100))
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(
      request,
      expecting: .status,
      timeout: .seconds(1),
      drainBefore: true,
      tag: "drained"
    )
  }
  try await waitUntil("drain timer armed") {
    harness.clock.sleeperCount >= 2
  }
  #expect(await harness.transport.sentCount == 0)

  let stale = responsePacket(request.address, .status, [10, 0, 0, 0])
  try await harness.transport.emit(stale)
  try await eventuallyEvents(harness.recorder, count: 1)
  #expect(await harness.recorder.snapshot() == [.unsolicited(stale)])
  #expect(await harness.transport.sentCount == 0)

  harness.clock.advance(by: .milliseconds(100))
  try await waitUntil("request sent after drain window") {
    await harness.transport.sentCount == 1
  }
  let reply = responsePacket(request.address, .status, [60, 0, 0, 0])
  try await harness.transport.emit(reply)
  let response = try await task.value
  #expect(response == BmapResponse(packet: reply))
}

@Test func replyArrivingDuringSendIsBufferedAndNotLost() async throws {
  let harness = await TestHarness.make()
  let request = BmapRequests.getBattery()
  let reply = responsePacket(request.address, .status, [60, 0, 0, 0])
  await harness.transport.enqueueAutoResponse(try reply.encoded())

  let response = try await harness.link.request(
    request, expecting: .status, timeout: .seconds(1))
  #expect(response == BmapResponse(packet: reply))
}

@Test func transportSendFailureIsTypedAndQueuedRequestContinues() async throws {
  struct FakeWriteError: Error, CustomStringConvertible {
    let description: String
  }
  let harness = await TestHarness.make()
  await harness.transport.enqueueSendError(FakeWriteError(description: "write rejected"))

  let first = BmapRequests.getBattery()
  await expectLinkError {
    _ = try await harness.link.request(first, expecting: .status, timeout: .seconds(1))
  } matches: { error in
    guard case .transportFailure(let detail) = error else { return false }
    return detail.contains("write rejected")
  }

  let second = BmapRequests.getCurrentMode()
  let task = Task {
    try await harness.link.request(second, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("second request sent") {
    await harness.transport.sentCount == 2
  }
  let reply = responsePacket(second.address, .status, [2])
  try await harness.transport.emit(reply)
  #expect(try await task.value == BmapResponse(packet: reply))
}

// MARK: - Traces

@Test func traceEventsCarryFieldsAndCallerCanRedactPayload() async throws {
  let collector = TraceRecorder()
  let harness = await TestHarness.make(trace: { event in
    collector.append(event, redacted: event.redactingPayload("<redacted>"))
  })
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(
      request,
      expecting: .status,
      timeout: .seconds(1),
      tag: "battery"
    )
  }
  try await waitUntil("request sent") {
    await harness.transport.sentCount == 1
  }
  harness.clock.advance(by: .milliseconds(5))
  let reply = responsePacket(request.address, .status, [60, 0, 0, 0])
  try await harness.transport.emit(reply)
  _ = try await task.value
  try await waitUntil("two trace events") {
    collector.count == 2
  }

  let entries = collector.snapshot
  let outgoing = entries[0].raw
  let incoming = entries[1].raw
  let requestBytes = try request.encoded()
  let replyBytes = try reply.encoded()

  #expect(outgoing.direction == .outgoing)
  #expect(outgoing.packetHex == hexString(requestBytes))
  #expect(outgoing.address == request.address)
  #expect(outgoing.operator == .get)
  #expect(outgoing.tag == "battery")
  #expect(abs(outgoing.elapsedMilliseconds) < 0.001)

  #expect(incoming.direction == .incoming)
  #expect(incoming.packetHex == hexString(replyBytes))
  #expect(incoming.address == reply.address)
  #expect(incoming.operator == .status)
  #expect(incoming.tag == "battery")
  #expect(abs(incoming.elapsedMilliseconds - 5.0) < 0.001)

  let redacted = entries[1].redacted
  #expect(redacted.address == incoming.address)
  #expect(redacted.tag == incoming.tag)
  #expect(redacted.payloadHex == "<redacted>")
  #expect(redacted.packetHex == "\(incoming.headerHex) <redacted>")
  #expect(incoming.packetHex.contains(incoming.payloadHex))
  #expect(!redacted.packetHex.contains(hexString(reply.payload)))
}

@Test func unexpectedMatchingOperatorFailsWithTypedError() async throws {
  let harness = await TestHarness.make()
  let request = BmapRequests.getBattery()
  let task = Task {
    try await harness.link.request(request, expecting: .status, timeout: .seconds(1))
  }
  try await waitUntil("request sent") {
    await harness.transport.sentCount == 1
  }
  let unexpected = responsePacket(request.address, .result, [1])
  try await harness.transport.emit(unexpected)
  do {
    _ = try await task.value
    Issue.record("expected unexpectedResponse")
  } catch let error as BmapLinkError {
    #expect(error == .unexpectedResponse(BmapResponse(packet: unexpected)))
  }
}

@Test func deinitFinishesEventsStream() async throws {
  let transport = FakeTransport()
  let clock = FakeClock()
  let stream: AsyncStream<BmapEvent>
  weak var weakLink: BmapLink?
  do {
    let link = BmapLink(transport: transport, clock: clock)
    weakLink = link
    stream = link.events
  }
  for _ in 0..<1000 where weakLink != nil {
    await Task.yield()
  }
  #expect(weakLink == nil)
  var iterator = stream.makeAsyncIterator()
  let event = await iterator.next()
  #expect(event == nil)
}

// MARK: - Validation and error kinds

@Test func invalidRequestsAreRejectedBeforeAnyTransportWrite() async throws {
  let harness = await TestHarness.make()

  let plainSet = BmapPacket(
    block: 2, function: 2, operator: .set, payload: [1])
  await expectLinkError {
    _ = try await harness.link.request(plainSet, expecting: .status)
  } matches: { error in
    guard case .invalidRequest = error else { return false }
    return true
  }

  let setGet = try BmapRequests.setGetEQ(value: 1, band: .bass)
  await expectLinkError {
    _ = try await harness.link.request(
      setGet, expecting: .setGet(echo: [99, 0]))
  } matches: { error in
    guard case .invalidRequest = error else { return false }
    return true
  }

  let get = BmapRequests.getBattery()
  await expectLinkError {
    _ = try await harness.link.request(get, expecting: .result)
  } matches: { error in
    guard case .invalidRequest = error else { return false }
    return true
  }
  await expectLinkError {
    _ = try await harness.link.request(
      get, expecting: .statusStream(quietWindow: .milliseconds(10), stopAfter: nil))
  } matches: { error in
    guard case .invalidRequest = error else { return false }
    return true
  }
  await expectLinkError {
    _ = try await harness.link.collect(
      get, expecting: .statusStream(quietWindow: .milliseconds(10), stopAfter: 0))
  } matches: { error in
    guard case .invalidRequest = error else { return false }
    return true
  }
  await expectLinkError {
    _ = try await harness.link.request(get, expecting: .status, timeout: .milliseconds(-1))
  } matches: { error in
    guard case .invalidRequest = error else { return false }
    return true
  }
  let start = try BmapRequests.startMode(index: 0)
  await expectLinkError {
    _ = try await harness.link.request(start, expecting: .status)
  } matches: { error in
    guard case .invalidRequest = error else { return false }
    return true
  }

  #expect(await harness.transport.sentCount == 0)
}

@Test func documentedErrorCodesMapToStableKinds() {
  #expect(BmapErrorCode.length.protocolErrorKind == .length)
  #expect(BmapErrorCode.checksum.protocolErrorKind == .checksum)
  #expect(BmapErrorCode.fblockNotSupported.protocolErrorKind == .blockNotSupported)
  #expect(BmapErrorCode.funcNotSupported.protocolErrorKind == .functionNotSupported)
  #expect(
    BmapErrorCode.opNotSupported.protocolErrorKind == .operationNotSupportedOrAuthRequired)
  #expect(BmapErrorCode.invalidData.protocolErrorKind == .invalidData)
  #expect(BmapErrorCode.dataUnavailable.protocolErrorKind == .dataUnavailable)
  #expect(BmapErrorCode.runtime.protocolErrorKind == .runtime)
  #expect(BmapErrorCode.timeout.protocolErrorKind == .timeout)
  #expect(BmapErrorCode.invalidState.protocolErrorKind == .invalidState)
  #expect(BmapErrorCode.deviceNotFound.protocolErrorKind == .deviceNotFound)
  #expect(BmapErrorCode.busy.protocolErrorKind == .busy)
  #expect(BmapErrorCode.fblockSpecific.protocolErrorKind == .blockSpecific)
  #expect(BmapErrorCode(rawValue: 99).protocolErrorKind == .unknown(99))
}
