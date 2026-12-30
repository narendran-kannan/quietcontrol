import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let pairingTestDate = Date(timeIntervalSince1970: 1_700_000_000)

private func pairingAddress(_ suffix: UInt8) throws -> DeviceAddress {
  try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
}

@MainActor
private func makePairingAppModel(
  fake: FakeSession,
  clock: any BmapClock = VirtualClock()
) -> AppModel {
  AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: .seconds(3600),
    now: { pairingTestDate }
  )
}

@MainActor
private func emitReadyForPairing(
  _ fake: FakeSession,
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1,
  pairingSupported: Bool = true,
  pairingStatus: PairingStatus? = nil
) async {
  let info = DeviceInfo(productID: productID, variant: 1, firmware: "1.0.0+virtual")
  let base = DeviceCapabilityResolver.resolve(productID: productID, firmware: info.firmware)
  let capabilities =
    pairingSupported
    ? base
    : DeviceCapabilityResolver.resolve(
      productID: productID,
      firmware: info.firmware,
      override: DeviceCapabilityOverride(pairingSupported: false))
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    connectionGeneration: generation,
    pairingStatus: pairingStatus
  )
}

@MainActor
private func preparePairingModel(
  fake: FakeSession,
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1,
  pairingSupported: Bool = true
) async throws -> AppModel {
  let model = makePairingAppModel(fake: fake)
  try await waitUntil("idle mirrored") { model.state == .idle }
  await emitReadyForPairing(
    fake, productID: productID, generation: generation, pairingSupported: pairingSupported)
  try await waitUntil("ready and initial audio refresh settled") {
    if case .ready = model.state {
      return !model.isRefreshingAudioSources && !model.audioSourcesStatus.metadataPassInProgress
    }
    return false
  }
  return model
}


