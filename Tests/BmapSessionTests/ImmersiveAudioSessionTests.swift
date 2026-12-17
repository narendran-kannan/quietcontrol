import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

private func immersiveHarness(
  state: VirtualHeadphoneState = .qcUltraGen1,
  capabilityOverrides: [UInt16: DeviceCapabilityOverride] = [:],
  readTimeout: Duration = .seconds(1),
  writeTimeout: Duration = .seconds(1)
) -> (harness: SessionHarness, headphone: VirtualHeadphone) {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(1),
      modeReadTimeout: .seconds(1),
      modeSwitchTimeout: .seconds(2),
      modeConfirmReadTimeout: .seconds(1),
      drainWindow: .zero,
      idleTimeout: .seconds(3600),
      immersiveReadTimeout: readTimeout,
      immersiveWriteTimeout: writeTimeout
    ),
    capabilityOverrides: capabilityOverrides
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: state)
  harness.factory.enqueueSuccess(headphone)
  return (harness, headphone)
}

private func gen1State(
  mode: UInt8 = 2,
  spatial: SpatialAudioSetting = .off,
  configure: (inout VirtualImmersiveConfiguration) -> Void = { _ in }
) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.currentMode = mode
  state.immersive.gen1Spatial = spatial
  configure(&state.immersive)
  return state
}

private func gen2State(
  mode: UInt8 = 2,
  settings: AudioModesSettings = AudioModesSettings(
    cnc: 3, autoCNC: 0, spatial: .off, windBlock: 2, anc: 1),
  configure: (inout VirtualImmersiveConfiguration) -> Void = { _ in }
) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraGen2
  state.currentMode = mode
  state.immersive.liveSettings = settings
  configure(&state.immersive)
  return state
}

private let gen2WritesOverride: [UInt16: DeviceCapabilityOverride] = [
  0x4082: DeviceCapabilityOverride(immersiveWritesEnabled: true)
]

private func expectImmersiveFailure<T>(
  _ body: () async throws -> T
) async -> ImmersiveAudioFailure? {
  do {
    _ = try await body()
    Issue.record("expected ImmersiveAudioFailure")
    return nil
  } catch {
    return ImmersiveAudioFailure.map(error)
  }
}

private func gen1Status(_ payload: [UInt8]) -> BmapPacket {
  BmapPacket(block: 5, function: 15, operator: .status, payload: payload)
}

private func gen2Status(_ payload: [UInt8]) -> BmapPacket {
  BmapPacket(block: 31, function: 10, operator: .status, payload: payload)
}

private func modeStatus(_ payload: [UInt8]) -> BmapPacket {
  BmapPacket(block: 31, function: 3, operator: .status, payload: payload)
}

// MARK: - Capability/write profile gating

@Test func immersiveCapabilityProfilesGateGen2AndUnknownByDefaultAndAllowOverride() {
  let gen1 = DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: "1.0")
  #expect(gen1.immersivePath == .spatialAudio5_15)
  #expect(gen1.immersiveWriteProfile == .spatialAudio5_15)
  #expect(gen1.immersiveWritesEnabled)
  #expect(gen1.supportsImmersiveWrites)
  #expect(gen1.supportsImmersiveRead)

  for productID: UInt16 in [0x4082, 0x4062] {
    let gen2 = DeviceCapabilityResolver.resolve(productID: productID, firmware: "2.0")
    #expect(gen2.immersivePath == .audioModesSettings31_10)
    #expect(gen2.immersiveWriteProfile == .audioModesSettings31_10)
    #expect(gen2.immersiveWritesEnabled == false)
    #expect(gen2.supportsImmersiveWrites == false)
    #expect(gen2.supportsImmersiveRead)

    let enabled = DeviceCapabilityResolver.resolve(
      productID: productID,
      firmware: "2.0",
      override: DeviceCapabilityOverride(immersiveWritesEnabled: true)
    )
    #expect(enabled.immersiveWritesEnabled)
    #expect(enabled.supportsImmersiveWrites)

    let readOnly = DeviceCapabilityResolver.resolve(
      productID: productID,
      firmware: "2.0",
      override: DeviceCapabilityOverride(immersiveWritesEnabled: false)
    )
    #expect(readOnly.supportsImmersiveWrites == false)
  }

  let unknown = DeviceCapabilityResolver.resolve(productID: 0x9999, firmware: "1.0")
  #expect(unknown.immersivePath == .none)
  #expect(unknown.immersiveWriteProfile == .none)
  #expect(unknown.immersiveWritesEnabled == false)
  #expect(unknown.supportsImmersiveWrites == false)
  #expect(unknown.supportsImmersiveRead == false)

  // A path/profile mismatch must never allow writes even if the boolean gate
  // was enabled by an override.
  let mismatched = DeviceCapabilityResolver.resolve(
    productID: 0x4066,
    firmware: "1.0",
    override: DeviceCapabilityOverride(
      immersivePath: .audioModesSettings31_10,
      immersiveWritesEnabled: true
    )
  )
  #expect(mismatched.immersiveWritesEnabled)
  #expect(mismatched.supportsImmersiveWrites == false)

  let gen1Disabled = DeviceCapabilityResolver.resolve(
    productID: 0x4066,
    firmware: "1.0",
    override: DeviceCapabilityOverride(immersiveWritesEnabled: false)
  )
  #expect(gen1Disabled.supportsImmersiveWrites == false)
  #expect(gen1Disabled.supportsImmersiveRead)
}

