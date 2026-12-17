import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

private struct AudioSourcesHarness {
  let base: SessionHarness
  let headphone: VirtualHeadphone

  var session: HeadphoneSession { base.session }

  func stop() async {
    await base.stop()
  }
}

private func audioSourcesHarness(
  state: VirtualHeadphoneState = .qcUltraGen1,
  listTimeout: Duration = .seconds(2),
  metadataTimeout: Duration = .seconds(2)
) -> AudioSourcesHarness {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      audioSourcesListTimeout: listTimeout,
      audioSourcesMetadataTimeout: metadataTimeout
    )
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  return AudioSourcesHarness(base: harness, headphone: headphone)
}

private func expectAudioSourcesFailure<T>(
  _ body: () async throws -> T
) async -> AudioSourcesFailure? {
  do {
    _ = try await body()
    Issue.record("expected AudioSourcesFailure")
    return nil
  } catch {
    return AudioSourcesFailure.map(error)
  }
}

private func audioSourceSentPackets(_ headphone: VirtualHeadphone) async -> [BmapPacket] {
  let audioAddresses: Set<BmapAddress> = [
    BmapRequests.hostListAddress,
    BmapRequests.hostInfoAddress,
    BmapRequests.localAddressAddress,
    BmapRequests.activeSourceAddress,
  ]
  return await headphone.sentPackets().filter { audioAddresses.contains($0.address) }
}

private func assertOnlyReadOnlyAudioSourceTraffic(
  _ headphone: VirtualHeadphone,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  let sent = await headphone.sentPackets()
  for packet in sent {
    #expect(packet.operator == .get, "unexpected operator \(packet.operator)", sourceLocation: sourceLocation)
  }
  let forbidden: Set<BmapAddress> = [
    BmapRequests.hostConnectAddress,
    BmapRequests.hostDisconnectAddress,
    BmapRequests.pairingAddress,
    BmapRequests.routeSourceAddress,
    BmapRequests.audioSourcesMetadataAddress,
  ]
  #expect(
    !sent.contains { forbidden.contains($0.address) },
    "unexpected write/pairing/routing/4.14 packet",
    sourceLocation: sourceLocation)
}

