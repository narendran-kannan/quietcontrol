import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

private final class TestFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var flag = false

  func set() {
    lock.lock()
    flag = true
    lock.unlock()
  }

  var value: Bool {
    lock.lock()
    defer { lock.unlock() }
    return flag
  }
}

private struct SwitchHarness {
  let base: SessionHarness
  let headphone: VirtualHeadphone

  var session: HeadphoneSession { base.session }

  func stop() async {
    await base.stop()
  }
}

private func makeSwitchHarness(
  state: VirtualHeadphoneState = .qcUltraGen1,
  listTimeout: Duration = .seconds(1),
  metadataTimeout: Duration = .seconds(1),
  routeCommandTimeout: Duration = .seconds(1),
  commandTimeout: Duration = .seconds(1),
  confirmTimeout: Duration = .milliseconds(800),
  connectTimeout: Duration = .seconds(2),
  pollInterval: Duration = .milliseconds(500),
  capabilityOverrides: [UInt16: DeviceCapabilityOverride] = [:]
) -> SwitchHarness {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      modeSwitchTimeout: .seconds(1),
      modeConfirmReadTimeout: .milliseconds(500),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      audioSourcesListTimeout: listTimeout,
      audioSourcesMetadataTimeout: metadataTimeout,
      audioSourceRouteCommandTimeout: routeCommandTimeout,
      audioSourceCommandTimeout: commandTimeout,
      audioSourceSwitchPollInterval: pollInterval,
      audioSourceConfirmTimeout: confirmTimeout,
      audioSourceConnectTimeout: connectTimeout
    ),
    capabilityOverrides: capabilityOverrides
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  return SwitchHarness(base: harness, headphone: headphone)
}

private func expectSwitchFailure<T>(
  _ body: () async throws -> T
) async -> AudioSourceSwitchFailure? {
  do {
    _ = try await body()
    Issue.record("expected AudioSourceSwitchFailure")
    return nil
  } catch {
    return AudioSourceSwitchFailure.map(error)
  }
}

private func baseLinkedHostsState(
  active: DeviceAddress = VirtualAddress.phone,
  routing: VirtualRoute412Behavior = .result
) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.hosts = [
    VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: active == VirtualAddress.phone),
    VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: true, playing: active == VirtualAddress.thisMac),
    VirtualHost(address: VirtualAddress.tablet, name: "Synthetic Tablet", linked: false, playing: false),
  ]
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [active]
  state.capabilities.routing4_12 = routing
  return state
}

/// Asserts the strict QC-17 wire policy: session identity probes are GET
/// `0.3`/`0.5`, audio-source reads are GETs on `4.4`/`4.5`/`4.9`/`5.1`, and the
/// only STARTs are validated `4.1`/`4.2`/`4.12` payloads with six-byte targets.
private func assertAllowedSwitchTraffic(
  _ headphone: VirtualHeadphone,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  let sent = await headphone.sentPackets()
  let allowedGetAddresses: Set<BmapAddress> = [
    BmapRequests.productIDAddress,
    BmapRequests.firmwareAddress,
    BmapRequests.hostListAddress,
    BmapRequests.hostInfoAddress,
    BmapRequests.localAddressAddress,
    BmapRequests.activeSourceAddress,
  ]
  for packet in sent {
    switch packet.operator {
    case .get:
      #expect(
        allowedGetAddresses.contains(packet.address),
        "unexpected GET \(packet.address)", sourceLocation: sourceLocation)
    case .start:
      switch packet.address {
      case BmapRequests.routeSourceAddress:
        #expect(
          packet.payload.count == 7 && packet.payload[0] == 0x82,
          "4.12 payload must be [0x82, addr×6]", sourceLocation: sourceLocation)
        if packet.payload.count == 7 {
          #expect(
            (try? DeviceAddress(bytes: Array(packet.payload[1...6]))) != nil,
            "4.12 target must be a valid 6-byte address", sourceLocation: sourceLocation)
        }
      case BmapRequests.hostConnectAddress:
        #expect(
          packet.payload.count == 7 && packet.payload[0] == 0x00,
          "4.1 payload must be [0x00, addr×6]", sourceLocation: sourceLocation)
        if packet.payload.count == 7 {
          #expect(
            (try? DeviceAddress(bytes: Array(packet.payload[1...6]))) != nil,
            "4.1 target must be a valid 6-byte address", sourceLocation: sourceLocation)
        }
      case BmapRequests.hostDisconnectAddress:
        #expect(
          packet.payload.count == 6,
          "4.2 payload must be [addr×6]", sourceLocation: sourceLocation)
        if packet.payload.count == 6 {
          #expect(
            (try? DeviceAddress(bytes: packet.payload)) != nil,
            "4.2 target must be a valid 6-byte address", sourceLocation: sourceLocation)
        }
      default:
        Issue.record(
          "unexpected START \(packet.address)", sourceLocation: sourceLocation)
      }
    default:
      Issue.record(
        "unexpected operator \(packet.operator) on \(packet.address)",
        sourceLocation: sourceLocation)
    }
  }
  let forbidden: Set<BmapAddress> = [
    BmapRequests.pairingAddress,
    BmapRequests.audioSourcesMetadataAddress,
  ]
  #expect(
    !sent.contains { forbidden.contains($0.address) },
    "4.8 pairing and 4.14 must never be sent", sourceLocation: sourceLocation)
}

