import BmapCore
import BmapLink
import BmapSession
import Foundation
import QuietControlAutomation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let immersiveTestDate = Date(timeIntervalSince1970: 1_700_000_000)

@MainActor
private func makeLiveImmersiveModel(
  clock: VirtualClock,
  states: [VirtualHeadphoneState],
  capabilityOverrides: [UInt16: DeviceCapabilityOverride] = [:],
  batteryDebounce: Duration = .seconds(3600),
  writeTimeout: Duration = .seconds(2)
) -> (
  model: AppModel,
  factory: VirtualHeadphoneConnectionFactory,
  session: HeadphoneSession
) {
  let factory = VirtualHeadphoneConnectionFactory(clock: clock, states: states)
  let configuration = SessionConfiguration(
    probeTimeout: .seconds(1),
    batteryTimeout: .seconds(1),
    modeReadTimeout: .seconds(1),
    modeSwitchTimeout: .seconds(2),
    modeConfirmReadTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600),
    immersiveReadTimeout: .seconds(1),
    immersiveWriteTimeout: writeTimeout
  )
  let session = HeadphoneSession(
    connectionFactory: factory,
    clock: clock,
    configuration: configuration,
    capabilityOverrides: capabilityOverrides,
    logger: NoopSessionLogger()
  )
  let model = AppModel(
    session: LiveHeadphoneSession(session: session),
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: batteryDebounce,
    now: { immersiveTestDate }
  )
  return (model, factory, session)
}

private func gen1VirtualState(
  mode: UInt8,
  spatial: SpatialAudioSetting = .off,
  configure: (inout VirtualImmersiveConfiguration) -> Void = { _ in }
) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.currentMode = mode
  state.immersive.gen1Spatial = spatial
  configure(&state.immersive)
  return state
}

private func gen2VirtualState(
  mode: UInt8,
  settings: AudioModesSettings = AudioModesSettings(
    cnc: 3, autoCNC: 0, spatial: .still, windBlock: 2, anc: 1),
  configure: (inout VirtualImmersiveConfiguration) -> Void = { _ in }
) -> VirtualHeadphoneState {
  var state = VirtualHeadphoneState.qcUltraGen2
  state.currentMode = mode
  state.immersive.liveSettings = settings
  configure(&state.immersive)
  return state
}

private func row(_ presentation: ListeningModePresentation, _ preset: ListeningModePreset)
  -> ListeningModeRowPresentation
{
  presentation.rows.first { $0.preset == preset }!
}

@MainActor
private func waitForImmersiveState(
  _ model: AppModel,
  _ expected: ImmersiveEffectiveState,
  mode: ListeningMode? = nil,
  timeout: Duration = .seconds(30)
) async throws {
  try await waitUntil("immersive state \(expected)", timeout: timeout) {
    if let mode {
      guard model.listeningModeStatus.mode == mode,
        !model.listeningModeStatus.isStale,
        model.listeningModeStatus.failure == nil
      else { return false }
    }
    return model.immersiveAudioStatus.effectiveState == expected
      && !model.immersiveAudioStatus.isStale
      && !model.immersiveAudioStatus.isSetting
      && !model.isRefreshingMode
      && !model.isRefreshingImmersive
  }
}

@MainActor
private func emitReady(
  _ fake: FakeSession,
  productID: UInt16 = 0x4066,
  firmware: String = "1.0.0+virtual",
  generation: UInt64 = 1
) async {
  let info = DeviceInfo(productID: productID, variant: 1, firmware: firmware)
  let capabilities = DeviceCapabilityResolver.resolve(productID: productID, firmware: firmware)
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    connectionGeneration: generation
  )
}

@MainActor
private func waitForPendingImmersiveSets(_ fake: FakeSession, atLeast count: Int = 1)
  async throws
{
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.pendingImmersiveSetCount() >= count { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "pending immersive set >= \(count)")
}

