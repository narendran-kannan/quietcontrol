import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

// MARK: - Hosts, local address, active source

@Test func hostListInfoLocalAddressAndActiveSourceRoundTrip() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.hosts = [
    VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
    VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    VirtualHost(address: VirtualAddress.tablet, name: "", linked: false, reservedBytes: [0xAA, 0xBB]),
  ]
  state.localAddress = VirtualAddress.thisMac
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [VirtualAddress.phone, VirtualAddress.tablet]
  state.activeSourceSupportedMask = 0x0001
  let harness = VirtualHarness.make(state: state)

  let listResponse = try await harness.link.request(BmapRequests.getHostList(), expecting: .status)
  let list = try HostList(payload: listResponse.payload)
  #expect(list.headerByte == 0x01)
  #expect(list.addresses == state.hosts.map(\.address))

  for host in state.hosts {
    let infoResponse = try await harness.link.request(
      BmapRequests.getHostInfo(address: host.address), expecting: .status)
    let info = try HostInfo(payload: infoResponse.payload)
    #expect(info.address == host.address)
    #expect(info.isLinked == host.linked)
    #expect(info.name == (host.name.isEmpty ? nil : host.name))
    if host.address == VirtualAddress.tablet {
      #expect(info.reservedBytes == [0xAA, 0xBB])
      #expect(info.status == 0x00)
    }
  }

  let localResponse = try await harness.link.request(
    BmapRequests.getLocalAddress(), expecting: .status)
  #expect(localResponse.payload == VirtualAddress.thisMac.bytes)

  let activeResponse = try await harness.link.request(
    BmapRequests.getActiveSource(), expecting: .status)
  let active = try AudioSource(payload: activeResponse.payload)
  #expect(active.supportedMask == 0x0001)
  #expect(active.type == .bluetooth)
  #expect(active.addresses == [VirtualAddress.phone, VirtualAddress.tablet])

  await harness.headphone.updateState {
    $0.activeSourceType = .auxiliary
    $0.activeSourceAddresses = []
  }
  let aux = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(aux.type == .auxiliary)
  #expect(aux.addresses.isEmpty)

  await harness.headphone.updateState {
    $0.activeSourceType = .none
    $0.activeSourceAddresses = []
  }
  let none = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(none.isNone)

  let unknownHost = BmapRequests.getHostInfo(address: VirtualAddress.synthetic(0x77))
  await expectProtocolErrorCode(.deviceNotFound) {
    _ = try await harness.link.request(unknownHost, expecting: .status)
  }

  await harness.stop()
}

// MARK: - Host connect / disconnect

@Test func hostConnectDisconnectProcessingOnlyAndDelayedLinkedState() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.hosts = [
    VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: false),
    VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: true, playing: true),
  ]
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [VirtualAddress.thisMac]
  state.behavior.hostConnectDisconnectDelay = .seconds(2)
  let harness = VirtualHarness.make(state: state)
  let clock = harness.clock

  let connect = BmapRequests.startHostConnect(address: VirtualAddress.phone)
  let processing = try await harness.link.request(connect, expecting: .processingOrResult)
  #expect(processing.operator == .processing)
  #expect(processing.address == BmapRequests.hostConnectAddress)

  try await waitUntil("host connect delay sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(2)))
  }
  clock.advance(by: .seconds(1))
  let before = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.phone), expecting: .status).payload)
  #expect(!before.isLinked)

  clock.advance(by: .seconds(1))
  try await waitUntil("host linked after delay") {
    await harness.headphone.currentState().hosts.first?.linked == true
  }
  let after = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.phone), expecting: .status).payload)
  #expect(after.isLinked)

  // 4.1 is PROCESSING-only: no RESULT is ever emitted for the connect address.
  let emitted = await harness.headphone.emittedPackets().flatMap { $0 }
  #expect(
    !emitted.contains {
      $0.address == BmapRequests.hostConnectAddress && $0.operator == .result
    })

  // Immediate disconnect updates linked state and clears the active source.
  await harness.headphone.updateState {
    $0.behavior.hostConnectDisconnectDelay = .zero
    $0.activeSourceType = .bluetooth
    $0.activeSourceAddresses = [VirtualAddress.phone]
  }
  let disconnect = BmapRequests.startHostDisconnect(address: VirtualAddress.phone)
  let disconnectProcessing = try await harness.link.request(
    disconnect, expecting: .processingOrResult)
  #expect(disconnectProcessing.operator == .processing)
  #expect(disconnectProcessing.address == BmapRequests.hostDisconnectAddress)

  let disconnected = try HostInfo(
    payload: try await harness.link.request(
      BmapRequests.getHostInfo(address: VirtualAddress.phone), expecting: .status).payload)
  #expect(!disconnected.isLinked)
  let activeResponse = try await harness.link.request(
    BmapRequests.getActiveSource(), expecting: .status)
  let active = try AudioSource(payload: activeResponse.payload)
  #expect(active.type == .none)
  #expect(active.addresses.isEmpty)

  await harness.stop()
}