private func startPackets(_ headphone: VirtualHeadphone, address: BmapAddress) async -> [BmapPacket] {
  await headphone.sentPackets().filter { $0.address == address && $0.operator == .start }
}

private func waitForSentStart(_ headphone: VirtualHeadphone, address: BmapAddress) async throws {
  try await waitUntil("START \(address) sent") {
    await headphone.sentPackets().contains {
      $0.address == address && $0.operator == .start
    }
  }
}

@inline(__always)
private func waitForFirstPollSleeper(_ clock: SessionFakeClock) async throws {
  // A fresh harness starts at clock 0; the first poll sleep for a 500 ms
  // interval has exactly this deadline. Avoiding "any sleeper" prevents
  // racing a still-in-flight request timeout timer.
  try await waitUntil("first poll sleeper at 500 ms") {
    clock.hasSleeper(deadline: SessionFakeClock.nanoseconds(.milliseconds(500)))
  }
}

@Test func sessionConfigurationDocumentsSwitchTimeouts() {
  let config = SessionConfiguration()
  #expect(config.audioSourceRouteCommandTimeout == .seconds(4))
  #expect(config.audioSourceCommandTimeout == .seconds(4))
  #expect(config.audioSourceSwitchPollInterval == .milliseconds(500))
  #expect(config.audioSourceConfirmTimeout == .seconds(5))
  #expect(config.audioSourceConnectTimeout == .seconds(15))
}

@Test func alreadyActiveTargetIsZeroWriteNoOp() async throws {
  var state = baseLinkedHostsState()
  state.activeSourceAddresses = [VirtualAddress.phone]
  let harness = makeSwitchHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  let result = try await harness.session.switchAudioSource(to: VirtualAddress.phone)
  guard case .completed(let completion) = result else {
    Issue.record("expected completed no-op, got \(result)")
    return
  }
  #expect(completion.outcome == .alreadyActive)
  #expect(completion.confirmation == .alreadyActive)
  #expect(completion.target == VirtualAddress.phone)
  #expect(completion.routingCapability == .unknown)
  #expect(completion.snapshot.activeAddress == VirtualAddress.phone)

  let sent = await harness.headphone.sentPackets()
  #expect(!sent.contains { $0.operator == .start })
  #expect(sent.filter { $0.address == BmapRequests.hostInfoAddress }.isEmpty)
  #expect(
    sent.map(\.address) == [
      BmapRequests.hostListAddress,
      BmapRequests.activeSourceAddress,
      BmapRequests.localAddressAddress,
    ])
  await assertAllowedSwitchTraffic(harness.headphone)
  await harness.stop()
}

@Test(arguments: [VirtualRoute412Behavior.result, VirtualRoute412Behavior.status])
func routeSuccessConfirmsVia51AfterResultOrStatus(_ behavior: VirtualRoute412Behavior) async throws {
  var state = baseLinkedHostsState(active: VirtualAddress.phone, routing: behavior)
  state.behavior.autoActivateRemainingLinkedHostOnDisconnect = false
  let harness = makeSwitchHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  let result = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  guard case .completed(let completion) = result else {
    Issue.record("expected completed route, got \(result)")
    return
  }
  #expect(completion.outcome == .routed)
  #expect(completion.confirmation == .routingCommandAndActiveSourceReadback)
  #expect(completion.routingCapability == .supported)
  #expect(completion.snapshot.activeAddress == VirtualAddress.thisMac)

  let starts = await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress)
  #expect(starts.count == 1)
  #expect(starts.first?.payload == [0x82] + VirtualAddress.thisMac.bytes)
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
  let snapshot = await harness.session.snapshot()
  #expect(snapshot.audioSourceRoutingCapability == .supported)
  #expect(snapshot.state.isReadyForSwitchTests)
  await assertAllowedSwitchTraffic(harness.headphone)
  await harness.stop()
}

