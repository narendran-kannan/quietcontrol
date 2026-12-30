import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let eqTestDate = Date(timeIntervalSince1970: 1_700_000_000)

@MainActor
private func readyEQInfo(productID: UInt16 = 0x4066) -> DeviceInfo {
  DeviceInfo(productID: productID, variant: 1, firmware: "1.0.0+virtual")
}

@MainActor
private func emitReady(
  _ fake: FakeSession,
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1
) async {
  let info = readyEQInfo(productID: productID)
  let capabilities = DeviceCapabilityResolver.resolve(
    productID: productID, firmware: info.firmware)
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    connectionGeneration: generation
  )
}

@MainActor
private func makeModel(
  fake: FakeSession,
  store: any CustomEQPresetStoring = InMemoryCustomEQPresetStore(),
  clock: any BmapClock = VirtualClock(),
  batteryDebounce: Duration = .seconds(3600),
  now: @escaping @Sendable () -> Date = { eqTestDate },
  log: @escaping @Sendable (String) -> Void = { _ in }
) -> AppModel {
  AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    customPresetStore: store,
    terminator: {},
    clock: clock,
    batteryDebounce: batteryDebounce,
    now: now,
    log: log
  )
}

@MainActor
private func waitForFreshEQ(
  _ model: AppModel,
  timeout: Duration = .seconds(30),
  condition: @escaping @MainActor () -> Bool = { true }
) async throws {
  try await waitUntil("fresh EQ", timeout: timeout) {
    model.eqStatus.profile != nil
      && !model.eqStatus.isStale
      && model.eqStatus.failure == nil
      && !model.eqStatus.isUnsupported
      && !model.eqStatus.isApplying
      && !model.isRefreshingEQ
      && condition()
  }
}

@MainActor
private func waitAsync(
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
private func waitForPendingEQBandWrites(_ fake: FakeSession, atLeast count: Int = 1)
  async throws
{
  try await waitAsync("pending EQ band writes >= \(count)") {
    await fake.pendingEQBandWriteCount() >= count
  }
}

@MainActor
private func waitForPendingEQApplies(_ fake: FakeSession, atLeast count: Int = 1)
  async throws
{
  try await waitAsync("pending EQ applies >= \(count)") {
    await fake.pendingEQApplyCount() >= count
  }
}

@MainActor
private func waitForPendingEQReads(_ fake: FakeSession, atLeast count: Int = 1)
  async throws
{
  try await waitAsync("pending EQ reads >= \(count)") {
    await fake.pendingEQReadCount() >= count
  }
}

@MainActor
private func waitForEQReadCount(_ fake: FakeSession, atLeast count: Int) async throws {
  try await waitAsync("readEQ count >= \(count)") {
    await fake.count(of: "readEQ") >= count
  }
}

@MainActor
private func band(_ presentation: SoundPresentation, _ target: EQBand)
  -> EQBandPresentation
{
  presentation.bands.first { $0.band == target }!
}

@MainActor
private func preset(_ presentation: SoundPresentation, id: String) -> SoundPresetPresentation? {
  presentation.presets.first { $0.id == id }
}

private final class ScriptedPresetStore: CustomEQPresetStoring {
  var stored: [CustomEQPreset]
  var failSave = false
  var failLoadError: String?

  init(initial: [CustomEQPreset] = []) {
    self.stored = initial
  }

  func load() -> CustomEQPresetLoadResult {
    if let error = failLoadError {
      return CustomEQPresetLoadResult(error: error)
    }
    return CustomEQPresetLoadResult(presets: stored)
  }

  func save(_ presets: [CustomEQPreset]) throws {
    if failSave {
      throw CustomEQPresetStoreError.writeFailed("disk full")
    }
    stored = presets
  }
}

// MARK: - Refresh / states

@MainActor
@Test func readyAutoRefreshAndPanelOpenDebounceLoadConfirmedEQ() async throws {
  let clock = VirtualClock()
  let fake = FakeSession()
  let model = makeModel(fake: fake, clock: clock, batteryDebounce: .milliseconds(200))
  try await waitUntil("idle mirrored") { model.state == .idle }
  #expect(model.sound.isUnavailable)
  #expect(model.sound.statusText == "Connect to your headphones to change the equalizer.")
  #expect(model.sound.statusIdentifier == "eq.unavailable")
  #expect(model.eqStatus.profile == nil)

  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)
  #expect(await fake.count(of: "readEQ") == 1)
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(model.sound.title == "Sound")
  #expect(model.sound.accessibilityIdentifier == "section.sound")
  #expect(model.sound.bands.count == 3)
  #expect(model.sound.bands.allSatisfy { $0.isEnabled })
  #expect(band(model.sound, .bass).confirmedText == "0")
  #expect(band(model.sound, .bass).minimum == -10)
  #expect(band(model.sound, .bass).maximum == 10)
  #expect(band(model.sound, .bass).identifier == "eq.band.bass")
  #expect(band(model.sound, .bass).sliderIdentifier == "eq.slider.bass")
  #expect(band(model.sound, .bass).valueIdentifier == "eq.value.bass")
  #expect(band(model.sound, .bass).pendingIdentifier == "eq.pending.bass")
  #expect(preset(model.sound, id: "flat")?.isActive == true)
  #expect(model.sound.refresh.accessibilityIdentifier == "eq.refreshButton")
  #expect(model.sound.resetFlat.accessibilityIdentifier == "eq.resetFlatButton")
  #expect(model.sound.savePreset.accessibilityIdentifier == "eq.savePresetButton")
  #expect(model.sound.presets.map(\.id).prefix(5) == [
    "flat", "bassPlus", "vocal", "podcast", "bright",
  ])
  #expect(model.sound.presets.prefix(5).map(\.title) == [
    "Flat", "Bass+", "Vocal", "Podcast", "Bright",
  ])

  // Panel open uses the shared 200 ms debounce (battery → mode → EQ).
  await model.panelDidAppear()
  #expect(await fake.count(of: "readEQ") == 1)
  let debounceNanos = VirtualClock.nanoseconds(.milliseconds(200))
  try await waitUntil("shared debounce sleeper registered") {
    clock.sleeperCount == 1 && clock.hasSleeper(deadline: debounceNanos)
  }
  clock.advance(by: .milliseconds(200))
  try await waitForEQReadCount(fake, atLeast: 2)
  #expect(await fake.count(of: "readBattery") >= 2)
  #expect(await fake.count(of: "readMode") >= 2)

  // Closing before the debounce fires cancels the EQ refresh too.
  await model.panelDidDisappear()
  await model.panelDidAppear()
  await model.panelDidDisappear()
  clock.advance(by: .seconds(2))
  for _ in 0..<20 { await Task.yield() }
  #expect(await fake.count(of: "readEQ") == 2)
  await fake.finish()
}

