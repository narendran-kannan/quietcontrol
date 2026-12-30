import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let smartTestDate = Date(timeIntervalSince1970: 1_700_000_000)

@MainActor
private func smartInfo(productID: UInt16 = 0x4066) -> DeviceInfo {
  DeviceInfo(productID: productID, variant: 1, firmware: "1.0.0+virtual")
}

@MainActor
private func emitSmartReady(
  _ fake: FakeSession,
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1
) async {
  let info = smartInfo(productID: productID)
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
private func makeSmartModel(
  fake: FakeSession,
  store: any SmartEQStoring = InMemorySmartEQStore(),
  customPresetStore: any CustomEQPresetStoring = InMemoryCustomEQPresetStore(),
  clock: any BmapClock = VirtualClock(),
  debounce: Duration = .milliseconds(1500),
  pollInterval: Duration = .seconds(8),
  batteryDebounce: Duration = .seconds(3600),
  log: @escaping @Sendable (String) -> Void = { _ in }
) -> AppModel {
  AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    customPresetStore: customPresetStore,
    terminator: {},
    clock: clock,
    batteryDebounce: batteryDebounce,
    now: { smartTestDate },
    log: log,
    smartEQStore: store,
    smartEQDebounce: debounce,
    smartEQPollInterval: pollInterval
  )
}

private func smartMapping(
  id: UUID = UUID(),
  label: String? = nil,
  enabled: Bool = true,
  priority: Int = 1,
  field: SmartEQMatchField,
  keyword: String,
  preset: SmartEQPresetReference = .builtIn("bassPlus")
) -> SmartEQMappingRule {
  SmartEQMappingRule(
    id: id, label: label, enabled: enabled, priority: priority, field: field, keyword: keyword,
    preset: preset)
}

private func smartTrack(
  title: String,
  artist: String? = "Synthetic Artist",
  album: String? = "Synthetic Album",
  genre: String? = "Jazz",
  trackNumber: UInt16? = 1,
  totalTracks: UInt16? = 10
) -> NowPlayingTrack {
  NowPlayingTrack(
    title: title, artist: artist, album: album, genre: genre, trackNumber: trackNumber,
    totalTracks: totalTracks)
}

private func nowPlayingResult(
  _ track: NowPlayingTrack?,
  generation: UInt64 = 1
) -> NowPlayingReadResult {
  NowPlayingReadResult(
    track: track,
    connectionGeneration: generation,
    attributePayloadCount: track == nil ? 0 : 6,
    didCollectAttributes: track != nil
  )
}

@MainActor
private func waitForEQReady(_ model: AppModel, timeout: Duration = .seconds(30)) async throws {
  try await waitUntil("EQ fresh", timeout: timeout) {
    model.eqStatus.profile != nil
      && !model.eqStatus.isStale
      && model.eqStatus.failure == nil
      && !model.eqStatus.isUnsupported
      && !model.eqStatus.isApplying
      && !model.isRefreshingEQ
  }
}

@MainActor
private func advanceSmartDebounce(_ clock: VirtualClock) async throws {
  let deadline = clock.currentTimeNanos + VirtualClock.nanoseconds(.milliseconds(1500))
  try await waitUntil("smart debounce sleeper") {
    clock.hasSleeper(deadline: deadline)
  }
  clock.advance(by: .milliseconds(1600))
}

@MainActor
private func waitForSmartPhase(
  _ model: AppModel,
  _ phase: SmartEQPhase,
  timeout: Duration = .seconds(30)
) async throws {
  try await waitUntil("Smart EQ phase \(phase)", timeout: timeout) {
    model.smartEQ.status.phase == phase
  }
}

private final class SmartLogBox: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [String] = []
  func append(_ line: String) {
    lock.lock()
    lines.append(line)
    lock.unlock()
  }
  var snapshot: [String] {
    lock.lock()
    defer { lock.unlock() }
    return lines
  }
}

@MainActor
private func waitUntilAsync(
  _ description: String,
  timeout: Duration = .seconds(30),
  condition: @escaping @MainActor () async -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await condition() { return }
    try await Task.sleep(for: .milliseconds(1))
  }
  throw QuietControlTestTimeout(message: description)
}

private final class FailingSmartEQStore: SmartEQStoring {
  var stored: SmartEQConfiguration
  var failSave = false

  init(initial: SmartEQConfiguration = .default) {
    self.stored = initial
  }

  func load() -> SmartEQLoadResult {
    SmartEQLoadResult(configuration: stored)
  }

  func save(_ configuration: SmartEQConfiguration) throws {
    if failSave { throw SmartEQStoreError.writeFailed("disk full") }
    stored = configuration
  }
}

// MARK: - Off by default