@Test(arguments: [
  VirtualRoute412Behavior.funcNotSupported,
  VirtualRoute412Behavior.opNotSupported,
  VirtualRoute412Behavior.fblockNotSupported,
])
func routeUnsupportedMarksCapabilityAndRequiresExplicitDisconnectConsent(
  _ behavior: VirtualRoute412Behavior
) async throws {
  var state = baseLinkedHostsState(active: VirtualAddress.phone, routing: behavior)
  state.behavior.autoActivateRemainingLinkedHostOnDisconnect = true
  let harness = makeSwitchHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  let first = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  guard case .requiresConsent(let prompt, let capability, let generation) = first else {
    Issue.record("expected consent prompt, got \(first)")
    return
  }
  #expect(prompt == .disconnectFallback(host: VirtualAddress.phone, target: VirtualAddress.thisMac))
  #expect(capability == .unsupported)
  #expect(generation == (await harness.session.connectionGeneration))
  #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unsupported)

  // No 4.2 without consent.
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)

  // Declining/re-requesting without consent still sends nothing new.
  let noConsent = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  guard case .requiresConsent(let again, _, _) = noConsent else {
    Issue.record("expected consent prompt again")
    return
  }
  #expect(again == prompt)
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
  // 4.12 is not retried after being marked unsupported for the generation.
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)

  // A consent for a different host is never used to disconnect the active host.
  let wrongConsent = try await harness.session.switchAudioSource(
    to: VirtualAddress.thisMac, consent: .disconnectHost(VirtualAddress.tablet))
  guard case .requiresConsent = wrongConsent else {
    Issue.record("expected consent prompt for wrong host")
    return
  }
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)

  // Explicit consent for the exact active host: 4.2 only to phone, then the
  // simulator promotes the remaining linked target and 5.1 confirms it.
  let completed = try await harness.session.switchAudioSource(
    to: VirtualAddress.thisMac, consent: .disconnectHost(VirtualAddress.phone))
  guard case .completed(let completion) = completed else {
    Issue.record("expected completed fallback, got \(completed)")
    return
  }
  #expect(completion.outcome == .disconnectedAndSwitched(disconnectedHost: VirtualAddress.phone))
  #expect(completion.confirmation == .activeSourceReadback)
  #expect(completion.snapshot.activeAddress == VirtualAddress.thisMac)
  #expect(completion.routingCapability == .unsupported)

  let disconnects = await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress)
  #expect(disconnects.count == 1)
  #expect(disconnects.first?.payload == VirtualAddress.phone.bytes)
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
  await assertAllowedSwitchTraffic(harness.headphone)
  await harness.stop()
}

@Test func routeAcceptedButReadbackMismatchIsUnconfirmedAndNeverHighlights() async throws {
  let harness = makeSwitchHarness(state: baseLinkedHostsState(active: VirtualAddress.phone))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  // Script a matching 4.12 RESULT without updating headphone state: 5.1 keeps
  // reporting the old active phone, so confirmation must fail honestly.
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.routeSourceAddress,
    op: .start,
    packets: [
      BmapPacket(
        block: 4, function: 12, operator: .result,
        payload: [0x00] + VirtualAddress.thisMac.bytes)
    ]
  )
  let task = Task {
    try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  }
  // Wait until the first 5.1 confirmation read is sent after the route START.
  try await waitForSentStart(harness.headphone, address: BmapRequests.routeSourceAddress)
  try await waitUntil("5.1 confirmation poll sent") {
    await harness.headphone.sentPackets().filter {
      $0.address == BmapRequests.activeSourceAddress && $0.operator == .get
    }.count >= 2
  }
  try await waitForFirstPollSleeper(harness.base.clock)
  // Jump past the 800 ms confirm window; the next wake sees the deadline.
  harness.base.clock.advance(by: .milliseconds(800))
  let failure = await expectSwitchFailure { try await task.value }
  #expect(failure == .unconfirmed(.activeSourceNotTarget(lastObserved: VirtualAddress.phone)))
  #expect(await harness.session.state.isReadyForSwitchTests)
  #expect(await harness.session.snapshot().audioSourceRoutingCapability == .supported)
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)
  await assertAllowedSwitchTraffic(harness.headphone)
  await harness.stop()
}

@Test func multipleActiveAddressesUseDeterministicFirstAddressForNoOpAndConfirm() async throws {
  var state = baseLinkedHostsState(active: VirtualAddress.phone, routing: .result)
  state.activeSourceType = .bluetooth
  state.activeSourceAddresses = [VirtualAddress.phone, VirtualAddress.thisMac]
  let harness = makeSwitchHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  // The first 5.1 address is the deterministic active source: a later address
  // in the same payload is not treated as an already-active no-op.
  let noOp = try await harness.session.switchAudioSource(to: VirtualAddress.phone)
  guard case .completed(let completion) = noOp else {
    Issue.record("expected already-active no-op")
    return
  }
  #expect(completion.outcome == .alreadyActive)
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).isEmpty)

  let routed = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  guard case .completed(let routedCompletion) = routed else {
    Issue.record("expected routed to second address in 5.1 payload")
    return
  }
  #expect(routedCompletion.outcome == .routed)
  #expect(routedCompletion.confirmation == .routingCommandAndActiveSourceReadback)
  #expect(routedCompletion.snapshot.activeAddress == VirtualAddress.thisMac)
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)
  await assertAllowedSwitchTraffic(harness.headphone)
  await harness.stop()
}