// MARK: - Gen 1 reads

@Test func gen1ReadsOffStillMotionAndRejectsEmptyShortUnknownAndErrorPayloads() async throws {
  let (harness, headphone) = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  #expect(await expectImmersiveFailure { try await harness.session.readImmersive() } == .notReady)

  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.snapshot().connectionGeneration

  for setting: SpatialAudioSetting in [.off, .still, .motion] {
    await headphone.updateState { $0.immersive.gen1Spatial = setting }
    let result = try await harness.session.readImmersive()
    #expect(result.path == .spatialAudio5_15)
    #expect(result.connectionGeneration == generation)
    #expect(result.spatial == setting)
    #expect(result.liveSettings == nil)
    #expect(result.rawPayload == [setting.rawValue])
    #expect(result.effectiveSpatial == setting)
    #expect(await headphone.sentBytes().last == [0x05, 0x0F, 0x01, 0x00])
  }

  await headphone.enqueueCustomResponse(
    for: BmapRequests.spatialGen1Address, op: .get, packet: gen1Status([]))
  #expect(
    await expectImmersiveFailure { try await harness.session.readImmersive() }
      == .invalidPayloadLength(field: "spatial audio", expected: 1, actual: 0)
  )

  await headphone.enqueueCustomResponse(
    for: BmapRequests.spatialGen1Address, op: .get, packet: gen1Status([1, 2]))
  #expect(
    await expectImmersiveFailure { try await harness.session.readImmersive() }
      == .invalidPayloadLength(field: "spatial audio", expected: 1, actual: 2)
  )

  await headphone.enqueueCustomResponse(
    for: BmapRequests.spatialGen1Address, op: .get, packet: gen1Status([3]))
  #expect(
    await expectImmersiveFailure { try await harness.session.readImmersive() }
      == .unsupportedSpatialValue(3)
  )

  await headphone.injectFault(.error(.busy), for: BmapRequests.spatialGen1Address, op: .get)
  let errorFailure = await expectImmersiveFailure { try await harness.session.readImmersive() }
  guard case .deviceError(let detail)? = errorFailure else {
    Issue.record("expected deviceError, got \(String(describing: errorFailure))")
    await harness.stop()
    return
  }
  #expect(detail.contains("Busy"))

  // Timeout maps to typed timeout and leaves the ready session intact.
  await headphone.injectFault(.silence, for: BmapRequests.spatialGen1Address, op: .get)
  let timedOut = Task { try await harness.session.readImmersive() }
  try await waitUntil("gen1 read timeout registered") {
    guard harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(1)) else { return false }
    return await headphone.sentPackets().last?.address == BmapRequests.spatialGen1Address
  }
  harness.clock.advance(by: .seconds(1))
  #expect(await expectImmersiveFailure { try await timedOut.value } == .timeout)
  #expect(isReady(await harness.session.state))
  await harness.stop()
}

// MARK: - Read-only resolution / 0xFF