// MARK: - 4.12 routing

@Test func route412ResultStatusAndFuncNotSupported() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.capabilities.routing4_12 = .result
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [VirtualAddress.phone]
  let harness = VirtualHarness.make(state: state)

  let routeTablet = BmapRequests.startRouteSource(address: VirtualAddress.tablet)
  let result = try await harness.link.request(routeTablet, expecting: .result)
  #expect(result.operator == .result)
  #expect(result.payload == [0x00] + VirtualAddress.tablet.bytes)

  let stateAfterResult = await harness.headphone.currentState()
  #expect(stateAfterResult.activeSourceType == .bluetooth)
  #expect(stateAfterResult.activeSourceAddresses == [VirtualAddress.tablet])
  #expect(stateAfterResult.hosts.first(where: { $0.address == VirtualAddress.tablet })?.linked == true)
  #expect(stateAfterResult.hosts.first(where: { $0.address == VirtualAddress.tablet })?.playing == true)
  #expect(stateAfterResult.hosts.first(where: { $0.address == VirtualAddress.phone })?.playing == false)

  let active = try AudioSource(
    payload: try await harness.link.request(BmapRequests.getActiveSource(), expecting: .status)
      .payload)
  #expect(active.addresses == [VirtualAddress.tablet])

  // STATUS-style 4.12 response collected with statusStream.
  await harness.headphone.updateState { $0.capabilities.routing4_12 = .status }
  let routePhone = BmapRequests.startRouteSource(address: VirtualAddress.phone)
  let collected = try await harness.link.collect(
    routePhone,
    expecting: .statusStream(quietWindow: .milliseconds(10), stopAfter: 1)
  )
  #expect(collected.count == 1)
  #expect(collected[0].operator == .status)
  #expect(collected[0].payload.count == 8)
  #expect(Array(collected[0].payload.suffix(6)) == VirtualAddress.phone.bytes)
  let stateAfterStatus = await harness.headphone.currentState()
  #expect(stateAfterStatus.activeSourceAddresses == [VirtualAddress.phone])

  // Firmware-dependent FuncNotSupported.
  await harness.headphone.updateState { $0.capabilities.routing4_12 = .funcNotSupported }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      BmapRequests.startRouteSource(address: VirtualAddress.tablet), expecting: .result)
  }

  await harness.stop()
}

// MARK: - 4.8 pairing

@Test func pairingGetStartProcessingResultCancelAndDelayedResult() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.pairingSendsProcessing = true
  let harness = VirtualHarness.make(state: state)
  let clock = harness.clock

  let initial = try PairingState(
    payload: try await harness.link.request(BmapRequests.getPairingState(), expecting: .status)
      .payload)
  #expect(initial.phase == .idle)
  #expect(!initial.isPairing)

  let startResult = try await harness.link.request(
    BmapRequests.startPairing(), expecting: .result)
  #expect(startResult.operator == .result)
  #expect(startResult.payload == [1, 1])

  let during = try PairingState(
    payload: try await harness.link.request(BmapRequests.getPairingState(), expecting: .status)
      .payload)
  #expect(during.phase == .pairing)
  #expect(during.isPairing)

  let emitted = await harness.headphone.emittedPackets()
  #expect(emitted.contains { $0.first?.operator == .processing })

  let cancelResult = try await harness.link.request(
    BmapRequests.cancelPairing(), expecting: .result)
  #expect(cancelResult.payload == [0, 1])
  let after = try PairingState(
    payload: try await harness.link.request(BmapRequests.getPairingState(), expecting: .status)
      .payload)
  #expect(after.phase == .idle)

  // Delayed RESULT uses the injected virtual clock; PROCESSING is immediate.
  await harness.headphone.updateState {
    $0.behavior.pairingResultDelay = .seconds(1)
  }
  let delayedTask = Task {
    try await harness.link.request(BmapRequests.startPairing(), expecting: .result)
  }
  try await waitUntil("pairing result delay sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(1)))
  }
  clock.advance(by: .seconds(1))
  let delayedResult = try await delayedTask.value
  #expect(delayedResult.payload == [1, 1])

  let invalid = BmapPacket(block: 4, function: 8, operator: .start, payload: [2])
  await expectProtocolErrorCode(.invalidData) {
    _ = try await harness.link.request(invalid, expecting: .result)
  }

  await harness.stop()
}