@MainActor
@Test func smartEQIsOffByDefaultReadsNoMetadataAndWritesNothing() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let store = InMemorySmartEQStore()
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  try await waitUntil("idle mirrored") { model.state == .idle }

  #expect(model.smartEQ.configuration.enabled == false)
  #expect(model.smartEQ.status.phase == .off)
  #expect(store.load().configuration.enabled == false)
  #expect(model.smartEQPresentation.isEnabled == false)
  #expect(model.smartEQPresentation.isOff)
  #expect(model.smartEQPresentation.toggleIdentifier == "smartEQ.toggle")
  #expect(model.smartEQPresentation.statusText == L10n.smartEQStatusOff)
  #expect(model.smartEQPresentation.privacyNote.contains("never saved"))

  await emitSmartReady(fake)
  try await waitForEQReady(model)
  for _ in 0..<10 { await Task.yield() }
  #expect(await fake.count(of: "readNowPlaying") == 0)
  #expect(await fake.count(of: "applyEQ") == 0)
  #expect(await fake.count(of: "setEQBand") == 0)
  #expect(await fake.count(of: "readEQ") >= 1)

  // Refreshing while disabled is a no-op.
  await model.refreshSmartEQNowPlaying()
  #expect(await fake.count(of: "readNowPlaying") == 0)
  await model.shutdown()
  await fake.finish()
}

// MARK: - Mapping, debounce, confirmed apply