@Test func gen1ResolveCurrentModeMapsEveryModeReadOnlyAndOnlyResolvesSupportedZeroFF() async throws {
  let (harness, headphone) = immersiveHarness(state: gen1State(mode: 0, spatial: .off))
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.snapshot().connectionGeneration

  for mode: ListeningMode in [.quiet, .aware, .cinema, .custom(5), .unknown(200)] {
    await headphone.updateState { $0.currentMode = mode.rawValue }
    await headphone.clearWireLog()
    let resolution = try await harness.session.resolveImmersiveMode()
    #expect(resolution.mode == mode)
    #expect(resolution.path == .spatialAudio5_15)
    #expect(resolution.connectionGeneration == generation)
    #expect(resolution.reading == nil)
    #expect(resolution.resolvedModifiedSpatial == nil)
    #expect(resolution.isEffectiveImmersion == false)
    let packets = await headphone.sentPackets()
    #expect(packets.count == 1)
    #expect(packets.allSatisfy { $0.address == BmapRequests.currentModeAddress && $0.operator == .get })
  }

  // Preset Immersion reads 5.15 read-only (off/still/motion honestly).
  for setting: SpatialAudioSetting in [.off, .still, .motion] {
    await headphone.updateState {
      $0.currentMode = 2
      $0.immersive.gen1Spatial = setting
    }
    await headphone.clearWireLog()
    let resolution = try await harness.session.resolveImmersiveMode()
    #expect(resolution.mode == .immersion)
    #expect(resolution.reading?.spatial == setting)
    #expect(resolution.isEffectiveImmersion)
    #expect(resolution.effectiveSpatial == setting)
    #expect(resolution.readFailure == nil)
    let packets = await headphone.sentPackets()
    #expect(packets.map(\.operator) == [.get, .get])
    #expect(
      packets.map(\.address)
        == [BmapRequests.currentModeAddress, BmapRequests.spatialGen1Address])
  }

  // 0xFF + Still/Motion resolves as modified Immersion, read-only.
  for setting: SpatialAudioSetting in [.still, .motion] {
    await headphone.updateState {
      $0.currentMode = 0xFF
      $0.immersive.gen1Spatial = setting
    }
    await headphone.clearWireLog()
    let resolution = try await harness.session.resolveImmersiveMode()
    #expect(resolution.mode == .liveModified)
    #expect(resolution.resolvedModifiedSpatial == setting)
    #expect(resolution.isModifiedImmersion)
    #expect(resolution.isEffectiveImmersion)
    #expect(resolution.readFailure == nil)
    let packets = await headphone.sentPackets()
    #expect(packets.count == 2)
    #expect(packets.allSatisfy { $0.operator == .get })
  }

  // 0xFF + Off is NOT a confirmed Immersion preset.
  await headphone.updateState {
    $0.currentMode = 0xFF
    $0.immersive.gen1Spatial = .off
  }
  await headphone.clearWireLog()
  let off = try await harness.session.resolveImmersiveMode()
  #expect(off.mode == .liveModified)
  #expect(off.resolvedModifiedSpatial == nil)
  #expect(off.isModifiedImmersion == false)
  #expect(off.isEffectiveImmersion == false)
  #expect(off.reading?.spatial == .off)
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })

  // 0xFF + unknown/unsupported spatial is classified as unsupported, not a preset.
  await headphone.updateState {
    $0.currentMode = 0xFF
    $0.immersive.gen1Spatial = .unsupported(3)
  }
  await headphone.clearWireLog()
  let unsupported = try await harness.session.resolveImmersiveMode()
  #expect(unsupported.mode == .liveModified)
  #expect(unsupported.resolvedModifiedSpatial == nil)
  #expect(unsupported.isModifiedImmersion == false)
  #expect(unsupported.readFailure == .unsupportedSpatialValue(3))
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })

  // Resolve never sends SETGET/START for any case.
  let allSent = await headphone.sentPackets()
  #expect(allSent.allSatisfy { $0.operator == .get })
  await harness.stop()
}

// MARK: - Gen 1 guarded set

@Test func gen1SetStillAndMotionConfirmsExactWireBytesReadbackAndMode() async throws {
  let (harness, headphone) = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  await harness.session.activate()
  try await waitForReady(harness.session)
  let generation = await harness.session.snapshot().connectionGeneration

  await headphone.clearWireLog()
  let still = try await harness.session.setImmersive(.still)
  #expect(still.target == .still)
  #expect(still.path == .spatialAudio5_15)
  #expect(still.connectionGeneration == generation)
  #expect(still.initialMode == .immersion)
  #expect(still.modeAfter == .immersion)
  #expect(still.startedFromLiveModified == false)
  #expect(still.readingAfter?.spatial == .still)
  #expect(await headphone.currentState().immersive.gen1Spatial == .still)
  #expect(await headphone.currentState().currentMode == 2)

  var packets = await headphone.sentPackets()
  #expect(packets.map(\.operator) == [.get, .get, .setGet, .get, .get])
  #expect(
    packets.map(\.address)
      == [
        BmapRequests.currentModeAddress,
        BmapRequests.spatialGen1Address,
        BmapRequests.spatialGen1Address,
        BmapRequests.spatialGen1Address,
        BmapRequests.currentModeAddress,
      ])
  let setGetIndex = packets.firstIndex { $0.operator == .setGet }!
  let rawBytes = await headphone.sentBytes()
  #expect(rawBytes[setGetIndex] == [0x05, 0x0F, 0x02, 0x01, 0x01])
  #expect(packets.filter { $0.operator == .setGet }.count == 1)

  await headphone.clearWireLog()
  let motion = try await harness.session.setImmersive(.motion)
  #expect(motion.target == .motion)
  #expect(motion.readingAfter?.spatial == .motion)
  #expect(await headphone.currentState().immersive.gen1Spatial == .motion)
  #expect(await headphone.currentState().currentMode == 2)
  packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .setGet }.count == 1)
  let motionBytes = await headphone.sentBytes()
  #expect(motionBytes[setGetIndex] == [0x05, 0x0F, 0x02, 0x01, 0x02])
  await harness.stop()
}