@Test func fastPassPaintsCanonicalHostsActiveAndThisMacWithoutMetadataAndCachesLocalAddress()
  async throws
{
  let harness = audioSourcesHarness()
  let state = await harness.headphone.currentState()

  // Not ready before activation.
  #expect(await expectAudioSourcesFailure { try await harness.session.readAudioSourcesFast() } == .notReady)
  #expect(await expectAudioSourcesFailure {
    try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  } == .notReady)

  await harness.session.activate()
  try await waitForReady(harness.session)

  let shuffledHosts = Array(state.hosts.reversed())
  let activeAddresses = [VirtualAddress.phone, VirtualAddress.tablet]
  await harness.headphone.updateState { next in
    next.hosts = shuffledHosts
    next.activeSourceType = .bluetooth
    next.activeSourceAddresses = activeAddresses
    next.localAddress = VirtualAddress.thisMac
  }

  let first = try await harness.session.readAudioSourcesFast()
  let generation = await harness.session.snapshot().connectionGeneration
  #expect(first.connectionGeneration == generation)
  #expect(first.connectionGeneration > 0)

  let canonical: [DeviceAddress] = [
    VirtualAddress.phone,
    VirtualAddress.thisMac,
    VirtualAddress.tablet,
  ]
  #expect(first.snapshot.remembered.map(\.address) == canonical)
  #expect(first.snapshot.activeAddress == VirtualAddress.phone)
  #expect(first.snapshot.activeAddresses == [VirtualAddress.phone, VirtualAddress.tablet])
  #expect(first.snapshot.thisMacAddress == VirtualAddress.thisMac)
  #expect(first.snapshot.activeReported)
  #expect(!first.snapshot.auxiliaryActive)
  #expect(first.snapshot.hostListFailure == nil)
  #expect(first.snapshot.activeSourceFailure == nil)
  #expect(first.snapshot.localAddressFailure == nil)
  #expect(first.snapshot.remembered.allSatisfy { $0.metadataState == .loading })
  #expect(first.snapshot.remembered.allSatisfy { !$0.isMetadataLoaded && $0.name == nil })
  #expect(first.snapshot.remembered.first(where: { $0.address == VirtualAddress.phone })?.isActive == true)
  #expect(first.snapshot.remembered.first(where: { $0.address == VirtualAddress.thisMac })?.isThisMac == true)
  #expect(first.snapshot.remembered.first(where: { $0.address == VirtualAddress.tablet })?.isActive == false)

  // Fast pass sent only 4.4/5.1/4.9 GETs; no 4.5 metadata GETs yet.
  let sent = await audioSourceSentPackets(harness.headphone)
  #expect(sent.map(\.address) == [
    BmapRequests.hostListAddress,
    BmapRequests.activeSourceAddress,
    BmapRequests.localAddressAddress,
  ])
  #expect(sent.allSatisfy { $0.operator == .get })

  // Second fast pass reuses cached 4.9 for this connection; shuffled 4.4 again
  // canonicalizes to the same order.
  await harness.headphone.updateState { $0.hosts = state.hosts }
  let second = try await harness.session.readAudioSourcesFast()
  #expect(second.snapshot.remembered.map(\.address) == canonical)
  let sentAfterSecond = await audioSourceSentPackets(harness.headphone)
  #expect(
    sentAfterSecond.filter { $0.address == BmapRequests.localAddressAddress }.count == 1)
  #expect(
    sentAfterSecond.filter { $0.address == BmapRequests.hostInfoAddress }.isEmpty)

  // Sequential metadata reads merge into the snapshot without reordering or
  // losing isActive/isThisMac, with per-host flags/names.
  var snapshot = second.snapshot
  let results = try await [
    harness.session.readHostMetadata(address: VirtualAddress.phone),
    harness.session.readHostMetadata(address: VirtualAddress.thisMac),
    harness.session.readHostMetadata(address: VirtualAddress.tablet),
  ]
  for result in results {
    #expect(result.connectionGeneration == generation)
    snapshot = snapshot.updatingHostMetadata(address: result.address, info: result.info)
  }
  #expect(snapshot.remembered.map(\.address) == canonical)
  #expect(snapshot.remembered.allSatisfy { $0.isMetadataLoaded })
  let phone = snapshot.remembered.first { $0.address == VirtualAddress.phone }
  #expect(phone?.isActive == true)
  #expect(phone?.isConnected == true)
  #expect(phone?.name == "Synthetic Phone")
  #expect(phone?.flags == 0x01)
  let mac = snapshot.remembered.first { $0.address == VirtualAddress.thisMac }
  #expect(mac?.isThisMac == true)
  #expect(mac?.isConnected == false)
  #expect(mac?.name == "Synthetic Mac")
  #expect(snapshot.remembered.first { $0.address == VirtualAddress.tablet }?.name == "Synthetic Tablet")

  let metadataSent = await audioSourceSentPackets(harness.headphone)
  #expect(
    metadataSent.filter { $0.address == BmapRequests.hostInfoAddress }.count == 3)
  await assertOnlyReadOnlyAudioSourceTraffic(harness.headphone)
  await harness.stop()
}