@MainActor
@Test func smartEQEnableTrackChangeDebouncesAndAppliesMappedPresetViaConfirmedEQPath()
  async throws
{
  let fake = FakeSession()
  let clock = VirtualClock()
  let rule = smartMapping(
    label: "Jazz", field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let store = InMemorySmartEQStore(initial: SmartEQConfiguration(mappings: [rule]))
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  let track = smartTrack(title: "Blue Song", artist: "Synthetic Artist", genre: "Jazz")
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(track)))

  await model.setSmartEQEnabled(true)
  #expect(model.smartEQ.configuration.enabled == true)
  #expect(store.load().configuration.enabled == true)
  #expect(await fake.count(of: "readNowPlaying") == 1)
  #expect(model.smartEQ.status.track == track)
  #expect(model.smartEQ.status.phase == .choosingProfile)
  #expect(model.smartEQPresentation.trackText == "Blue Song — Synthetic Artist")
  #expect(model.smartEQPresentation.trackAccessibilityText?.contains("Blue Song") == true)
  #expect(model.smartEQPresentation.statusText == L10n.smartEQStatusChoosing)
  #expect(model.smartEQPresentation.showsProgress)

  // No EQ write happens before the debounce elapses.
  #expect(await fake.count(of: "applyEQ") == 0)
  try await waitUntil("smart debounce sleeper") {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.milliseconds(1500)))
  }
  try await advanceSmartDebounce(clock)

  try await waitForSmartPhase(model, .tuned)
  #expect(await fake.count(of: "applyEQ") == 1)
  let targets = try #require(await fake.eqApplyTargets().last)
  #expect(targets == [.bass: 0, .mid: 3, .treble: 1])
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(model.eqStatus.profile?[.mid]?.current == 3)
  #expect(model.eqStatus.profile?[.treble]?.current == 1)
  #expect(model.smartEQ.status.matchedPreset == .builtIn(.vocal))
  #expect(model.smartEQ.status.match?.ruleID == rule.id)
  #expect(model.smartEQPresentation.matchedPresetText == "Preset: Vocal")
  #expect(model.smartEQPresentation.reasonText == "Jazz")
  #expect(model.smartEQPresentation.statusText == L10n.smartEQStatusTuned)
  #expect(!model.smartEQPresentation.showsProgress)

  // Confirmed EQ path also updated the manual EQ model truthfully.
  #expect(model.sound.error == nil)
  #expect(await fake.eqBandWrites().isEmpty)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQNoMatchAppliesConfiguredFallbackAndDisableRestoresFallback() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let mapping = smartMapping(
    label: "Jazz", field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let store = InMemorySmartEQStore(
    initial: SmartEQConfiguration(fallbackPreset: .builtIn("bassPlus"), mappings: [mapping]))
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  let rock = smartTrack(title: "Rock Song", genre: "Rock")
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(rock)))
  await model.setSmartEQEnabled(true)
  try await waitForSmartPhase(model, .choosingProfile)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .noMatchFallback)

  #expect(await fake.count(of: "applyEQ") == 1)
  #expect(await fake.eqApplyTargets().last == [.bass: 4, .mid: 1, .treble: 2])
  #expect(model.smartEQ.status.matchedPreset == .builtIn(.bassPlus))
  #expect(model.smartEQ.status.isUsingFallback)
  #expect(model.smartEQPresentation.noMatchText == "No match — using Bass+")
  #expect(model.smartEQPresentation.statusText == "No match — using Bass+")
  #expect(model.smartEQPresentation.statusIdentifier == "smartEQ.noMatch")
  #expect(model.smartEQPresentation.matchedPresetText == nil)
  #expect(
    model.smartEQPresentation.fallbackOptions.first(where: \.isSelected)?.title == "Bass+")

  // Disabling persists off, stops auto, and restores the configured fallback
  // (Bass+ -> fallback Bass+ already confirmed, so no redundant write; change
  // the fallback first to verify the confirmed restore path writes Flat).
  model.setSmartEQFallbackPreset(.builtIn(.flat))
  await model.setSmartEQEnabled(false)
  #expect(model.smartEQ.configuration.enabled == false)
  #expect(store.load().configuration.enabled == false)
  #expect(model.smartEQ.status.phase == .off)
  #expect(await fake.count(of: "applyEQ") == 2)
  #expect(await fake.eqApplyTargets().last == [.bass: 0, .mid: 0, .treble: 0])
  #expect(model.eqStatus.profile?[.mid]?.current == 0)

  let readsAfterDisable = await fake.count(of: "readNowPlaying")
  await model.refreshSmartEQNowPlaying()
  #expect(await fake.count(of: "readNowPlaying") == readsAfterDisable)

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQUnavailableAndTimeoutMetadataDoNotWriteAndSurfaceTypedStatus() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let store = InMemorySmartEQStore()
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  await fake.enqueueNowPlayingOutcome(.failure(.unsupported))
  await model.setSmartEQEnabled(true)
  try await waitForSmartPhase(model, .unavailable)
  #expect(model.smartEQ.status.error == nil)
  #expect(model.smartEQPresentation.isUnavailable)
  #expect(model.smartEQPresentation.statusText == "Now playing unavailable")
  #expect(model.smartEQPresentation.statusIdentifier == "smartEQ.unavailable")
  #expect(await fake.count(of: "applyEQ") == 0)
  #expect(await fake.count(of: "readNowPlaying") == 1)

  // Disable, then re-enable with a transient timeout -> error row + Retry.
  await model.setSmartEQEnabled(false)
  await fake.enqueueNowPlayingOutcome(.failure(.timeout))
  await model.setSmartEQEnabled(true)
  try await waitForSmartPhase(model, .error)
  #expect(model.smartEQ.status.error == .metadata(.timeout))
  #expect(model.smartEQPresentation.statusText == L10n.smartEQStatusError)
  let error = try #require(model.smartEQPresentation.error)
  #expect(error.accessibilityIdentifier == "smartEQ.error")
  #expect(error.message == L10n.smartEQErrorMetadata)
  #expect(error.detail == L10n.smartEQFailureTimeout)
  #expect(error.isRetryEnabled)
  #expect(error.retryIdentifier == "smartEQ.retryButton")
  #expect(error.dismissIdentifier == "smartEQ.dismissButton")
  #expect(await fake.count(of: "applyEQ") == 0)
  #expect(await fake.count(of: "readNowPlaying") == 2)

  // Dismiss clears the error row without a write or immediate read loop.
  model.dismissSmartEQError()
  #expect(model.smartEQ.status.error == nil)
  #expect(model.smartEQPresentation.error == nil)
  #expect(await fake.count(of: "applyEQ") == 0)
  #expect(await fake.count(of: "readNowPlaying") == 2)

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQRepeatedSameTrackDoesNotReapplyAndNewTrackDoes() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let rules = [
    smartMapping(priority: 1, field: .genre, keyword: "jazz", preset: .builtIn("vocal")),
    smartMapping(priority: 2, field: .title, keyword: "rock", preset: .builtIn("bright")),
  ]
  let store = InMemorySmartEQStore(initial: SmartEQConfiguration(mappings: rules))
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  let trackA = smartTrack(title: "Jazz Song", genre: "Jazz", trackNumber: 1)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackA)))
  await model.setSmartEQEnabled(true)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .tuned)
  #expect(await fake.count(of: "applyEQ") == 1)

  // Repeated read of the same track does not schedule another apply.
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackA)))
  await model.refreshSmartEQNowPlaying()
  #expect(model.smartEQ.status.phase == .tuned)
  #expect(await fake.count(of: "readNowPlaying") == 2)
  #expect(await fake.count(of: "applyEQ") == 1)
  // Even after an explicit Check Now that re-evaluates the same key, the
  // confirmed-profile equality check skips any redundant write.
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackA)))
  await model.refreshSmartEQNowPlaying()
  // Same handled key, no new debounce.
  #expect(model.smartEQ.status.phase == .tuned)
  #expect(await fake.count(of: "applyEQ") == 1)

  // A distinct track re-evaluates and applies its mapped preset.
  let trackB = smartTrack(title: "Rock Song", genre: "Rock", trackNumber: 2)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackB)))
  await model.refreshSmartEQNowPlaying()
  try await waitForSmartPhase(model, .choosingProfile)
  #expect(model.smartEQ.status.track == trackB)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .tuned)
  #expect(await fake.count(of: "applyEQ") == 2)
  #expect(await fake.eqApplyTargets().last == [.bass: 0, .mid: 1, .treble: 4])
  #expect(model.smartEQ.status.matchedPreset == .builtIn(.bright))
  #expect(model.smartEQPresentation.matchedPresetText == "Preset: Bright")
  #expect(model.smartEQPresentation.reasonText == "Title matches “rock”")

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQManualEQChangePausesAutoUntilNextDistinctTrack() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let rule = smartMapping(
    label: "Jazz", field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let store = InMemorySmartEQStore(initial: SmartEQConfiguration(mappings: [rule]))
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  let trackA = smartTrack(title: "Jazz Song", genre: "Jazz", trackNumber: 1)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackA)))
  await model.setSmartEQEnabled(true)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .tuned)
  #expect(await fake.count(of: "applyEQ") == 1)

  // Manual EQ change takes effect and pauses Smart EQ mid-track.
  await model.setEQBand(.bass, value: 5)
  #expect(model.eqStatus.profile?[.bass]?.current == 5)
  #expect(model.smartEQ.status.phase == .manualPaused)
  #expect(model.smartEQPresentation.manualPausedText == "Auto paused until next track")
  #expect(model.smartEQPresentation.statusText == "Auto paused until next track")
  #expect(model.smartEQPresentation.statusIdentifier == "smartEQ.manualPaused")

  // Same track read while paused does not overwrite the manual change.
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackA)))
  await model.refreshSmartEQNowPlaying()
  #expect(model.smartEQ.status.phase == .manualPaused)
  #expect(model.eqStatus.profile?[.bass]?.current == 5)
  #expect(await fake.count(of: "applyEQ") == 1)

  // A new track re-evaluates after debounce and reapplies its mapped preset.
  let trackB = smartTrack(title: "Jazz Song 2", genre: "Jazz", trackNumber: 2)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackB)))
  await model.refreshSmartEQNowPlaying()
  try await waitForSmartPhase(model, .choosingProfile)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .tuned)
  #expect(await fake.count(of: "applyEQ") == 2)
  #expect(await fake.eqApplyTargets().last == [.bass: 0, .mid: 3, .treble: 1])
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(model.smartEQPresentation.manualPausedText == nil)

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQUnconfirmedEQFailureShowsErrorWithoutLoopAndRetryRecovers() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let rule = smartMapping(
    label: "Jazz", field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let store = InMemorySmartEQStore(initial: SmartEQConfiguration(mappings: [rule]))
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  await fake.enqueueEQApplyOutcome(
    .failure(.readBackMismatch(band: .mid, expected: 3, actual: 0)))
  let track = smartTrack(title: "Jazz Song", genre: "Jazz")
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(track)))
  await model.setSmartEQEnabled(true)
  try await waitForSmartPhase(model, .choosingProfile)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .error)

  #expect(await fake.count(of: "applyEQ") == 1)
  #expect(model.smartEQ.status.error == .eq(.readBackMismatch(band: .mid, expected: 3, actual: 0)))
  let error = try #require(model.smartEQPresentation.error)
  #expect(error.message == L10n.smartEQErrorEQ)
  #expect(error.isRetryEnabled)
  // The Smart EQ failure is surfaced in the Smart EQ row, not duplicated in
  // the manual EQ error row.
  #expect(model.sound.error == nil)
  #expect(model.eqStatus.setFailure?.operation == .smartEQ(.builtIn(.vocal)))

  // Repeated reads of the same failed track do not loop writes.
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(track)))
  await model.refreshSmartEQNowPlaying()
  #expect(model.smartEQ.status.phase == .error)
  #expect(await fake.count(of: "applyEQ") == 1)

  // Retry explicitly re-attempts; the next apply succeeds and clears the error.
  await model.retrySmartEQ()
  try await waitForSmartPhase(model, .tuned)
  #expect(await fake.count(of: "applyEQ") == 2)
  #expect(model.smartEQ.status.error == nil)
  #expect(model.smartEQPresentation.error == nil)
  #expect(model.eqStatus.setFailure == nil)
  #expect(model.eqStatus.profile?[.mid]?.current == 3)

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQSkipsSafelyWhenEQUnsupportedOrDeviceNotReady() async throws {
  // Enabled store loaded before device ready -> unavailable, no reads/writes.
  let fakeIdle = FakeSession()
  let storeIdle = InMemorySmartEQStore(initial: SmartEQConfiguration(enabled: true))
  let modelIdle = makeSmartModel(fake: fakeIdle, store: storeIdle, clock: VirtualClock())
  try await waitUntil("idle") { modelIdle.state == .idle }
  #expect(modelIdle.smartEQ.status.phase == .unavailable)
  #expect(modelIdle.smartEQPresentation.statusIdentifier == "smartEQ.unavailable")
  #expect(await fakeIdle.count(of: "readNowPlaying") == 0)
  #expect(await fakeIdle.count(of: "applyEQ") == 0)
  await modelIdle.shutdown()
  await fakeIdle.finish()

  // EQ unsupported on the device -> skip with typed error, zero writes.
  let fake = FakeSession()
  let clock = VirtualClock()
  let rule = smartMapping(field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let store = InMemorySmartEQStore(initial: SmartEQConfiguration(mappings: [rule]))
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await fake.enqueueEQReadOutcome(.failure(.unsupported))
  await emitSmartReady(fake)
  try await waitUntil("EQ unsupported") { model.eqStatus.isUnsupported }
  let track = smartTrack(title: "Jazz Song", genre: "Jazz")
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(track)))
  await model.setSmartEQEnabled(true)
  try await waitForSmartPhase(model, .choosingProfile)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .error)
  #expect(model.smartEQ.status.error == .eq(.unsupported))
  #expect(model.smartEQPresentation.error?.message == L10n.smartEQErrorEQUnavailable)
  #expect(model.smartEQPresentation.error?.isRetryEnabled == false)
  #expect(await fake.count(of: "applyEQ") == 0)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQDebounceSupersedesOnTrackChangeAndPanelCloseCancels() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let rules = [
    smartMapping(priority: 1, field: .genre, keyword: "jazz", preset: .builtIn("vocal")),
    smartMapping(priority: 2, field: .genre, keyword: "rock", preset: .builtIn("bright")),
  ]
  let store = InMemorySmartEQStore(initial: SmartEQConfiguration(mappings: rules))
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  let trackA = smartTrack(title: "Jazz Song", genre: "Jazz", trackNumber: 1)
  let trackB = smartTrack(title: "Rock Song", genre: "Rock", trackNumber: 2)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackA)))
  await model.setSmartEQEnabled(true)
  #expect(model.smartEQ.status.phase == .choosingProfile)

  // A new track arrives before the debounce fires -> old debounce is cancelled
  // and only the latest track is evaluated/applied.
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackB)))
  await model.refreshSmartEQNowPlaying()
  #expect(model.smartEQ.status.track == trackB)
  #expect(model.smartEQ.status.phase == .choosingProfile)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .tuned)
  #expect(await fake.count(of: "applyEQ") == 1)
  #expect(await fake.eqApplyTargets().last == [.bass: 0, .mid: 1, .treble: 4])

  // Panel close cancels a pending debounce; advancing the clock writes nothing.
  let trackC = smartTrack(title: "Jazz Song 2", genre: "Jazz", trackNumber: 3)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackC)))
  await model.refreshSmartEQNowPlaying()
  try await waitForSmartPhase(model, .choosingProfile)
  await model.panelDidDisappear()
  clock.advance(by: .seconds(2))
  for _ in 0..<20 { await Task.yield() }
  #expect(model.smartEQ.status.phase == .idle)
  #expect(await fake.count(of: "applyEQ") == 1)
  #expect(model.eqStatus.profile?[.treble]?.current == 4)

  await model.shutdown()
  await fake.finish()
}