@Test func gen1SetRefusedWhenNotImmersionNotReadyWritesDisabledOrNoPathWithZeroWrites() async throws {
  // Not ready -> notReady, zero packets.
  var (harness, headphone) = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) } == .notReady)
  #expect(await headphone.sentPackets().isEmpty)
  await harness.stop()

  // Quiet / Aware / unresolved 0xFF + Off refuse before any write.
  for mode: UInt8 in [0, 1] {
    (harness, headphone) = immersiveHarness(state: gen1State(mode: mode, spatial: .off))
    await harness.session.activate()
    try await waitForReady(harness.session)
    await headphone.clearWireLog()
    let failure = await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
    #expect(failure == .notInImmersion)
    let packets = await headphone.sentPackets()
    #expect(packets.filter { $0.operator == .setGet }.isEmpty)
    #expect(packets.allSatisfy { $0.operator == .get })
    #expect(await headphone.currentState().immersive.gen1Spatial == .off)
    await harness.stop()
  }

  // 0xFF + Off is read-only unresolvable and cannot write.
  (harness, headphone) = immersiveHarness(state: gen1State(mode: 0xFF, spatial: .off))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .notInImmersion)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
  #expect(await headphone.currentState().immersive.gen1Spatial == .off)
  await harness.stop()

  // 0xFF + unsupported spatial fails the strict read and never writes.
  (harness, headphone) = immersiveHarness(
    state: gen1State(mode: 0xFF, spatial: .unsupported(9)))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .unsupportedSpatialValue(9))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
  await harness.stop()

  // Writes disabled by profile: zero writes (not even reads), read-only still works.
  (harness, headphone) = immersiveHarness(
    state: gen1State(mode: 2, spatial: .still),
    capabilityOverrides: [0x4066: DeviceCapabilityOverride(immersiveWritesEnabled: false)]
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.motion) }
      == .writesDisabled)
  #expect(await headphone.sentPackets().isEmpty)
  #expect(await headphone.currentState().immersive.gen1Spatial == .still)
  let read = try await harness.session.readImmersive()
  #expect(read.spatial == .still)
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })
  await harness.stop()

  // Unknown product `.none`: no path, no writes.
  let unknownState = VirtualHeadphoneState.preset(productID: 0x9999)
  var withMode = unknownState
  withMode.currentMode = 2
  (harness, headphone) = immersiveHarness(state: withMode)
  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(await harness.session.capabilities?.immersivePath == ImmersivePath.none)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .unsupportedPath)
  #expect(
    await expectImmersiveFailure { try await harness.session.readImmersive() } == .unsupportedPath)
  #expect(await headphone.sentPackets().isEmpty)
  let resolution = try await harness.session.resolveImmersiveMode()
  #expect(resolution.mode == .immersion)
  #expect(resolution.reading == nil)
  #expect(resolution.readFailure == .unsupportedPath)
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })
  await harness.stop()
}

@Test func gen1SetErrorsEchoReadbackAndModeChangeAreTypedWithNoFallbackWrite() async throws {
  // Device ERROR.
  var (harness, headphone) = immersiveHarness(
    state: gen1State(mode: 2, spatial: .off) { $0.gen1SpatialWriteError = .busy })
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  let deviceFailure = await expectImmersiveFailure {
    try await harness.session.setImmersive(.still)
  }
  guard case .deviceError(let detail)? = deviceFailure else {
    Issue.record("expected deviceError, got \(String(describing: deviceFailure))")
    await harness.stop()
    return
  }
  #expect(detail.contains("Busy"))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  #expect(await headphone.currentState().immersive.gen1Spatial == .off)
  #expect(isReady(await harness.session.state))
  await harness.stop()

  // Ignored write (echo old value).
  (harness, headphone) = immersiveHarness(
    state: gen1State(mode: 2, spatial: .off) { $0.ignoreGen1SpatialWrites = true })
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  let ignored = await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
  #expect(ignored == .echoMismatch(expected: [1], actual: [0]))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  #expect(await headphone.currentState().immersive.gen1Spatial == .off)
  await harness.stop()

  // Echo override mismatch.
  (harness, headphone) = immersiveHarness(
    state: gen1State(mode: 2, spatial: .off) { $0.gen1EchoOverride = 2 })
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  let echo = await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
  #expect(echo == .echoMismatch(expected: [1], actual: [2]))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // Read-back mismatch: initial 5.15 GET reports Off, post-write GET reports Motion.
  (harness, headphone) = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.enqueueCustomResponse(
    for: BmapRequests.spatialGen1Address, op: .get, packet: gen1Status([0]))
  await headphone.enqueueCustomResponse(
    for: BmapRequests.spatialGen1Address, op: .get, packet: gen1Status([2]))
  let readBack = await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
  #expect(readBack == .readBackMismatch(expected: .still, actual: .motion))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // Real Gen 1 hardware (firmware 1.6.7+g6ebabd2) detaches preset Immersion
  // to 0xFF when 5.15 changes. With the verified Still read-back this is
  // accepted as modified Immersion (UI merges the Modified — Immersive banner),
  // not an error, and only one SETGET is sent.
  (harness, headphone) = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([2]))
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([0xFF]))
  let detached = try await harness.session.setImmersive(.still)
  #expect(detached.modeAfter == .liveModified)
  #expect(detached.startedFromLiveModified == false)
  #expect(detached.confirmedSpatial == .still)
  #expect(detached.readingAfter?.spatial == .still)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // A Gen 1 write that changes the mode away from Immersion/modified
  // Immersion is still an error (e.g. detach to Quiet/Aware).
  (harness, headphone) = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([2]))
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([1]))
  let modeChanged = await expectImmersiveFailure {
    try await harness.session.setImmersive(.still)
  }
  #expect(modeChanged == .modeChangedUnexpectedly(expected: .immersion, actual: .aware))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // Timeout on the SETGET write maps to typed timeout with one write only.
  let timeoutHarnessTuple = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  let timeoutHarness = timeoutHarnessTuple.harness
  let timeoutHeadphone = timeoutHarnessTuple.headphone
  await timeoutHarness.session.activate()
  try await waitForReady(timeoutHarness.session)
  await timeoutHeadphone.clearWireLog()
  await timeoutHeadphone.injectFault(.silence, for: BmapRequests.spatialGen1Address, op: .setGet)
  let timedOut = Task { try await timeoutHarness.session.setImmersive(.still) }
  try await waitUntil("gen1 set write timeout registered") {
    let sent = await timeoutHeadphone.sentPackets().filter { $0.operator == .setGet }
    return sent.count == 1
      && timeoutHarness.clock.hasSleeper(deadline: SessionFakeClock.seconds(1))
  }
  timeoutHarness.clock.advance(by: .seconds(1))
  #expect(await expectImmersiveFailure { try await timedOut.value } == .timeout)
  #expect(await timeoutHeadphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await timeoutHarness.stop()
}