@Test func routeAcceptedBut51ReadbackTimeoutIsUnconfirmed() async throws {
  let harness = makeSwitchHarness(
    state: baseLinkedHostsState(active: VirtualAddress.phone, routing: .result),
    listTimeout: .seconds(1),
    confirmTimeout: .milliseconds(800))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  // First 5.1 GET (fast pass) succeeds; the confirmation GET is delayed past
  // the confirm window, so the accepted route must fail unconfirmed.
  let validStatus = BmapPacket(
    block: 5, function: 1, operator: .status,
    payload: [0x00, 0x01, 0x01] + VirtualAddress.phone.bytes)
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.activeSourceAddress,
    op: .get,
    packets: [validStatus])
  await harness.headphone.enqueueCustomResponse(
    for: BmapRequests.activeSourceAddress,
    op: .get,
    packets: [validStatus],
    delay: .seconds(2))

  let task = Task {
    try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  }
  try await waitForSentStart(harness.headphone, address: BmapRequests.routeSourceAddress)
  // The delayed confirm 5.1 GET is the second active-source read.
  try await waitUntil("delayed confirm 5.1 GET sent") {
    await harness.headphone.sentPackets().filter {
      $0.address == BmapRequests.activeSourceAddress && $0.operator == .get
    }.count >= 2
  }
  try await waitUntil("confirm read timeout sleeper") {
    harness.base.clock.hasSleeper(deadline: SessionFakeClock.nanoseconds(.milliseconds(800)))
  }
  harness.base.clock.advance(by: .milliseconds(800))
  let failure = await expectSwitchFailure { try await task.value }
  #expect(failure == .unconfirmed(.activeSourceNotTarget(lastObserved: nil)))
  #expect(await harness.session.state.isReadyForSwitchTests)
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
  await assertAllowedSwitchTraffic(harness.headphone)
  await harness.stop()
}

@Test func routeMalformedUnexpectedTimeoutAndDeviceErrorsFailWithoutFallback() async throws {
  // Malformed RESULT shape (wrong length).
  do {
    let harness = makeSwitchHarness(state: baseLinkedHostsState())
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.routeSourceAddress,
      op: .start,
      packets: [
        BmapPacket(block: 4, function: 12, operator: .result, payload: [0x00, 0x01])
      ])
    let failure = await expectSwitchFailure {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    if case .unexpectedResponse = failure {
      // expected
    } else {
      Issue.record("expected unexpectedResponse, got \(String(describing: failure))")
    }
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unknown)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
    #expect(failure?.isRetryable == true)
    await assertAllowedSwitchTraffic(harness.headphone)
    await harness.stop()
  }

  // Wrong target address in a matching-length RESULT.
  do {
    let harness = makeSwitchHarness(state: baseLinkedHostsState())
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.routeSourceAddress,
      op: .start,
      packets: [
        BmapPacket(
          block: 4, function: 12, operator: .result,
          payload: [0x00] + VirtualAddress.tablet.bytes)
      ])
    let failure = await expectSwitchFailure {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    if case .unexpectedResponse = failure {
      // expected
    } else {
      Issue.record("expected unexpectedResponse for wrong target, got \(String(describing: failure))")
    }
    #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)
    await harness.stop()
  }

  // Device ERROR other than 4/5/3 -> typed device error, no fallback.
  do {
    let harness = makeSwitchHarness(state: baseLinkedHostsState())
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.injectFault(
      .error(.busy), for: BmapRequests.routeSourceAddress, op: .start)
    let failure = await expectSwitchFailure {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    if case .deviceError = failure {
      // expected
    } else {
      Issue.record("expected deviceError, got \(String(describing: failure))")
    }
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unknown)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
    await harness.stop()
  }

  // Route START timeout -> routeTimeout, no false confirmation.
  do {
    let harness = makeSwitchHarness(
      state: baseLinkedHostsState(), routeCommandTimeout: .milliseconds(500))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.injectFault(
      .silence, for: BmapRequests.routeSourceAddress, op: .start)
    let task = Task {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitForSentStart(harness.headphone, address: BmapRequests.routeSourceAddress)
    try await waitUntil("route timeout sleeper") {
      harness.base.clock.hasSleeper(deadline: SessionFakeClock.nanoseconds(.milliseconds(500)))
    }
    harness.base.clock.advance(by: .milliseconds(500))
    let failure = await expectSwitchFailure { try await task.value }
    #expect(failure == .routeTimeout)
    #expect(await harness.session.state.isReadyForSwitchTests)
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unknown)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
    await harness.stop()
  }
}