@MainActor
private func waitAsyncPairing(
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
private func waitForPairingIdle(_ model: AppModel) async throws {
  try await waitUntil("pairing settled") {
    !model.pairingStatus.isBusy
      && !model.isRefreshingAudioSources
      && !model.audioSourcesStatus.metadataPassInProgress
  }
}

private func pairingStatus(
  stage: PairingStage,
  confirmedPhase: PairingPhase? = nil,
  failure: PairingFailure? = nil,
  failedOperation: PairingOperation? = nil,
  generation: UInt64 = 1,
  capability: PairingCapability = .supported
) -> PairingStatus {
  PairingStatus(
    stage: stage,
    confirmedPhase: confirmedPhase,
    lastUpdated: pairingTestDate,
    lastConfirmedAt: confirmedPhase == nil ? nil : pairingTestDate,
    pairingStartedAt: confirmedPhase == .pairing ? pairingTestDate : nil,
    failure: failure,
    failedOperation: failedOperation,
    connectionGeneration: generation,
    capability: capability
  )
}

@MainActor
@Test func startSuccessShowsStartingThenWaitingCardAndIgnoresDoubleStart() async throws {
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  #expect(model.pairingStatus.stage == .idle)
  #expect(model.audioSources.pairingButton.isEnabled)
  #expect(model.audioSources.pairingButton.accessibilityIdentifier == "audioSources.pairNewDeviceButton")
  #expect(model.audioSources.pairingCard == nil)

  await fake.setPairingStartsManual(true)
  let task = Task { await model.startPairing() }
  try await waitAsyncPairing("manual pairing start pending") {
    await fake.pendingPairingStartCount() == 1
  }
  #expect(model.pairingStatus.stage == .starting)
  #expect(model.pairingStatus.isBusy)
  let startingCard = try #require(model.audioSources.pairingCard)
  #expect(startingCard.statusText == "Starting…")
  #expect(startingCard.showsSpinner)
  #expect(startingCard.cancelAction?.isEnabled == false)
  #expect(startingCard.cancelAction?.help == "Pairing is starting…")
  #expect(!model.audioSources.pairingButton.isEnabled)
  #expect(model.audioSources.pairingButton.disabledReason == "A pairing request is already in progress.")

  // Double start while starting is ignored and sends no second call.
  await model.startPairing()
  #expect(await fake.count(of: "startPairing") == 1)
  #expect(await fake.pendingPairingStartCount() == 1)

  let status = pairingStatus(stage: .pairing, confirmedPhase: .pairing)
  let result = PairingOperationResult(
    operation: .start,
    outcome: .pairingStarted,
    phase: .pairing,
    confirmation: .result,
    connectionGeneration: 1,
    status: status
  )
  #expect(await fake.resolveNextPendingPairingStart(.result(result)))
  await task.value
  try await waitForPairingIdle(model)

  #expect(model.pairingStatus.stage == .pairing)
  #expect(model.pairingStatus.confirmedPhase == .pairing)
  let card = try #require(model.audioSources.pairingCard)
  #expect(card.statusText == "Waiting for New Device")
  #expect(card.instructionsText?.contains("Bluetooth settings") == true)
  #expect(card.detailText.contains("new device"))
  #expect(card.showsSpinner)
  #expect(card.accessibilityIdentifier == "pairing.card")
  #expect(card.statusIdentifier == "pairing.status")
  #expect(card.instructionsIdentifier == "pairing.instructions")
  #expect(card.spinnerIdentifier == "pairing.spinner")
  #expect(card.cancelAction?.isEnabled == true)
  #expect(card.cancelAction?.title == "Cancel Pairing")
  #expect(card.cancelAction?.accessibilityIdentifier == "pairing.cancelButton")
  #expect(!model.audioSources.pairingButton.isEnabled)
  #expect(model.audioSources.pairingButton.disabledReason == "Pairing mode is already active.")

  // Double start while confirmed pairing is also ignored (no second session call).
  await model.startPairing()
  #expect(await fake.count(of: "startPairing") == 1)
  await fake.finish()
}

@MainActor
@Test func cancelSuccessShowsStoppingThenIdleAndKeepsPanelStateAcrossCloseReopen() async throws {
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  await fake.setPairingStartsManual(true)
  let startTask = Task { await model.startPairing() }
  try await waitAsyncPairing("start pending") {
    await fake.pendingPairingStartCount() == 1
  }
  let pairing = pairingStatus(stage: .pairing, confirmedPhase: .pairing)
  let startResult = PairingOperationResult(
    operation: .start, outcome: .pairingStarted, phase: .pairing,
    confirmation: .result, connectionGeneration: 1, status: pairing)
  #expect(await fake.resolveNextPendingPairingStart(.result(startResult)))
  await startTask.value
  try await waitForPairingIdle(model)

  // Closing/reopening the panel keeps the active pairing stage with no cancel.
  await model.panelDidAppear()
  await model.panelDidDisappear()
  #expect(model.pairingStatus.stage == .pairing)
  #expect(model.audioSources.pairingCard?.statusText == "Waiting for New Device")
  #expect(await fake.count(of: "cancelPairing") == 0)

  await fake.setPairingCancelsManual(true)
  let cancelTask = Task { await model.cancelPairing() }
  try await waitAsyncPairing("cancel pending") {
    await fake.pendingPairingCancelCount() == 1
  }
  #expect(model.pairingStatus.stage == .canceling)
  let stoppingCard = try #require(model.audioSources.pairingCard)
  #expect(stoppingCard.statusText == "Stopping…")
  #expect(stoppingCard.showsSpinner)
  #expect(stoppingCard.cancelAction?.isEnabled == false)
  #expect(stoppingCard.cancelAction?.help == "Pairing is stopping…")

  let idle = pairingStatus(stage: .idle, confirmedPhase: .idle)
  let cancelResult = PairingOperationResult(
    operation: .cancel, outcome: .pairingStopped, phase: .idle,
    confirmation: .result, connectionGeneration: 1, status: idle)
  #expect(await fake.resolveNextPendingPairingCancel(.result(cancelResult)))
  await cancelTask.value
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .idle)
  #expect(model.audioSources.pairingCard == nil)
  #expect(model.audioSources.pairingButton.isEnabled)

  // Cancel while idle is ignored at AppModel level (no session call).
  await model.cancelPairing()
  #expect(await fake.count(of: "cancelPairing") == 1)

  // Panel close during an in-flight start does not cancel it either.
  await fake.setPairingStartsManual(true)
  let secondStart = Task { await model.startPairing() }
  try await waitAsyncPairing("second start pending") {
    await fake.pendingPairingStartCount() == 1
  }
  await model.panelDidAppear()
  await model.panelDidDisappear()
  #expect(model.pairingStatus.stage == .starting)
  #expect(await fake.pendingPairingStartCount() == 1)
  #expect(await fake.resolveNextPendingPairingStart(.result(startResult)))
  await secondStart.value
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .pairing)
  await fake.finish()
}