@MainActor
@Test func refreshEQReadFailureUnsupportedAndRecovery() async throws {
  let fake = FakeSession()
  let model = makeModel(fake: fake)
  try await waitUntil("idle") { model.state == .idle }
  await model.refreshEQ()
  #expect(await fake.count(of: "readEQ") == 0)

  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)

  // Read failure keeps last confirmed profile marked stale with a Retry row.
  await fake.enqueueEQReadOutcome(.failure(.timeout))
  await model.refreshEQ()
  try await waitUntil("read failure recorded") {
    model.eqStatus.failure == .timeout && !model.isRefreshingEQ
  }
  #expect(model.eqStatus.isStale)
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(!model.eqStatus.isFreshConfirmed)
  #expect(model.sound.isUnavailable)
  #expect(model.sound.statusText == "Equalizer unavailable")
  #expect(model.sound.statusIdentifier == "eq.unavailable")
  #expect(model.sound.bands.allSatisfy { !$0.isEnabled })
  #expect(model.sound.presets.allSatisfy { !$0.isEnabled })
  #expect(model.sound.error?.message == "Couldn't read the equalizer. Try again.")
  #expect(model.sound.error?.accessibilityIdentifier == "eq.error")
  #expect(model.sound.error?.retryIdentifier == "eq.retryButton")
  #expect(model.sound.error?.cancelIdentifier == "eq.cancelButton")
  #expect(model.sound.error?.isRetryEnabled == true)

  await model.retryEQ()
  try await waitForFreshEQ(model)
  #expect(model.eqStatus.failure == nil)
  #expect(model.sound.error == nil)
  #expect(preset(model.sound, id: "flat")?.isActive == true)

  // Unsupported device error maps to the disabled unavailable state.
  await fake.enqueueEQReadOutcome(.failure(.unsupported))
  await model.refreshEQ()
  try await waitUntil("EQ unsupported") {
    model.eqStatus.isUnsupported && !model.isRefreshingEQ
  }
  #expect(model.eqStatus.profile == nil)
  #expect(model.sound.isUnsupported)
  #expect(model.sound.statusText == "Equalizer unavailable")
  #expect(model.sound.statusIdentifier == "eq.unavailable")
  #expect(model.sound.bands.allSatisfy { !$0.isEnabled })
  #expect(model.sound.presets.allSatisfy { !$0.isEnabled })
  #expect(model.sound.savePreset.isEnabled == false)
  #expect(model.sound.resetFlat.isEnabled == false)
  #expect(model.sound.error == nil)
  #expect(model.saveCustomPreset(name: "Blocked") == .unavailable)

  await model.setEQBand(.bass, value: 3)
  await model.setEQPreset(.builtIn(.bassPlus))
  await model.resetFlat()
  #expect(await fake.count(of: "setEQBand") == 0)
  #expect(await fake.count(of: "applyEQ") == 0)

  // A later read can recover from a transient unsupported response.
  await model.refreshEQ()
  try await waitForFreshEQ(model)
  #expect(!model.eqStatus.isUnsupported)
  #expect(model.sound.error == nil)
  await fake.finish()
}

