import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let switchTestDate = Date(timeIntervalSince1970: 1_700_000_000)

private func switchAddress(_ suffix: UInt8) throws -> DeviceAddress {
  try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
}

private func switchHost(
  _ address: DeviceAddress,
  name: String? = nil,
  connected: Bool = false,
  connectionKnown: Bool = false,
  active: Bool = false,
  thisMac: Bool = false,
  flags: UInt8 = 0,
  metadataState: HostMetadataState = .loading
) -> RememberedHost {
  RememberedHost(
    address: address,
    name: name,
    isConnected: connected,
    isConnectionKnown: connectionKnown,
    isActive: active,
    isThisMac: thisMac,
    flags: flags,
    metadataState: metadataState
  )
}

private func switchSnapshot(
  remembered: [RememberedHost],
  activeAddress: DeviceAddress? = nil,
  activeAddresses: [DeviceAddress] = [],
  auxiliaryActive: Bool = false,
  thisMacAddress: DeviceAddress? = nil,
  activeReported: Bool = true,
  lastUpdated: Date = switchTestDate,
  hostListFailure: AudioSourcesFailure? = nil,
  activeSourceFailure: AudioSourcesFailure? = nil
) -> AudioSourcesSnapshot {
  AudioSourcesSnapshot(
    remembered: remembered,
    activeAddress: activeAddress,
    activeAddresses: activeAddresses,
    auxiliaryActive: auxiliaryActive,
    thisMacAddress: thisMacAddress,
    activeReported: activeReported,
    lastUpdated: lastUpdated,
    hostListFailure: hostListFailure,
    activeSourceFailure: activeSourceFailure
  )
}

private func switchMetadataResult(
  address: DeviceAddress,
  name: String?,
  linked: Bool,
  generation: UInt64 = 1
) throws -> HostMetadataReadResult {
  let nameBytes = name.map { Array($0.utf8) } ?? []
  let info = try HostInfo(
    payload: address.bytes + [linked ? 0x01 : 0x00, 0x00, 0x00] + nameBytes)
  return HostMetadataReadResult(
    address: address, info: info, rawPayload: info.rawPayload, connectionGeneration: generation)
}

@MainActor
private func makeSwitchAppModel(
  fake: FakeSession,
  clock: any BmapClock = VirtualClock(),
  batteryDebounce: Duration = .seconds(3600)
) -> AppModel {
  AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: batteryDebounce,
    now: { switchTestDate }
  )
}

@MainActor
private func emitReadyForSwitch(
  _ fake: FakeSession,
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1
) async {
  let info = DeviceInfo(productID: productID, variant: 1, firmware: "1.0.0+virtual")
  let capabilities = DeviceCapabilityResolver.resolve(productID: productID, firmware: info.firmware)
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    connectionGeneration: generation
  )
}

@MainActor
private func enqueueMetadataForSnapshot(_ fake: FakeSession, _ snapshot: AudioSourcesSnapshot) async {
  for host in snapshot.remembered {
    if let result = try? switchMetadataResult(
      address: host.address, name: host.name,
      linked: host.isConnectionKnown ? host.isConnected : false)
    {
      await fake.enqueueHostMetadataOutcome(.success(result), for: host.address)
    }
  }
}

@MainActor
private func prepareLoadedAudioModel(
  fake: FakeSession,
  snapshot: AudioSourcesSnapshot,
  generation: UInt64 = 1
) async throws -> AppModel {
  let model = makeSwitchAppModel(fake: fake)
  try await waitUntil("idle mirrored") { model.state == .idle }
  await enqueueMetadataForSnapshot(fake, snapshot)
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: snapshot, connectionGeneration: generation)))
  await emitReadyForSwitch(fake, generation: generation)
  try await waitUntil("loaded snapshot and metadata") {
    model.audioSourcesStatus.snapshot != nil
      && !model.audioSourcesStatus.isStale
      && !model.isRefreshingAudioSources
      && !model.audioSourcesStatus.metadataPassInProgress
  }
  return model
}