@MainActor
@Test func unsupportedCapabilityAndDeviceRejectionStayUnsupportedWithNoRepeatedStart() async throws {
  // Product capability profile says pairing unsupported: no session call.
  do {
    let fake = FakeSession()
    let model = try await preparePairingModel(fake: fake, pairingSupported: false)
    #expect(model.pairingStatus.stage == .unsupported)
    #expect(model.pairingStatus.capability == .unsupported)
    #expect(model.audioSources.pairingUnsupportedText != nil)
    #expect(model.audioSources.pairingUnsupportedIdentifier == "pairing.unsupported")
    #expect(!model.audioSources.pairingButton.isEnabled)
    #expect(model.audioSources.pairingButton.disabledReason == "Pairing mode is not supported on this device.")
    #expect(model.audioSources.pairingCard == nil)
    #expect(model.audioSources.pairingError == nil)
    await model.startPairing()
    #expect(await fake.count(of: "startPairing") == 0)
    await model.cancelPairing()
    #expect(await fake.count(of: "cancelPairing") == 0)
    await fake.finish()
  }

  // Device rejects START with FuncNotSupported: one call, unsupported stage,
  // actionable unsupported copy, and no Retry button.
  do {
    let fake = FakeSession()
    let model = try await preparePairingModel(fake: fake)
    await fake.enqueuePairingStartOutcome(.failure(.unsupported))
    await model.startPairing()
    try await waitForPairingIdle(model)
    #expect(model.pairingStatus.stage == .unsupported)
    #expect(model.pairingStatus.capability == .unsupported)
    #expect(model.audioSources.pairingUnsupportedIdentifier == "pairing.unsupported")
    #expect(model.audioSources.pairingError == nil)
    #expect(!model.audioSources.pairingButton.isEnabled)
    await model.startPairing()
    #expect(await fake.count(of: "startPairing") == 1)
    await fake.finish()
  }
}

@MainActor
@Test func unconfirmedStartFailureShowsRetryAndDismissAndRetryUsesStart() async throws {
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  await fake.enqueuePairingStartOutcome(
    .failure(.unconfirmed(.startNotConfirmed(lastObserved: .idle))))
  await model.startPairing()
  try await waitForPairingIdle(model)

  let error = try #require(model.audioSources.pairingError)
  #expect(model.pairingStatus.stage == .failed(.unconfirmed(.startNotConfirmed(lastObserved: .idle))))
  #expect(error.headline == "Couldn't confirm pairing mode started")
  #expect(error.detail?.contains("didn't report") == true)
  #expect(error.isRetryEnabled)
  #expect(error.isDismissEnabled)
  #expect(error.accessibilityIdentifier == "pairing.error")
  #expect(error.retryIdentifier == "pairing.retryButton")
  #expect(error.dismissIdentifier == "pairing.dismissButton")
  #expect(error.detailIdentifier == "pairing.error.detail")
  #expect(model.audioSources.pairingCard == nil)
  #expect(!model.audioSources.pairingButton.isEnabled)
  #expect(model.audioSources.pairingButton.disabledReason == "Retry or dismiss the pairing error first.")

  await model.retryPairing()
  try await waitForPairingIdle(model)
  #expect(await fake.count(of: "startPairing") == 2)
  #expect(model.pairingStatus.stage == .pairing)
  #expect(model.audioSources.pairingError == nil)
  #expect(model.audioSources.pairingCard?.statusText == "Waiting for New Device")

  // Dismiss from a start failure returns to idle (confirmed phase nil/idle).
  do {
    let fake = FakeSession()
    let model = try await preparePairingModel(fake: fake)
    await fake.enqueuePairingStartOutcome(.failure(.timeout(.start)))
    await model.startPairing()
    try await waitForPairingIdle(model)
    let error = try #require(model.audioSources.pairingError)
    #expect(error.headline == "Pairing request timed out")
    #expect(error.detail?.contains("didn't respond") == true)
    model.dismissPairingError()
    #expect(model.pairingStatus.stage == .idle)
    #expect(model.audioSources.pairingError == nil)
    try await waitAsyncPairing("session dismiss called") {
      await fake.pairingDismissCount() == 1
    }
    #expect(model.audioSources.pairingButton.isEnabled)
    await fake.finish()
  }
  await fake.finish()
}