// MARK: - Band set / pending / errors / retry

@MainActor
@Test func setEQBandPendingKeepsConfirmedValuesAndRejectsOverlaps() async throws {
  let fake = FakeSession()
  let profile = makeEQProfile(levels: [-2, 3, -4])
  await fake.enqueueEQReadOutcome(
    .success(
      EQReadResult(
        profile: profile,
        connectionGeneration: 1,
        rawPayload: [])))
  let model = makeModel(fake: fake)
  try await waitUntil("idle") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)
  #expect(band(model.sound, .bass).confirmedValue == -2)
  #expect(band(model.sound, .bass).confirmedText == "−2")
  #expect(band(model.sound, .mid).confirmedText == "+3")
  #expect(band(model.sound, .treble).confirmedText == "−4")
  #expect(model.sound.presets.allSatisfy { !$0.isActive })

  await fake.setEQBandWritesManual(true)
  let task = Task { await model.setEQBand(.bass, value: 5) }
  try await waitForPendingEQBandWrites(fake)
  try await waitUntil("applying pending") {
    model.eqStatus.isApplying && model.eqStatus.pendingOperation == .band(.bass, 5)
  }
  #expect(model.eqStatus.pendingTargets == [.bass: 5])
  #expect(model.eqStatus.profile?[.bass]?.current == -2)
  #expect(band(model.sound, .bass).confirmedValue == -2)
  #expect(band(model.sound, .bass).confirmedText == "−2")
  #expect(band(model.sound, .bass).pendingValue == 5)
  #expect(band(model.sound, .bass).pendingText == "Applying +5…")
  #expect(band(model.sound, .mid).pendingValue == nil)
  #expect(model.sound.bands.allSatisfy { !$0.isEnabled })
  #expect(model.sound.presets.allSatisfy { !$0.isEnabled })
  #expect(model.sound.savePreset.isEnabled == false)
  #expect(model.sound.resetFlat.isEnabled == false)

  // Overlapping taps and preset selection while applying are ignored.
  await model.setEQBand(.mid, value: 2)
  await model.setEQPreset(.builtIn(.bright))
  await model.resetFlat()
  #expect(await fake.eqBandWrites().count == 1)
  #expect(await fake.eqApplyTargets().isEmpty)

  // Saving while pending uses the last confirmed hardware values only.
  let outcome = model.saveCustomPreset(name: "Pending Save")
  guard case .saved(let saved) = outcome else {
    Issue.record("expected save from confirmed values, got \(outcome)")
    await task.value
    return
  }
  #expect(saved.values == [-2, 3, -4])

  let after = makeEQProfile(levels: [5, 3, -4])
  let result = EQBandWriteResult(
    band: .bass,
    requestedValue: 5,
    didWrite: true,
    profileBefore: profile,
    profileAfter: after,
    connectionGeneration: 1
  )
  #expect(await fake.resolveNextPendingEQBandWrite(.success(result)))
  await task.value
  try await waitForFreshEQ(model, condition: {
    model.eqStatus.profile?[.bass]?.current == 5
  })
  #expect(model.eqStatus.pendingTargets.isEmpty)
  #expect(model.eqStatus.pendingOperation == nil)
  #expect(!model.eqStatus.isApplying)
  #expect(band(model.sound, .bass).confirmedValue == 5)
  #expect(band(model.sound, .bass).confirmedText == "+5")
  #expect(band(model.sound, .bass).pendingText == nil)
  #expect(model.sound.bands.allSatisfy { $0.isEnabled })
  await fake.finish()
}

@MainActor
@Test func draftSliderCommitsOnReleaseAndRestoresConfirmedOnFailure() async throws {
  let fake = FakeSession()
  let model = makeModel(fake: fake)
  try await waitUntil("idle") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)

  model.setEQDraft(.bass, value: 4)
  #expect(model.eqSliderValue(for: .bass) == 4)
  #expect(band(model.sound, .bass).confirmedText == "0")
  await model.commitEQDraft(.bass)
  try await waitForFreshEQ(model, condition: {
    model.eqStatus.profile?[.bass]?.current == 4
  })
  #expect(model.eqSliderValue(for: .bass) == 4)
  #expect(band(model.sound, .bass).confirmedText == "+4")
  #expect(model.eqDraftValues.isEmpty)

  // Failure reconciles to hardware truth and clears the draft so the slider
  // snaps back to the confirmed value (never the unconfirmed target).
  await fake.enqueueEQBandWriteOutcome(
    .failure(.echoMismatch(expected: [0xFB, 0x00], actual: [0x04, 0x00])))
  await fake.enqueueEQReadOutcome(
    .success(EQReadResult(profile: makeEQProfile(levels: [4, 0, 0]), connectionGeneration: 1)))
  model.setEQDraft(.bass, value: -5)
  #expect(model.eqSliderValue(for: .bass) == -5)
  await model.commitEQDraft(.bass)
  try await waitUntil("draft failure recorded") {
    model.eqStatus.setFailure != nil && !model.eqStatus.isApplying
  }
  #expect(model.eqDraftValues.isEmpty)
  #expect(model.eqSliderValue(for: .bass) == 4)
  #expect(model.eqStatus.profile?[.bass]?.current == 4)
  #expect(band(model.sound, .bass).confirmedText == "+4")
  await fake.finish()
}