@MainActor
private func waitForSwitchFinished(_ model: AppModel) async throws {
  try await waitUntil("switch finished and reconciled") {
    !model.audioSourceSwitchStatus.isSwitching
      && !model.isRefreshingAudioSources
      && !model.audioSourcesStatus.metadataPassInProgress
  }
}

@MainActor
private func waitAsyncSwitch(
  _ description: String,
  timeout: Duration = .seconds(30),
  condition: @escaping @MainActor () async -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await condition() { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: description)
}

@MainActor
@Test func pendingStageGuidanceNoOptimisticActiveAndConfirmationReconciliation() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let activePhoneSnapshot = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: activePhoneSnapshot)
  #expect(model.audioSources.rows.map(\.displayName) == ["Synthetic Phone", "Synthetic Mac"])
  #expect(model.audioSources.rows[1].action.title == "Switch")
  #expect(model.audioSources.rows[1].action.isEnabled)
  #expect(model.audioSources.rows[0].action.disabledReason == "Already playing on this source.")

  await fake.setAudioSourceSwitchesManual(true)
  let task = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncSwitch("switch call pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  #expect(model.audioSourceSwitchStatus.isSwitching)
  #expect(model.audioSourceSwitchStatus.pendingTarget == mac)
  #expect(model.audioSourceSwitchStatus.progress == .preparing)
  #expect(model.audioSources.switchProgressText == "Checking audio sources…")
  #expect(model.audioSources.switchProgressIdentifier == "audioSources.switch.progress")
  #expect(model.audioSources.switchStopAction?.title == "Cancel")
  #expect(model.audioSources.switchStopAction?.accessibilityIdentifier == "audioSources.switch.cancelButton")
  // Pending row spinner and busy-disabled sibling; no optimistic active move.
  #expect(model.audioSources.rows[1].action.showsProgress)
  #expect(model.audioSources.rows[1].action.isEnabled == false)
  #expect(model.audioSources.rows[1].pendingSpinnerIdentifier == "audioSources.switch.spinner.\(mac.description)")
  #expect(model.audioSources.rows[0].action.disabledReason == "Another source switch is in progress.")
  #expect(model.audioSources.rows[0].isActive)
  #expect(!model.audioSources.rows[1].isActive)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == phone)

  // Staged progress from the session event stream drives guidance and the
  // Stop Waiting action without highlighting the target.
  await fake.emitAudioSourceSwitchProgress(
    target: mac, generation: 1, progress: .waitingForActiveSource(target: mac, attempt: 1))
  try await waitUntil("guidance progress applied") {
    model.audioSources.switchProgressText
      == "Still waiting for Synthetic Mac to become the active source."
  }
  #expect(model.audioSources.switchStopAction?.title == "Stop Waiting")
  #expect(model.audioSources.switchStopAction?.accessibilityIdentifier == "audioSources.switch.stopWaitingButton")
  #expect(model.audioSources.switchProgressText?.contains("Synthetic Mac") == true)
  #expect(model.audioSources.rows[1].action.title == "Switching…")
  #expect(!model.audioSources.rows[1].isActive)

  // Confirmation applies the session-confirmed snapshot, then reconciles with
  // a fresh read-only pass.
  let confirmedSnapshot = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: false,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, active: true,
        thisMac: true, flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: mac,
    activeAddresses: [mac],
    thisMacAddress: mac,
    lastUpdated: switchTestDate.addingTimeInterval(1)
  )
  await enqueueMetadataForSnapshot(fake, confirmedSnapshot)
  let fastCountBefore = await fake.audioSourcesFastCount()
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .result(.completed(
      AudioSourceSwitchCompletion(
        target: mac,
        outcome: .routed,
        confirmation: .routingCommandAndActiveSourceReadback,
        routingCapability: .supported,
        connectionGeneration: 1,
        snapshot: confirmedSnapshot
      )))))
  await task.value
  try await waitForSwitchFinished(model)
  #expect(model.audioSourceSwitchStatus.isSwitching == false)
  #expect(model.audioSourceSwitchStatus.pendingTarget == nil)
  #expect(model.audioSourceSwitchStatus.failure == nil)
  #expect(model.audioSourceSwitchStatus.routingCapability == .supported)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == mac)
  #expect(model.audioSources.rows[1].isActive)
  #expect(!model.audioSources.rows[0].isActive)
  #expect(model.audioSources.switchProgressText == nil)
  #expect(model.audioSources.switchError == nil)
  #expect(await fake.audioSourcesFastCount() > fastCountBefore)
  #expect(await fake.requestedAudioSourceSwitchTargets() == [mac])
  #expect(await fake.requestedAudioSourceSwitchConsents() == [nil])
  await fake.finish()
}

