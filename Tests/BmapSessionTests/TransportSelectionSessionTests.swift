import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import BmapSession

// MARK: - Pure policy truth table

@Test func transportSelectionPolicyTruthTableNeverUsesRFCOMMWhenDisabled() {
  let disabled = TransportSelectionPolicy(allowClassicFallback: false)
  #expect(disabled.attempts == [.bluetoothLE])
  #expect(!disabled.usesClassicRFCOMM)
  #expect(
    !TransportSelectionPolicy(
      allowClassicFallback: false, explicitClassicOnly: true
    ).usesClassicRFCOMM)
  #expect(
    TransportSelectionPolicy(allowClassicFallback: false, explicitClassicOnly: true).attempts
      == [.bluetoothLE])

  let enabled = TransportSelectionPolicy(allowClassicFallback: true)
  #expect(enabled.attempts == [.bluetoothLE, .classicRFCOMM])
  #expect(enabled.shouldTryClassicAfter(.headphonesNotFound))
  #expect(enabled.shouldTryClassicAfter(.connectionFailed("ble failed")))
  #expect(enabled.shouldTryClassicAfter(.bluetoothUnsupported))
  #expect(enabled.shouldTryClassicAfter(.timeout(operation: "connect")))
  #expect(!enabled.shouldTryClassicAfter(.cancelled))
  #expect(!enabled.shouldTryClassicAfter(.classicChannelBusy))

  let explicit = TransportSelectionPolicy(
    allowClassicFallback: true, explicitClassicOnly: true)
  #expect(explicit.attempts == [.classicRFCOMM])
  #expect(explicit.usesClassicRFCOMM)
  #expect(!explicit.shouldTryClassicAfter(.connectionFailed("x")))

  #expect(TransportKind(transport: "ble") == .bluetoothLE)
  #expect(TransportKind(transport: "rfcomm") == .classicRFCOMM)
  #expect(TransportKind(transport: nil) == .unknown)
  #expect(TransportKind(transport: "other") == .unknown)
}

@Test func classicConnectionErrorMapsToTypedFallbackFailure() {
  #expect(HeadphoneConnectionError.classicChannelBusy.classicFailure == .channelBusy)
  #expect(HeadphoneConnectionError.classicNotPaired.classicFailure == .notPaired)
  #expect(
    HeadphoneConnectionError.classicConnectionRefused("busy")
      .classicFailure == .connectionRefused("busy"))
  #expect(HeadphoneConnectionError.bluetoothOff.classicFailure == nil)
}

// MARK: - HeadphoneSession fallback selection

private func makeFallbackConfiguration() -> SessionConfiguration {
  SessionConfiguration(
    connectTimeout: .seconds(2),
    probeTimeout: .seconds(1),
    batteryTimeout: .seconds(1),
    modeReadTimeout: .seconds(1),
    modeSwitchTimeout: .seconds(1),
    modeConfirmReadTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600)
  )
}

private struct FallbackHarness {
  let clock: SessionFakeClock
  let primary: FakeConnectionFactory
  let classic: FakeConnectionFactory
  let session: HeadphoneSession
}

private func makeFallbackHarness(
  fallbackEnabled: Bool,
  classicFactoryEnabled: Bool = true
) -> FallbackHarness {
  let clock = SessionFakeClock()
  let primary = FakeConnectionFactory(clock: clock)
  let classic = FakeConnectionFactory(clock: clock)
  let session = HeadphoneSession(
    connectionFactory: primary,
    classicConnectionFactory: classicFactoryEnabled ? classic : nil,
    classicFallbackEnabled: fallbackEnabled,
    clock: clock,
    configuration: makeFallbackConfiguration(),
    logger: NoopSessionLogger()
  )
  return FallbackHarness(clock: clock, primary: primary, classic: classic, session: session)
}

private func virtualRFCOMMTransport() -> VirtualHeadphone {
  VirtualHeadphone()
}

private let rfcommDiagnostics = LinkDiagnostics(
  transport: "rfcomm",
  characteristicRole: "rfcomm-channel-2",
  discoveryPath: "pairedSPP/fallback-2",
  advertisedName: "QuietComfort Ultra"
)

