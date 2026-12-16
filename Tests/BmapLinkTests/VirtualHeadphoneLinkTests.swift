import BmapCore
@testable import BmapLink
import Foundation
import Testing
import VirtualHeadphone

// MARK: - Timeout / silence

@Test func virtualHeadphoneSilenceTimesOutOnVirtualClock() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)
  let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)
  await headphone.injectFault(.silence, for: BmapRequests.batteryAddress, op: .get)

  let task = Task {
    try await link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(2))
  }
  try await waitUntil("timeout sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(2)))
  }
  clock.advance(by: .seconds(2))
  await expectLinkError {
    _ = try await task.value
  } matches: { error in
    if case .timeout(let address, _, let duration) = error {
      return address == BmapRequests.batteryAddress && duration == .seconds(2)
    }
    return false
  }
  await link.close()
}

// MARK: - Queueing and cancellation

@Test func virtualHeadphoneQueuedRequestsSerializeAndEachGetsOwnResponse() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)
  await headphone.injectFault(.delay(.seconds(1)), for: BmapRequests.batteryAddress, op: .get)
  let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)

  let first = Task {
    try await link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(5))
  }
  try await waitUntil("first request sent") {
    await headphone.sentPackets().count == 1
  }
  let second = Task {
    try await link.request(
      BmapRequests.getFirmware(), expecting: .status, timeout: .seconds(5))
  }
  try await waitUntil("second request queued") {
    await link.pendingRequestCount == 1
  }
  #expect(await headphone.sentPackets().count == 1)

  clock.advance(by: .seconds(1))
  let firstResponse = try await first.value
  let secondResponse = try await second.value
  #expect(firstResponse.payload == [80, 0x00, 0x78, 0x00])
  #expect(try FirmwareVersion(payload: secondResponse.payload).string == "1.6.7+virtual")
  #expect(await headphone.sentPackets().map(\.address) == [
    BmapRequests.batteryAddress, BmapRequests.firmwareAddress,
  ])
  await link.close()
}

@Test func virtualHeadphoneActiveAndQueuedCancellationReleaseSlotAndNeverSendQueued() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)
  let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)

  // Active request cancellation: queued request starts and succeeds.
  await headphone.injectFault(.delay(.seconds(2)), for: BmapRequests.batteryAddress, op: .get)
  let active = Task {
    try await link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(5))
  }
  try await waitUntil("active request sent") {
    await headphone.sentPackets().count == 1
  }
  let queued = Task {
    try await link.request(
      BmapRequests.getFirmware(), expecting: .status, timeout: .seconds(5))
  }
  try await waitUntil("queued request pending") {
    await link.pendingRequestCount == 1
  }
  active.cancel()
  await expectLinkError {
    _ = try await active.value
  } matches: { error in
    error == .cancelled
  }
  let queuedResponse = try await queued.value
  #expect(try FirmwareVersion(payload: queuedResponse.payload).string == "1.6.7+virtual")
  #expect(await headphone.sentPackets().map(\.address) == [
    BmapRequests.batteryAddress, BmapRequests.firmwareAddress,
  ])

  // Queued request cancellation: it is never sent.
  await headphone.injectFault(.delay(.seconds(2)), for: BmapRequests.chargingAddress, op: .get)
  let blocker = Task {
    try await link.request(
      BmapRequests.getCharging(), expecting: .status, timeout: .seconds(5))
  }
  try await waitUntil("blocker sent") {
    await headphone.sentPackets().count == 3
  }
  let droppedQueued = Task {
    try await link.request(
      BmapRequests.getProductID(), expecting: .status, timeout: .seconds(5))
  }
  try await waitUntil("dropped request queued") {
    await link.pendingRequestCount == 1
  }
  droppedQueued.cancel()
  await expectLinkError {
    _ = try await droppedQueued.value
  } matches: { error in
    error == .cancelled
  }
  #expect(await headphone.sentPackets().count == 3)

  clock.advance(by: .seconds(2))
  let blockerResponse = try await blocker.value
  #expect(blockerResponse.payload == [0])
  #expect(await headphone.sentPackets().map(\.address) == [
    BmapRequests.batteryAddress,
    BmapRequests.firmwareAddress,
    BmapRequests.chargingAddress,
  ])
  await link.close()
}

// MARK: - Drop, unsolicited push, malformed stream

@Test func virtualHeadphoneDropMidRequestFailsPendingAndEmitsTransportClosed() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)
  let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)
  let recorder = EventRecorder()
  let eventsTask = Task { await recorder.run(link.events) }
  await headphone.injectFault(.dropConnection, for: BmapRequests.batteryAddress, op: .get)

  let task = Task {
    try await link.request(
      BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  }
  await expectLinkError {
    _ = try await task.value
  } matches: { error in
    if case .transportClosed = error { return true }
    return false
  }
  await eventsTask.value
  #expect(await recorder.snapshot() == [.transportClosed])
  #expect(await headphone.isClosed)
  await link.close()
}

@Test func virtualHeadphoneUnsolicitedPushIsForwardedAndNotConsumedAsResult() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)
  let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)
  let recorder = EventRecorder()
  let eventsTask = Task { await recorder.run(link.events) }

  let pushed = BmapPacket(block: 31, function: 3, operator: .status, payload: [0xFF])
  await headphone.injectFault(
    .unsolicitedPush([pushed]), for: BmapRequests.currentModeAddress, op: .start)

  let result = try await link.request(
    try BmapRequests.startMode(index: 2), expecting: .result, timeout: .seconds(1))
  #expect(result.operator == .result)
  #expect(result.payload == [2])
  try await waitUntil("unsolicited event forwarded") {
    await recorder.snapshot() == [.unsolicited(pushed)]
  }

  // Scheduled push while idle also arrives on the event stream.
  let later = BmapPacket(block: 31, function: 3, operator: .status, payload: [1])
  await headphone.scheduleUnsolicitedPush(later, after: .seconds(3))
  try await waitUntil("scheduled push sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(3)))
  }
  clock.advance(by: .seconds(3))
  try await waitUntil("second unsolicited event") {
    await recorder.count == 2
  }
  #expect(await recorder.snapshot().last == .unsolicited(later))

  await link.close()
  await eventsTask.value
}

@Test func virtualHeadphoneMalformedStreamEventRecoversForValidReply() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)
  let link = BmapLink(
    transport: headphone, clock: clock, drainWindow: .zero, maximumPayloadLength: 4)
  let recorder = EventRecorder()
  let eventsTask = Task { await recorder.run(link.events) }

  let malformedHeader: [UInt8] = [0x02, 0x02, 0x03, 0x09]
  let reply = BmapPacket(block: 2, function: 2, operator: .status, payload: [60, 0, 0, 0])
  await headphone.enqueueScript(
    [.rawBytes(malformedHeader), .packet(reply)],
    for: BmapRequests.batteryAddress,
    op: .get
  )

  let response = try await link.request(
    BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  #expect(response.payload == [60, 0, 0, 0])
  try await waitUntil("malformed stream event") {
    await recorder.count == 1
  }
  let recordedEvents = await recorder.snapshot()
  #expect(recordedEvents == [.malformedStream(.malformedLength(declared: 9, maximum: 4))])

  await link.close()
  await eventsTask.value
}