// MARK: - Persistence and mapping editor

@MainActor
@Test func smartEQSettingsMappingsAndFallbackPersistAcrossInitAndEditorValidates()
  async throws
{
  let fake = FakeSession()
  let store = InMemorySmartEQStore()
  let model = makeSmartModel(fake: fake, store: store, clock: VirtualClock())
  try await waitUntil("idle") { model.state == .idle }

  await model.setSmartEQEnabled(true)
  model.setSmartEQFallbackPreset(.builtIn(.bright))
  model.showSmartEQMappings()
  #expect(model.isSmartEQShowingMappings)
  #expect(model.smartEQMappingsPresentation.accessibilityIdentifier == "smartEQ.mappingPanel")

  // Empty keyword is rejected with a validation error; nothing saved.
  model.presentNewSmartEQMappingEditor()
  model.setSmartEQMappingEditorLabel("  Jazz   Nights ")
  model.setSmartEQMappingEditorField(.genre)
  model.setSmartEQMappingEditorKeyword("   ")
  model.saveSmartEQMappingEditor()
  #expect(model.smartEQ.mappingEditorError == .emptyKeyword)
  #expect(model.smartEQMappingsPresentation.editor?.errorText == L10n.smartEQErrorEmptyKeyword)
  #expect(model.smartEQ.configuration.mappings.isEmpty)

  // Save a valid mapping, then add and reorder another.
  model.setSmartEQMappingEditorKeyword("  jazz ")
  model.setSmartEQMappingEditorPreset(.builtIn(.vocal))
  model.saveSmartEQMappingEditor()
  #expect(model.smartEQ.mappingEditorError == nil)
  #expect(model.smartEQ.mappingEditorDraft == nil)
  #expect(model.smartEQ.configuration.mappings.count == 1)
  let first = try #require(model.smartEQ.configuration.mappings.first)
  #expect(first.label == "Jazz Nights")
  #expect(first.keyword == "jazz")
  #expect(first.preset == .builtIn("vocal"))
  #expect(model.smartEQMappingsPresentation.rows.first?.rowIdentifier
    == "smartEQ.mapping.row.\(first.id.uuidString)")
  #expect(model.smartEQMappingsPresentation.rows.first?.presetIdentifier
    == "smartEQ.mapping.preset.\(first.id.uuidString)")

  model.presentNewSmartEQMappingEditor()
  model.setSmartEQMappingEditorLabel("Rock")
  model.setSmartEQMappingEditorField(.title)
  model.setSmartEQMappingEditorKeyword("rock")
  model.setSmartEQMappingEditorPreset(.builtIn(.bright))
  model.saveSmartEQMappingEditor()
  #expect(model.smartEQ.configuration.mappings.map(\.keyword) == ["jazz", "rock"])
  let secondID = try #require(model.smartEQ.configuration.mappings.last?.id)

  model.moveSmartEQMappingUp(id: secondID)
  #expect(model.smartEQ.configuration.mappings.map(\.keyword) == ["rock", "jazz"])
  #expect(model.smartEQ.configuration.mappings.map(\.priority) == [1, 2])
  #expect(store.load().configuration.mappings.map(\.keyword) == ["rock", "jazz"])

  model.toggleSmartEQMappingEnabled(id: secondID)
  #expect(model.smartEQ.configuration.mappings.first(where: { $0.id == secondID })?.enabled == false)
  #expect(store.load().configuration.mappings.first?.enabled == false)

  model.addSuggestedSmartEQMappings()
  #expect(model.smartEQ.configuration.mappings.count == 9)
  #expect(store.load().configuration.mappings.count == 9)

  // Re-initialization loads enabled, fallback, and normalized mappings.
  await model.shutdown()
  let model2 = makeSmartModel(fake: fake, store: store, clock: VirtualClock())
  #expect(model2.smartEQ.configuration.enabled == true)
  #expect(model2.smartEQ.configuration.fallbackPreset == .builtIn("bright"))
  #expect(model2.smartEQ.configuration.mappings.count == 9)
  #expect(model2.smartEQ.configuration.mappings.map(\.priority) == Array(1...9))
  #expect(model2.smartEQPresentation.isEnabled)
  #expect(model2.smartEQPresentation.fallbackOptions.first(where: \.isSelected)?.title == "Bright")
  await model2.shutdown()
  await fake.finish()
}