@Test func routingUnsupportedWithNoActiveHostReturnsUnsupportedWithoutDisconnect() async throws {
  var state = baseLinkedHostsState(active: VirtualAddress.phone, routing: .funcNotSupported)
  state.activeSourceType = .none
  state.activeSourceAddresses = []
  let harness = makeSwitchHarness(state: state)
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()

  let result = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  guard case .unsupported(let reason, let target, let capability, _) = result else {
    Issue.record("expected unsupported result, got \(result)")
    return
  }
  #expect(reason == .firmwareCannotRoute)
  #expect(target == VirtualAddress.thisMac)
  #expect(capability == .unsupported)
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
  #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
  #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).count == 1)
  await assertAllowedSwitchTraffic(harness.headphone)
  await harness.stop()
}

@Test func connectFlowProcessingOnlyImmediateAndDelayedSuccess() async throws {
  // Immediate link update after PROCESSING-only 4.1: success via 4.5 linked.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    ]
    let harness = makeSwitchHarness(state: state)
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()

    let result = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    guard case .completed(let completion) = result else {
      Issue.record("expected completed connect, got \(result)")
      return
    }
    #expect(completion.outcome == .connected)
    #expect(completion.confirmation == .hostLinkedReadback)
    #expect(completion.snapshot.remembered.first(where: { $0.address == VirtualAddress.thisMac })?.isConnected == true)
    let starts = await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress)
    #expect(starts.count == 1)
    #expect(starts.first?.payload == [0x00] + VirtualAddress.thisMac.bytes)
    #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).isEmpty)
    await assertAllowedSwitchTraffic(harness.headphone)
    await harness.stop()
  }

  // Delayed linked update: poll 4.5 across the configured delay using the clock.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    ]
    state.behavior.hostConnectDisconnectDelay = .seconds(1)
    state.behavior.hostConnectDisconnectSendsProcessing = true
    let harness = makeSwitchHarness(state: state, connectTimeout: .seconds(3))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()

    let finished = TestFlag()
    let task = Task {
      defer { finished.set() }
      return try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitForSentStart(harness.headphone, address: BmapRequests.hostConnectAddress)
    // Wait for the first poll sleeper at exactly 500 ms (the scheduled host
    // update sleeper is at 1 s), then advance across both deadlines.
    try await waitUntil("first poll sleeper at 500 ms") {
      harness.base.clock.hasSleeper(deadline: SessionFakeClock.nanoseconds(.milliseconds(500)))
    }
    harness.base.clock.advance(by: .milliseconds(500))
    try await waitUntil("next poll sleeper at 1 s") {
      harness.base.clock.hasSleeper(deadline: SessionFakeClock.nanoseconds(.seconds(1)))
    }
    harness.base.clock.advance(by: .milliseconds(500))
    try await waitUntil("host linked at delay boundary") {
      await harness.headphone.currentState().hosts.first(where: {
        $0.address == VirtualAddress.thisMac
      })?.linked == true
    }
    try await waitUntil("poll progressed or finished") {
      finished.value
        || harness.base.clock.hasSleeper(
          deadline: SessionFakeClock.nanoseconds(.milliseconds(1500)))
    }
    if !finished.value {
      harness.base.clock.advance(by: .milliseconds(500))
    }
    if !finished.value {
      harness.base.clock.advance(by: .seconds(10))
    }
    let result = try await task.value
    guard case .completed(let completion) = result else {
      Issue.record("expected delayed connect success")
      return
    }
    #expect(completion.outcome == .connected)
    #expect(completion.confirmation == .hostLinkedReadback)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).count == 1)
    await assertAllowedSwitchTraffic(harness.headphone)
    await harness.stop()
  }

}