@Test func fallbackDisabledMakesZeroClassicAttemptsWhenBLEFails() async throws {
  let harness = makeFallbackHarness(fallbackEnabled: false)
  harness.primary.enqueueFailure(HeadphoneConnectionError.timeout(operation: "connect"))

  await harness.session.activate()
  // First attempt fails transiently; session schedules one immediate retry.
  try await waitUntil("two primary attempts") { harness.primary.callCount == 2 }
  #expect(harness.classic.callCount == 0)
  #expect(await harness.session.lastFallbackFailure == nil)

  // No classic attempt even after the backoff/retry machinery or explicit
  // request when fallback is disabled. Wait for the 1 s backoff sleeper (not
  // the 3600 s idle-timer sleeper installed at activation).
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.nanoseconds(.seconds(1)))
  await harness.session.connectViaClassic()
  #expect(harness.classic.callCount == 0)

  // Next automatic retry still uses BLE only.
  harness.clock.advance(by: .seconds(1))
  try await waitForFactoryCallCount(harness.primary, 3)
  #expect(harness.classic.callCount == 0)
  await harness.session.shutdown()
}

@Test func fallbackEnabledTriesBLEThenRFCOMMAndReadsBatteryModeAndSwitchesMode() async throws {
  let harness = makeFallbackHarness(fallbackEnabled: true)
  harness.primary.enqueueFailure(HeadphoneConnectionError.headphonesNotFound)
  let virtual = virtualRFCOMMTransport()
  harness.classic.enqueueSuccess(virtual, diagnostics: rfcommDiagnostics)

  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(harness.primary.callCount == 1)
  #expect(harness.classic.callCount == 1)
  #expect(harness.primary.callTimes == [0])
  #expect(harness.classic.callTimes == [0])  // fallback is immediate after primary failure

  let snapshot = await harness.session.snapshot()
  #expect(snapshot.transportKind == .classicRFCOMM)
  #expect(snapshot.deviceInfo?.diagnostics.transport == "rfcomm")
  #expect(snapshot.lastFallbackFailure == nil)
  #expect(snapshot.connectionGeneration == 1)

  // Same protocol/session logic works over the RFCOMM transport.
  let battery = try await harness.session.readBattery()
  #expect(battery.records.first?.percentValue == 80)
  let mode = try await harness.session.readMode()
  #expect(mode.mode == .quiet)
  let switched = try await harness.session.selectMode(index: 2)
  #expect(switched.mode == .immersion)
  #expect(try await harness.session.readMode().mode == .immersion)

  await harness.session.shutdown()
}

@Test func fallbackEnabledSurfacesBusyRefusedNotPairedAsTerminalTypedFailuresWithoutRetryLoop()
  async throws
{
  let cases: [(HeadphoneConnectionError, ClassicFallbackFailure)] = [
    (.classicChannelBusy, .channelBusy),
    (.classicConnectionRefused("refused"), .connectionRefused("refused")),
    (.classicNotPaired, .notPaired),
  ]

  for (classicError, expectedFailure) in cases {
    let harness = makeFallbackHarness(fallbackEnabled: true)
    harness.primary.enqueueFailure(HeadphoneConnectionError.headphonesNotFound)
    harness.classic.enqueueFailure(classicError)

    await harness.session.activate()
    try await waitForState(harness.session, "failed classic fallback") { state in
      state == .failed(.classicFallback(expectedFailure))
    }
    let snapshot = await harness.session.snapshot()
    #expect(snapshot.lastFallbackFailure == expectedFailure)
    #expect(snapshot.lastError == .classicFallbackFailed(expectedFailure))
    #expect(snapshot.transportKind == .unknown)
    #expect(harness.primary.callCount == 1)
    #expect(harness.classic.callCount == 1)

    // Terminal failed classification stops automatic reconnect loops even
    // after advancing the fake clock well past reconnect delays.
    harness.clock.advance(by: .seconds(120))
    await Task.yield()
    #expect(harness.primary.callCount == 1)
    #expect(harness.classic.callCount == 1)
    #expect(await harness.session.state == .failed(.classicFallback(expectedFailure)))

    await harness.session.shutdown()
  }
}

@Test func primaryCancellationDoesNotTriggerClassicFallback() async throws {
  let harness = makeFallbackHarness(fallbackEnabled: true)
  harness.primary.enqueueFailure(HeadphoneConnectionError.cancelled)

  await harness.session.activate()
  try await waitForState(harness.session, "failed cancelled") { state in
    state == .failed(.connectionFailed("cancelled"))
  }
  #expect(harness.classic.callCount == 0)
  #expect(await harness.session.lastFallbackFailure == nil)
  await harness.session.shutdown()
}