@Test func gen1ZeroFFResolvedModifiedImmersionAllowsSetAndPostCheckAcceptsZeroFFOrPreset() async throws {
  // 0xFF + Still -> set Motion; mode remains 0xFF (still resolved modified with
  // verified target read-back).
  var (harness, headphone) = immersiveHarness(state: gen1State(mode: 0xFF, spatial: .still))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  let result = try await harness.session.setImmersive(.motion)
  #expect(result.startedFromLiveModified)
  #expect(result.initialMode == .liveModified)
  #expect(result.modeAfter == .liveModified)
  #expect(result.readingAfter?.spatial == .motion)
  #expect(await headphone.currentState().currentMode == 0xFF)
  #expect(await headphone.currentState().immersive.gen1Spatial == .motion)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // 0xFF -> post-write mode becomes preset 2: success when target verified.
  (harness, headphone) = immersiveHarness(state: gen1State(mode: 0xFF, spatial: .still))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([0xFF]))
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([2]))
  let becamePreset = try await harness.session.setImmersive(.motion)
  #expect(becamePreset.startedFromLiveModified)
  #expect(becamePreset.modeAfter == .immersion)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()
}

// MARK: - Gen 2 guarded set

@Test func gen2SetStillAndMotionGuardedPreservesSiblingsAndSendsExactTuple() async throws {
  let original = AudioModesSettings(cnc: 3, autoCNC: 0, spatial: .off, windBlock: 2, anc: 1)
  let (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 2, settings: original),
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(await harness.session.capabilities?.supportsImmersiveWrites == true)
  let generation = await harness.session.snapshot().connectionGeneration

  await headphone.clearWireLog()
  let still = try await harness.session.setImmersive(.still)
  #expect(still.target == .still)
  #expect(still.path == .audioModesSettings31_10)
  #expect(still.connectionGeneration == generation)
  #expect(still.initialMode == .immersion)
  #expect(still.modeAfter == .immersion)
  #expect(still.readingAfter?.liveSettings?.payload == [3, 0, 1, 2, 1])
  let stateAfterStill = await headphone.currentState()
  #expect(stateAfterStill.currentMode == 2)
  #expect(stateAfterStill.immersive.liveSettings.payload == [3, 0, 1, 2, 1])
  #expect(stateAfterStill.immersive.liveSettings.anc == 1)
  #expect(stateAfterStill.immersive.liveSettings.autoCNC == 0)

  var packets = await headphone.sentPackets()
  #expect(packets.map(\.operator) == [.get, .get, .setGet, .get, .get])
  #expect(
    packets.map(\.address)
      == [
        BmapRequests.currentModeAddress,
        BmapRequests.liveSettingsAddress,
        BmapRequests.liveSettingsAddress,
        BmapRequests.liveSettingsAddress,
        BmapRequests.currentModeAddress,
      ])
  let rawStill = await headphone.sentBytes()
  #expect(rawStill[2] == [0x1F, 0x0A, 0x02, 0x05, 0x03, 0x00, 0x01, 0x02, 0x01])
  #expect(packets.filter { $0.operator == .setGet }.count == 1)

  await headphone.clearWireLog()
  let motion = try await harness.session.setImmersive(.motion)
  #expect(motion.target == .motion)
  #expect(motion.readingAfter?.liveSettings?.payload == [3, 0, 2, 2, 1])
  let stateAfterMotion = await headphone.currentState()
  #expect(stateAfterMotion.currentMode == 2)
  #expect(stateAfterMotion.immersive.liveSettings.payload == [3, 0, 2, 2, 1])
  #expect(stateAfterMotion.immersive.liveSettings.anc == 1)
  packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .setGet }.count == 1)
  let rawMotion = await headphone.sentBytes()
  #expect(rawMotion[2] == [0x1F, 0x0A, 0x02, 0x05, 0x03, 0x00, 0x02, 0x02, 0x01])
  await harness.stop()
}