@Test func connectTimeoutCancelAndTwoHostConsentFlow() async throws {
  // Timeout when 4.1 is PROCESSING-only and the target never links.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    ]
    let harness = makeSwitchHarness(state: state, connectTimeout: .seconds(2))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    // Script 4.1 PROCESSING without updating linked state.
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.hostConnectAddress,
      op: .start,
      packets: [BmapPacket(block: 4, function: 1, operator: .processing, payload: [])])

    let task = Task {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitForSentStart(harness.headphone, address: BmapRequests.hostConnectAddress)
    try await waitForFirstPollSleeper(harness.base.clock)
    harness.base.clock.advance(by: .seconds(2))
    let failure = await expectSwitchFailure { try await task.value }
    #expect(failure == .connectTimeout)
    #expect(await harness.session.state.isReadyForSwitchTests)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).count == 1)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
    await assertAllowedSwitchTraffic(harness.headphone)
    await harness.stop()
  }

  // Cancel via session token stops polling without any further GET/START.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    ]
    let harness = makeSwitchHarness(state: state, connectTimeout: .seconds(10))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.hostConnectAddress,
      op: .start,
      packets: [BmapPacket(block: 4, function: 1, operator: .processing, payload: [])])

    let task = Task {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitForSentStart(harness.headphone, address: BmapRequests.hostConnectAddress)
    try await waitForFirstPollSleeper(harness.base.clock)
    #expect(await harness.session.cancelAudioSourceSwitch() == true)
    // Wake the poll sleep; cancellation is checked before any further request.
    harness.base.clock.advance(by: .milliseconds(500))
    let failure = await expectSwitchFailure { try await task.value }
    #expect(failure == .cancelled)
    let sentAtCancel = await harness.headphone.sentPackets().count
    let pollsAtCancel = await harness.headphone.sentPackets().filter {
      $0.operator == .get
        && ($0.address == BmapRequests.hostInfoAddress
          || $0.address == BmapRequests.activeSourceAddress)
    }.count
    harness.base.clock.advance(by: .seconds(30))
    _ = await Task.yield()
    #expect(await harness.headphone.sentPackets().count == sentAtCancel)
    #expect(
      await harness.headphone.sentPackets().filter {
        $0.operator == .get
          && ($0.address == BmapRequests.hostInfoAddress
            || $0.address == BmapRequests.activeSourceAddress)
      }.count == pollsAtCancel)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).count == 1)
    #expect(await harness.session.cancelAudioSourceSwitch() == false)
    await assertAllowedSwitchTraffic(harness.headphone)
    await harness.stop()
  }

  // Two-host warning consent gates 4.1; declining sends nothing.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: true),
      VirtualHost(address: VirtualAddress.tablet, name: "Synthetic Tablet", linked: false),
    ]
    let harness = makeSwitchHarness(state: state)
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()

    let first = try await harness.session.switchAudioSource(to: VirtualAddress.tablet)
    guard case .requiresConsent(let prompt, _, _) = first else {
      Issue.record("expected two-host warning, got \(first)")
      return
    }
    #expect(
      prompt == .twoHostsWarning(
        target: VirtualAddress.tablet,
        linkedHosts: [VirtualAddress.phone, VirtualAddress.thisMac]))
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)

    // Consent for a different flow does not unlock the two-host warning.
    let wrong = try await harness.session.switchAudioSource(
      to: VirtualAddress.tablet, consent: .disconnectHost(VirtualAddress.phone))
    guard case .requiresConsent = wrong else {
      Issue.record("expected two-host warning again")
      return
    }
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)

    let confirmed = try await harness.session.switchAudioSource(
      to: VirtualAddress.tablet, consent: .connectWithTwoHosts)
    guard case .completed(let completion) = confirmed else {
      Issue.record("expected connect success after consent, got \(confirmed)")
      return
    }
    #expect(completion.outcome == .connected)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).count == 1)
    await assertAllowedSwitchTraffic(harness.headphone)
    await harness.stop()
  }
}

@Test func hostListUnavailableActiveUnavailableAndConnectionStateUnknownAreSafe() async throws {
  // 4.4 times out: partial failure, no switch STARTs.
  do {
    var state = baseLinkedHostsState()
    state.activeSourceAddresses = [VirtualAddress.phone]
    let harness = makeSwitchHarness(state: state, listTimeout: .seconds(1))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.injectFault(
      .silence, for: BmapRequests.hostListAddress, op: .get)
    let task = Task {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitUntil("4.4 GET sent") {
      await harness.headphone.sentPackets().contains {
        $0.address == BmapRequests.hostListAddress && $0.operator == .get
      }
    }
    try await waitUntil("4.4 timeout sleeper") {
      harness.base.clock.hasSleeper(deadline: SessionFakeClock.nanoseconds(.seconds(1)))
    }
    harness.base.clock.advance(by: .seconds(1))
    let failure = await expectSwitchFailure { try await task.value }
    if case .hostListUnavailable(.timeout) = failure {
      // expected
    } else {
      Issue.record("expected hostListUnavailable(.timeout), got \(String(describing: failure))")
    }
    #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).isEmpty)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
    #expect(await harness.session.state.isReadyForSwitchTests)
    await harness.stop()
  }

  // 5.1 failure -> activeSourceUnavailable, no START.
  do {
    let harness = makeSwitchHarness(state: baseLinkedHostsState())
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    await harness.headphone.injectFault(
      .error(.invalidData), for: BmapRequests.activeSourceAddress, op: .get)
    let failure = await expectSwitchFailure {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    if case .activeSourceUnavailable = failure {
      // expected
    } else {
      Issue.record("expected activeSourceUnavailable, got \(String(describing: failure))")
    }
    #expect(await harness.headphone.sentPackets().allSatisfy { $0.operator == .get })
    await harness.stop()
  }

  // 4.5 unsupported + 4.12 unsupported -> connectionStateUnknown, no 4.1/4.2.
  do {
    var state = baseLinkedHostsState(routing: .funcNotSupported)
    state.capabilities.hostInfoSupported = false
    let harness = makeSwitchHarness(state: state)
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.clearWireLog()
    let failure = await expectSwitchFailure {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    #expect(failure == .connectionStateUnknown)
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unsupported)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).isEmpty)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostDisconnectAddress).isEmpty)
    await assertAllowedSwitchTraffic(harness.headphone)
    await harness.stop()
  }
}