@Test func explicitClassicConnectAttemptsRFCOMMOnlyAndRequiresFallbackEnabled() async throws {
  // Disabled: ignored, zero attempts.
  let disabled = makeFallbackHarness(fallbackEnabled: false)
  disabled.primary.enqueueFailure(HeadphoneConnectionError.bluetoothOff)
  await disabled.session.activate()
  try await waitForState(disabled.session, "unavailable bluetooth off") {
    $0 == .unavailable(.bluetoothOff)
  }
  let primaryBefore = disabled.primary.callCount
  await disabled.session.connectViaClassic()
  #expect(disabled.primary.callCount == primaryBefore)
  #expect(disabled.classic.callCount == 0)
  await disabled.session.shutdown()

  // Enabled: explicit action connects RFCOMM only, no BLE attempt.
  let enabled = makeFallbackHarness(fallbackEnabled: true)
  let virtual = virtualRFCOMMTransport()
  enabled.classic.enqueueSuccess(virtual, diagnostics: rfcommDiagnostics)
  await enabled.session.connectViaClassic()
  try await waitForReady(enabled.session)
  #expect(enabled.primary.callCount == 0)
  #expect(enabled.classic.callCount == 1)
  #expect(await enabled.session.snapshot().transportKind == .classicRFCOMM)

  // Explicit Classic from an existing BLE-ready link replaces it; next
  // activation/reconnect returns to the BLE-first policy.
  await enabled.session.setClassicFallbackEnabled(false)
  await enabled.session.shutdown()
}

@Test func preferenceSwitchAppliesOnNextActivationOrReconnectAndKeepsGenerationGuards()
  async throws
{
  let harness = makeFallbackHarness(fallbackEnabled: false)
  let bleTransport = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.primary.enqueueSuccess(bleTransport, diagnostics: LinkDiagnostics(transport: "ble"))
  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(await harness.session.snapshot().transportKind == .bluetoothLE)
  #expect(await harness.session.connectionGeneration == 1)

  // Enabling fallback does not disrupt the active link; it applies on the next
  // reconnect attempt.
  await harness.session.setClassicFallbackEnabled(true)
  #expect(await harness.session.snapshot().transportKind == .bluetoothLE)
  #expect(isReady(await harness.session.state))

  // Drop the BLE link: immediate reconnect goes BLE first (fails), then Classic
  // succeeds, with a new generation.
  await bleTransport.drop()
  harness.primary.enqueueFailure(HeadphoneConnectionError.headphonesNotFound)
  let classicVirtual = virtualRFCOMMTransport()
  harness.classic.enqueueSuccess(classicVirtual, diagnostics: rfcommDiagnostics)
  try await waitUntil("reconnected over classic") { harness.classic.callCount == 1 }
  try await waitUntil("ready generation 2") {
    if case .ready = await harness.session.state {
      return await harness.session.connectionGeneration == 2
    }
    return false
  }
  let snapshot = await harness.session.snapshot()
  #expect(snapshot.transportKind == .classicRFCOMM)
  #expect(harness.primary.callCount == 2)
  #expect(harness.classic.callCount == 1)
  #expect(snapshot.connectionGeneration == 2)

  // Disabling while connected does not tear down the active link; the next
  // reconnect is BLE-only with zero classic attempts.
  await harness.session.setClassicFallbackEnabled(false)
  #expect(await harness.session.snapshot().transportKind == .classicRFCOMM)
  let bleReplacement = SessionFakeTransport(productID: 0x4066, firmware: "1.0.0")
  harness.primary.enqueueSuccess(bleReplacement, diagnostics: LinkDiagnostics(transport: "ble"))
  await classicVirtual.dropConnection()
  try await waitUntil("ready generation 3 over BLE") {
    if case .ready = await harness.session.state {
      return await harness.session.connectionGeneration == 3
    }
    return false
  }
  let reconnected = await harness.session.snapshot()
  #expect(reconnected.transportKind == .bluetoothLE)
  #expect(harness.classic.callCount == 1)
  #expect(harness.primary.callCount == 3)
  await harness.session.shutdown()
}