@MainActor
@Test func unconfirmedFailureReconcilesShowsStreamingCopyAndRetryCancelWork() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
  await fake.setAudioSourceSwitchesManual(true)

  let task = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncSwitch("pending switch") { await fake.pendingAudioSourceSwitchCount() == 1 }
  let fastBefore = await fake.audioSourcesFastCount()
  await enqueueMetadataForSnapshot(fake, initial)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .failure(.unconfirmed(.activeSourceNotTarget(lastObserved: phone)))))
  await task.value
  try await waitForSwitchFinished(model)

  let failure = try #require(model.audioSourceSwitchStatus.failure)
  #expect(failure.target == mac)
  #expect(failure.failure == .unconfirmed(.activeSourceNotTarget(lastObserved: phone)))
  #expect(failure.isRetryable)
  #expect(model.audioSources.switchError?.headline
    == "Streaming may have changed, but Bose did not confirm the active source.")
  #expect(model.audioSources.switchError?.accessibilityIdentifier == "audioSources.switch.error")
  #expect(model.audioSources.switchError?.retryIdentifier == "audioSources.switch.retryButton")
  #expect(model.audioSources.switchError?.cancelIdentifier == "audioSources.switch.cancelButton")
  #expect(model.audioSources.switchError?.isRetryEnabled == true)
  // Reconciliation refreshed from read-only state and never made the target
  // active.
  #expect(await fake.audioSourcesFastCount() > fastBefore)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == phone)
  #expect(model.audioSources.rows[0].isActive)
  #expect(!model.audioSources.rows[1].isActive)

  // Retry re-requests the same target without reusing any old consent, and
  // confirms after the session result.
  let retryTask = Task { await model.retryAudioSourceSwitch() }
  try await waitAsyncSwitch("retry pending") { await fake.pendingAudioSourceSwitchCount() == 1 }
  #expect(await fake.requestedAudioSourceSwitchTargets() == [mac, mac])
  #expect(await fake.requestedAudioSourceSwitchConsents() == [nil, nil])
  let confirmed = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, active: true,
        thisMac: true, flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: mac,
    activeAddresses: [mac],
    thisMacAddress: mac
  )
  await enqueueMetadataForSnapshot(fake, confirmed)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .result(.completed(
      AudioSourceSwitchCompletion(
        target: mac,
        outcome: .routed,
        confirmation: .routingCommandAndActiveSourceReadback,
        routingCapability: .supported,
        connectionGeneration: 1,
        snapshot: confirmed
      )))))
  await retryTask.value
  try await waitForSwitchFinished(model)
  #expect(model.audioSourceSwitchStatus.failure == nil)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == mac)
  #expect(model.audioSources.rows[1].isActive)

  // Trigger another inline error to verify Cancel/dismiss clears only the
  // error and keeps the confirmed snapshot.
  let failTask = Task { await model.switchAudioSource(to: phone) }
  try await waitAsyncSwitch("second failure pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  await enqueueMetadataForSnapshot(fake, confirmed)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(.failure(.routeTimeout)))
  await failTask.value
  try await waitForSwitchFinished(model)
  #expect(model.audioSourceSwitchStatus.failure?.failure == .routeTimeout)
  #expect(model.audioSources.switchError?.headline
    == "The headphones didn't respond to the switch request. Try again.")
  model.cancelAudioSourceSwitchError()
  #expect(model.audioSourceSwitchStatus.failure == nil)
  #expect(model.audioSources.switchError == nil)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == mac)
  #expect(model.audioSources.rows[1].isActive)
  #expect(await fake.requestedAudioSourceSwitchTargets() == [mac, mac, phone])
  await fake.finish()
}