@MainActor
private func waitForPendingImmersiveResolutions(_ fake: FakeSession, atLeast count: Int = 1)
  async throws
{
  let deadline = ContinuousClock.now + .seconds(2)
  while ContinuousClock.now < deadline {
    if await fake.pendingImmersiveResolutionCount() >= count { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: "pending immersive resolution >= \(count)")
}

// MARK: - Live VirtualHeadphone flows

@MainActor
@Test func liveGen1ImmersionShowsStillMotionPendingConfirmationAndRollsBack() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen1VirtualState(mode: 2, spatial: .still)]
  )
  await harness.model.panelDidAppear()
  try await waitForImmersiveState(harness.model, .presetImmersion(.still), mode: .immersion)

  #expect(row(harness.model.listeningMode, .immersion).isConfirmed)
  var immersive = harness.model.immersiveAudio
  #expect(immersive.isVisible)
  #expect(immersive.isEnabled)
  #expect(immersive.isModifiedImmersion == false)
  #expect(immersive.confirmedSetting == .still)
  #expect(immersive.still.isConfirmed)
  #expect(immersive.motion.isConfirmed == false)
  #expect(immersive.still.isEnabled && immersive.motion.isEnabled)
  #expect(immersive.unavailableText == nil)
  #expect(immersive.error == nil)
  #expect(immersive.modifiedBanner == nil)
  #expect(immersive.accessibilityIdentifier == "section.immersiveAudio")
  #expect(immersive.still.accessibilityIdentifier == "immersive.segment.still")
  #expect(immersive.motion.accessibilityIdentifier == "immersive.segment.motion")
  #expect(immersive.still.pendingIdentifier == "immersive.pending.still")
  #expect(immersive.motion.pendingIdentifier == "immersive.pending.motion")
  #expect(harness.model.immersiveAudioStatus.lastUpdated == immersiveTestDate)
  #expect(harness.model.immersiveAudioStatus.writesEnabled)

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()
  await headphone.injectFault(
    .delay(.seconds(1)), for: BmapRequests.spatialGen1Address, op: .setGet)

  let setTask = Task { await harness.model.setImmersive(.motion) }
  try await waitUntil("pending motion spinner shown") {
    harness.model.immersiveAudioStatus.isSetting
      && harness.model.immersiveAudioStatus.pendingTarget == .motion
      && clock.hasSleeper(deadline: VirtualClock.nanoseconds(.seconds(1)))
  }
  immersive = harness.model.immersiveAudio
  #expect(immersive.isSetting)
  #expect(immersive.pendingTarget == .motion)
  #expect(immersive.motion.isPending)
  #expect(immersive.motion.showsPendingSpinner)
  #expect(immersive.motion.isConfirmed == false)
  #expect(immersive.still.isConfirmed)
  #expect(immersive.still.isEnabled == false && immersive.motion.isEnabled == false)
  #expect(harness.model.immersiveAudioStatus.confirmedSpatial == .still)
  #expect(await headphone.currentState().immersive.gen1Spatial == .still)

  // Overlapping tap while pending is ignored and sends no second write.
  await harness.model.setImmersive(.still)
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.count == 1)

  clock.advance(by: .seconds(1))
  await setTask.value
  try await waitForImmersiveState(harness.model, .presetImmersion(.motion), mode: .immersion)
  immersive = harness.model.immersiveAudio
  #expect(immersive.motion.isConfirmed)
  #expect(immersive.still.isConfirmed == false)
  #expect(immersive.error == nil)
  #expect(immersive.isSetting == false)
  #expect(harness.model.immersiveAudioStatus.pendingTarget == nil)
  #expect(await headphone.currentState().immersive.gen1Spatial == .motion)
  #expect(await headphone.currentState().currentMode == 2)
  let packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .setGet }.count == 1)
  let raw = await headphone.sentBytes()
  let setGetIndex = packets.firstIndex { $0.operator == .setGet }!
  #expect(raw[setGetIndex] == [0x05, 0x0F, 0x02, 0x01, 0x02])

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveNonImmersionModesHideImmersiveControlAndNeverReadOrWriteIt() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen1VirtualState(mode: 0, spatial: .still)]
  )
  await harness.model.panelDidAppear()
  try await waitUntil("quiet fresh") {
    harness.model.listeningModeStatus.mode == .quiet
      && !harness.model.listeningModeStatus.isStale
      && !harness.model.isRefreshingMode
  }
  #expect(harness.model.immersiveAudio.isVisible == false)
  #expect(harness.model.immersiveAudioStatus.effectiveState == .none)

  let headphone = try #require(harness.factory.headphone(at: 0))
  let modes: [(UInt8, ListeningMode)] = [
    (1, .aware), (3, .cinema), (5, .custom(5)), (200, .unknown(200)),
  ]
  for (raw, expected) in modes {
    await headphone.updateState { $0.currentMode = raw }
    await harness.model.refreshMode()
    try await waitUntil("mode \(expected) fresh") {
      harness.model.listeningModeStatus.mode == expected
        && !harness.model.listeningModeStatus.isStale
        && !harness.model.isRefreshingMode
    }
    #expect(harness.model.immersiveAudio.isVisible == false)
    #expect(harness.model.immersiveAudioStatus.effectiveState == .none)
  }

  let packets = await headphone.sentPackets()
  #expect(packets.allSatisfy { $0.operator == .get })
  #expect(
    packets.contains {
      $0.address == BmapRequests.spatialGen1Address
        || $0.address == BmapRequests.liveSettingsAddress
    } == false
  )
  #expect(
    packets.contains {
      $0.address == BmapRequests.currentModeAddress && $0.operator == .get
    })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModeSwitchToImmersionResolvesReadOnlyAndSwitchAwayHidesControl() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen1VirtualState(mode: 0, spatial: .still)]
  )
  await harness.model.panelDidAppear()
  try await waitUntil("quiet fresh") {
    harness.model.listeningModeStatus.mode == .quiet && !harness.model.isRefreshingMode
  }
  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()

  await harness.model.selectListeningMode(.immersion)
  try await waitForImmersiveState(harness.model, .presetImmersion(.still), mode: .immersion)
  #expect(row(harness.model.listeningMode, .immersion).isConfirmed)
  #expect(harness.model.immersiveAudio.isVisible)
  #expect(harness.model.immersiveAudio.still.isConfirmed)

  var packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .start }.count == 1)
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)
  #expect(packets.contains { $0.address == BmapRequests.spatialGen1Address && $0.operator == .get })

  await headphone.clearWireLog()
  await harness.model.selectListeningMode(.aware)
  try await waitUntil("aware fresh") {
    harness.model.listeningModeStatus.mode == .aware
      && !harness.model.listeningModeStatus.isStale
      && !harness.model.isRefreshingMode
  }
  #expect(harness.model.immersiveAudio.isVisible == false)
  #expect(harness.model.immersiveAudioStatus.effectiveState == .none)
  packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)
  #expect(packets.contains { $0.address == BmapRequests.spatialGen1Address } == false)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveGen1ZeroFFResolvedImmersionMergesBannerWithoutPresetHighlightAndWrites() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen1VirtualState(mode: 0xFF, spatial: .still)]
  )
  await harness.model.panelDidAppear()
  try await waitForImmersiveState(harness.model, .modifiedImmersion(.still), mode: .liveModified)

  #expect(harness.model.listeningMode.rows.allSatisfy { !$0.isConfirmed })
  let banner = try #require(harness.model.listeningMode.banner)
  #expect(banner.kind == .modifiedImmersion)
  #expect(banner.text == "Modified — Immersive (Still)")
  #expect(banner.accessibilityIdentifier == "immersive.modifiedBanner")

  var immersive = harness.model.immersiveAudio
  #expect(immersive.isVisible)
  #expect(immersive.isEnabled)
  #expect(immersive.isModifiedImmersion)
  #expect(immersive.confirmedSetting == .still)
  #expect(immersive.still.isConfirmed)
  #expect(immersive.modifiedBanner?.text == "Modified — Immersive (Still)")
  #expect(immersive.modifiedBanner?.accessibilityIdentifier == "immersive.modifiedBanner")

  let headphone = try #require(harness.factory.headphone(at: 0))
  var packets = await headphone.sentPackets()
  #expect(packets.allSatisfy { $0.operator == .get })
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)

  await headphone.clearWireLog()
  await harness.model.setImmersive(.motion)
  try await waitForImmersiveState(
    harness.model, .modifiedImmersion(.motion), mode: .liveModified)
  #expect(harness.model.listeningMode.rows.allSatisfy { !$0.isConfirmed })
  #expect(harness.model.listeningMode.banner?.text == "Modified — Immersive (Motion)")
  immersive = harness.model.immersiveAudio
  #expect(immersive.motion.isConfirmed)
  #expect(immersive.still.isConfirmed == false)
  #expect(await headphone.currentState().currentMode == 0xFF)
  #expect(await headphone.currentState().immersive.gen1Spatial == .motion)
  packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .setGet }.count == 1)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveZeroFFOffAndUnsupportedStayUnresolvedWithGenericModifiedBanner() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen1VirtualState(mode: 0xFF, spatial: .off)]
  )
  await harness.model.panelDidAppear()
  try await waitUntil("unresolved 0xFF resolved read-only") {
    harness.model.listeningModeStatus.mode == .liveModified
      && harness.model.listeningModeStatus.isStale == false
      && harness.model.immersiveAudioStatus.lastUpdated != nil
      && harness.model.immersiveAudioStatus.effectiveState == .none
      && !harness.model.isRefreshingMode
      && !harness.model.isRefreshingImmersive
  }
  #expect(harness.model.listeningMode.banner?.kind == .modified)
  #expect(harness.model.listeningMode.banner?.text == "Current mode was changed on the headphones")
  #expect(harness.model.listeningMode.rows.allSatisfy { !$0.isConfirmed })
  #expect(harness.model.immersiveAudio.isVisible == false)

  let headphone = try #require(harness.factory.headphone(at: 0))
  var packets = await headphone.sentPackets()
  #expect(packets.allSatisfy { $0.operator == .get })
  #expect(packets.contains { $0.address == BmapRequests.spatialGen1Address && $0.operator == .get })
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)

  // Unsupported spatial value never becomes a confirmed setting or write.
  await headphone.updateState {
    $0.currentMode = 0xFF
    $0.immersive.gen1Spatial = .unsupported(3)
  }
  await headphone.clearWireLog()
  await harness.model.refreshMode()
  try await waitUntil("unsupported 0xFF resolution") {
    harness.model.immersiveAudioStatus.failure == .unsupportedSpatialValue(3)
      && harness.model.immersiveAudioStatus.effectiveState == .none
      && !harness.model.isRefreshingMode
  }
  #expect(harness.model.immersiveAudioStatus.isStale == false)
  #expect(harness.model.listeningMode.banner?.kind == .modified)
  #expect(harness.model.immersiveAudio.isVisible == false)
  packets = await headphone.sentPackets()
  #expect(packets.allSatisfy { $0.operator == .get })
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveGen2DefaultProfileShowsDisabledUnavailableWithZeroWrites() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen2VirtualState(mode: 2)]
  )
  await harness.model.panelDidAppear()
  try await waitForImmersiveState(harness.model, .presetImmersion(.still), mode: .immersion)

  #expect(harness.model.capabilities?.supportsImmersiveWrites == false)
  #expect(harness.model.immersiveAudioStatus.writesEnabled == false)
  var immersive = harness.model.immersiveAudio
  #expect(immersive.isVisible)
  #expect(immersive.isEnabled == false)
  #expect(immersive.unavailableText == "Immersive Audio unavailable")
  #expect(immersive.unavailableIdentifier == "immersive.unavailable")
  #expect(immersive.confirmedSetting == .still)
  #expect(immersive.still.isConfirmed)
  #expect(immersive.still.isEnabled == false && immersive.motion.isEnabled == false)

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()
  await harness.model.setImmersive(.motion)
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
  #expect(await headphone.currentState().immersive.liveSettings.spatial == .still)
  #expect(harness.model.immersiveAudioStatus.setFailure == nil)
  #expect(harness.model.immersiveAudioStatus.confirmedSpatial == .still)

  // 0xFF resolved modified Immersion still shows a disabled unavailable control
  // and only read-only 31.10 GETs.
  await headphone.updateState { $0.currentMode = 0xFF }
  await harness.model.refreshMode()
  try await waitForImmersiveState(harness.model, .modifiedImmersion(.still), mode: .liveModified)
  immersive = harness.model.immersiveAudio
  #expect(immersive.isVisible)
  #expect(immersive.isModifiedImmersion)
  #expect(immersive.isEnabled == false)
  #expect(immersive.unavailableText == "Immersive Audio unavailable")
  #expect(harness.model.listeningMode.banner?.kind == .modifiedImmersion)
  let packets = await headphone.sentPackets()
  #expect(packets.allSatisfy { $0.operator == .get })
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveGen2WritesEnabledOverrideConfirmsGuardedSet() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen2VirtualState(mode: 2)],
    capabilityOverrides: [0x4082: DeviceCapabilityOverride(immersiveWritesEnabled: true)]
  )
  await harness.model.panelDidAppear()
  try await waitForImmersiveState(harness.model, .presetImmersion(.still), mode: .immersion)
  #expect(harness.model.immersiveAudio.isEnabled)

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()
  await harness.model.setImmersive(.motion)
  try await waitForImmersiveState(harness.model, .presetImmersion(.motion), mode: .immersion)
  let presentation = harness.model.immersiveAudio
  #expect(presentation.motion.isConfirmed)
  #expect(presentation.still.isConfirmed == false)
  #expect(presentation.error == nil)

  let state = await headphone.currentState()
  #expect(state.currentMode == 2)
  #expect(state.immersive.liveSettings.payload == [3, 0, 2, 2, 1])
  #expect(state.immersive.liveSettings.anc == 1)
  let packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .setGet }.count == 1)
  let raw = await headphone.sentBytes()
  let setGetIndex = packets.firstIndex { $0.operator == .setGet }!
  #expect(raw[setGetIndex] == [0x1F, 0x0A, 0x02, 0x05, 0x03, 0x00, 0x02, 0x02, 0x01])

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveUnknownProductNoneShowsUnavailableAndSendsNoImmersiveWrites() async throws {
  let clock = VirtualClock()
  var unknown = VirtualHeadphoneState.preset(productID: 0x9999)
  unknown.currentMode = 2
  let harness = makeLiveImmersiveModel(clock: clock, states: [unknown])
  await harness.model.panelDidAppear()
  try await waitUntil("unknown product immersion unresolved") {
    harness.model.listeningModeStatus.mode == .immersion
      && harness.model.listeningModeStatus.isStale == false
      && harness.model.immersiveAudioStatus.lastUpdated != nil
      && harness.model.immersiveAudioStatus.failure == .unsupportedPath
      && !harness.model.isRefreshingMode
      && !harness.model.isRefreshingImmersive
  }
  #expect(harness.model.capabilities?.immersivePath == ImmersivePath.none)
  #expect(harness.model.immersiveAudioStatus.effectiveState == .presetImmersionUnresolved)
  let presentation = harness.model.immersiveAudio
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled == false)
  #expect(presentation.unavailableText == "Immersive Audio unavailable")
  #expect(presentation.confirmedSetting == nil)
  #expect(presentation.still.isEnabled == false && presentation.motion.isEnabled == false)

  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()
  await harness.model.setImmersive(.still)
  #expect(await headphone.sentPackets().allSatisfy { $0.operator == .get })
  #expect(await headphone.sentPackets().filter { $0.operator == .setGet }.isEmpty)
  #expect(await headphone.currentState().currentMode == 2)
  let presentationAfter = harness.model.immersiveAudio
  #expect(presentationAfter.error == nil)
  #expect(presentationAfter.unavailableText == "Immersive Audio unavailable")

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveReconnectRefreshesImmersiveStateAndGeneration() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [
      gen1VirtualState(mode: 2, spatial: .still),
      gen1VirtualState(mode: 2, spatial: .motion),
    ]
  )
  await harness.model.panelDidAppear()
  try await waitForImmersiveState(harness.model, .presetImmersion(.still), mode: .immersion)
  let firstGeneration = await harness.session.snapshot().connectionGeneration

  let first = try #require(harness.factory.headphone(at: 0))
  await first.dropConnection()
  try await waitUntil("reconnected and immersive refreshed", timeout: .seconds(30)) {
    guard case .ready = harness.model.state else { return false }
    return harness.factory.callCount == 2
      && harness.model.listeningModeStatus.mode == .immersion
      && !harness.model.listeningModeStatus.isStale
      && harness.model.immersiveAudioStatus.effectiveState == .presetImmersion(.motion)
      && !harness.model.immersiveAudioStatus.isStale
      && !harness.model.isRefreshingMode
      && !harness.model.isRefreshingImmersive
  }
  let secondGeneration = await harness.session.snapshot().connectionGeneration
  #expect(secondGeneration > firstGeneration)
  #expect(harness.model.immersiveAudio.motion.isConfirmed)
  #expect(harness.model.immersiveAudio.still.isConfirmed == false)

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