@MainActor
@Test func setEQBandFailuresReconcileAndNeverStoreUnconfirmedValues() async throws {
  let fake = FakeSession()
  let model = makeModel(fake: fake)
  try await waitUntil("idle") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)

  // Echo mismatch -> reconcile read updates confirmed hardware truth.
  await fake.enqueueEQBandWriteOutcome(
    .failure(.echoMismatch(expected: [0x05, 0x00], actual: [0x00, 0x00])))
  await fake.enqueueEQReadOutcome(
    .success(EQReadResult(profile: makeEQProfile(levels: [0, 0, 0]), connectionGeneration: 1)))
  await model.setEQBand(.bass, value: 5)
  try await waitUntil("echo failure row") {
    model.eqStatus.setFailure != nil && !model.eqStatus.isApplying
  }
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(model.eqStatus.pendingTargets.isEmpty)
  #expect(model.sound.error?.message == "Couldn't confirm the EQ change. Try again.")
  #expect(model.sound.error?.detail?.contains("Bass +5") == true)
  #expect(model.sound.error?.isRetryEnabled == true)
  #expect(band(model.sound, .bass).confirmedValue == 0)
  #expect(band(model.sound, .bass).confirmedText == "0")
  #expect(await fake.count(of: "setEQBand") == 1)
  model.dismissEQError()
  #expect(model.sound.error == nil)

  // Device error maps to rejected copy; failed reconciliation keeps last
  // confirmed values (never the unconfirmed target).
  await fake.enqueueEQBandWriteOutcome(.failure(.deviceError("InvalidData")))
  await fake.enqueueEQReadOutcome(.failure(.timeout))
  await model.setEQBand(.mid, value: 2)
  try await waitUntil("device failure row") {
    model.eqStatus.setFailure?.failure == .deviceError("InvalidData")
      && !model.eqStatus.isApplying
  }
  #expect(model.eqStatus.profile?[.mid]?.current == 0)
  #expect(model.sound.error?.message == "EQ change rejected. Try again.")
  #expect(model.sound.error?.isRetryEnabled == true)
  model.dismissEQError()

  // Unsupported write error becomes unavailable with no further writes.
  await fake.enqueueEQBandWriteOutcome(.failure(.unsupported))
  await model.setEQBand(.treble, value: 3)
  try await waitUntil("unsupported after write") {
    model.eqStatus.isUnsupported && !model.eqStatus.isApplying
  }
  #expect(model.eqStatus.setFailure == nil)
  #expect(model.sound.statusText == "Equalizer unavailable")
  #expect(model.sound.bands.allSatisfy { !$0.isEnabled })
  await model.setEQBand(.bass, value: 2)
  #expect(await fake.count(of: "setEQBand") == 3)
  await fake.finish()
}