@Test func gen2SetRefusesAutoCNCWrongModeInvalidTargetsAndDefaultGating() async throws {
  // autoCNC active -> typed refusal before any SETGET.
  var (harness, headphone) = immersiveHarness(
    state: gen2State(
      mode: 2,
      settings: AudioModesSettings(cnc: 3, autoCNC: 1, spatial: .off, windBlock: 2, anc: 1)),
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .autoCNCActive(1))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
  #expect(await headphone.currentState().immersive.liveSettings.autoCNC == 1)
  await harness.stop()

  // Wrong mode (Quiet/Aware) refuses before any write.
  for mode: UInt8 in [0, 1] {
    (harness, headphone) = immersiveHarness(
      state: gen2State(mode: mode),
      capabilityOverrides: gen2WritesOverride
    )
    await harness.session.activate()
    try await waitForReady(harness.session)
    await headphone.clearWireLog()
    #expect(
      await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
        == .notInImmersion)
    #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
    await harness.stop()
  }

  // Typed target cannot represent Off/unsupported; guard/validation mapping is typed.
  #expect(ImmersiveSpatialTarget.allCases == [.still, .motion])
  #expect(ImmersiveSpatialTarget(setting: .off) == nil)
  #expect(ImmersiveSpatialTarget(setting: .unsupported(9)) == nil)
  #expect(ImmersiveAudioFailure.map(AudioModesSettingsWriteGuardError.unsupportedTargetSpatial(0))
    == .invalidTarget(0))
  #expect(ImmersiveAudioFailure.map(BmapValidationError.invalidSpatialValue(3)) == .invalidTarget(3))

  // Default Gen 2 profile: writes gated off, zero traffic; read-only resolution works.
  (harness, headphone) = immersiveHarness(state: gen2State(mode: 2))
  await harness.session.activate()
  try await waitForReady(harness.session)
  let capabilities = try #require(await harness.session.capabilities)
  #expect(capabilities.immersivePath == .audioModesSettings31_10)
  #expect(capabilities.immersiveWritesEnabled == false)
  #expect(capabilities.supportsImmersiveWrites == false)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .writesDisabled)
  #expect(await headphone.sentPackets().isEmpty)
  let read = try await harness.session.readImmersive()
  #expect(read.liveSettings?.spatial == .off)
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })
  await harness.stop()

  // Earbuds 2 is likewise gated off by default.
  let earbudsState = VirtualHeadphoneState.qcUltraEarbuds2
  var earbudsWithMode = earbudsState
  earbudsWithMode.currentMode = 2
  (harness, headphone) = immersiveHarness(state: earbudsWithMode)
  await harness.session.activate()
  try await waitForReady(harness.session)
  #expect(await harness.session.capabilities?.supportsImmersiveWrites == false)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .writesDisabled)
  #expect(await headphone.sentPackets().isEmpty)
  await harness.stop()
}

@Test func gen2SetEchoReadbackProtectedFieldAndModeFailuresAreTypedWithNoFallback() async throws {
  let original = AudioModesSettings(cnc: 3, autoCNC: 0, spatial: .off, windBlock: 2, anc: 1)

  // Device ERROR on SETGET.
  var (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 2, settings: original) { $0.liveSettingsWriteError = .busy },
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  let deviceFailure = await expectImmersiveFailure {
    try await harness.session.setImmersive(.still)
  }
  guard case .deviceError(let detail)? = deviceFailure else {
    Issue.record("expected deviceError, got \(String(describing: deviceFailure))")
    await harness.stop()
    return
  }
  #expect(detail.contains("Busy"))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  #expect(await headphone.currentState().immersive.liveSettings.payload == original.payload)
  await harness.stop()

  // Ignored write echoes the old tuple -> echo mismatch.
  (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 2, settings: original) { $0.ignoreLiveSettingsWrites = true },
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .echoMismatch(expected: [3, 0, 1, 2, 1], actual: [3, 0, 0, 2, 1]))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // Echo override mismatch.
  (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 2, settings: original) {
      $0.liveSettingsEchoOverride = [3, 0, 2, 2, 1]
    },
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .echoMismatch(expected: [3, 0, 1, 2, 1], actual: [3, 0, 2, 2, 1]))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // Protected sibling mutated by firmware on write (echo spoofed to match the
  // request so read-back detects the mutation).
  let mutations: [(Int, UInt8, String, UInt8)] = [
    (0, 4, "cnc", 3),
    (1, 1, "autoCNC", 0),
    (3, 5, "windBlock", 2),
    (4, 0, "anc", 1),
  ]
  for (index, value, field, expected) in mutations {
    (harness, headphone) = immersiveHarness(
      state: gen2State(mode: 2, settings: original) {
        $0.liveSettingsProtectedFieldMutationOnWrite = [index: value]
        $0.liveSettingsEchoOverride = [3, 0, 1, 2, 1]
      },
      capabilityOverrides: gen2WritesOverride
    )
    await harness.session.activate()
    try await waitForReady(harness.session)
    await headphone.clearWireLog()
    let failure = await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
    #expect(
      failure == .protectedFieldChanged(field: field, expected: expected, actual: value),
      "mutation field \(field)")
    #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
    await harness.stop()
  }

  // Read-back spatial mismatch (GET sequence returns Off initially then Still
  // after requesting Motion).
  (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 2, settings: original),
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.enqueueCustomResponse(
    for: BmapRequests.liveSettingsAddress, op: .get, packet: gen2Status([3, 0, 0, 2, 1]))
  await headphone.enqueueCustomResponse(
    for: BmapRequests.liveSettingsAddress, op: .get, packet: gen2Status([3, 0, 1, 2, 1]))
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.motion) }
      == .readBackMismatch(expected: .motion, actual: .still))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // Mode detach to 0xFF when starting from preset Immersion is an error.
  (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 2, settings: original) {
      $0.liveSettingsWriteSetsLiveModifiedMode = true
    },
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  let detach = await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
  #expect(detach == .modeChangedUnexpectedly(expected: .immersion, actual: .liveModified))
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  #expect(await headphone.currentState().currentMode == 0xFF)
  await harness.stop()

  // Empty/short/unsupported GET payload during set refuses before any SETGET.
  let invalidPayloads: [([UInt8], ImmersiveAudioFailure)] = [
    ([], .invalidPayloadLength(field: "audio modes settings", expected: 5, actual: 0)),
    ([3, 0, 1], .invalidPayloadLength(field: "audio modes settings", expected: 5, actual: 3)),
    ([3, 0, 9, 2, 1], .unsupportedSpatialValue(9)),
  ]
  for (payload, expectedFailure) in invalidPayloads {
    (harness, headphone) = immersiveHarness(
      state: gen2State(mode: 2, settings: original),
      capabilityOverrides: gen2WritesOverride
    )
    await harness.session.activate()
    try await waitForReady(harness.session)
    await headphone.clearWireLog()
    await headphone.enqueueCustomResponse(
      for: BmapRequests.liveSettingsAddress, op: .get, packet: gen2Status(payload))
    #expect(
      await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
        == expectedFailure)
    #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
    await harness.stop()
  }
}

