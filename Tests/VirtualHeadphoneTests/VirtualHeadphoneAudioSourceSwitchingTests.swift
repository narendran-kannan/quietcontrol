import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

@Test func route412OpAndFblockNotSupportedBehaviorsReturnMatchingErrors() async throws {
  for behavior in [
    VirtualRoute412Behavior.funcNotSupported,
    .opNotSupported,
    .fblockNotSupported,
  ] {
    var state = VirtualHeadphoneState.qcUltraGen1
    state.capabilities.routing4_12 = behavior
    let harness = VirtualHarness.make(state: state)
    let route = BmapRequests.startRouteSource(address: VirtualAddress.tablet)
    let expected = behavior.errorCode
    #expect(expected != nil)
    await expectProtocolErrorCode(expected!) {
      _ = try await harness.link.request(route, expecting: .result)
    }
    // A failed route attempt must not mutate the active source or linked state.
    let after = await harness.headphone.currentState()
    #expect(after.activeSourceAddresses == [VirtualAddress.phone])
    #expect(after.hosts.first(where: { $0.address == VirtualAddress.tablet })?.linked == false)
    await harness.stop()
  }
}

@Test func route412ResultOrStatusExpectationToleratesProcessingAndAcceptsBothShapes() async throws {
  let harness = VirtualHarness.make(state: .qcUltraGen1)
  await harness.headphone.updateState { $0.capabilities.routing4_12 = .result }
  let result = try await harness.link.request(
    BmapRequests.startRouteSource(address: VirtualAddress.tablet),
    expecting: .resultOrStatus
  )
  #expect(result.operator == .result)
  #expect(result.payload.count == 7)
  #expect(Array(result.payload.suffix(6)) == VirtualAddress.tablet.bytes)

  await harness.headphone.updateState { $0.capabilities.routing4_12 = .status }
  let status = try await harness.link.request(
    BmapRequests.startRouteSource(address: VirtualAddress.phone),
    expecting: .resultOrStatus
  )
  #expect(status.operator == .status)
  #expect(status.payload.count == 8)
  #expect(Array(status.payload.suffix(6)) == VirtualAddress.phone.bytes)

  // Scripted PROCESSING followed by RESULT keeps waiting and returns RESULT.
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.routeSourceAddress,
    op: .start,
    packets: [
      BmapPacket(block: 4, function: 12, operator: .processing, payload: []),
      BmapPacket(block: 4, function: 12, operator: .result, payload: [0x00] + VirtualAddress.thisMac.bytes),
    ]
  )
  let scripted = try await harness.link.request(
    BmapRequests.startRouteSource(address: VirtualAddress.thisMac),
    expecting: .resultOrStatus
  )
  #expect(scripted.operator == .result)
  #expect(scripted.payload == [0x00] + VirtualAddress.thisMac.bytes)
  await harness.stop()
}

@Test func autoActivateRemainingLinkedHostOnDisconnectBehaviorIsOptIn() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.hosts = [
    VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
    VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: true, playing: false),
  ]
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [VirtualAddress.phone]

  // Default preserves the historical "none" behavior.
  let defaultHarness = VirtualHarness.make(state: state)
  _ = try await defaultHarness.link.request(
    BmapRequests.startHostDisconnect(address: VirtualAddress.phone),
    expecting: .processingOrResult)
  let defaultActive = try AudioSource(
    payload: try await defaultHarness.link.request(
      BmapRequests.getActiveSource(), expecting: .status).payload)
  #expect(defaultActive.type == .none)
  #expect(defaultActive.addressList.isEmpty)
  await defaultHarness.stop()

  // Opt-in models multipoint takeover by the remaining linked host.
  state.behavior.autoActivateRemainingLinkedHostOnDisconnect = true
  let takeoverHarness = VirtualHarness.make(state: state)
  let processing = try await takeoverHarness.link.request(
    BmapRequests.startHostDisconnect(address: VirtualAddress.phone),
    expecting: .processingOrResult)
  #expect(processing.operator == .processing)
  let active = try AudioSource(
    payload: try await takeoverHarness.link.request(
      BmapRequests.getActiveSource(), expecting: .status).payload)
  #expect(active.type == .bluetooth)
  #expect(active.activeAddress == VirtualAddress.thisMac)
  let after = await takeoverHarness.headphone.currentState()
  #expect(after.hosts.first(where: { $0.address == VirtualAddress.phone })?.linked == false)
  #expect(after.hosts.first(where: { $0.address == VirtualAddress.thisMac })?.playing == true)
  await takeoverHarness.stop()
}

@Test func scriptedProcessingOnlyConnectAndFaultsLeaveSimulatorStateForAssertions() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.hosts = [
    VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
    VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
  ]
  let harness = VirtualHarness.make(state: state)

  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.hostConnectAddress,
    op: .start,
    packets: [BmapPacket(block: 4, function: 1, operator: .processing, payload: [])])
  let response = try await harness.link.request(
    BmapRequests.startHostConnect(address: VirtualAddress.thisMac),
    expecting: .processingOrResult)
  #expect(response.operator == .processing)
  let host = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.thisMac), expecting: .status).payload)
  #expect(!host.isLinked)

  // Silence on route timeout and malformed route script stay observable.
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.routeSourceAddress,
    op: .start,
    packets: [BmapPacket(block: 4, function: 12, operator: .result, payload: [0x01])])
  let malformed = try await harness.link.request(
    BmapRequests.startRouteSource(address: VirtualAddress.phone), expecting: .resultOrStatus)
  #expect(malformed.payload == [0x01])
  await harness.stop()
}

private extension AudioSource {
  var addressList: [DeviceAddress] { addresses }
}