@MainActor
@Test func fallbackDisconnectPromptShownAndDeclineSendsNothing() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
  await fake.enqueueAudioSourceSwitchOutcome(
    .result(.requiresConsent(
      prompt: .disconnectFallback(host: phone, target: mac),
      routingCapability: .unsupported,
      connectionGeneration: 1
    )))

  await model.switchAudioSource(to: mac)
  #expect(model.audioSourceSwitchStatus.isSwitching == false)
  #expect(model.audioSourceSwitchStatus.prompt == .disconnectFallback(host: phone, target: mac))
  #expect(model.audioSourceSwitchStatus.routingCapability == .unsupported)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == phone)
  #expect(!model.audioSources.rows[1].isActive)
  #expect(model.audioSources.routingUnsupportedText?.contains("can't move playback directly") == true)
  #expect(model.audioSources.routingUnsupportedIdentifier == "audioSources.routing.unsupported")
  let prompt = try #require(model.audioSources.switchPrompt)
  #expect(prompt.message == "Disconnect Synthetic Phone and switch to Synthetic Mac?")
  #expect(prompt.detail?.contains("Synthetic Phone") == true)
  #expect(prompt.confirmTitle == "Disconnect and Switch")
  #expect(prompt.cancelTitle == "Cancel")
  #expect(prompt.accessibilityIdentifier == "audioSources.switch.prompt")
  #expect(prompt.confirmIdentifier == "audioSources.switch.prompt.confirmButton")
  #expect(prompt.cancelIdentifier == "audioSources.switch.prompt.cancelButton")
  #expect(await fake.requestedAudioSourceSwitchConsents() == [nil])
  #expect(await fake.count(of: "switchAudioSource") == 1)

  // Declining sends no further session call/command.
  model.cancelAudioSourceSwitchPrompt()
  #expect(model.audioSourceSwitchStatus.prompt == nil)
  #expect(model.audioSources.switchPrompt == nil)
  #expect(await fake.count(of: "switchAudioSource") == 1)
  await fake.finish()
}

@MainActor
@Test func confirmingFallbackPromptPassesExactDisconnectConsent() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
  await fake.enqueueAudioSourceSwitchOutcome(
    .result(.requiresConsent(
      prompt: .disconnectFallback(host: phone, target: mac),
      routingCapability: .unsupported,
      connectionGeneration: 1
    )))
  await model.switchAudioSource(to: mac)
  #expect(model.audioSourceSwitchStatus.prompt != nil)

  await fake.setAudioSourceSwitchesManual(true)
  let task = Task { await model.confirmAudioSourceSwitchPrompt() }
  try await waitAsyncSwitch("consented switch pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  #expect(await fake.requestedAudioSourceSwitchTargets() == [mac, mac])
  #expect(await fake.requestedAudioSourceSwitchConsents() == [nil, .disconnectHost(phone)])
  #expect(model.audioSourceSwitchStatus.prompt == nil)
  #expect(model.audioSourceSwitchStatus.isSwitching)

  let confirmed = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: false, connectionKnown: true,
        metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, active: true,
        thisMac: true, flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: mac,
    activeAddresses: [mac],
    thisMacAddress: mac
  )
  await enqueueMetadataForSnapshot(fake, confirmed)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .result(.completed(
      AudioSourceSwitchCompletion(
        target: mac,
        outcome: .disconnectedAndSwitched(disconnectedHost: phone),
        confirmation: .activeSourceReadback,
        routingCapability: .unsupported,
        connectionGeneration: 1,
        snapshot: confirmed
      )))))
  await task.value
  try await waitForSwitchFinished(model)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == mac)
  #expect(model.audioSources.rows[1].isActive)
  #expect(model.audioSourceSwitchStatus.routingCapability == .unsupported)
  await fake.finish()
}