@MainActor
@Test func outOfRangeInputsAreRejectedAndRetryCancelWork() async throws {
  let fake = FakeSession()
  let narrow = makeEQProfile(levels: [0, 0, 0], min: -5, max: 5)
  await fake.enqueueEQReadOutcome(
    .success(EQReadResult(profile: narrow, connectionGeneration: 1)))
  let model = makeModel(fake: fake)
  try await waitUntil("idle") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)
  #expect(band(model.sound, .bass).minimum == -5)
  #expect(band(model.sound, .bass).maximum == 5)

  await model.setEQBand(.bass, value: 6)
  await model.setEQBand(.bass, value: 11)
  #expect(await fake.count(of: "setEQBand") == 0)
  #expect(model.eqStatus.profile?[.bass]?.current == 0)

  // Retryable failure -> Retry repeats the original operation and confirms.
  await fake.enqueueEQBandWriteOutcome(.failure(.timeout))
  await fake.enqueueEQReadOutcome(
    .success(EQReadResult(profile: narrow, connectionGeneration: 1)))
  await model.setEQBand(.bass, value: 3)
  try await waitUntil("retryable failure") {
    model.eqStatus.setFailure?.failure == .timeout && !model.eqStatus.isApplying
  }
  #expect(model.sound.error?.isRetryEnabled == true)
  await model.retryEQ()
  try await waitForFreshEQ(model, condition: {
    model.eqStatus.profile?[.bass]?.current == 3
  })
  #expect(model.eqStatus.setFailure == nil)
  #expect(model.sound.error == nil)
  #expect(await fake.count(of: "setEQBand") == 2)

  // Cancel dismisses the error row and keeps the confirmed profile.
  await fake.enqueueEQBandWriteOutcome(.failure(.echoMismatch(expected: [1, 0], actual: [3, 0])))
  await fake.enqueueEQReadOutcome(
    .success(EQReadResult(profile: makeEQProfile(levels: [3, 0, 0], min: -5, max: 5), connectionGeneration: 1)))
  await model.setEQBand(.treble, value: -2)
  try await waitUntil("echo failure") {
    model.eqStatus.setFailure != nil && !model.eqStatus.isApplying
  }
  model.dismissEQError()
  #expect(model.sound.error == nil)
  #expect(model.eqStatus.profile?[.bass]?.current == 3)

  // Non-retryable failure disables Retry.
  await fake.enqueueEQBandWriteOutcome(.failure(.busy))
  await fake.enqueueEQReadOutcome(
    .success(EQReadResult(profile: makeEQProfile(levels: [3, 0, 0], min: -5, max: 5), connectionGeneration: 1)))
  let beforeWrites = await fake.count(of: "setEQBand")
  await model.setEQBand(.mid, value: 1)
  try await waitUntil("busy failure") {
    model.eqStatus.setFailure?.failure == .busy && !model.eqStatus.isApplying
  }
  #expect(model.sound.error?.isRetryEnabled == false)
  await model.retryEQ()
  #expect(await fake.count(of: "setEQBand") == beforeWrites + 1)
  await fake.finish()
}

// MARK: - Presets / reset

@MainActor
@Test func setPresetClampsToDeviceRangeAndHighlightsOnlyAfterConfirmation() async throws {
  let fake = FakeSession()
  let narrow = makeEQProfile(levels: [0, 0, 0], min: -2, max: 3)
  await fake.enqueueEQReadOutcome(
    .success(EQReadResult(profile: narrow, connectionGeneration: 1)))
  let model = makeModel(fake: fake)
  try await waitUntil("idle") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)
  #expect(model.sound.presets.first { $0.id == "flat" }?.isActive == true)

  await fake.setEQApplyManual(true)
  let task = Task { await model.setEQPreset(.builtIn(.bassPlus)) }
  try await waitForPendingEQApplies(fake)
  try await waitUntil("preset applying") { model.eqStatus.isApplying }
  let expectedTargets: [EQBand: Int] = [.bass: 3, .mid: 1, .treble: 2]
  #expect(await fake.eqApplyTargets().last == expectedTargets)
  #expect(model.eqStatus.pendingTargets == expectedTargets)
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(band(model.sound, .bass).confirmedText == "0")
  #expect(band(model.sound, .bass).pendingValue == 3)
  #expect(band(model.sound, .bass).pendingText == "Applying +3…")
  #expect(model.sound.presets.first { $0.id == "flat" }?.isActive == true)
  #expect(model.sound.presets.first { $0.id == "bassPlus" }?.isActive == false)
  #expect(model.sound.presets.allSatisfy { !$0.isEnabled })

  let after = makeEQProfile(levels: [3, 1, 2], min: -2, max: 3)
  let result = EQApplyResult(
    targets: expectedTargets,
    bandResults: [],
    profileBefore: narrow,
    profileAfter: after,
    connectionGeneration: 1
  )
  #expect(await fake.resolveNextPendingEQApply(.success(result)))
  await task.value
  try await waitForFreshEQ(model, condition: {
    model.eqStatus.profile?[.bass]?.current == 3
  })
  #expect(model.eqStatus.pendingTargets.isEmpty)
  #expect(model.sound.presets.first { $0.id == "bassPlus" }?.isActive == true)
  #expect(model.sound.presets.first { $0.id == "flat" }?.isActive == false)
  #expect(band(model.sound, .bass).confirmedText == "+3")
  #expect(band(model.sound, .mid).confirmedText == "+1")
  #expect(band(model.sound, .treble).confirmedText == "+2")

  // Reset Flat goes through the same verified apply path.
  await fake.setEQApplyManual(false)
  await model.resetFlat()
  try await waitForFreshEQ(model, condition: {
    model.eqStatus.profile?[.bass]?.current == 0
  })
  #expect(await fake.eqApplyTargets().last == [.bass: 0, .mid: 0, .treble: 0])
  #expect(model.sound.presets.first { $0.id == "flat" }?.isActive == true)
  #expect(band(model.sound, .bass).confirmedText == "0")
  await fake.finish()
}

// MARK: - Custom presets / persistence