@MainActor
@Test func smartEQStoreSaveFailureRollsBackToggleAndMappings() async throws {
  let fake = FakeSession()
  let store = FailingSmartEQStore()
  let model = makeSmartModel(fake: fake, store: store, clock: VirtualClock())
  try await waitUntil("idle") { model.state == .idle }

  store.failSave = true
  await model.setSmartEQEnabled(true)
  #expect(model.smartEQ.configuration.enabled == false)
  #expect(model.smartEQ.status.phase == .off)
  #expect(model.smartEQ.storeError != nil)
  #expect(model.smartEQMappingsPresentation.storeErrorText?.contains("Couldn't save") == true)

  model.presentNewSmartEQMappingEditor()
  model.setSmartEQMappingEditorField(.genre)
  model.setSmartEQMappingEditorKeyword("jazz")
  model.saveSmartEQMappingEditor()
  #expect(model.smartEQ.configuration.mappings.isEmpty)
  #expect(model.smartEQ.mappingEditorDraft != nil)
  #expect(model.smartEQ.storeError != nil)

  await model.shutdown()
  await fake.finish()
}

// MARK: - Privacy

@MainActor
@Test func smartEQNeverLogsOrPersistsRawTrackMetadata() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("qc-smart-eq-privacy-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let fileURL = directory.appendingPathComponent("smart-eq.json")
  let fileStore = FileSmartEQStore(fileURL: fileURL)
  let logs = SmartLogBox()
  let sensitiveTitle = "Secret Song Title Zebra"
  let sensitiveArtist = "Secret Artist Zebra"
  let sensitiveAlbum = "Secret Album Zebra"
  let sensitiveGenre = "Secret Genre Zebra"

  let rule = smartMapping(
    label: "Rule", field: .title, keyword: "secret", preset: .builtIn("vocal"))
  // Pre-seed settings via the file store.
  try fileStore.save(SmartEQConfiguration(mappings: [rule]))
  let model = makeSmartModel(
    fake: fake, store: fileStore, clock: clock, log: { message in logs.append(message) })
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  let track = smartTrack(
    title: sensitiveTitle, artist: sensitiveArtist, album: sensitiveAlbum, genre: sensitiveGenre)
  #expect(String(describing: track).contains("Secret") == false)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(track)))
  await model.setSmartEQEnabled(true)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .tuned)

  // Track is available in memory for the panel only.
  #expect(model.smartEQ.status.track?.title == sensitiveTitle)
  #expect(model.smartEQPresentation.trackText?.contains("Secret Song Title Zebra") == true)

  // Persisted settings never contain raw track fields or labels we did not save.
  let saved = try String(contentsOf: fileURL, encoding: .utf8)
  for secret in [sensitiveTitle, sensitiveArtist, sensitiveAlbum, sensitiveGenre] {
    #expect(!saved.contains(secret))
    #expect(!logs.snapshot.contains { $0.contains(secret) })
  }
  #expect(String(describing: model.smartEQ.status).contains("Secret") == false)
  #expect(!String(describing: model.smartEQ.status).contains(sensitiveTitle))
  #expect(saved.contains("schemaVersion"))

  await model.shutdown()
  await fake.finish()
}

