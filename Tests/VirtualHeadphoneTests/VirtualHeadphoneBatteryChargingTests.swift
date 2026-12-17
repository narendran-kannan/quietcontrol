import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

@Test func virtualChargingResponderReflectsStateAndUnsupportedCapability() async throws {
  var state = VirtualHeadphoneState.qcUltraEarbuds2
  state.isCharging = false
  let harness = VirtualHarness.make(state: state)

  let onBattery = try await harness.link.request(
    BmapRequests.getCharging(), expecting: .status)
  #expect(onBattery.payload == [0])
  let onBatteryState = try ChargingState(payload: onBattery.payload)
  #expect(onBatteryState.isOnBattery)

  await harness.headphone.updateState { $0.isCharging = true }
  let cable = try await harness.link.request(
    BmapRequests.getCharging(), expecting: .status)
  #expect(cable.payload == [1])
  let cableState = try ChargingState(payload: cable.payload)
  #expect(cableState.isCableConnected)

  // Only read-only GETs were sent.
  let sent = await harness.headphone.sentPackets()
  #expect(sent.count == 2)
  #expect(sent.allSatisfy { $0.operator == .get && $0.address == BmapRequests.chargingAddress })

  // Unsupported 2.5 firmware replies FuncNotSupported.
  await harness.headphone.updateState {
    $0.capabilities.chargingSupported = false
  }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getCharging(), expecting: .status)
  }
  await harness.stop()
}

@Test func virtualEarbudsBatteryResponderDecodesShuffledGroupedSnapshot() async throws {
  var state = VirtualHeadphoneState.qcUltraEarbuds2
  let records = [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
    BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
  ]
  // Deliberately reverse wire order: grouping must use component IDs.
  state.batteryRecords = Array(records.reversed())
  let harness = VirtualHarness.make(state: state)

  let response = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  #expect(try BatteryRecord.decode(response.payload) == state.batteryRecords)
  let snapshot = try BatterySnapshot(payload: response.payload)
  let expected = BatterySnapshot(records: records)
  #expect(snapshot == expected)
  #expect(snapshot.aggregatePercent == 78)
  #expect(snapshot.right?.percent == 80)
  #expect(snapshot.left?.percent == 75)
  #expect(snapshot.chargingCase?.percent == nil)
  #expect(snapshot.combined?.percent == 78)

  // Push an updated grouped payload and decode it through the same snapshot.
  await harness.headphone.pushStatus(
    for: BmapRequests.batteryAddress,
    payload: [
      40, 0x00, 0x1E, 1,
      35, 0x00, 0x14, 2,
      90, 0x00, 0x3C, 3,
    ])
  try await waitUntil("battery push recorded") {
    await harness.headphone.emittedPackets().contains { packets in
      packets.contains {
        $0.address == BmapRequests.batteryAddress && $0.operator == .status
          && $0.payload.count == 12
      }
    }
  }
  let pushed = try BatterySnapshot(payload: [
    40, 0x00, 0x1E, 1,
    35, 0x00, 0x14, 2,
    90, 0x00, 0x3C, 3,
  ])
  #expect(pushed.aggregatePercent == 35)
  #expect(pushed.chargingCase?.percent == 90)
  await harness.stop()
}

@Test func virtualChargingPushAndMalformedUnsupportedPayloads() async throws {
  let harness = VirtualHarness.make(state: .qcUltraEarbuds2)
  await harness.headphone.pushChargingChange(true)
  try await waitUntil("charging push delivered to link") {
    await harness.recorder.count >= 1
  }
  #expect(await harness.headphone.emittedPackets().contains { packets in
    packets.contains {
      $0.address == BmapRequests.chargingAddress && $0.operator == .status
        && $0.payload == [1]
    }
  })
  #expect(await harness.headphone.currentState().isCharging == true)

  // Malformed status [2] is preserved on the wire and rejected by the decoder.
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.chargingAddress,
    op: .get,
    packet: BmapPacket(
      block: BmapRequests.chargingAddress.block,
      function: BmapRequests.chargingAddress.function,
      operator: .status,
      payload: [2]
    )
  )
  let malformed = try await harness.link.request(
    BmapRequests.getCharging(), expecting: .status)
  #expect(malformed.payload == [2])
  #expect(throws: BmapDecodeError.unsupportedValue(field: "charging state", value: 2)) {
    try ChargingState(payload: malformed.payload)
  }

  // Explicit ERROR fault maps to a protocol error without writes.
  await harness.headphone.injectFault(
    .error(.busy), for: BmapRequests.chargingAddress, op: .get)
  await expectProtocolErrorCode(.busy) {
    _ = try await harness.link.request(BmapRequests.getCharging(), expecting: .status)
  }
  let sent = await harness.headphone.sentPackets()
  #expect(sent.allSatisfy { $0.operator == .get })
  await harness.stop()
}