// MARK: - 5.6 now playing (synthetic approximate layout)

@Test func nowPlayingGetAndStartEnumerationRoundTrip() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  let record = VirtualNowPlayingRecord(
    title: "Synthetic Song",
    artist: "Synthetic Artist",
    album: "Synthetic Album",
    trackNumber: 2,
    totalTracks: 9,
    genre: "Jazz"
  )
  state.nowPlayingRecords = [record]
  let harness = VirtualHarness.make(state: state)

  let getResponse = try await harness.link.request(
    BmapPacket(block: 5, function: 6, operator: .get), expecting: .status)
  #expect(getResponse.payload == [0] + Array("Synthetic Song".utf8))

  let start = BmapPacket(block: 5, function: 6, operator: .start, payload: [0])
  let collected = try await harness.link.collect(
    start,
    expecting: .statusStream(quietWindow: .milliseconds(10), stopAfter: 6)
  )
  #expect(collected.count == 6)
  #expect(collected.allSatisfy { $0.operator == .status })
  let decoded = try VirtualNowPlayingRecord.decode(attributePayloads: collected.map(\.payload))
  #expect(decoded == record)

  await harness.headphone.updateState { $0.nowPlayingRecords = [] }
  await expectProtocolErrorCode(.runtime) {
    _ = try await harness.link.request(start, expecting: .result)
  }

  // Empty record with runtime error disabled produces no response (silence).
  await harness.headphone.updateState {
    $0.behavior.emptyNowPlayingReturnsRuntimeError = false
  }
  let silentTask = Task {
    try await harness.link.request(start, expecting: .result, timeout: .seconds(1))
  }
  try await waitUntil("now-playing timeout sleeper") {
    harness.clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(1)))
  }
  harness.clock.advance(by: .seconds(1))
  await expectVirtualLinkError({
    _ = try await silentTask.value
  }) { error in
    if case .timeout = error { return true }
    return false
  }

  await harness.headphone.updateState { $0.capabilities.nowPlayingSupported = false }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(start, expecting: .result)
  }

  await harness.stop()
}

// MARK: - Unknown addresses / operators / capabilities

@Test func unknownBlocksFunctionsOperatorsAndDisabledCapabilitiesReturnErrors() async throws {
  let harness = VirtualHarness.make(state: .qcUltraGen1)

  let unknownBlock = BmapPacket(block: 9, function: 2, operator: .get)
  await expectProtocolErrorCode(.fblockNotSupported) {
    _ = try await harness.link.request(unknownBlock, expecting: .status)
  }

  let unknownFunction = BmapPacket(block: 4, function: 99, operator: .get)
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(unknownFunction, expecting: .status)
  }

  let wrongOperator = BmapPacket(block: 2, function: 2, operator: .setGet, payload: [])
  await expectProtocolErrorCode(.opNotSupported) {
    _ = try await harness.link.request(wrongOperator, expecting: .setGet(echo: []))
  }

  await harness.headphone.updateState { $0.capabilities.pairingSupported = false }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getPairingState(), expecting: .status)
  }

  await harness.headphone.updateState { $0.capabilities.audioSourcesSupported = false }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getHostList(), expecting: .status)
  }

  await harness.stop()
}