// MARK: - Rules precedence

@MainActor
@Test func smartEQDefersToRulesEQControlAndResumesWhenRulesReleaseEQ() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let rule = ContextRule(
    name: "Music EQ",
    enabled: true,
    priority: 1,
    triggers: [.frontmostApp(bundleIDs: ["com.apple.Music"], names: [])],
    actions: RuleActions(eqPreset: .builtIn("bassPlus")),
    restoreOnEnd: true
  )
  let ruleStore = InMemoryRuleStore(initial: [rule])
  let smartMappingRule = smartMapping(
    label: "Jazz", field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let smartStore = InMemorySmartEQStore(
    initial: SmartEQConfiguration(mappings: [smartMappingRule]))
  let smartModel = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    customPresetStore: InMemoryCustomEQPresetStore(),
    terminator: {},
    clock: clock,
    batteryDebounce: .seconds(3600),
    now: { smartTestDate },
    log: { _ in },
    ruleStore: ruleStore,
    smartEQStore: smartStore,
    smartEQDebounce: .milliseconds(1500),
    smartEQPollInterval: .seconds(8)
  )
  await emitSmartReady(fake)
  try await waitForEQReady(smartModel)
  try await waitForRuleReadiness(smartModel)

  let trackA = smartTrack(title: "Jazz Song", genre: "Jazz", trackNumber: 1)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackA)))
  await smartModel.setSmartEQEnabled(true)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(smartModel, .tuned)
  #expect(await fake.count(of: "applyEQ") == 1)
  #expect(smartModel.eqStatus.profile?[.mid]?.current == 3)

  // Matching rule owns EQ: Smart EQ pauses and the rule applies Bass+.
  smartModel.simulateRuleContext(
    .frontmostAppChanged(RuleFrontmostApp(bundleID: "com.apple.Music", name: "Music")))
  try await waitForRuleStatus(smartModel, ruleID: rule.id, .active)
  try await waitUntil("rule EQ applied") {
    smartModel.eqStatus.profile?[.bass]?.current == 4
      && smartModel.eqStatus.profile?[.mid]?.current == 1
      && smartModel.eqStatus.profile?[.treble]?.current == 2
  }
  #expect(smartModel.smartEQ.status.phase == .rulesPaused)
  #expect(smartModel.smartEQPresentation.rulesPausedText == L10n.smartEQStatusRulesPaused)
  #expect(await fake.count(of: "applyEQ") == 2)

  // A new track while the rule is active does not overwrite the rule preset.
  let trackB = smartTrack(title: "Jazz Song 2", genre: "Jazz", trackNumber: 2)
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackB)))
  await smartModel.refreshSmartEQNowPlaying()
  try await waitForSmartPhase(smartModel, .choosingProfile)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(smartModel, .rulesPaused)
  #expect(await fake.count(of: "applyEQ") == 2)
  #expect(smartModel.eqStatus.profile?[.bass]?.current == 4)

  // Ending the rule restores the baseline (Vocal); Smart EQ resumes and sees
  // its mapped preset already confirmed, so it does not write redundantly.
  await fake.enqueueNowPlayingOutcome(.success(nowPlayingResult(trackB)))
  smartModel.simulateRuleContext(.frontmostAppChanged(nil))
  try await waitForRuleStatus(smartModel, ruleID: rule.id, .inactive)
  try await waitUntil("baseline restored") {
    smartModel.eqStatus.profile?[.mid]?.current == 3
      && smartModel.eqStatus.profile?[.bass]?.current == 0
      && smartModel.eqStatus.profile?[.treble]?.current == 1
  }
  try await waitUntil("Smart EQ resumed read", timeout: .seconds(30)) {
    smartModel.smartEQ.status.phase == .choosingProfile
      || smartModel.smartEQ.status.phase == .tuned
  }
  if smartModel.smartEQ.status.phase == .choosingProfile {
    try await advanceSmartDebounce(clock)
  }
  try await waitForSmartPhase(smartModel, .tuned)
  #expect(smartModel.smartEQ.status.matchedPreset == .builtIn(.vocal))
  #expect(await fake.count(of: "applyEQ") == 3)

  await smartModel.shutdown()
  await fake.finish()
}