@MainActor
@Test func twoHostsWarningConfirmConsentAndDeclineNoCommand() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let tablet = try switchAddress(0x03)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(tablet, name: "Synthetic Tablet", metadataState: .loaded),
    ],
    activeAddress: phone,
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
  await fake.enqueueAudioSourceSwitchOutcome(
    .result(.requiresConsent(
      prompt: .twoHostsWarning(target: tablet, linkedHosts: [phone, mac]),
      routingCapability: .unknown,
      connectionGeneration: 1
    )))
  await model.switchAudioSource(to: tablet)
  let prompt = try #require(model.audioSources.switchPrompt)
  #expect(prompt.message
    == "Two devices are already connected. Connecting Synthetic Tablet may replace one of them.")
  #expect(prompt.confirmTitle == "Connect Anyway")
  #expect(prompt.cancelTitle == "Cancel")
  #expect(prompt.detail?.contains("two devices") == true)

  // Declining sends no command/call.
  model.cancelAudioSourceSwitchPrompt()
  #expect(await fake.count(of: "switchAudioSource") == 1)
  #expect(await fake.requestedAudioSourceSwitchConsents() == [nil])

  // Re-present prompt and confirm: consent token is .connectWithTwoHosts.
  await fake.enqueueAudioSourceSwitchOutcome(
    .result(.requiresConsent(
      prompt: .twoHostsWarning(target: tablet, linkedHosts: [phone, mac]),
      routingCapability: .unknown,
      connectionGeneration: 1
    )))
  await model.switchAudioSource(to: tablet)
  await fake.setAudioSourceSwitchesManual(true)
  let task = Task { await model.confirmAudioSourceSwitchPrompt() }
  try await waitAsyncSwitch("two-host consent pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  #expect(await fake.requestedAudioSourceSwitchConsents() == [
    nil, nil, .connectWithTwoHosts,
  ])
  #expect(await fake.resolveNextPendingAudioSourceSwitch(.failure(.cancelled)))
  await task.value
  try await waitForSwitchFinished(model)
  await fake.finish()
}

@MainActor
@Test func stopWaitingCancelsPollingClearsPendingAndReconcilesReadOnlyState() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
  await fake.setAudioSourceSwitchesManual(true)
  let task = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncSwitch("pending switch") { await fake.pendingAudioSourceSwitchCount() == 1 }
  await fake.emitAudioSourceSwitchProgress(
    target: mac, generation: 1, progress: .waitingForLink(target: mac, attempt: 1))
  try await waitUntil("waiting guidance") {
    model.audioSources.switchStopAction?.title == "Stop Waiting"
  }
  let fastBefore = await fake.audioSourcesFastCount()
  await enqueueMetadataForSnapshot(fake, initial)
  await model.stopWaitingForAudioSourceSwitch()
  await task.value
  try await waitForSwitchFinished(model)
  #expect(model.audioSourceSwitchStatus.isSwitching == false)
  #expect(model.audioSourceSwitchStatus.pendingTarget == nil)
  #expect(model.audioSourceSwitchStatus.failure == nil)
  #expect(model.audioSourceSwitchStatus.notice == .stoppedWaiting(target: mac))
  #expect(model.audioSources.switchNoticeText?.contains("Stopped waiting") == true)
  #expect(model.audioSources.switchNoticeIdentifier == "audioSources.switch.notice")
  #expect(await fake.count(of: "cancelAudioSourceSwitch") >= 1)
  #expect(await fake.audioSourcesFastCount() > fastBefore)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == phone)
  #expect(!model.audioSources.rows[1].isActive)
  await fake.finish()
}