@MainActor
@Test func liveModePushReResolvesZeroFFReadOnlyAndQuietHidesControl() async throws {
  let clock = VirtualClock()
  let harness = makeLiveImmersiveModel(
    clock: clock,
    states: [gen1VirtualState(mode: 2, spatial: .still)]
  )
  await harness.model.panelDidAppear()
  try await waitForImmersiveState(harness.model, .presetImmersion(.still), mode: .immersion)
  let headphone = try #require(harness.factory.headphone(at: 0))
  await headphone.clearWireLog()

  await headphone.updateState {
    $0.currentMode = 0xFF
    $0.immersive.gen1Spatial = .motion
  }
  await headphone.pushModeChange(0xFF)
  try await waitForImmersiveState(
    harness.model, .modifiedImmersion(.motion), mode: .liveModified)
  #expect(harness.model.listeningMode.banner?.kind == .modifiedImmersion)
  #expect(harness.model.listeningMode.banner?.text == "Modified — Immersive (Motion)")
  #expect(harness.model.immersiveAudio.isVisible)
  #expect(harness.model.immersiveAudio.motion.isConfirmed)
  var packets = await headphone.sentPackets()
  #expect(packets.allSatisfy { $0.operator == .get })
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)

  await headphone.clearWireLog()
  await headphone.pushModeChange(0)
  try await waitUntil("quiet push applied") {
    harness.model.listeningModeStatus.mode == .quiet
      && !harness.model.listeningModeStatus.isStale
  }
  #expect(harness.model.immersiveAudio.isVisible == false)
  #expect(harness.model.immersiveAudioStatus.effectiveState == .none)
  packets = await headphone.sentPackets()
  #expect(packets.filter { $0.operator == .setGet }.isEmpty)
  #expect(packets.allSatisfy { $0.operator == .get })

  await harness.model.panelDidDisappear()
  await harness.model.quit()
}