// MARK: - VirtualHeadphone end-to-end (no live Bluetooth)

@MainActor
@Test func smartEQEndToEndAppliesMappedPresetThroughRealSessionAndVirtualHeadphone()
  async throws
{
  let clock = VirtualClock()
  var state = VirtualHeadphoneState.qcUltraGen1
  state.eqLevels = [0, 0, 0]
  state.nowPlayingRecords = [
    VirtualNowPlayingRecord(
      title: "Synthetic Jazz Song",
      artist: "Synthetic Artist",
      album: "Synthetic Album",
      trackNumber: 1,
      totalTracks: 9,
      genre: "Jazz"
    )
  ]
  let factory = VirtualHeadphoneConnectionFactory(clock: clock, state: state)
  let configuration = SessionConfiguration(
    probeTimeout: .seconds(2),
    batteryTimeout: .seconds(2),
    modeReadTimeout: .seconds(2),
    modeSwitchTimeout: .seconds(2),
    modeConfirmReadTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600),
    eqReadTimeout: .seconds(2),
    eqWriteTimeout: .seconds(2),
    nowPlayingReadTimeout: .seconds(2),
    nowPlayingQuietWindow: .milliseconds(120),
    nowPlayingMaxAttributes: 32
  )
  let session = HeadphoneSession(
    connectionFactory: factory, clock: clock, configuration: configuration)
  let live = LiveHeadphoneSession(session: session)
  let rule = smartMapping(
    label: "Jazz", field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let store = InMemorySmartEQStore(
    initial: SmartEQConfiguration(enabled: true, mappings: [rule]))
  let model = AppModel(
    session: live,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    customPresetStore: InMemoryCustomEQPresetStore(),
    terminator: {},
    clock: clock,
    batteryDebounce: .seconds(3600),
    log: { _ in },
    smartEQStore: store,
    smartEQDebounce: .milliseconds(1500),
    smartEQPollInterval: .seconds(30)
  )

  // Connecting activates the real HeadphoneSession over VirtualHeadphone; the
  // persisted enabled Smart EQ config starts its debounced track read on ready.
  await model.connect()
  try await waitUntil("session ready", timeout: .seconds(30)) {
    if case .ready = model.state { return true }
    return false
  }
  try await waitForEQReady(model)

  // The 5.6 START STATUS stream completes after the configured quiet window.
  try await waitUntil("now-playing quiet sleeper", timeout: .seconds(30)) {
    clock.hasSleeper(deadline: VirtualClock.nanoseconds(.milliseconds(120)))
  }
  clock.advance(by: .milliseconds(120))
  try await waitForSmartPhase(model, .choosingProfile)
  try await advanceSmartDebounce(clock)
  try await waitForSmartPhase(model, .tuned)

  let headphone = try #require(factory.headphone(at: 0))
  try await waitUntilAsync("VirtualHeadphone EQ applied", timeout: .seconds(30)) {
    await headphone.currentState().eqLevels == [0, 3, 1]
  }
  #expect(model.eqStatus.profile?[.bass]?.current == 0)
  #expect(model.eqStatus.profile?[.mid]?.current == 3)
  #expect(model.eqStatus.profile?[.treble]?.current == 1)
  #expect(model.smartEQ.status.matchedPreset == .builtIn(.vocal))

  // Wire policy: ONLY GET/START/SETGET requests were sent; the EQ writes went
  // through the verified 1.7 SETGET path, and the 5.6 reader sent START `[0]`.
  let sent = await headphone.sentPackets()
  #expect(sent.allSatisfy { [.get, .start, .setGet].contains($0.operator) })
  #expect(sent.allSatisfy { $0.operator != .set && $0.operator != .setGet || $0.address == BmapRequests.eqAddress })
  let nowPlayingStarts = sent.filter {
    $0.address == BmapRequests.nowPlayingAddress && $0.operator == .start
  }
  #expect(nowPlayingStarts.count == 1)
  #expect(nowPlayingStarts.first?.payload == [0])
  let eqWrites = sent.filter {
    $0.address == BmapRequests.eqAddress && $0.operator == .setGet
  }
  #expect(eqWrites.count == 2)
  #expect(eqWrites.allSatisfy { $0.payload.count == 2 })

  await model.shutdown()
  await session.shutdown()
}

@MainActor
@Test func smartEQUnavailableMetadataMapsToUnavailableWithoutErrorOrWrites() async throws {
  let fake = FakeSession()
  let clock = VirtualClock()
  let store = InMemorySmartEQStore()
  let model = makeSmartModel(fake: fake, store: store, clock: clock)
  await emitSmartReady(fake)
  try await waitForEQReady(model)

  await fake.enqueueNowPlayingOutcome(.failure(.unavailable))
  await model.setSmartEQEnabled(true)
  try await waitForSmartPhase(model, .unavailable)
  #expect(model.smartEQ.status.error == nil)
  #expect(model.smartEQPresentation.isUnavailable)
  #expect(model.smartEQPresentation.error == nil)
  #expect(model.smartEQPresentation.statusIdentifier == "smartEQ.unavailable")
  #expect(await fake.count(of: "applyEQ") == 0)
  #expect(await fake.count(of: "readNowPlaying") == 1)

  await model.shutdown()
  await fake.finish()
}