@MainActor
@Test func routingUnsupportedResultShowsFirmwareCopyAndReconciles() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
  let fastBefore = await fake.audioSourcesFastCount()
  await fake.enqueueAudioSourceSwitchOutcome(
    .result(.unsupported(
      reason: .firmwareCannotRoute,
      target: mac,
      routingCapability: .unsupported,
      connectionGeneration: 1
    )))
  await enqueueMetadataForSnapshot(fake, initial)
  await model.switchAudioSource(to: mac)
  try await waitForSwitchFinished(model)
  #expect(model.audioSourceSwitchStatus.failure?.failure == .routingUnsupported)
  #expect(model.audioSources.switchError?.headline
    == "Source switching is not supported by this firmware.")
  #expect(model.audioSources.switchError?.detail?.contains("Synthetic Mac") == true)
  #expect(model.audioSources.switchError?.isRetryEnabled == true)
  #expect(model.audioSourceSwitchStatus.routingCapability == .unsupported)
  #expect(await fake.audioSourcesFastCount() > fastBefore)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == phone)
  #expect(!model.audioSources.rows[1].isActive)
  await fake.finish()
}

@MainActor
@Test func disabledActionsReflectReadyStalenessLoadingBusyAndUnknownMetadata() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)

  // Loading metadata disables that row with an explanation; active row is
  // disabled as a no-op.
  do {
    let snapshot = switchSnapshot(
      remembered: [
        switchHost(
          phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
          flags: 0x01, metadataState: .loaded),
        switchHost(mac, name: "Synthetic Mac", thisMac: true, metadataState: .loading),
      ],
      activeAddress: phone,
      thisMacAddress: mac
    )
    let fake = FakeSession()
    let model = makeSwitchAppModel(fake: fake)
    try await waitUntil("idle") { model.state == .idle }
    await fake.setHostMetadataReadsManual(true)
    await fake.enqueueAudioSourcesFastOutcome(
      .success(AudioSourcesFastResult(snapshot: snapshot, connectionGeneration: 1)))
    await emitReadyForSwitch(fake, generation: 1)
    try await waitUntil("loading rows") {
      model.audioSourcesStatus.snapshot != nil && model.audioSourcesStatus.metadataPassInProgress
    }
    #expect(model.audioSources.rows[1].action.disabledReason == "Waiting for device details.")
    #expect(!model.audioSources.rows[1].action.isEnabled)
    #expect(model.audioSources.rows[0].action.disabledReason == "Already playing on this source.")
    // Metadata loading spinner is independent from switch progress.
    #expect(model.audioSources.metadataLoadingText == "Loading device details…")
    #expect(model.audioSources.switchProgressText == nil)
    #expect(model.audioSourceSwitchStatus.isSwitching == false)

    // Stale retained snapshot after refresh failure disables row actions.
    await fake.setHostMetadataReadsManual(false)
    await fake.enqueueAudioSourcesFastOutcome(.failure(.timeout))
    await model.refreshAudioSources()
    try await waitUntil("stale after failure") {
      model.audioSourcesStatus.isStale && !model.isRefreshingAudioSources
    }
    #expect(model.audioSources.rows[1].action.disabledReason
      == "Refresh audio sources before switching.")
    #expect(!model.audioSources.rows[1].action.isEnabled)
    #expect(model.audioSources.statusText == "Couldn't read audio sources. Try again.")

    // Not-ready state disables actions with connect explanation.
    await model.disconnect()
    await fake.emit(state: .idle, connectionGeneration: 0)
    try await waitUntil("idle mirrored") { model.state == .idle }
    #expect(model.audioSources.rows[1].action.disabledReason
      == "Connect to the headphones to switch sources.")
    #expect(!model.audioSources.rows[1].action.isEnabled)
    await fake.finish()
  }

  // Metadata failed with unknown connection state keeps the row switchable
  // via routing with an explanation, and error is not overly disabled.
  do {
    let snapshot = switchSnapshot(
      remembered: [
        switchHost(
          phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
          flags: 0x01, metadataState: .loaded),
        switchHost(
          mac, name: "Synthetic Mac", metadataState: .failed(.unsupported)),
      ],
      activeAddress: phone,
      thisMacAddress: mac
    )
    let fake = FakeSession()
    let fresh = makeSwitchAppModel(fake: fake)
    try await waitUntil("fresh idle") { fresh.state == .idle }
    await fake.enqueueAudioSourcesFastOutcome(
      .success(AudioSourcesFastResult(snapshot: snapshot, connectionGeneration: 1)))
    await fake.enqueueHostMetadataOutcome(.failure(.unsupported), for: phone)
    await fake.enqueueHostMetadataOutcome(.failure(.unsupported), for: mac)
    await emitReadyForSwitch(fake, generation: 1)
    try await waitUntil("failed metadata rows") {
      fresh.audioSourcesStatus.snapshot != nil
        && !fresh.audioSourcesStatus.metadataPassInProgress
        && !fresh.isRefreshingAudioSources
    }
    #expect(fresh.audioSources.rows[1].isMetadataFailed)
    #expect(fresh.audioSources.rows[1].action.title == "Switch")
    #expect(fresh.audioSources.rows[1].action.isEnabled)
    #expect(fresh.audioSources.rows[1].action.help.contains("Connection state unknown"))
    await fake.finish()
  }

  // Duplicate names are numbered in localized display order.
  do {
    let snapshot = switchSnapshot(
      remembered: [
        switchHost(
          phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
          flags: 0x01, metadataState: .loaded),
        switchHost(
          mac, name: "Synthetic Phone", connected: true, connectionKnown: true, thisMac: true,
          flags: 0x01, metadataState: .loaded),
      ],
      activeAddress: phone,
      thisMacAddress: mac
    )
    let fake = FakeSession()
    let model = try await prepareLoadedAudioModel(fake: fake, snapshot: snapshot)
    #expect(model.audioSources.rows.map(\.displayName) == [
      "Synthetic Phone", "Synthetic Phone (2)",
    ])
    #expect(model.audioSources.rows[1].accessibilityLabel.contains("Synthetic Phone (2)"))
    #expect(model.audioSources.activeSummaryText == "Playing on Synthetic Phone")
    await fake.finish()
  }
}