@Test func fastPassPartialFailuresAuxiliaryNoneAndCachedUnsupportedLocalAddress() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.capabilities.localAddressSupported = false
  let harness = audioSourcesHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)

  // Host list fails while active source still succeeds.
  await harness.headphone.injectFault(
    .error(.runtime), for: BmapRequests.hostListAddress, op: .get)
  let partial = try await harness.session.readAudioSourcesFast()
  #expect(partial.snapshot.hostListFailure != nil)
  #expect(partial.snapshot.remembered.isEmpty)
  #expect(partial.snapshot.activeSourceFailure == nil)
  #expect(partial.snapshot.activeAddress == VirtualAddress.phone)
  #expect(partial.snapshot.activeReported)
  #expect(partial.snapshot.thisMacAddress == nil)
  #expect(partial.snapshot.localAddressFailure == .unsupported)

  // Unsupported 4.9 is cached for the connection so a second refresh does not
  // query it again.
  _ = try await harness.session.readAudioSourcesFast()
  let localRequests = await harness.headphone.sentPackets().filter {
    $0.address == BmapRequests.localAddressAddress
  }
  #expect(localRequests.count == 1)

  // Active source fails while host list succeeds (next fast pass uses a fresh
  // host list and faulted active source).
  await harness.headphone.injectFault(
    .error(.invalidData), for: BmapRequests.activeSourceAddress, op: .get)
  let activeFailed = try await harness.session.readAudioSourcesFast()
  #expect(activeFailed.snapshot.hostListFailure == nil)
  #expect(activeFailed.snapshot.remembered.count == 3)
  #expect(activeFailed.snapshot.activeSourceFailure != nil)
  #expect(!activeFailed.snapshot.activeReported)
  #expect(activeFailed.snapshot.activeAddress == nil)
  #expect(activeFailed.snapshot.activeAddresses.isEmpty)

  // Auxiliary and none sources are reported truthfully.
  await harness.headphone.updateState {
    $0.activeSourceType = .auxiliary
    $0.activeSourceAddresses = []
  }
  let aux = try await harness.session.readAudioSourcesFast()
  #expect(aux.snapshot.auxiliaryActive)
  #expect(aux.snapshot.activeAddress == nil)
  #expect(aux.snapshot.activeReported)
  #expect(aux.snapshot.activeSourceFailure == nil)

  await harness.headphone.updateState {
    $0.activeSourceType = .none
    $0.activeSourceAddresses = []
  }
  let none = try await harness.session.readAudioSourcesFast()
  #expect(!none.snapshot.auxiliaryActive)
  #expect(none.snapshot.activeAddress == nil)
  #expect(none.snapshot.activeReported)
  #expect(none.snapshot.activeSourceFailure == nil)

  await assertOnlyReadOnlyAudioSourceTraffic(harness.headphone)
  await harness.stop()
}

@Test func malformedFastPassPayloadsRecordPartialMalformedFailures() async throws {
  let harness = audioSourcesHarness()
  await harness.session.activate()
  try await waitForReady(harness.session)

  // 4.4 misaligned payload => malformedResponse; 5.1 still read.
  await harness.headphone.injectFault(
    .malformedPayload([0x01, 0x02, 0x03]),
    for: BmapRequests.hostListAddress,
    op: .get)
  // 5.1 malformed 2-byte payload => malformedResponse; 4.9 still read.
  await harness.headphone.injectFault(
    .malformedPayload([0x00, 0x01]),
    for: BmapRequests.activeSourceAddress,
    op: .get)
  let result = try await harness.session.readAudioSourcesFast()
  #expect(result.snapshot.hostListFailure == .malformedResponse)
  #expect(result.snapshot.activeSourceFailure == .malformedResponse)
  #expect(!result.snapshot.activeReported)
  #expect(result.snapshot.thisMacAddress == VirtualAddress.thisMac)
  #expect(result.snapshot.localAddressFailure == nil)
  #expect(await harness.session.state.isReadyForAudioTests)
  await assertOnlyReadOnlyAudioSourceTraffic(harness.headphone)
  await harness.stop()
}