// MARK: - FakeSession state machine

@MainActor
@Test func fakeSetPendingRollbackErrorCopyRetryAndCancel() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.immersion)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReady(fake)
  try await waitUntil("immersion resolved") {
    model.listeningModeStatus.mode == .immersion
      && !model.isRefreshingMode
      && model.immersiveAudioStatus.effectiveState == .presetImmersion(.still)
      && !model.immersiveAudioStatus.isStale
  }
  #expect(model.immersiveAudio.isEnabled)

  await fake.setImmersiveSetsManual(true)
  let setTask = Task { await model.setImmersive(.motion) }
  try await waitUntil("set pending") {
    model.immersiveAudioStatus.isSetting
      && model.immersiveAudioStatus.pendingTarget == .motion
  }
  try await waitForPendingImmersiveSets(fake)
  var presentation = model.immersiveAudio
  #expect(presentation.motion.isPending)
  #expect(presentation.motion.isConfirmed == false)
  #expect(presentation.still.isConfirmed)
  #expect(presentation.motion.isEnabled == false && presentation.still.isEnabled == false)
  #expect(await fake.immersiveTargets() == [.motion])

  // Overlapping tap while setting is ignored (no second session set).
  await model.setImmersive(.still)
  #expect(await fake.count(of: "setImmersive") == 1)
  #expect(await fake.immersiveTargets() == [.motion])

  // Echo/read-back mismatch failure: rollback to confirmed Still and show
  // “Couldn't confirm immersive audio” with Retry/Cancel.
  #expect(await fake.resolveNextPendingImmersiveSet(
    .failure(.echoMismatch(expected: [1], actual: [0]))))
  await setTask.value
  try await waitUntil("set failure applied") {
    !model.immersiveAudioStatus.isSetting && model.immersiveAudioStatus.setFailure != nil
  }
  #expect(model.immersiveAudioStatus.effectiveState == .presetImmersion(.still))
  let failure = try #require(model.immersiveAudioStatus.setFailure)
  #expect(failure.target == .motion)
  #expect(failure.failure == .echoMismatch(expected: [1], actual: [0]))
  #expect(failure.isRetryable)
  presentation = model.immersiveAudio
  #expect(presentation.still.isConfirmed)
  #expect(presentation.motion.isConfirmed == false)
  let error = try #require(presentation.error)
  #expect(error.message == "Couldn't confirm immersive audio")
  #expect(error.targetTitle == "Motion")
  #expect(error.detail?.contains("Motion") == true)
  #expect(error.showsRetry && error.isRetryEnabled && error.showsCancel)
  #expect(error.retryIdentifier == "immersive.retryButton")
  #expect(error.cancelIdentifier == "immersive.cancelButton")

  // Retry succeeds and confirms Motion.
  await fake.setImmersiveSetsManual(false)
  let motionReading = ImmersiveAudioReadResult(
    path: .spatialAudio5_15,
    connectionGeneration: 1,
    spatial: .motion,
    rawPayload: [2]
  )
  await fake.enqueueImmersiveSetOutcome(
    .success(
      ImmersiveAudioSetResult(
        target: .motion,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        initialMode: .immersion,
        modeAfter: .immersion,
        startedFromLiveModified: false,
        readingAfter: motionReading
      )))
  await model.retryImmersiveSet()
  try await waitUntil("retry confirmed motion") {
    model.immersiveAudioStatus.effectiveState == .presetImmersion(.motion)
      && !model.immersiveAudioStatus.isSetting
      && model.immersiveAudioStatus.setFailure == nil
  }
  presentation = model.immersiveAudio
  #expect(presentation.motion.isConfirmed)
  #expect(presentation.still.isConfirmed == false)
  #expect(presentation.error == nil)
  #expect(await fake.immersiveTargets() == [.motion, .motion])

  // Guard rejection maps to “Change rejected. Try again.” and rolls back.
  await fake.enqueueImmersiveSetOutcome(.failure(.autoCNCActive(1)))
  await model.setImmersive(.still)
  try await waitUntil("autoCNC failure applied") {
    !model.immersiveAudioStatus.isSetting && model.immersiveAudioStatus.setFailure != nil
  }
  #expect(model.immersiveAudioStatus.effectiveState == .presetImmersion(.motion))
  presentation = model.immersiveAudio
  #expect(presentation.error?.message == "Change rejected. Try again.")
  #expect(presentation.motion.isConfirmed)
  #expect(presentation.still.isConfirmed == false)
  #expect(presentation.error?.detail?.contains("Auto-CNC") == true)

  // Cancel/dismiss keeps the confirmed selection and clears the error row.
  model.dismissImmersiveError()
  #expect(model.immersiveAudioStatus.setFailure == nil)
  #expect(model.immersiveAudio.error == nil)
  #expect(model.immersiveAudio.motion.isConfirmed)
  await fake.finish()
}