@MainActor
@Test func customPresetsSaveFromConfirmedValuesValidateDeleteAndPersist() async throws {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-eq-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let fileURL = directory.appendingPathComponent("custom-eq-presets.json")

  let store1 = FileCustomEQPresetStore(fileURL: fileURL)
  let fake1 = FakeSession()
  await fake1.enqueueEQReadOutcome(
    .success(EQReadResult(profile: makeEQProfile(levels: [-2, 3, 4]), connectionGeneration: 1)))
  let model1 = makeModel(fake: fake1, store: store1)
  try await waitUntil("idle 1") { model1.state == .idle }
  #expect(model1.customEQPresets.isEmpty)
  await emitReady(fake1, generation: 1)
  try await waitForFreshEQ(model1)
  #expect(model1.sound.savePreset.isEnabled)

  let savedOutcome = model1.saveCustomPreset(name: "  My   Preset  ")
  guard case .saved(let saved) = savedOutcome else {
    Issue.record("expected saved, got \(savedOutcome)")
    await fake1.finish()
    return
  }
  #expect(saved.name == "My Preset")
  #expect(saved.values == [-2, 3, 4])
  #expect(model1.customEQPresets == [saved])
  #expect(model1.customPresetError == nil)
  let customPresentation = preset(model1.sound, id: saved.id.uuidString)
  #expect(customPresentation?.title == "My Preset")
  #expect(customPresentation?.isCustom == true)
  #expect(customPresentation?.deleteIdentifier == "eq.preset.delete.\(saved.id.uuidString)")
  #expect(customPresentation?.accessibilityIdentifier == "eq.preset.\(saved.id.uuidString)")
  #expect(customPresentation?.isActive == true)

  // Validation: empty/whitespace, too long, duplicate custom/built-in name.
  #expect(model1.saveCustomPreset(name: "   ") == .invalid(.emptyName))
  #expect(model1.saveCustomPreset(name: String(repeating: "a", count: 33))
    == .invalid(.nameTooLong))
  #expect(model1.saveCustomPreset(name: "my preset") == .invalid(.duplicateName))
  #expect(model1.saveCustomPreset(name: "flat") == .invalid(.duplicateName))
  #expect(model1.customEQPresets.count == 1)

  // Persistence survives AppModel/store re-init, and no preset is auto-applied.
  let store2 = FileCustomEQPresetStore(fileURL: fileURL)
  let fake2 = FakeSession()
  let model2 = makeModel(fake: fake2, store: store2)
  try await waitUntil("idle 2") { model2.state == .idle }
  #expect(model2.customEQPresets.count == 1)
  #expect(model2.customEQPresets.first?.id == saved.id)
  #expect(model2.customEQPresets.first?.name == "My Preset")
  #expect(model2.customEQPresets.first?.values == [-2, 3, 4])
  await emitReady(fake2, generation: 1)
  try await waitForFreshEQ(model2)
  #expect(await fake2.count(of: "setEQBand") == 0)
  #expect(await fake2.count(of: "applyEQ") == 0)
  #expect(model2.eqStatus.profile?[.bass]?.current == 0)
  #expect(preset(model2.sound, id: saved.id.uuidString)?.isActive == false)

  // Deletion updates storage; unknown ids are a no-op.
  #expect(model2.deleteCustomPreset(id: saved.id))
  #expect(model2.customEQPresets.isEmpty)
  #expect(model2.deleteCustomPreset(id: saved.id) == false)
  #expect(FileCustomEQPresetStore(fileURL: fileURL).load().presets.isEmpty)

  // Corrupt JSON is recovered (empty list, recorded error, no crash).
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  try Data("{not valid json".utf8).write(to: fileURL)
  let corruptStore = FileCustomEQPresetStore(fileURL: fileURL)
  let fake3 = FakeSession()
  let model3 = makeModel(fake: fake3, store: corruptStore)
  try await waitUntil("idle 3") { model3.state == .idle }
  #expect(model3.customEQPresets.isEmpty)
  #expect(model3.customPresetStoreError != nil)
  await fake3.finish()

  // Partially invalid entries keep valid ones and drop invalid/duplicates.
  let validID = UUID()
  let json = """
    [
      {"id":"\(validID.uuidString)","name":"Valid","values":[-1,2,3]},
      {"id":"\(UUID().uuidString)","name":"   ","values":[0,0,0]},
      {"id":"\(UUID().uuidString)","name":"OutOfRange","values":[11,0,0]},
      {"id":"\(UUID().uuidString)","name":"Valid","values":[1,1,1]}
    ]
    """
  try Data(json.utf8).write(to: fileURL)
  let partial = FileCustomEQPresetStore(fileURL: fileURL).load()
  #expect(partial.presets.count == 1)
  #expect(partial.presets.first?.name == "Valid")
  #expect(partial.droppedEntryCount == 3)
  #expect(partial.error != nil)

  // Explicit test model without a fresh profile refuses saves.
  let idleFake = FakeSession()
  let idleModel = makeModel(fake: idleFake)
  try await waitUntil("idle 4") { idleModel.state == .idle }
  #expect(idleModel.saveCustomPreset(name: "No Profile") == .unavailable)
  #expect(idleModel.customPresetError == .unavailable)
  await idleFake.finish()
  await fake1.finish()
  await fake2.finish()
}