@Test func gen2ZeroFFResolvedImmersionAllowsSetAndStaysEffective() async throws {
  let original = AudioModesSettings(cnc: 3, autoCNC: 0, spatial: .still, windBlock: 2, anc: 1)
  var (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 0xFF, settings: original),
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  let result = try await harness.session.setImmersive(.motion)
  #expect(result.startedFromLiveModified)
  #expect(result.initialMode == .liveModified)
  #expect(result.modeAfter == .liveModified)
  #expect(result.readingAfter?.liveSettings?.payload == [3, 0, 2, 2, 1])
  let stateAfter = await headphone.currentState()
  #expect(stateAfter.currentMode == 0xFF)
  #expect(stateAfter.immersive.liveSettings.payload == [3, 0, 2, 2, 1])
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // 0xFF -> post-write mode becomes preset 2; still accepted after read-back.
  (harness, headphone) = immersiveHarness(
    state: gen2State(mode: 0xFF, settings: original),
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([0xFF]))
  await headphone.enqueueCustomResponse(
    for: BmapRequests.currentModeAddress, op: .get, packet: modeStatus([2]))
  let becamePreset = try await harness.session.setImmersive(.motion)
  #expect(becamePreset.modeAfter == .immersion)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()

  // 0xFF + Off is not effective Immersion and never writes.
  (harness, headphone) = immersiveHarness(
    state: gen2State(
      mode: 0xFF,
      settings: AudioModesSettings(cnc: 3, autoCNC: 0, spatial: .off, windBlock: 2, anc: 1)),
    capabilityOverrides: gen2WritesOverride
  )
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.still) }
      == .notInImmersion)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
  await harness.stop()
}

@Test func gen2ReadAndResolveValidateTupleStrictlyReadOnly() async throws {
  let (harness, headphone) = immersiveHarness(
    state: gen2State(
      mode: 2,
      settings: AudioModesSettings(cnc: 3, autoCNC: 0, spatial: .motion, windBlock: 2, anc: 1))
  )
  await harness.session.activate()
  try await waitForReady(harness.session)

  let read = try await harness.session.readImmersive()
  #expect(read.path == .audioModesSettings31_10)
  #expect(read.spatial == nil)
  #expect(read.liveSettings?.payload == [3, 0, 2, 2, 1])
  #expect(read.effectiveSpatial == .motion)
  #expect(read.rawPayload == [3, 0, 2, 2, 1])

  await headphone.clearWireLog()
  let resolution = try await harness.session.resolveImmersiveMode()
  #expect(resolution.mode == .immersion)
  #expect(resolution.reading?.liveSettings?.spatial == .motion)
  #expect(resolution.isEffectiveImmersion)
  #expect(resolution.readFailure == nil)
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })

  for payload: [UInt8] in [[], [3, 0, 1], [3, 0, 1, 2, 1, 9]] {
    await headphone.enqueueCustomResponse(
      for: BmapRequests.liveSettingsAddress, op: .get, packet: gen2Status(payload))
    let failure = await expectImmersiveFailure { try await harness.session.readImmersive() }
    #expect(
      failure == .invalidPayloadLength(field: "audio modes settings", expected: 5, actual: payload.count)
    )
  }
  await headphone.enqueueCustomResponse(
    for: BmapRequests.liveSettingsAddress, op: .get, packet: gen2Status([3, 0, 9, 2, 1]))
  #expect(
    await expectImmersiveFailure { try await harness.session.readImmersive() }
      == .unsupportedSpatialValue(9))

  // Resolution of preset Immersion with a malformed tuple returns a structured
  // read failure, never a confirmed setting or write.
  await headphone.updateState { $0.currentMode = 2 }
  await headphone.enqueueCustomResponse(
    for: BmapRequests.liveSettingsAddress, op: .get, packet: gen2Status([3, 0, 1]))
  await headphone.clearWireLog()
  let malformed = try await harness.session.resolveImmersiveMode()
  #expect(malformed.mode == .immersion)
  #expect(malformed.reading == nil)
  #expect(malformed.readFailure
    == .invalidPayloadLength(field: "audio modes settings", expected: 5, actual: 3))
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })
  await harness.stop()
}