@MainActor
@Test func fakeUnavailableProfilesDisableControlAndSendNoWrites() async throws {
  // Gen 2 default profile.
  let fake = FakeSession()
  await fake.setDefaultMode(.immersion)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReady(fake, productID: 0x4082, firmware: "2.0.1+virtual")
  try await waitUntil("gen2 immersion resolved read-only") {
    model.listeningModeStatus.mode == .immersion
      && !model.isRefreshingMode
      && model.immersiveAudioStatus.effectiveState == .presetImmersion(.still)
  }
  #expect(model.capabilities?.supportsImmersiveWrites == false)
  let presentation = model.immersiveAudio
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled == false)
  #expect(presentation.unavailableText == "Immersive Audio unavailable")
  let setCallsBefore = await fake.count(of: "setImmersive")
  await model.setImmersive(.motion)
  #expect(await fake.count(of: "setImmersive") == setCallsBefore)
  #expect(model.immersiveAudioStatus.setFailure == nil)
  #expect(model.immersiveAudioStatus.confirmedSpatial == .still)
  await fake.finish()

  // Unknown `.none` path with a resolution failure.
  let unknownFake = FakeSession()
  await unknownFake.setDefaultMode(.immersion)
  await unknownFake.enqueueImmersiveResolutionOutcome(
    .success(
      ImmersiveModeResolution(
        mode: .immersion,
        path: .none,
        connectionGeneration: 1,
        reading: nil,
        readFailure: .unsupportedPath
      )))
  let unknownModel = AppModel(
    session: unknownFake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { unknownModel.state == .idle }
  await emitReady(unknownFake, productID: 0x9999, firmware: "0.0.1+virtual")
  try await waitUntil("unknown resolution applied") {
    unknownModel.listeningModeStatus.mode == .immersion
      && !unknownModel.isRefreshingMode
      && unknownModel.immersiveAudioStatus.failure == .unsupportedPath
  }
  let unknownPresentation = unknownModel.immersiveAudio
  #expect(unknownPresentation.isVisible)
  #expect(unknownPresentation.isEnabled == false)
  #expect(unknownPresentation.unavailableText == "Immersive Audio unavailable")
  await unknownModel.setImmersive(.still)
  #expect(await unknownFake.count(of: "setImmersive") == 0)
  await unknownFake.finish()
}