@Test func metadataReadsMapUnsupportedMalformedMismatchAndTimeoutAndKeepSessionReady()
  async throws
{
  let harness = audioSourcesHarness(metadataTimeout: .seconds(2))
  await harness.session.activate()
  try await waitForReady(harness.session)

  await harness.headphone.injectFault(
    .error(.funcNotSupported), for: BmapRequests.hostInfoAddress, op: .get)
  #expect(await expectAudioSourcesFailure {
    try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  } == .unsupported)
  #expect(await harness.session.state.isReadyForAudioTests)

  // Short malformed 4.5 payload.
  await harness.headphone.injectFault(
    .malformedPayload(Array(VirtualAddress.phone.bytes.prefix(4))),
    for: BmapRequests.hostInfoAddress,
    op: .get)
  #expect(await expectAudioSourcesFailure {
    try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  } == .malformedResponse)

  // Response whose embedded address does not match the requested host.
  let wrongAddressPayload =
    VirtualAddress.tablet.bytes + [0x01, 0x00, 0x00] + Array("Synthetic Wrong".utf8)
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.hostInfoAddress,
    op: .get,
    packets: [
      BmapPacket(block: 4, function: 5, operator: .status, payload: wrongAddressPayload)
    ]
  )
  #expect(await expectAudioSourcesFailure {
    try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  } == .malformedResponse)

  // Timeout keeps session ready and maps typed.
  await harness.headphone.clearScripts()
  await harness.headphone.injectFault(.silence, for: BmapRequests.hostInfoAddress, op: .get)
  let task = Task {
    try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  }
  try await waitForSleeper(harness.base.clock, deadline: SessionFakeClock.seconds(2))
  harness.base.clock.advance(by: .seconds(2))
  #expect(await expectAudioSourcesFailure { try await task.value } == .timeout)
  #expect(await harness.session.state.isReadyForAudioTests)

  // A subsequent read recovers.
  let recovered = try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  #expect(recovered.info.name == "Synthetic Phone")
  let currentSnapshot = await harness.session.snapshot()
  #expect(recovered.connectionGeneration == currentSnapshot.connectionGeneration)
  await assertOnlyReadOnlyAudioSourceTraffic(harness.headphone)
  await harness.stop()
}

@Test func fastPassTimeoutOnActiveSourceStillPaintsHostListAndLocalAddress() async throws {
  let harness = audioSourcesHarness(listTimeout: .seconds(2))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.injectFault(.silence, for: BmapRequests.activeSourceAddress, op: .get)

  let task = Task { try await harness.session.readAudioSourcesFast() }
  // Wait until the active-source GET is actually on the wire (not just the
  // fast-pass deadline of the earlier host-list GET) before advancing the
  // shared virtual clock to the timeout.
  try await waitUntil("active source request sent") {
    await harness.headphone.sentPackets().contains {
      $0.address == BmapRequests.activeSourceAddress && $0.operator == .get
    }
  }
  try await waitForSleeper(harness.base.clock, deadline: SessionFakeClock.seconds(2))
  harness.base.clock.advance(by: .seconds(2))
  let result = try await task.value
  #expect(result.snapshot.hostListFailure == nil)
  #expect(result.snapshot.remembered.count == 3)
  #expect(result.snapshot.activeSourceFailure == .timeout)
  #expect(!result.snapshot.activeReported)
  #expect(result.snapshot.thisMacAddress == VirtualAddress.thisMac)
  #expect(await harness.session.state.isReadyForAudioTests)
  await assertOnlyReadOnlyAudioSourceTraffic(harness.headphone)
  await harness.stop()
}

@Test func cancellationDuringMetadataReadAndShutdownMapToTypedFailures() async throws {
  let harness = audioSourcesHarness(metadataTimeout: .seconds(2))
  await harness.session.activate()
  try await waitForReady(harness.session)

  await harness.headphone.injectFault(
    .delay(.seconds(2)), for: BmapRequests.hostInfoAddress, op: .get)
  let task = Task {
    try await harness.session.readHostMetadata(address: VirtualAddress.tablet)
  }
  try await waitUntil("metadata delay/timeout sleeper") {
    harness.base.clock.sleeperCount >= 1
  }
  task.cancel()
  #expect(await expectAudioSourcesFailure { try await task.value } == .cancelled)
  #expect(await harness.session.state.isReadyForAudioTests)

  // No writes from the cancellation path and shutdown maps to notReady.
  await harness.session.shutdown()
  #expect(await expectAudioSourcesFailure { try await harness.session.readAudioSourcesFast() } == .notReady)
  #expect(await expectAudioSourcesFailure {
    try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  } == .notReady)
  await harness.base.stateTask.value
}