// MARK: - Single-flight and lifecycle guards

@Test func concurrentSetCallsAreSingleFlightAndSendOnlyOneWrite() async throws {
  let (harness, headphone) = immersiveHarness(
    state: gen1State(mode: 2, spatial: .off), writeTimeout: .seconds(2))
  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.clearWireLog()
  await headphone.injectFault(
    .delay(.seconds(1)), for: BmapRequests.spatialGen1Address, op: .setGet)

  let first = Task { try await harness.session.setImmersive(.still) }
  try await waitUntil("first SETGET sent and delayed") {
    let sent = await headphone.sentPackets().filter { $0.operator == .setGet }
    return sent.count == 1 && harness.clock.hasSleeper(deadline: SessionFakeClock.seconds(1))
  }
  #expect(
    await expectImmersiveFailure { try await harness.session.setImmersive(.motion) } == .busy)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  #expect(await headphone.currentState().immersive.gen1Spatial == .off)

  harness.clock.advance(by: .seconds(1))
  let result = try await first.value
  #expect(result.target == .still)
  #expect(await headphone.currentState().immersive.gen1Spatial == .still)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)

  // Token cleared after completion; next set works.
  await headphone.clearWireLog()
  let next = try await harness.session.setImmersive(.motion)
  #expect(next.target == .motion)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  await harness.stop()
}

@Test func shutdownAndDisconnectDuringSetFailTypedWithoutConfirming() async throws {
  let shutdownTuple = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  let shutdownHarness = shutdownTuple.harness
  let shutdownHeadphone = shutdownTuple.headphone
  await shutdownHarness.session.activate()
  try await waitForReady(shutdownHarness.session)
  await shutdownHeadphone.clearWireLog()
  await shutdownHeadphone.injectFault(
    .delay(.seconds(1)), for: BmapRequests.spatialGen1Address, op: .setGet)
  let setTask = Task { try await shutdownHarness.session.setImmersive(.still) }
  try await waitUntil("delayed SETGET in flight") {
    await shutdownHeadphone.sentPackets().contains { $0.operator == .setGet }
  }
  await shutdownHarness.session.shutdown()
  let shutdownFailure = await expectImmersiveFailure { try await setTask.value }
  #expect(shutdownFailure == .disconnected || shutdownFailure == .notReady)
  #expect(await shutdownHarness.session.state == .idle)
  #expect(await shutdownHeadphone.sentPackets().filter { $0.operator == .setGet }.count == 1)
  #expect(
    await expectImmersiveFailure { try await shutdownHarness.session.setImmersive(.motion) }
      == .notReady)
  await shutdownHarness.stateTask.value

  let disconnectTuple = immersiveHarness(state: gen1State(mode: 2, spatial: .off))
  let disconnectHarness = disconnectTuple.harness
  let disconnectHeadphone = disconnectTuple.headphone
  await disconnectHarness.session.activate()
  try await waitForReady(disconnectHarness.session)
  await disconnectHeadphone.clearWireLog()
  await disconnectHeadphone.injectFault(
    .delay(.seconds(1)), for: BmapRequests.spatialGen1Address, op: .setGet)
  let disconnectTask = Task { try await disconnectHarness.session.setImmersive(.still) }
  try await waitUntil("delayed SETGET before disconnect") {
    await disconnectHeadphone.sentPackets().contains { $0.operator == .setGet }
  }
  await disconnectHarness.session.deactivate()
  let disconnectFailure = await expectImmersiveFailure { try await disconnectTask.value }
  #expect(disconnectFailure == .disconnected || disconnectFailure == .notReady)
  #expect(await disconnectHarness.session.state == .idle)
  #expect(await disconnectHeadphone.currentState().immersive.gen1Spatial == .off)
  await disconnectHarness.stop()
}

@Test func productionSourcesNeverUseTheUnsafeLiveSettingsBuilderOrUnguardedWrites() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let directories = [
    "Sources/BmapSession",
    "Sources/QuietControl",
    "Sources/QuietControlAutomation",
    "Sources/QuietControlCLI",
    "Sources/BmapBLE",
    "Sources/MacAudio",
  ]
  for relative in directories {
    let directory = repositoryRoot.appending(path: relative)
    guard
      let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
    else {
      Issue.record("Could not enumerate \(relative)")
      continue
    }
    for case let file as URL in enumerator where file.pathExtension == "swift" {
      let contents = try String(contentsOf: file, encoding: .utf8)
      let code = contents
        .split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
      #expect(
        !code.contains("unsafeSetGetLiveSettings"),
        "\(relative)/\(file.lastPathComponent) must not call the unsafe 31.10 builder")
    }
  }
}