@MainActor
@Test func rejectedAndMalformedFailuresHaveDistinctCopy() async throws {
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  await fake.enqueuePairingStartOutcome(.failure(.rejected("10 (InvalidState)")))
  await model.startPairing()
  try await waitForPairingIdle(model)
  let rejected = try #require(model.audioSources.pairingError)
  #expect(rejected.headline == "Pairing request was rejected")
  #expect(rejected.detail?.contains("refused") == true)
  #expect(rejected.isRetryEnabled)
  #expect(rejected.isDismissEnabled)

  // Dismiss back to idle, then malformed failure.
  model.dismissPairingError()
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .idle)
  await fake.enqueuePairingStartOutcome(.failure(.malformedResponse))
  await model.startPairing()
  try await waitForPairingIdle(model)
  let malformed = try #require(model.audioSources.pairingError)
  #expect(malformed.headline == "Couldn't read pairing status")
  #expect(malformed.headline != rejected.headline)
  #expect(malformed.detail?.contains("unexpected") == true)
  await fake.finish()
}

@MainActor
@Test func cancelUnconfirmedFailureKeepsPairingTruthAndRetryDismissSemantics() async throws {
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  await model.startPairing()
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .pairing)
  let startCalls = await fake.count(of: "startPairing")

  await fake.enqueuePairingCancelOutcome(
    .failure(.unconfirmed(.cancelNotConfirmed(lastObserved: .pairing))))
  await model.cancelPairing()
  try await waitForPairingIdle(model)
  let error = try #require(model.audioSources.pairingError)
  #expect(error.headline == "Couldn't confirm pairing mode stopped")
  #expect(error.detail?.contains("still report pairing mode active") == true)
  #expect(error.isRetryEnabled)
  #expect(model.pairingStatus.confirmedPhase == .pairing)
  #expect(model.pairingStatus.failedOperation == .cancel)
  #expect(model.audioSources.pairingCard == nil)

  // Dismiss restores the truthful active pairing stage (still confirmed pairing).
  model.dismissPairingError()
  #expect(model.pairingStatus.stage == .pairing)
  #expect(model.audioSources.pairingError == nil)
  #expect(model.audioSources.pairingCard?.statusText == "Waiting for New Device")
  try await waitAsyncPairing("dismiss recorded") {
    await fake.pairingDismissCount() == 1
  }

  // Trigger cancel failure again and retry: retry must call cancelPairing, not
  // startPairing, and confirm idle.
  await fake.enqueuePairingCancelOutcome(
    .failure(.unconfirmed(.cancelNotConfirmed(lastObserved: .pairing))))
  await model.cancelPairing()
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.failedOperation == .cancel)
  await model.retryPairing()
  try await waitForPairingIdle(model)
  #expect(await fake.count(of: "startPairing") == startCalls)
  #expect(await fake.count(of: "cancelPairing") == 3)
  #expect(model.pairingStatus.stage == .idle)
  #expect(model.pairingStatus.confirmedPhase == .idle)
  #expect(model.audioSources.pairingError == nil)
  #expect(model.audioSources.pairingCard == nil)
  await fake.finish()
}

