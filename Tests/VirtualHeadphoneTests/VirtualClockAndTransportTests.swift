import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

@Test func virtualClockResumesSleepersInDeadlineOrderAndCancelsWithoutSleeping() async throws {
  let clock = VirtualClock()
  actor OrderRecorder {
    private(set) var order: [Int] = []
    func append(_ value: Int) { order.append(value) }
    func snapshot() -> [Int] { order }
  }
  let recorder = OrderRecorder()

  let first = Task {
    try await clock.sleep(for: .seconds(2))
    await recorder.append(1)
  }
  let second = Task {
    try await clock.sleep(for: .seconds(1))
    await recorder.append(2)
  }
  let cancelled = Task {
    try await clock.sleep(for: .seconds(5))
    await recorder.append(3)
  }
  try await waitUntil("three sleepers registered") {
    clock.sleeperCount == 3
  }
  cancelled.cancel()
  try await waitUntil("cancelled sleeper removed") {
    clock.sleeperCount == 2
  }
  #expect(clock.advance(by: .seconds(1)) == 1)
  try await waitUntil("first deadline task ran") {
    await recorder.snapshot() == [2]
  }
  #expect(clock.advance(by: .seconds(1)) == 1)
  try await waitUntil("second deadline task ran") {
    await recorder.snapshot() == [2, 1]
  }
  first.cancel()
  second.cancel()
  do {
    _ = try await cancelled.value
    Issue.record("expected cancelled sleep to throw")
  } catch is CancellationError {
    // Expected.
  }
}

@Test func directTransportMalformedRequestThrowsAndCloseIsIdempotent() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)

  do {
    try await headphone.send([0x02, 0x02, 0x03, 0x09])  // incomplete packet
    Issue.record("expected malformedRequest")
  } catch let error as VirtualHeadphoneError {
    if case .malformedRequest = error {
      // Expected.
    } else {
      Issue.record("unexpected error: \(error)")
    }
  }
  #expect(await headphone.sentBytes() == [[0x02, 0x02, 0x03, 0x09]])
  #expect(await headphone.emittedBytes().isEmpty)

  // Concatenated packets are accepted in one send and answered in order.
  let productGet = try BmapRequests.getProductID().encoded()
  let firmwareGet = try BmapRequests.getFirmware().encoded()
  try await headphone.send(productGet + firmwareGet)
  #expect(await headphone.sentPackets().map(\.address) == [
    BmapRequests.productIDAddress, BmapRequests.firmwareAddress,
  ])
  #expect(await headphone.emittedPackets().count == 2)

  await headphone.close()
  await headphone.close()
  #expect(await headphone.isClosed)
  #expect(await headphone.closeCount == 2)
}