@MainActor
@Test func fakeZeroFFResolutionMergesBannerAndReadOnlyRefreshNeverWrites() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.liveModified)
  await fake.enqueueImmersiveResolutionOutcome(
    .success(
      ImmersiveModeResolution(
        mode: .liveModified,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        reading: ImmersiveAudioReadResult(
          path: .spatialAudio5_15, connectionGeneration: 1, spatial: .still, rawPayload: [1]),
        resolvedModifiedSpatial: .still
      )))
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReady(fake)
  try await waitUntil("0xFF resolved modified still") {
    model.listeningModeStatus.mode == .liveModified
      && !model.isRefreshingMode
      && model.immersiveAudioStatus.effectiveState == .modifiedImmersion(.still)
      && !model.immersiveAudioStatus.isStale
  }
  #expect(model.listeningMode.rows.allSatisfy { !$0.isConfirmed })
  #expect(model.listeningMode.banner?.kind == .modifiedImmersion)
  #expect(model.listeningMode.banner?.text == "Modified — Immersive (Still)")
  #expect(model.listeningMode.banner?.accessibilityIdentifier == "immersive.modifiedBanner")
  var presentation = model.immersiveAudio
  #expect(presentation.isVisible)
  #expect(presentation.isModifiedImmersion)
  #expect(presentation.still.isConfirmed)
  #expect(presentation.modifiedBanner?.text == "Modified — Immersive (Still)")
  #expect(await fake.count(of: "resolveImmersiveMode") >= 1)
  #expect(await fake.count(of: "setImmersive") == 0)

  // Refresh to unresolved 0xFF -> generic modified banner, hidden control.
  await fake.enqueueImmersiveResolutionOutcome(
    .success(
      ImmersiveModeResolution(
        mode: .liveModified,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        reading: ImmersiveAudioReadResult(
          path: .spatialAudio5_15, connectionGeneration: 1, spatial: .off, rawPayload: [0]),
        resolvedModifiedSpatial: nil
      )))
  await model.refreshMode()
  try await waitUntil("0xFF unresolved") {
    model.immersiveAudioStatus.effectiveState == .none
      && !model.immersiveAudioStatus.isStale
      && !model.isRefreshingMode
  }
  #expect(model.listeningMode.rows.allSatisfy { !$0.isConfirmed })
  #expect(model.listeningMode.banner?.kind == .modified)
  #expect(model.listeningMode.banner?.text == "Current mode was changed on the headphones")
  presentation = model.immersiveAudio
  #expect(presentation.isVisible == false)
  #expect(await fake.count(of: "setImmersive") == 0)
  await fake.finish()
}