@MainActor
@Test func disconnectDuringPairingCancelsWorkAndNeverLeavesStuckSpinnerOrActiveStage() async throws {
  // Explicit user disconnect cancels an in-flight operation and resets state.
  do {
    let fake = FakeSession()
    let model = try await preparePairingModel(fake: fake)
    await fake.setPairingStartsManual(true)
    let task = Task { await model.startPairing() }
    try await waitAsyncPairing("start pending") {
      await fake.pendingPairingStartCount() == 1
    }
    await model.disconnect()
    #expect(model.pairingStatus.stage != .starting)
    #expect(model.pairingStatus.stage != .pairing)
    #expect(!model.pairingStatus.isBusy)
    await task.value
    await fake.emit(state: .idle, connectionGeneration: 0)
    try await waitAsyncPairing("idle mirrored") { model.state == .idle }
    #expect(model.pairingStatus.stage != .pairing)
    #expect(model.audioSources.pairingCard == nil)
    #expect(await fake.pendingPairingStartCount() == 0)
    await fake.finish()
  }

  // Unexpected link drop while pairing surfaces a distinct disconnected error
  // (no card/spinner, Retry disabled while not ready).
  do {
    let fake = FakeSession()
    let model = try await preparePairingModel(fake: fake)
    await model.startPairing()
    try await waitForPairingIdle(model)
    #expect(model.pairingStatus.stage == .pairing)

    let disconnected = pairingStatus(
      stage: .failed(.disconnected), failure: .disconnected, capability: .supported)
    let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0+virtual")
    let capabilities = DeviceCapabilityResolver.resolve(
      productID: 0x4066, firmware: info.firmware)
    await fake.emit(
      state: .reconnecting(attempt: 1),
      deviceInfo: info,
      capabilities: capabilities,
      connectionGeneration: 1,
      pairingStatus: disconnected
    )
    try await waitUntil("reconnecting mirrored") {
      if case .reconnecting = model.state { return true }
      return false
    }
    #expect(model.pairingStatus.stage == .failed(.disconnected))
    #expect(model.pairingStatus.confirmedPhase == nil)
    #expect(model.pairingStatus.isPairingActive == false)
    #expect(model.audioSources.pairingCard == nil)
    let error = try #require(model.audioSources.pairingError)
    #expect(error.headline == "Headphones disconnected")
    #expect(error.detail?.contains("Pairing status is unavailable") == true)
    #expect(!error.isRetryEnabled)
    #expect(error.isDismissEnabled)
    #expect(!model.audioSources.pairingButton.isEnabled)
    #expect(model.audioSources.pairingButton.disabledReason == "Connect to the headphones to pair a new device.")
    await fake.finish()
  }
}

@MainActor
@Test func productChangeReconnectCancelsStalePairingWorkAndIgnoresOldEvents() async throws {
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  await fake.setPairingStartsManual(true)
  let task = Task { await model.startPairing() }
  try await waitAsyncPairing("start pending") {
    await fake.pendingPairingStartCount() == 1
  }
  #expect(model.pairingStatus.stage == .starting)

  // Product change with a new generation resets pairing status and cancels the
  // old in-flight task.
  let reset = pairingStatus(stage: .idle, generation: 2)
  await emitReadyForPairing(fake, productID: 0x4082, generation: 2, pairingStatus: reset)
  try await waitUntil("new product ready") {
    if case .ready(let info) = model.state {
      return info.productID == 0x4082 && model.pairingStatus.connectionGeneration == 2
    }
    return false
  }
  await task.value
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .idle)
  #expect(model.pairingStatus.connectionGeneration == 2)
  #expect(await fake.pendingPairingStartCount() == 0)

  // Stale generation pairing events are ignored.
  await fake.emitPairingEvent(
    PairingEvent(
      connectionGeneration: 1,
      kind: .statusChanged(pairingStatus(stage: .pairing, confirmedPhase: .pairing, generation: 1))
    )
  )
  await Task.yield()
  #expect(model.pairingStatus.stage == .idle)
  #expect(model.pairingStatus.connectionGeneration == 2)
  await fake.finish()
}

