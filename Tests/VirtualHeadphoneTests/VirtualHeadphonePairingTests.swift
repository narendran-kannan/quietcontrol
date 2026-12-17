import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

@Test func pairingDefaultResponderGetStartCancelAndStateTransition() async throws {
  let harness = VirtualHarness.make(state: .qcUltraGen1)

  let idle = try await harness.link.request(
    BmapRequests.getPairingState(), expecting: .status)
  #expect(idle.payload == [0x00])

  let start = try await harness.link.request(
    BmapRequests.startPairing(), expecting: .result)
  #expect(start.operator == .result)
  #expect(start.payload == [0x01, 0x01])
  var state = await harness.headphone.currentState()
  #expect(state.pairingState == 1)

  let pairing = try await harness.link.request(
    BmapRequests.getPairingState(), expecting: .status)
  #expect(pairing.payload == [0x01])

  let cancel = try await harness.link.request(
    BmapRequests.cancelPairing(), expecting: .result)
  #expect(cancel.operator == .result)
  #expect(cancel.payload == [0x00, 0x01])
  state = await harness.headphone.currentState()
  #expect(state.pairingState == 0)

  let idleAgain = try await harness.link.request(
    BmapRequests.getPairingState(), expecting: .status)
  #expect(idleAgain.payload == [0x00])
  await harness.stop()
}

@Test func pairingProcessingOnlyStillUpdatesStateForReadbackConfirmation() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.pairingSendsProcessing = true
  state.behavior.pairingSendsResult = false
  state.behavior.pairingUpdatesState = true
  let harness = VirtualHarness.make(state: state)

  let startProcessing = try await harness.link.request(
    BmapRequests.startPairing(), expecting: .processingOrResult)
  #expect(startProcessing.operator == .processing)
  #expect(await harness.headphone.currentState().pairingState == 1)
  let pairingReadback = try await harness.link.request(
    BmapRequests.getPairingState(), expecting: .status)
  #expect(pairingReadback.payload == [0x01])

  let cancelProcessing = try await harness.link.request(
    BmapRequests.cancelPairing(), expecting: .processingOrResult)
  #expect(cancelProcessing.operator == .processing)
  #expect(await harness.headphone.currentState().pairingState == 0)
  let idleReadback = try await harness.link.request(
    BmapRequests.getPairingState(), expecting: .status)
  #expect(idleReadback.payload == [0x00])
  await harness.stop()
}

@Test func pairingIgnoredProcessingOnlyStartLeavesStateForUnconfirmedTests() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.pairingSendsProcessing = true
  state.behavior.pairingSendsResult = false
  state.behavior.pairingUpdatesState = false
  let harness = VirtualHarness.make(state: state)

  let response = try await harness.link.request(
    BmapRequests.startPairing(), expecting: .processingOrResult)
  #expect(response.operator == .processing)
  #expect(await harness.headphone.currentState().pairingState == 0)
  let readback = try await harness.link.request(
    BmapRequests.getPairingState(), expecting: .status)
  #expect(readback.payload == [0x00])
  await harness.stop()
}

@Test func pairingResultOnlyAndDelayedResultUseVirtualClock() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.pairingSendsProcessing = false
  state.behavior.pairingSendsResult = true
  let directHarness = VirtualHarness.make(state: state)
  let direct = try await directHarness.link.request(
    BmapRequests.startPairing(), expecting: .result)
  #expect(direct.payload == [0x01, 0x01])
  #expect(await directHarness.headphone.emittedPackets().flatMap { $0 }.filter {
    $0.address == BmapRequests.pairingAddress && $0.operator == .processing
  }.isEmpty)
  await directHarness.stop()

  var delayedState = VirtualHeadphoneState.qcUltraGen1
  delayedState.behavior.pairingSendsProcessing = true
  delayedState.behavior.pairingSendsResult = true
  delayedState.behavior.pairingResultDelay = .seconds(2)
  let delayedHarness = VirtualHarness.make(state: delayedState)
  let task = Task {
    try await delayedHarness.link.request(
      BmapRequests.startPairing(), expecting: .result)
  }
  try await waitUntil("delayed pairing START sent") {
    await delayedHarness.headphone.sentPackets().contains {
      $0.address == BmapRequests.pairingAddress && $0.operator == .start
    }
  }
  try await waitUntil("delayed RESULT sleeper registered") {
    delayedHarness.clock.hasSleeper(
      deadline: VirtualClock.nanoseconds(.seconds(2)))
  }
  // State updates immediately; the RESULT arrives only after the clock moves.
  #expect(await delayedHarness.headphone.currentState().pairingState == 1)
  delayedHarness.clock.advance(by: .seconds(2))
  let result = try await task.value
  #expect(result.payload == [0x01, 0x01])
  await delayedHarness.stop()
}

@Test func pairingUnsupportedCapabilityReturnsFuncNotSupportedForGetAndStart() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.capabilities.pairingSupported = false
  state.pairingState = 0
  let harness = VirtualHarness.make(state: state)

  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      BmapRequests.getPairingState(), expecting: .status)
  }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      BmapRequests.startPairing(), expecting: .result)
  }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      BmapRequests.cancelPairing(), expecting: .result)
  }
  #expect(await harness.headphone.currentState().pairingState == 0)
  await harness.stop()
}

@Test func pairingCustomScriptsAndPushPairingChangeAreObservable() async throws {
  let harness = VirtualHarness.make(state: .qcUltraGen1)

  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.pairingAddress,
    op: .start,
    packets: [
      BmapPacket(block: 4, function: 8, operator: .processing, payload: []),
      BmapPacket(block: 4, function: 8, operator: .result, payload: [0x00, 0x01]),
    ]
  )
  let scripted = try await harness.link.request(
    BmapRequests.startPairing(), expecting: .result)
  #expect(scripted.payload == [0x00, 0x01])
  #expect(await harness.headphone.currentState().pairingState == 0)

  await harness.headphone.pushPairingChange(1)
  let pushed = await harness.headphone.currentState()
  #expect(pushed.pairingState == 1)
  let emitted = await harness.headphone.emittedPackets().flatMap { $0 }.filter {
    $0.address == BmapRequests.pairingAddress && $0.operator == .status
  }
  #expect(emitted.last?.payload == [0x01])
  let idles = try await harness.link.request(
    BmapRequests.getPairingState(), expecting: .status)
  #expect(idles.payload == [0x01])
  await harness.stop()
}