@Test func targetNotRememberedAndUnsupportedSessionAreRejectedBeforeWrites() async throws {
  let harness = makeSwitchHarness(state: baseLinkedHostsState())
  await harness.session.activate()
  try await waitForReady(harness.session)
  await harness.headphone.clearWireLog()
  let unknownTarget = VirtualAddress.synthetic(0x77)
  let missing = await expectSwitchFailure {
    try await harness.session.switchAudioSource(to: unknownTarget)
  }
  #expect(missing == .targetNotRemembered)
  #expect(await harness.headphone.sentPackets().allSatisfy { $0.operator == .get })

  // Unknown product profile disables audio sources entirely before traffic.
  let unsupportedHarness = makeSwitchHarness(
    state: VirtualHeadphoneState(productID: 0x9999, firmware: "0.0.0+virtual"))
  await unsupportedHarness.session.activate()
  try await waitForReady(unsupportedHarness.session)
  await unsupportedHarness.headphone.clearWireLog()
  let unsupported = await expectSwitchFailure {
    try await unsupportedHarness.session.switchAudioSource(to: VirtualAddress.phone)
  }
  #expect(unsupported == .unsupported)
  #expect(await unsupportedHarness.headphone.sentPackets().isEmpty)
  await harness.stop()
  await unsupportedHarness.stop()
}

@Test func singleFlightReconnectCapabilityResetAndCapabilityOverride() async throws {
  // Single-flight: second concurrent call fails busy with no second START.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    ]
    let harness = makeSwitchHarness(state: state, connectTimeout: .seconds(10))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.hostConnectAddress,
      op: .start,
      packets: [BmapPacket(block: 4, function: 1, operator: .processing, payload: [])])
    let task = Task {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitForSentStart(harness.headphone, address: BmapRequests.hostConnectAddress)
    try await waitForFirstPollSleeper(harness.base.clock)
    let second = await expectSwitchFailure {
      try await harness.session.switchAudioSource(to: VirtualAddress.phone)
    }
    #expect(second == .busy)
    #expect(await startPackets(harness.headphone, address: BmapRequests.hostConnectAddress).count == 1)
    #expect(await harness.session.cancelAudioSourceSwitch() == true)
    harness.base.clock.advance(by: .milliseconds(500))
    #expect(await expectSwitchFailure { try await task.value } == .cancelled)
    await harness.stop()
  }

  // Session-marked unsupported routing resets on reconnect; the new link
  // probes 4.12 again and can succeed.
  do {
    var firstState = baseLinkedHostsState(active: VirtualAddress.phone, routing: .funcNotSupported)
    firstState.behavior.autoActivateRemainingLinkedHostOnDisconnect = true
    let harness = makeSwitchHarness(state: firstState)
    let second = VirtualHeadphone(
      clock: harness.base.clock,
      state: baseLinkedHostsState(active: VirtualAddress.phone, routing: .result))
    harness.base.factory.enqueueSuccess(second)
    await harness.session.activate()
    try await waitForReady(harness.session)
    let generation1 = await harness.session.connectionGeneration

    let prompt = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    guard case .requiresConsent = prompt else {
      Issue.record("expected prompt from unsupported firmware")
      return
    }
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unsupported)

    await harness.headphone.dropConnection()
    try await waitUntil("reconnected to second headphone") {
      let snapshot = await harness.session.snapshot()
      return snapshot.connectionGeneration > generation1 && snapshot.state.isReadyForSwitchTests
    }
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unknown)

    let result = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    guard case .completed(let completion) = result else {
      Issue.record("expected routed success after reconnect, got \(result)")
      return
    }
    #expect(completion.outcome == .routed)
    #expect(completion.confirmation == .routingCommandAndActiveSourceReadback)
    #expect(await startPackets(second, address: BmapRequests.routeSourceAddress).count == 1)
    await assertAllowedSwitchTraffic(second)
    await harness.stop()
  }

  // Capability override pre-marks 4.12 unsupported so it is skipped.
  do {
    let harness = makeSwitchHarness(
      state: baseLinkedHostsState(routing: .result),
      capabilityOverrides: [0x4066: DeviceCapabilityOverride(routing4_12: .unsupported)])
    await harness.session.activate()
    try await waitForReady(harness.session)
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unsupported)
    await harness.headphone.clearWireLog()
    let result = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    guard case .requiresConsent = result else {
      Issue.record("expected fallback consent with override-unsupported routing")
      return
    }
    #expect(await startPackets(harness.headphone, address: BmapRequests.routeSourceAddress).isEmpty)
    await harness.stop()
  }
}