@MainActor
@Test func customPresetStoreFailuresRollBackListAndShowErrors() async throws {
  let fake = FakeSession()
  let store = ScriptedPresetStore()
  let model = makeModel(fake: fake, store: store)
  try await waitUntil("idle") { model.state == .idle }
  await emitReady(fake, generation: 1)
  try await waitForFreshEQ(model)

  store.failSave = true
  let failed = model.saveCustomPreset(name: "Blocked")
  if case .invalid(.storageFailed) = failed {
    // expected
  } else {
    Issue.record("expected storageFailed, got \(failed)")
  }
  #expect(model.customEQPresets.isEmpty)
  #expect(model.sound.presets.count == 5)

  store.failSave = false
  guard case .saved(let saved) = model.saveCustomPreset(name: "Kept") else {
    Issue.record("expected save success")
    await fake.finish()
    return
  }
  store.failSave = true
  #expect(model.deleteCustomPreset(id: saved.id) == false)
  #expect(model.customEQPresets == [saved])
  if case .storageFailed = model.customPresetError {
    // expected
  } else {
    Issue.record("expected delete storage failure")
  }
  await fake.finish()
}

// MARK: - Staleness / reconnect / product change

@MainActor
@Test func disconnectReconnectProductChangeAndStaleReadsAreGuarded() async throws {
  let fake = FakeSession()
  await fake.setEQReadsManual(true)
  let model = makeModel(fake: fake)
  try await waitUntil("idle") { model.state == .idle }

  await emitReady(fake, productID: 0x4066, generation: 1)
  try await waitForPendingEQReads(fake, atLeast: 1)
  #expect(await fake.resolveNextPendingEQRead(
    .success(EQReadResult(profile: makeEQProfile(levels: [1, 2, 3]), connectionGeneration: 1))))
  try await waitForFreshEQ(model)
  #expect(model.eqStatus.profile?[.bass]?.current == 1)

  // Explicit refresh in flight; state moves to reconnecting -> result ignored.
  let refreshTask = Task { await model.refreshEQ() }
  try await waitForPendingEQReads(fake, atLeast: 1)
  let info = readyEQInfo()
  let caps = DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: info.firmware)
  await fake.emit(
    state: .reconnecting(attempt: 1),
    deviceInfo: info,
    capabilities: caps,
    connectionGeneration: 0
  )
  try await waitUntil("reconnecting mirrored") {
    if case .reconnecting = model.state { return true }
    return false
  }
  #expect(model.eqStatus.isStale)
  #expect(model.eqStatus.profile?[.bass]?.current == 1)
  #expect(await fake.resolveNextPendingEQRead(
    .success(EQReadResult(profile: makeEQProfile(levels: [9, 9, 9]), connectionGeneration: 1))))
  await refreshTask.value
  #expect(model.eqStatus.profile?[.bass]?.current == 1)
  #expect(!model.eqStatus.isFreshConfirmed)

  // Reconnect with a new generation: old-generation results are ignored.
  await emitReady(fake, productID: 0x4066, generation: 2)
  try await waitForPendingEQReads(fake, atLeast: 1)
  #expect(await fake.resolveNextPendingEQRead(
    .success(EQReadResult(profile: makeEQProfile(levels: [7, 7, 7]), connectionGeneration: 1))))
  for _ in 0..<30 { await Task.yield() }
  #expect(model.eqStatus.profile?[.bass]?.current == 1)
  #expect(model.eqStatus.isStale)

  let reconnectRefresh = Task { await model.refreshEQ() }
  try await waitForPendingEQReads(fake, atLeast: 1)
  #expect(await fake.resolveNextPendingEQRead(
    .success(EQReadResult(profile: makeEQProfile(levels: [5, 5, 5]), connectionGeneration: 2))))
  await reconnectRefresh.value
  try await waitForFreshEQ(model)
  #expect(model.eqStatus.profile?[.bass]?.current == 5)

  // Product change clears the old profile immediately; new read repopulates.
  await emitReady(fake, productID: 0x4082, generation: 3)
  try await waitForPendingEQReads(fake, atLeast: 1)
  #expect(model.eqStatus.profile == nil)
  #expect(await fake.resolveNextPendingEQRead(
    .success(EQReadResult(profile: makeEQProfile(levels: [8, 8, 8]), connectionGeneration: 3))))
  try await waitForFreshEQ(model)
  #expect(model.eqStatus.profile?[.bass]?.current == 8)

  // Disconnect marks retained EQ stale/unavailable and disables controls.
  await model.disconnect()
  #expect(model.eqStatus.isStale)
  #expect(model.sound.isUnavailable)
  #expect(model.sound.bands.allSatisfy { !$0.isEnabled })
  await fake.finish()
}