@MainActor
@Test func refreshMetadataSpinnerIsSeparateFromSwitchSpinnerAndPanelCloseKeepsSwitch() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
  await fake.setHostMetadataReadsManual(true)
  await fake.setAudioSourcesFastManual(true)
  let refreshTask = Task { await model.refreshAudioSources() }
  try await waitAsyncSwitch("refresh fast pending") {
    await fake.pendingAudioSourcesFastCount() == 1
  }
  #expect(model.isRefreshingAudioSources)
  #expect(model.audioSources.refresh.showsProgress)
  #expect(model.audioSourceSwitchStatus.isSwitching == false)
  #expect(model.audioSources.switchProgressText == nil)
  #expect(await fake.resolveNextPendingAudioSourcesFast(
    .success(AudioSourcesFastResult(snapshot: initial, connectionGeneration: 1))))
  await refreshTask.value
  await fake.setAudioSourcesFastManual(false)
  try await waitUntil("metadata manual pending") {
    model.audioSourcesStatus.metadataPassInProgress
      && model.audioSources.metadataLoadingText != nil
  }
  #expect(!model.isRefreshingAudioSources)
  #expect(!model.audioSources.refresh.showsProgress)
  #expect(model.audioSources.metadataLoadingText == "Loading device details…")
  #expect(model.audioSources.switchProgressText == nil)
  await model.panelDidDisappear()
  try await waitAsyncSwitch("metadata cancelled on close") {
    await fake.pendingHostMetadataCount() == 0
  }
  #expect(!model.audioSourcesStatus.metadataPassInProgress)

  // A user-confirmed in-flight switch is NOT silently cancelled on panel close.
  await fake.setHostMetadataReadsManual(false)
  await fake.setAudioSourceSwitchesManual(true)
  let switchTask = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncSwitch("switch pending before close") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  await model.panelDidAppear()
  await model.panelDidDisappear()
  #expect(model.audioSourceSwitchStatus.isSwitching)
  #expect(await fake.pendingAudioSourceSwitchCount() == 1)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(.failure(.cancelled)))
  await switchTask.value
  try await waitForSwitchFinished(model)
  #expect(model.audioSourceSwitchStatus.notice == .stoppedWaiting(target: mac))
  await fake.finish()
}