@MainActor
@Test func fakeStaleGenerationDisconnectAndProductChangeGuards() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.immersion)
  await fake.setImmersiveResolutionsManual(true)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReady(fake, productID: 0x4066, firmware: "1.0.0", generation: 1)
  try await waitUntil("generation 1 resolution pending") { model.isRefreshingMode }
  try await waitForPendingImmersiveResolutions(fake)
  #expect(await fake.resolveNextPendingImmersiveResolution(
    .success(
      ImmersiveModeResolution(
        mode: .immersion,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        reading: ImmersiveAudioReadResult(
          path: .spatialAudio5_15, connectionGeneration: 1, spatial: .still, rawPayload: [1])
      ))))
  try await waitUntil("gen1 immersive still fresh") {
    model.immersiveAudioStatus.effectiveState == .presetImmersion(.still)
      && !model.isRefreshingMode
      && !model.immersiveAudioStatus.isStale
  }

  // Start a set, then drop the connection; pending/error UI clears and the
  // late stale success cannot overwrite the retained confirmed setting.
  await fake.setImmersiveSetsManual(true)
  let setTask = Task { await model.setImmersive(.motion) }
  try await waitUntil("set pending before drop") {
    model.immersiveAudioStatus.isSetting
  }
  try await waitForPendingImmersiveSets(fake)
  await fake.emit(state: .reconnecting(attempt: 1), connectionGeneration: 0)
  try await waitUntil("reconnecting mirrored") {
    model.state == .reconnecting(attempt: 1)
  }
  #expect(model.immersiveAudioStatus.isStale)
  #expect(model.immersiveAudioStatus.isSetting == false)
  #expect(model.immersiveAudioStatus.pendingTarget == nil)
  #expect(model.immersiveAudioStatus.setFailure == nil)
  #expect(model.immersiveAudio.isVisible == false)
  #expect(await fake.resolveNextPendingImmersiveSet(
    .success(
      ImmersiveAudioSetResult(
        target: .motion,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        initialMode: .immersion,
        modeAfter: .immersion,
        startedFromLiveModified: false,
        readingAfter: ImmersiveAudioReadResult(
          path: .spatialAudio5_15, connectionGeneration: 1, spatial: .motion, rawPayload: [2])
      ))))
  await setTask.value
  #expect(model.immersiveAudioStatus.effectiveState == .presetImmersion(.still))
  #expect(model.immersiveAudioStatus.isStale)
  #expect(model.immersiveAudio.isVisible == false)

  // Product change clears the old Immersive state immediately, then resolves
  // the new product's path (Gen 2 default writes gated off).
  await fake.emit(
    state: .ready(DeviceInfo(productID: 0x4082, variant: 1, firmware: "2.0.0")),
    deviceInfo: DeviceInfo(productID: 0x4082, variant: 1, firmware: "2.0.0"),
    capabilities: DeviceCapabilityResolver.resolve(productID: 0x4082, firmware: "2.0.0"),
    connectionGeneration: 2
  )
  try await waitUntil("product change clears old immersive state") {
    if case .ready(let info) = model.state,
      info.productID == 0x4082,
      model.immersiveAudioStatus.path == .audioModesSettings31_10,
      model.immersiveAudioStatus.effectiveState == .presetImmersionUnresolved,
      model.immersiveAudioStatus.isStale
    {
      return model.isRefreshingMode
    }
    return false
  }
  #expect(model.immersiveAudioStatus.path == .audioModesSettings31_10)
  #expect(model.immersiveAudioStatus.writesEnabled == false)
  try await waitForPendingImmersiveResolutions(fake)
  #expect(await fake.resolveNextPendingImmersiveResolution(
    .success(
      ImmersiveModeResolution(
        mode: .immersion,
        path: .audioModesSettings31_10,
        connectionGeneration: 2,
        reading: ImmersiveAudioReadResult(
          path: .audioModesSettings31_10,
          connectionGeneration: 2,
          liveSettings: AudioModesSettings(
            cnc: 3, autoCNC: 0, spatial: .motion, windBlock: 2, anc: 1),
          rawPayload: [3, 0, 2, 2, 1]
        )
      ))))
  try await waitForImmersiveState(model, .presetImmersion(.motion), mode: .immersion)
  #expect(model.immersiveAudio.isVisible)
  #expect(model.immersiveAudio.isEnabled == false)
  #expect(model.immersiveAudio.unavailableText == "Immersive Audio unavailable")
  #expect(model.immersiveAudioStatus.path == .audioModesSettings31_10)

  // Out-of-order resolution from an old generation is ignored.
  let staleResolution = Task {
    await model.refreshMode()
  }
  try await waitForPendingImmersiveResolutions(fake)
  #expect(await fake.resolveNextPendingImmersiveResolution(
    .success(
      ImmersiveModeResolution(
        mode: .immersion,
        path: .audioModesSettings31_10,
        connectionGeneration: 1,
        reading: ImmersiveAudioReadResult(
          path: .audioModesSettings31_10,
          connectionGeneration: 1,
          liveSettings: AudioModesSettings(
            cnc: 3, autoCNC: 0, spatial: .still, windBlock: 2, anc: 1),
          rawPayload: [3, 0, 1, 2, 1]
        )
      ))))
  await staleResolution.value
  // Old-generation result was discarded (state was prepared stale, not
  // confirmed as Still); a fresh refresh resolves the current generation.
  #expect(model.immersiveAudioStatus.effectiveState != .presetImmersion(.still))
  await fake.enqueueImmersiveResolutionOutcome(
    .success(
      ImmersiveModeResolution(
        mode: .immersion,
        path: .audioModesSettings31_10,
        connectionGeneration: 2,
        reading: ImmersiveAudioReadResult(
          path: .audioModesSettings31_10,
          connectionGeneration: 2,
          liveSettings: AudioModesSettings(
            cnc: 3, autoCNC: 0, spatial: .still, windBlock: 2, anc: 1),
          rawPayload: [3, 0, 1, 2, 1]
        )
      )))
  await model.refreshMode()
  try await waitForImmersiveState(model, .presetImmersion(.still), mode: .immersion)
  await fake.finish()
}