@MainActor
@Test func sourceSnapshotRefreshAfterPairingTransitionsAndHookDoesNotDisruptSwitchState() async throws {
  let address = try pairingAddress(0x03)
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  let initialFastCount = await fake.audioSourcesFastCount()

  // A pending source switch state must remain untouched by pairing refreshes.
  await fake.setAudioSourceSwitchesManual(true)
  let switchTask = Task { await model.switchAudioSource(to: address) }
  try await waitAsyncPairing("switch pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  #expect(model.audioSourceSwitchStatus.isSwitching)
  #expect(model.audioSourceSwitchStatus.pendingTarget == address)

  await model.startPairing()
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .pairing)
  let afterStartCount = await fake.audioSourcesFastCount()
  #expect(afterStartCount > initialFastCount)
  #expect(model.audioSourceSwitchStatus.isSwitching)
  #expect(model.audioSourceSwitchStatus.pendingTarget == address)

  await model.cancelPairing()
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .idle)
  let afterCancelCount = await fake.audioSourcesFastCount()
  #expect(afterCancelCount > afterStartCount)
  #expect(model.audioSourceSwitchStatus.isSwitching)
  #expect(model.audioSourceSwitchStatus.pendingTarget == address)
  #expect(model.audioSourceSwitchStatus.failure == nil)

  // New-source hook event also triggers a read-only refresh without touching
  // the pending switch.
  await fake.emitPairingSourcesMayHaveChanged(trigger: .pairingModeEnded, generation: 1)
  try await waitAsyncPairing("hook refresh fast pass") {
    await fake.audioSourcesFastCount() > afterCancelCount
  }
  try await waitForPairingIdle(model)
  #expect(model.audioSourceSwitchStatus.isSwitching)
  #expect(model.audioSourceSwitchStatus.pendingTarget == address)

  #expect(await fake.resolveNextPendingAudioSourceSwitch(.failure(.cancelled)))
  await switchTask.value
  try await waitUntil("switch settled") {
    !model.audioSourceSwitchStatus.isSwitching
  }
  await fake.finish()
}

@MainActor
@Test func refreshPairingStatePhaseChangeTriggersSourceRefreshAndUpdatesStage() async throws {
  let fake = FakeSession()
  let model = try await preparePairingModel(fake: fake)
  let initialFastCount = await fake.audioSourcesFastCount()

  let pairingRead = PairingReadResult(
    phase: .pairing,
    confirmationByte: nil,
    rawPayload: [0x01],
    connectionGeneration: 1,
    status: pairingStatus(stage: .pairing, confirmedPhase: .pairing)
  )
  await fake.enqueuePairingRefreshOutcome(.success(pairingRead))
  await model.refreshPairingState()
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .pairing)
  let afterPairingRead = await fake.audioSourcesFastCount()
  #expect(afterPairingRead > initialFastCount)

  let idleRead = PairingReadResult(
    phase: .idle,
    confirmationByte: nil,
    rawPayload: [0x00],
    connectionGeneration: 1,
    status: pairingStatus(stage: .idle, confirmedPhase: .idle)
  )
  await fake.enqueuePairingRefreshOutcome(.success(idleRead))
  await model.refreshPairingState()
  try await waitForPairingIdle(model)
  #expect(model.pairingStatus.stage == .idle)
  #expect(await fake.audioSourcesFastCount() > afterPairingRead)
  #expect(await fake.count(of: "refreshPairingState") == 2)
  await fake.finish()
}

@MainActor
@Test func shutdownAndQuitCancelPairingWithoutStuckState() async throws {
  do {
    let fake = FakeSession()
    let model = try await preparePairingModel(fake: fake)
    await fake.setPairingStartsManual(true)
    let task = Task { await model.startPairing() }
    try await waitAsyncPairing("start pending") {
      await fake.pendingPairingStartCount() == 1
    }
    await model.shutdown()
    await task.value
    #expect(!model.pairingStatus.isBusy)
    #expect(model.pairingStatus.stage != .pairing)
    #expect(await fake.pendingPairingStartCount() == 0)
    await fake.finish()
  }
  do {
    let fake = FakeSession()
    let model = try await preparePairingModel(fake: fake)
    await model.startPairing()
    try await waitForPairingIdle(model)
    await model.quit()
    #expect(model.pairingStatus.stage == .idle)
    #expect(!model.pairingStatus.isPairingActive)
    await fake.finish()
  }
}