@Test func reconnectResetsLocalAddressCacheAndRefreshesGeneration() async throws {
  let harness = audioSourcesHarness()
  let first = harness.headphone
  let second = VirtualHeadphone(clock: harness.base.clock, state: .qcUltraGen1)
  harness.base.factory.enqueueSuccess(second)

  await harness.session.activate()
  try await waitForReady(harness.session)
  let gen1 = await harness.session.snapshot().connectionGeneration
  let firstResult = try await harness.session.readAudioSourcesFast()
  #expect(firstResult.connectionGeneration == gen1)

  await first.dropConnection()
  try await waitUntil("session reconnects on second transport") {
    let snapshot = await harness.session.snapshot()
    let state = await harness.session.state
    return snapshot.connectionGeneration > gen1 && state.isReadyForAudioTests
  }
  let gen2 = await harness.session.snapshot().connectionGeneration
  #expect(gen2 > gen1)

  let secondResult = try await harness.session.readAudioSourcesFast()
  #expect(secondResult.connectionGeneration == gen2)
  #expect(secondResult.snapshot.thisMacAddress == VirtualAddress.thisMac)
  let secondLocalRequests = await second.sentPackets().filter {
    $0.address == BmapRequests.localAddressAddress
  }
  #expect(secondLocalRequests.count == 1)
  let secondMetadata = try await harness.session.readHostMetadata(address: VirtualAddress.phone)
  #expect(secondMetadata.connectionGeneration == gen2)
  await assertOnlyReadOnlyAudioSourceTraffic(second)
  await harness.stop()
}

@Test func audioSourcesReaderOverLinkReadsFastMetadataAndHonorsLocalCache() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.hosts = Array(VirtualHeadphoneState.defaultHosts().reversed())
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [VirtualAddress.tablet]
  state.localAddress = VirtualAddress.thisMac
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock, state: state)
  let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)
  let reader = AudioSourcesReader(
    listTimeout: .seconds(2),
    metadataTimeout: .seconds(2)
  )
  let timestamp = Date(timeIntervalSince1970: 1_700_000_000)

  let first = try await reader.readFast(
    using: link,
    connectionGeneration: 7,
    now: timestamp
  )
  #expect(first.snapshot.lastUpdated == timestamp)
  #expect(first.snapshot.remembered.map(\.address) == [
    VirtualAddress.phone,
    VirtualAddress.thisMac,
    VirtualAddress.tablet,
  ])
  #expect(first.snapshot.activeAddress == VirtualAddress.tablet)
  #expect(first.snapshot.thisMacAddress == VirtualAddress.thisMac)
  let cache = try #require(first.localAddressCache)
  #expect(cache.isSticky)
  #expect(cache.address == VirtualAddress.thisMac)

  let second = try await reader.readFast(
    using: link,
    cachedLocalAddress: cache,
    connectionGeneration: 7,
    now: timestamp.addingTimeInterval(1)
  )
  #expect(second.localAddressCache == nil)
  #expect(second.snapshot.thisMacAddress == VirtualAddress.thisMac)
  let localRequests = await headphone.sentPackets().filter {
    $0.address == BmapRequests.localAddressAddress
  }
  #expect(localRequests.count == 1)

  let info = try await reader.readHostMetadata(address: VirtualAddress.phone, using: link)
  #expect(info.address == VirtualAddress.phone)
  #expect(info.name == "Synthetic Phone")
  #expect(info.isLinked)

  await link.close()
}


private extension SessionState {
  var isReadyForAudioTests: Bool {
    if case .ready = self { return true }
    return false
  }
}