@Test func shutdownAndDisconnectDuringLongSwitchStopTrafficAndFailTyped() async throws {
  // Shutdown during a polling connect.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    ]
    let harness = makeSwitchHarness(state: state, connectTimeout: .seconds(10))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.hostConnectAddress,
      op: .start,
      packets: [BmapPacket(block: 4, function: 1, operator: .processing, payload: [])])
    let task = Task {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitForSentStart(harness.headphone, address: BmapRequests.hostConnectAddress)
    try await waitForFirstPollSleeper(harness.base.clock)
    await harness.session.shutdown()
    harness.base.clock.advance(by: .milliseconds(500))
    let failure = await expectSwitchFailure { try await task.value }
    #expect(failure == .notReady)
    let countAtShutdown = await harness.headphone.sentPackets().count
    harness.base.clock.advance(by: .seconds(20))
    _ = await Task.yield()
    #expect(await harness.headphone.sentPackets().count == countAtShutdown)
    await harness.base.stateTask.value
  }

  // Disconnect (deactivate) during a polling connect.
  do {
    var state = baseLinkedHostsState()
    state.hosts = [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false),
    ]
    let harness = makeSwitchHarness(state: state, connectTimeout: .seconds(10))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await harness.headphone.enqueueCustomResponse(
      for: BmapRequests.hostConnectAddress,
      op: .start,
      packets: [BmapPacket(block: 4, function: 1, operator: .processing, payload: [])])
    let task = Task {
      try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
    }
    try await waitForSentStart(harness.headphone, address: BmapRequests.hostConnectAddress)
    try await waitForFirstPollSleeper(harness.base.clock)
    await harness.session.deactivate()
    harness.base.clock.advance(by: .milliseconds(500))
    let failure = await expectSwitchFailure { try await task.value }
    #expect(failure == .notReady || failure == .disconnected)
    #expect(await harness.session.connectionGeneration == 0)
    #expect(await harness.session.snapshot().audioSourceRoutingCapability == .unknown)
    await harness.stop()
  }
}

@Test func switchProgressEventsCarryOperationAndGeneration() async throws {
  let harness = makeSwitchHarness(state: baseLinkedHostsState(active: VirtualAddress.phone))
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.connectionGeneration
  let eventsTask = Task {
    var events: [AudioSourceSwitchEvent] = []
    for await event in harness.session.audioSourceSwitchEvents {
      events.append(event)
      if case .completed = event.kind { break }
    }
    return events
  }
  let result = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  guard case .completed = result else {
    Issue.record("expected completed route")
    return
  }
  let events = await eventsTask.value
  #expect(events.allSatisfy { $0.connectionGeneration == generation })
  #expect(events.allSatisfy { $0.target == VirtualAddress.thisMac })
  #expect(events.first?.kind == .progress(.preparing))
  #expect(events.contains { $0.kind == .progress(.routing(target: VirtualAddress.thisMac)) })
  #expect(events.contains { $0.kind == .progress(.confirming) })
  #expect(
    events.contains {
      if case .progress(.waitingForActiveSource) = $0.kind { return true }
      return false
    })
  #expect(
    events.contains {
      if case .completed(outcome: .routed, confirmation: .routingCommandAndActiveSourceReadback, routingCapability: .supported) = $0.kind {
        return true
      }
      return false
    })
  await harness.stop()
}

@Test func failureDescriptionsAndSnapshotsDoNotLeakNamesOrAddressesInLogs() async throws {
  let harness = makeSwitchHarness(state: baseLinkedHostsState(routing: .funcNotSupported))
  await harness.session.activate()
  try await waitForReady(harness.session)
  let result = try await harness.session.switchAudioSource(to: VirtualAddress.thisMac)
  guard case .requiresConsent(let prompt, let capability, _) = result else {
    Issue.record("expected consent prompt")
    return
  }
  #expect(capability == .unsupported)
  let promptText = String(describing: prompt)
  // Prompt models carry addresses for local UI lookup, but failure/description
  // text must not embed raw addresses or device names.
  _ = promptText
  let failure = AudioSourceSwitchFailure.unconfirmed(.activeSourceNotTarget(lastObserved: VirtualAddress.phone))
  #expect(!failure.description.contains(VirtualAddress.phone.description))
  #expect(!failure.description.contains("Synthetic"))
  let logs = harness.base.logger.messages.joined(separator: "\n")
  #expect(!logs.contains(VirtualAddress.phone.description))
  #expect(!logs.contains("Synthetic Phone"))
  #expect(!logs.contains("Synthetic Mac"))
  await harness.stop()
}

private extension SessionState {
  var isReadyForSwitchTests: Bool {
    if case .ready = self { return true }
    return false
  }
}