// MARK: - Live VirtualHeadphone end-to-end

@MainActor
private func makeLiveEQModel(
  clock: VirtualClock,
  state: VirtualHeadphoneState
) -> (model: AppModel, factory: VirtualHeadphoneConnectionFactory, session: HeadphoneSession) {
  let factory = VirtualHeadphoneConnectionFactory(clock: clock, state: state)
  let configuration = SessionConfiguration(
    probeTimeout: .seconds(1),
    batteryTimeout: .seconds(1),
    modeReadTimeout: .seconds(1),
    modeSwitchTimeout: .seconds(2),
    modeConfirmReadTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600),
    eqReadTimeout: .seconds(1),
    eqWriteTimeout: .seconds(1)
  )
  let session = HeadphoneSession(
    connectionFactory: factory,
    clock: clock,
    configuration: configuration,
    logger: NoopSessionLogger()
  )
  let model = AppModel(
    session: LiveHeadphoneSession(session: session),
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: .seconds(3600),
    now: { eqTestDate }
  )
  return (model, factory, session)
}

@MainActor
@Test func liveVirtualHeadphoneEQSetPresetResetAndIgnoredWrite() async throws {
  let clock = VirtualClock()
  var state = VirtualHeadphoneState.qcUltraGen1
  state.eqMin = -10
  state.eqMax = 10
  state.eqLevels = [-2, 3, -4]
  let (model, factory, session) = makeLiveEQModel(clock: clock, state: state)
  defer { _ = factory }
  await model.panelDidAppear()
  try await waitForFreshEQ(model, timeout: .seconds(30))
  #expect(model.eqStatus.profile?[.bass]?.current == -2)
  #expect(model.eqStatus.profile?[.mid]?.current == 3)
  #expect(model.eqStatus.profile?[.treble]?.current == -4)
  let headphone = try #require(factory.headphone(at: 0))
  #expect(await headphone.currentState().eqLevels == [-2, 3, -4])
  #expect(model.sound.presets.allSatisfy { !$0.isActive })

  // Set one band via verified read/SETGET/read-back.
  await model.setEQBand(.bass, value: 4)
  try await waitForFreshEQ(model, timeout: .seconds(30), condition: {
    model.eqStatus.profile?[.bass]?.current == 4
  })
  #expect(await headphone.currentState().eqLevels == [4, 3, -4])
  #expect(band(model.sound, .bass).confirmedText == "+4")

  // Apply Vocal (0, 3, 1); Mid already equals 3 so only Bass and Treble write.
  let beforeApply = await headphone.sentPackets().filter {
    $0.address == BmapRequests.eqAddress && $0.operator == .setGet
  }.count
  await model.setEQPreset(.builtIn(.vocal))
  try await waitForFreshEQ(model, timeout: .seconds(30), condition: {
    model.eqStatus.profile?[.treble]?.current == 1
  })
  #expect(await headphone.currentState().eqLevels == [0, 3, 1])
  #expect(preset(model.sound, id: "vocal")?.isActive == true)
  let afterApply = await headphone.sentPackets().filter {
    $0.address == BmapRequests.eqAddress && $0.operator == .setGet
  }
  #expect(afterApply.count == beforeApply + 2)
  #expect(afterApply.suffix(2).map(\.payload) == [[0x00, 0x00], [0x01, 0x02]])

  // Reset Flat via verified path.
  await model.resetFlat()
  try await waitForFreshEQ(model, timeout: .seconds(30), condition: {
    model.eqStatus.profile?[.bass]?.current == 0
      && model.eqStatus.profile?[.treble]?.current == 0
  })
  #expect(await headphone.currentState().eqLevels == [0, 0, 0])
  #expect(preset(model.sound, id: "flat")?.isActive == true)
  #expect(band(model.sound, .bass).confirmedText == "0")

  // Ignored hardware write -> unconfirmed error row, confirmed stays 0.
  await headphone.updateState { $0.behavior.ignoredWriteAddresses = [BmapRequests.eqAddress] }
  await model.setEQBand(.bass, value: 5)
  try await waitUntil("ignored write error", timeout: .seconds(30)) {
    model.eqStatus.setFailure != nil && !model.eqStatus.isApplying
  }
  #expect(await headphone.currentState().eqLevels == [0, 0, 0])
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(model.sound.error?.message == "Couldn't confirm the EQ change. Try again.")
  await model.shutdown()
  await session.shutdown()
}