@MainActor
@Test func fakeModePushQuietClearsPendingSetAndPushZeroFFResolvesReadOnly() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.immersion)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitUntil("immersion still fresh") {
    model.listeningModeStatus.mode == .immersion
      && !model.isRefreshingMode
      && model.immersiveAudioStatus.effectiveState == .presetImmersion(.still)
  }

  await fake.setImmersiveSetsManual(true)
  let setTask = Task { await model.setImmersive(.motion) }
  try await waitUntil("set pending") { model.immersiveAudioStatus.isSetting }
  try await waitForPendingImmersiveSets(fake)

  // Current-generation push to Quiet clears/hides the control and pending UI.
  await fake.emitModePush(.quiet, generation: 1)
  try await waitUntil("quiet push applied") {
    model.listeningModeStatus.mode == .quiet
      && !model.listeningModeStatus.isStale
  }
  #expect(model.immersiveAudioStatus.effectiveState == .none)
  #expect(model.immersiveAudioStatus.isSetting == false)
  #expect(model.immersiveAudioStatus.pendingTarget == nil)
  #expect(model.immersiveAudioStatus.setFailure == nil)
  #expect(model.immersiveAudio.isVisible == false)

  // Late success from the superseded set is ignored.
  #expect(await fake.resolveNextPendingImmersiveSet(
    .success(
      ImmersiveAudioSetResult(
        target: .motion,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        initialMode: .immersion,
        modeAfter: .immersion,
        startedFromLiveModified: false,
        readingAfter: ImmersiveAudioReadResult(
          path: .spatialAudio5_15, connectionGeneration: 1, spatial: .motion, rawPayload: [2])
      ))))
  await setTask.value
  #expect(model.immersiveAudioStatus.effectiveState == .none)
  #expect(model.immersiveAudioStatus.isSetting == false)
  #expect(model.immersiveAudioStatus.setFailure == nil)
  #expect(model.immersiveAudio.isVisible == false)

  // Push 0xFF triggers read-only re-resolution and the merged edited banner.
  await fake.enqueueImmersiveResolutionOutcome(
    .success(
      ImmersiveModeResolution(
        mode: .liveModified,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        reading: ImmersiveAudioReadResult(
          path: .spatialAudio5_15, connectionGeneration: 1, spatial: .motion, rawPayload: [2]),
        resolvedModifiedSpatial: .motion
      )))
  let setCallsBefore = await fake.count(of: "setImmersive")
  let resolutionsBefore = await fake.count(of: "resolveImmersiveMode")
  await fake.emitModePush(.liveModified, generation: 1)
  try await waitUntil("0xFF push resolved read-only") {
    model.listeningModeStatus.mode == .liveModified
      && model.immersiveAudioStatus.effectiveState == .modifiedImmersion(.motion)
      && !model.immersiveAudioStatus.isStale
      && !model.isRefreshingImmersive
  }
  #expect(model.listeningMode.banner?.kind == .modifiedImmersion)
  #expect(model.listeningMode.banner?.text == "Modified — Immersive (Motion)")
  #expect(model.immersiveAudio.isVisible)
  #expect(await fake.count(of: "setImmersive") == setCallsBefore)
  #expect(await fake.count(of: "resolveImmersiveMode") > resolutionsBefore)
  await fake.finish()
}

@MainActor
@Test func fakeModeRefreshFailureAndDisconnectMarkImmersiveStaleUnavailable() async throws {
  let fake = FakeSession()
  await fake.setDefaultMode(.immersion)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitUntil("immersion fresh") {
    model.listeningModeStatus.mode == .immersion
      && !model.isRefreshingMode
      && model.immersiveAudioStatus.effectiveState == .presetImmersion(.still)
  }

  await fake.enqueueModeReadOutcome(.failure(.timeout))
  await model.refreshMode()
  try await waitUntil("mode refresh failed") {
    model.listeningModeStatus.failure == .timeout && !model.isRefreshingMode
  }
  #expect(model.immersiveAudioStatus.isStale)
  #expect(model.immersiveAudio.isVisible == false)

  await fake.emit(state: .unavailable(.bluetoothOff), connectionGeneration: 0)
  try await waitUntil("unavailable mirrored") {
    model.state == .unavailable(.bluetoothOff)
  }
  #expect(model.immersiveAudioStatus.isStale)
  #expect(model.immersiveAudio.isVisible == false)
  await model.disconnect()
  #expect(model.immersiveAudio.isVisible == false)
  #expect(model.immersiveAudioStatus.isStale)
  await fake.finish()
}

@MainActor
@Test func fakeGen1PresetDetachToLiveModifiedConfirmsAsModifiedImmersion() async throws {
  // Real Gen 1 hardware (1.6.7+g6ebabd2) detaches preset Immersion (2) to
  // 0xFF when 5.15 Still/Motion changes. The verified read-back resolves as
  // modified Immersion: merged banner, Still/Motion confirmed, no preset row
  // highlighted, and no error.
  let fake = FakeSession()
  await fake.setDefaultMode(.immersion)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    now: { immersiveTestDate }
  )
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReady(fake)
  try await waitUntil("immersion resolved") {
    model.listeningModeStatus.mode == .immersion
      && !model.isRefreshingMode
      && model.immersiveAudioStatus.effectiveState == .presetImmersion(.still)
      && !model.immersiveAudioStatus.isStale
  }

  let reading = ImmersiveAudioReadResult(
    path: .spatialAudio5_15,
    connectionGeneration: 1,
    spatial: .motion,
    rawPayload: [SpatialAudioSetting.motion.rawValue]
  )
  await fake.enqueueImmersiveSetOutcome(
    .success(
      ImmersiveAudioSetResult(
        target: .motion,
        path: .spatialAudio5_15,
        connectionGeneration: 1,
        initialMode: .immersion,
        modeAfter: .liveModified,
        startedFromLiveModified: false,
        readingAfter: reading
      )))
  await model.setImmersive(.motion)
  try await waitUntil("detached preset confirmed as modified immersion") {
    model.listeningModeStatus.mode == .liveModified
      && !model.listeningModeStatus.isStale
      && model.immersiveAudioStatus.effectiveState == .modifiedImmersion(.motion)
      && !model.immersiveAudioStatus.isSetting
  }

  let presentation = model.immersiveAudio
  #expect(presentation.isModifiedImmersion)
  #expect(presentation.motion.isConfirmed)
  #expect(presentation.still.isConfirmed == false)
  #expect(presentation.modifiedBanner?.text == "Modified — Immersive (Motion)")
  #expect(presentation.error == nil)
  #expect(model.listeningMode.rows.allSatisfy { !$0.isConfirmed })
  #expect(model.listeningMode.banner?.text.contains("Modified — Immersive (Motion)") == true)
  await fake.finish()
}