@MainActor
@Test func disconnectProductChangeAndShutdownCancelSwitchAndIgnoreStaleResults() async throws {
  let phone = try switchAddress(0x01)
  let mac = try switchAddress(0x02)
  let initial = switchSnapshot(
    remembered: [
      switchHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      switchHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01, metadataState: .loaded),
    ],
    activeAddress: phone,
    thisMacAddress: mac
  )

  // Disconnect clears pending/prompt/error and cancels the session switch.
  do {
    let fake = FakeSession()
    let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
    await fake.setAudioSourceSwitchesManual(true)
    let task = Task { await model.switchAudioSource(to: mac) }
    try await waitAsyncSwitch("pending before disconnect") {
      await fake.pendingAudioSourceSwitchCount() == 1
    }
    await model.disconnect()
    await fake.emit(state: .idle, connectionGeneration: 0)
    try await waitUntil("disconnect mirrored") { model.state == .idle }
    #expect(model.audioSourceSwitchStatus.isSwitching == false)
    #expect(model.audioSourceSwitchStatus.pendingTarget == nil)
    #expect(model.audioSourceSwitchStatus.failure == nil)
    await task.value
    #expect(await fake.pendingAudioSourceSwitchCount() == 0)
    #expect(model.audioSourcesStatus.isStale)
    await fake.finish()
  }

  // Product change resets capability/status and cancels any old-generation
  // switch.
  do {
    let fake = FakeSession()
    let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
    await fake.setAudioSourceSwitchesManual(true)
    let task = Task { await model.switchAudioSource(to: mac) }
    try await waitAsyncSwitch("pending before product change") {
      await fake.pendingAudioSourceSwitchCount() == 1
    }
    await fake.setAudioSourcesFastManual(true)
    await emitReadyForSwitch(fake, productID: 0x4082, generation: 2)
    try await waitAsyncSwitch("new product pending audio fast") {
      await fake.pendingAudioSourcesFastCount() == 1
    }
    #expect(model.audioSourceSwitchStatus.isSwitching == false)
    #expect(model.audioSourceSwitchStatus.routingCapability == .unknown)
    await task.value
    // Resolve new product fast so the auto-refresh settles.
    let empty = switchSnapshot(remembered: [], activeReported: true)
    await fake.setAudioSourcesFastManual(false)
    _ = await fake.resolveNextPendingAudioSourcesFast(
      .success(AudioSourcesFastResult(snapshot: empty, connectionGeneration: 2)))
    try await waitUntil("new product audio settled") {
      model.audioSourcesStatus.snapshot != nil && !model.isRefreshingAudioSources
    }
    await fake.finish()
  }

  // Shutdown cancels/clears switch state.
  do {
    let fake = FakeSession()
    let model = try await prepareLoadedAudioModel(fake: fake, snapshot: initial)
    await fake.setAudioSourceSwitchesManual(true)
    let task = Task { await model.switchAudioSource(to: mac) }
    try await waitAsyncSwitch("pending before shutdown") {
      await fake.pendingAudioSourceSwitchCount() == 1
    }
    await model.shutdown()
    await task.value
    #expect(model.audioSourceSwitchStatus.isSwitching == false)
    #expect(model.audioSourceSwitchStatus.pendingTarget == nil)
    #expect(await fake.pendingAudioSourceSwitchCount() == 0)
    await fake.finish()
  }
}


