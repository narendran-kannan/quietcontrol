import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

@Test func shuffledHostListStatsHostFlagsNamesAndThisMacMatch() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.hostListHeaderByte = 0x7A
  // Deliberately shuffled wire order; the decoder canonicalizes by address.
  state.hosts = [
    VirtualHost(address: VirtualAddress.tablet, name: "", linked: false, reservedBytes: [0xAA, 0xBB]),
    VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: true),
    VirtualHost(
      address: VirtualAddress.phone,
      name: "ignored synthetic name",
      linked: false,
      rawNameBytes: Array("Synthetic".utf8) + [0, 0] + Array("Ignored".utf8)),
    VirtualHost(
      address: VirtualAddress.synthetic(0x04),
      name: "",
      linked: false,
      rawNameBytes: [0xC3, 0x28]),
  ]
  state.localAddress = VirtualAddress.thisMac
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [VirtualAddress.phone, VirtualAddress.tablet]
  let harness = VirtualHarness.make(state: state)

  let list = try HostList(
    payload: try await harness.link.request(BmapRequests.getHostList(), expecting: .status).payload)
  let expectedOrder = try [
    "02:00:00:00:00:01",
    "02:00:00:00:00:02",
    "02:00:00:00:00:03",
    "02:00:00:00:00:04",
  ].map { try DeviceAddress(parsing: $0) }
  #expect(list.headerByte == 0x7A)
  #expect(list.addresses == expectedOrder)

  let macInfo = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.thisMac), expecting: .status
    ).payload)
  #expect(macInfo.isLinked)
  #expect(macInfo.name == "Synthetic Mac")

  let tableInfo = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.tablet), expecting: .status
    ).payload)
  #expect(!tableInfo.isLinked)
  #expect(tableInfo.name == nil)
  #expect(tableInfo.reservedBytes == [0xAA, 0xBB])

  let nulInfo = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.phone), expecting: .status
    ).payload)
  #expect(nulInfo.name == "Synthetic")

  let invalidInfo = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.synthetic(0x04)), expecting: .status
    ).payload)
  #expect(invalidInfo.name == nil)

  let local = try LocalAddress(
    payload: try await harness.link.request(BmapRequests.getLocalAddress(), expecting: .status)
      .payload)
  #expect(local.address == VirtualAddress.thisMac)

  let active = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(active.type == .bluetooth)
  #expect(active.addresses == [VirtualAddress.phone, VirtualAddress.tablet])
  #expect(active.activeAddress == VirtualAddress.phone)
  #expect(active.activeReported)

  await harness.stop()
}

@Test func activeSourceAuxiliaryNoneAndCountStyleCustomResponse() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.activeSourceType = .auxiliary
  state.activeSourceAddresses = []
  let harness = VirtualHarness.make(state: state)

  let aux = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(aux.type == .auxiliary)
  #expect(aux.auxiliaryActive)
  #expect(aux.activeAddress == nil)
  #expect(aux.activeReported)

  await harness.headphone.updateState {
    $0.activeSourceType = .none
    $0.activeSourceAddresses = []
  }
  let none = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(none.type == .none)
  #expect(none.activeAddress == nil)
  #expect(!none.auxiliaryActive)
  #expect(none.activeReported)

  // Count-style firmware response with 2 Bluetooth addresses and byte 2 == 2.
  let countStylePayload =
    [0x00, 0x01, 0x02] + VirtualAddress.phone.bytes + VirtualAddress.tablet.bytes
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.activeSourceAddress,
    op: .get,
    packets: [
      BmapPacket(
        block: 5, function: 1, operator: .status, payload: countStylePayload)
    ]
  )
  let countStyle = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(countStyle.type == .bluetooth)
  #expect(countStyle.interpretedAsAddressCount)
  #expect(countStyle.addresses == [VirtualAddress.phone, VirtualAddress.tablet])
  #expect(countStyle.activeAddress == VirtualAddress.phone)

  await harness.stop()
}

@Test func unsupportedLocalAddressHostListAndMetadataCapabilitiesReturnFuncNotSupported() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.capabilities.localAddressSupported = false
  state.capabilities.hostInfoSupported = false
  state.capabilities.hostListSupported = false
  state.capabilities.activeSourceSupported = false
  let harness = VirtualHarness.make(state: state)

  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getLocalAddress(), expecting: .status)
  }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.phone), expecting: .status)
  }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getHostList(), expecting: .status)
  }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
  }

  // 4.14 is undocumented; the simulator rejects it like any unknown function
  // in a known block and the app never sends it.
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      BmapRequests.getAudioSourcesMetadataReadOnlyProbe(), expecting: .status)
  }

  await harness.stop()
}

@Test func cancellationAndPartialFailuresDuringAudioSourceRequests() async throws {
  let state = VirtualHeadphoneState.qcUltraGen1
  let harness = VirtualHarness.make(state: state)
  let clock = harness.clock

  // Partial failure: 4.4 ERROR while 5.1/4.9 still answer normally.
  await harness.headphone.injectFault(
    .error(.runtime), for: BmapRequests.hostListAddress, op: .get)
  await expectProtocolErrorCode(.runtime) {
    _ = try await harness.link.request(BmapRequests.getHostList(), expecting: .status)
  }
  let active = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(active.activeReported)
  let local = try LocalAddress(
    payload: try await harness.link.request(BmapRequests.getLocalAddress(), expecting: .status)
      .payload)
  #expect(local.address == VirtualAddress.thisMac)

  // Request timeout/cancellation during a delayed 4.5 metadata read.
  await harness.headphone.injectFault(
    .delay(.seconds(2)), for: BmapRequests.hostInfoAddress, op: .get)
  let task = Task {
    try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.phone), expecting: .status)
  }
  try await waitUntil("4.5 delay sleeper registered") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(2)))
  }
  task.cancel()
  await expectVirtualLinkError({
    _ = try await task.value
  }) { error in
    error == .cancelled
  }

  // Scripted malformed 4.5 response remains a typed decode error client-side.
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.hostInfoAddress,
    op: .get,
    packets: [
      BmapPacket(block: 4, function: 5, operator: .status, payload: VirtualAddress.phone.bytes)
    ]
  )
  let malformed = try await harness.link.request(
    BmapRequests.getHostInfo(address: VirtualAddress.phone), expecting: .status)
  #expect(throws: BmapDecodeError.self) {
    try HostInfo(payload: malformed.payload)
  }

  await harness.stop()
}
