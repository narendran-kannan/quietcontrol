import BmapCore
import BmapLink
import BmapSession
import Foundation
import Observation

/// Local Smart EQ controller (QC-23): off by default, fully local, deterministic
/// mappings, debounced track-change evaluation, confirmed EQ writes through
/// `AppModel`, configurable fallback, manual-pause-until-next-track, rules
/// precedence, and local settings persistence.
///
/// It never logs or persists track metadata; only the in-memory `status.track`
/// feeds the panel. No network, MediaRemote, or Apple Events provider is used.
@MainActor
@Observable
final class SmartEQController {
  private static let noTrackKey = "__no_track__"

  @ObservationIgnored private weak var delegate: (any SmartEQDelegate)?
  @ObservationIgnored private let store: any SmartEQStoring
  @ObservationIgnored private let clock: any BmapClock
  @ObservationIgnored private let debounce: Duration
  @ObservationIgnored private let pollInterval: Duration
  @ObservationIgnored private let now: @Sendable () -> Date

  private(set) var configuration: SmartEQConfiguration
  private(set) var status: SmartEQStatus
  private(set) var storeError: String?
  private(set) var showingMappings = false
  private(set) var mappingEditorDraft: SmartEQMappingEditorDraft?
  private(set) var mappingEditorError: SmartEQMappingValidationError?

  @ObservationIgnored private var lastHandledTrackKey: String?
  @ObservationIgnored private var manualPausedTrackKey: String?
  @ObservationIgnored private var lifecycleEpoch: UInt64 = 0
  @ObservationIgnored private var readToken: UInt64 = 0
  @ObservationIgnored private var debounceGeneration: UInt64 = 0
  @ObservationIgnored private var debounceTask: Task<Void, Never>?
  @ObservationIgnored private var pollTask: Task<Void, Never>?
  @ObservationIgnored private var inFlightReadTask: Task<NowPlayingReadResult, Error>?
  @ObservationIgnored private var readInFlight = false
  @ObservationIgnored private var queuedRefresh = false
  @ObservationIgnored private var queuedForce = false
  @ObservationIgnored private var panelOpen = false
  @ObservationIgnored private var ready = false
  @ObservationIgnored private var applyInFlight = false

  init(
    store: any SmartEQStoring = InMemorySmartEQStore(),
    clock: any BmapClock = BmapSystemClock(),
    debounce: Duration = .milliseconds(1500),
    pollInterval: Duration = .seconds(8),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    let loaded = store.load()
    self.store = store
    self.clock = clock
    self.debounce = debounce
    self.pollInterval = pollInterval
    self.now = now
    self.configuration = loaded.configuration
    self.storeError = loaded.error
    self.status = loaded.configuration.enabled
      ? SmartEQStatus(phase: .unavailable)
      : .off
  }

  func attach(delegate: any SmartEQDelegate) {
    self.delegate = delegate
  }

  // MARK: - Lifecycle / session hooks

  func sessionDidBecomeReady(generation: UInt64) {
    _ = generation
    ready = true
    guard configuration.enabled else {
      status = .off
      return
    }
    resetInMemoryTrackCache()
    lifecycleEpoch &+= 1
    cancelDebounce()
    cancelPolling()
    status = SmartEQStatus(phase: delegate?.smartEQIsDeviceReady() == false ? .unavailable : .idle)
    Task { [weak self] in
      await self?.refreshNowPlaying(force: true)
      self?.startPollingIfNeeded()
    }
  }

  func sessionDidLoseReady() {
    ready = false
    lifecycleEpoch &+= 1
    readToken &+= 1
    cancelInFlightRead()
    cancelDebounce()
    cancelPolling()
    resetInMemoryTrackCache()
    if configuration.enabled {
      status = SmartEQStatus(phase: .unavailable)
    } else {
      status = .off
    }
  }

  func productDidChange() {
    lifecycleEpoch &+= 1
    readToken &+= 1
    cancelInFlightRead()
    cancelDebounce()
    cancelPolling()
    resetInMemoryTrackCache()
    if configuration.enabled {
      status = SmartEQStatus(phase: ready ? .idle : .unavailable)
    } else {
      status = .off
    }
  }

  func panelDidOpen() {
    panelOpen = true
    guard configuration.enabled else { return }
    Task { [weak self] in
      guard let self else { return }
      if self.delegate?.smartEQIsDeviceReady() == true {
        await self.refreshNowPlaying()
        self.startPollingIfNeeded()
      } else {
        self.status = SmartEQStatus(phase: .unavailable)
      }
    }
  }

  func panelDidClose() {
    panelOpen = false
    lifecycleEpoch &+= 1
    readToken &+= 1
    cancelInFlightRead()
    cancelDebounce()
    cancelPolling()
    if configuration.enabled, status.phase == .readingTrack || status.phase == .choosingProfile {
      status.phase = .idle
    }
  }

  func shutdown() {
    lifecycleEpoch &+= 1
    readToken &+= 1
    cancelInFlightRead()
    cancelDebounce()
    cancelPolling()
    readInFlight = false
    queuedRefresh = false
    queuedForce = false
    if configuration.enabled {
      status.phase = .off
    }
  }

  private func resetInMemoryTrackCache() {
    lastHandledTrackKey = nil
    manualPausedTrackKey = nil
  }

  private func cancelDebounce() {
    debounceGeneration &+= 1
    debounceTask?.cancel()
    debounceTask = nil
  }

  private func cancelInFlightRead() {
    inFlightReadTask?.cancel()
    inFlightReadTask = nil
  }

  private func cancelPolling() {
    pollTask?.cancel()
    pollTask = nil
  }

  // MARK: - Enable toggle / fallback

  /// Persists the enabled toggle and starts/stops Smart EQ. Off is the default.
  /// Disabling cancels auto work and restores the configured fallback through
  /// the confirmed EQ path when the device/EQ state is ready and no rule owns
  /// EQ. Saving failure rolls the toggle back and records `storeError`.
  @discardableResult
  func setEnabled(_ enabled: Bool) async -> Bool {
    guard configuration.enabled != enabled else {
      if enabled { await refreshNowPlaying() }
      return true
    }
    var updated = configuration
    updated.enabled = enabled
    guard persist(updated) else { return false }
    if enabled {
      resetInMemoryTrackCache()
      lifecycleEpoch &+= 1
      status = SmartEQStatus(
        phase: delegate?.smartEQIsDeviceReady() == true ? .idle : .unavailable
      )
      if delegate?.smartEQIsDeviceReady() == true {
        await refreshNowPlaying(force: true)
        startPollingIfNeeded()
      }
    } else {
      lifecycleEpoch &+= 1
      readToken &+= 1
      cancelInFlightRead()
      cancelDebounce()
      cancelPolling()
      resetInMemoryTrackCache()
      status = .off
      await restoreFallbackOnDisable()
    }
    return true
  }

  private func restoreFallbackOnDisable() async {
    guard let delegate else { return }
    guard delegate.smartEQIsDeviceReady(), delegate.smartEQIsEQSupported(),
      delegate.smartEQIsEQStateUsable()
    else { return }
    // Rules/manual rule override owns EQ; do not fight it on disable.
    guard !delegate.smartEQIsEQControlledByRules() else { return }
    guard
      let fallback = configuration.fallbackPreset.resolve(
        customPresets: delegate.smartEQCustomPresets())
    else {
      status.error = .fallbackPresetUnavailable
      return
    }
    if let profile = delegate.smartEQConfirmedEQProfile(),
      EQPresetLogic.matches(values: fallback.values, profile: profile)
    {
      return
    }
    let outcome = await delegate.smartEQApplyPreset(fallback)
    switch outcome {
    case .applied, .alreadySatisfied, .skippedNotReady, .busy:
      break
    case .unsupported:
      status.error = .eq(.unsupported)
    case .failed(let failure):
      status.error = .eq(failure)
    }
  }

  @discardableResult
  func setFallbackPreset(_ reference: SmartEQPresetReference) -> Bool {
    guard reference.isStructurallyValid else { return false }
    var updated = configuration
    updated.fallbackPreset = reference
    return persist(updated)
  }

  // MARK: - Track refresh and debounce

  /// Reads current now-playing metadata (single-flight with one queued
  /// follow-up), updates the in-memory track, and debounces evaluation/apply on
  /// track change. Does nothing while Smart EQ is disabled or not ready.
  func refreshNowPlaying(force: Bool = false) async {
    guard configuration.enabled else { return }
    if readInFlight {
      queuedRefresh = true
      queuedForce = queuedForce || force
      return
    }
    readInFlight = true
    defer { readInFlight = false }

    var currentForce = force
    while true {
      queuedRefresh = false
      queuedForce = false
      guard configuration.enabled, let delegate else { break }
      guard delegate.smartEQIsDeviceReady() else {
        handleReadFailure(.notReady)
        break
      }
      let epoch = lifecycleEpoch
      readToken &+= 1
      let token = readToken
      let phaseBeforeRead = status.phase
      let showsReading =
        currentForce || phaseBeforeRead == .idle || phaseBeforeRead == .unavailable
        || phaseBeforeRead == .error
        || (phaseBeforeRead == .choosingProfile && status.track == nil)
      if showsReading {
        status.phase = .readingTrack
        status.error = nil
      }
      let readTask = Task { try await delegate.smartEQReadNowPlaying() }
      inFlightReadTask = readTask
      defer {
        if token == readToken {
          inFlightReadTask = nil
        }
      }
      do {
        let result = try await withTaskCancellationHandler {
          try await readTask.value
        } onCancel: {
          readTask.cancel()
        }
        guard configuration.enabled, epoch == lifecycleEpoch, token == readToken else {
          if queuedRefresh && configuration.enabled { currentForce = queuedForce; continue }
          break
        }
        let track = result.track
        handleReadResult(track: track, force: currentForce, phaseBeforeRead: phaseBeforeRead)
      } catch {
        let failure = NowPlayingFailure.map(error)
        guard configuration.enabled, epoch == lifecycleEpoch, token == readToken else {
          if queuedRefresh && configuration.enabled { currentForce = queuedForce; continue }
          break
        }
        if failure == .cancelled {
          if status.phase == .readingTrack { status.phase = phaseBeforeRead }
        } else {
          handleReadFailure(failure)
        }
      }
      if queuedRefresh, configuration.enabled {
        currentForce = queuedForce
        continue
      }
      break
    }
  }

  private func handleReadResult(
    track: NowPlayingTrack?,
    force: Bool,
    phaseBeforeRead: SmartEQPhase
  ) {
    let key = track?.trackKey ?? Self.noTrackKey

    // Manual EQ choice pauses auto until the next distinct track key.
    if !force, manualPausedTrackKey == key {
      if status.phase == .readingTrack { status.phase = .manualPaused }
      return
    }

    if !force, key == lastHandledTrackKey {
      if status.phase == .readingTrack {
        status.phase = phaseBeforeRead
      }
      return
    }

    // A distinct track arrived: manual pause ends and evaluation is debounced.
    if manualPausedTrackKey != nil, manualPausedTrackKey != key {
      manualPausedTrackKey = nil
    }
    scheduleEvaluation(track: track, key: key)
  }

  private func handleReadFailure(_ failure: NowPlayingFailure) {
    cancelDebounce()
    switch failure {
    case .unsupported, .unavailable, .notReady, .disconnected:
      status = SmartEQStatus(phase: .unavailable)
    case .cancelled:
      if status.phase == .readingTrack { status.phase = .idle }
    case .timeout, .malformedResponse, .deviceError, .protocolError, .unexpectedResponse, .failed:
      status = SmartEQStatus(
        phase: .error,
        error: .metadata(failure),
        lastUpdated: now()
      )
    }
  }

  private func scheduleEvaluation(track: NowPlayingTrack?, key: String) {
    cancelDebounce()
    status.track = track
    status.matchedPreset = nil
    status.match = nil
    status.isUsingFallback = false
    status.error = nil
    status.phase = .choosingProfile
    let generation = debounceGeneration
    let epoch = lifecycleEpoch
    let delay = debounce
    let clock = self.clock
    debounceTask = Task { [weak self] in
      do {
        try await clock.sleep(for: delay)
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      await self?.debounceFired(generation: generation, epoch: epoch, track: track, key: key)
    }
  }

  private func debounceFired(
    generation: UInt64,
    epoch: UInt64,
    track: NowPlayingTrack?,
    key: String
  ) async {
    guard generation == debounceGeneration, epoch == lifecycleEpoch, configuration.enabled else {
      return
    }
    debounceTask = nil
    await evaluateAndApply(track: track, key: key, epoch: epoch)
  }

  private func evaluateAndApply(track: NowPlayingTrack?, key: String, epoch: UInt64) async {
    guard configuration.enabled, epoch == lifecycleEpoch, let delegate else { return }
    guard delegate.smartEQIsDeviceReady() else {
      if status.phase == .choosingProfile { status.phase = .unavailable }
      return
    }
    if delegate.smartEQIsEQControlledByRules() {
      status.phase = .rulesPaused
      status.matchedPreset = nil
      status.match = nil
      status.isUsingFallback = false
      status.error = nil
      lastHandledTrackKey = key
      return
    }
    if !delegate.smartEQIsEQSupported() {
      status.phase = .error
      status.error = .eq(.unsupported)
      status.matchedPreset = nil
      status.match = nil
      status.isUsingFallback = false
      lastHandledTrackKey = key
      return
    }
    if !delegate.smartEQIsEQStateUsable() {
      // Wait for the session/EQ refresh or a pending write; poll/next track will
      // try again without error-looping.
      if status.phase == .choosingProfile || status.phase == .applying {
        status.phase = .idle
      }
      return
    }

    let customPresets = delegate.smartEQCustomPresets()
    let result = SmartEQMappingEvaluator.evaluate(
      context: SmartEQMatchContext(
        track: track,
        appBundleID: delegate.smartEQAppBundleID()
      ),
      rules: configuration.mappings,
      customPresets: customPresets
    )

    switch result {
    case .presetUnavailable(let rule):
      status.match = SmartEQMatchInfo(
        ruleID: rule.id, label: rule.label, field: rule.field, keyword: rule.keyword)
      status.matchedPreset = nil
      status.isUsingFallback = false
      status.phase = .error
      status.error = .presetUnavailable
      status.lastUpdated = now()
      lastHandledTrackKey = key
    case .matched(let rule, let preset):
      let info = SmartEQMatchInfo(
        ruleID: rule.id, label: rule.label, field: rule.field, keyword: rule.keyword)
      await applyPreset(
        preset,
        match: info,
        isFallback: false,
        successPhase: .tuned,
        key: key,
        epoch: epoch,
        delegate: delegate
      )
    case .noMatch:
      guard let fallback = configuration.fallbackPreset.resolve(customPresets: customPresets)
      else {
        status.match = nil
        status.matchedPreset = nil
        status.isUsingFallback = true
        status.phase = .error
        status.error = .fallbackPresetUnavailable
        status.lastUpdated = now()
        lastHandledTrackKey = key
        return
      }
      await applyPreset(
        fallback,
        match: nil,
        isFallback: true,
        successPhase: .noMatchFallback,
        key: key,
        epoch: epoch,
        delegate: delegate
      )
    }
  }

  private func applyPreset(
    _ preset: EQPreset,
    match: SmartEQMatchInfo?,
    isFallback: Bool,
    successPhase: SmartEQPhase,
    key: String,
    epoch: UInt64,
    delegate: any SmartEQDelegate
  ) async {
    guard configuration.enabled, epoch == lifecycleEpoch else { return }
    status.match = match
    status.matchedPreset = preset
    status.isUsingFallback = isFallback
    status.error = nil

    if let profile = delegate.smartEQConfirmedEQProfile(),
      EQPresetLogic.matches(values: preset.values, profile: profile)
    {
      status.phase = successPhase
      status.lastUpdated = now()
      lastHandledTrackKey = key
      return
    }

    status.phase = .applying
    applyInFlight = true
    let outcome = await delegate.smartEQApplyPreset(preset)
    applyInFlight = false
    guard configuration.enabled, epoch == lifecycleEpoch else { return }
    switch outcome {
    case .applied, .alreadySatisfied:
      status.phase = successPhase
      status.error = nil
      status.lastUpdated = now()
      lastHandledTrackKey = key
    case .skippedNotReady:
      status.phase = .idle
    case .busy:
      status.phase = .idle
    case .unsupported:
      status.phase = .error
      status.error = .eq(.unsupported)
      status.lastUpdated = now()
      lastHandledTrackKey = key
    case .failed(let failure):
      status.phase = .error
      status.error = .eq(failure)
      status.lastUpdated = now()
      lastHandledTrackKey = key
    }
  }

  // MARK: - Retry / dismiss / manual & rules interaction

  /// Retries the last failure once: metadata errors re-read now playing; EQ or
  /// preset errors re-evaluate and re-apply the current track immediately.
  func retry() async {
    guard configuration.enabled, let delegate else { return }
    let failure = status.error
    status.error = nil
    switch failure {
    case .metadata:
      await refreshNowPlaying(force: true)
    case .presetUnavailable, .fallbackPresetUnavailable, .eq, .none:
      guard delegate.smartEQIsDeviceReady() else {
        await refreshNowPlaying(force: true)
        return
      }
      cancelDebounce()
      lifecycleEpoch &+= 1
      let epoch = lifecycleEpoch
      let track = status.track
      let key = track?.trackKey ?? Self.noTrackKey
      // Explicit retry may retry the same track when confirmed EQ is still
      // unequal; it never loops automatically.
      lastHandledTrackKey = nil
      await evaluateAndApply(track: track, key: key, epoch: epoch)
    }
  }

  func dismissError() {
    guard status.error != nil else { return }
    status.error = nil
    if status.phase == .error {
      status.phase = status.track == nil ? .idle : .manualPaused
      if status.phase == .manualPaused {
        manualPausedTrackKey = status.track?.trackKey
      }
    }
  }

  /// Called by AppModel whenever a manual EQ change starts. Takes effect
  /// immediately, cancels pending auto work, and pauses auto until a distinct
  /// next track key arrives (or Smart EQ is disabled/re-enabled).
  func noteManualEQChange() {
    guard configuration.enabled else { return }
    cancelDebounce()
    lifecycleEpoch &+= 1
    let key = status.track?.trackKey ?? Self.noTrackKey
    manualPausedTrackKey = key
    status.phase = .manualPaused
    status.matchedPreset = nil
    status.match = nil
    status.isUsingFallback = false
    status.error = nil
    status.lastUpdated = now()
  }

  /// Rules engine took ownership of EQ (active EQ rule or rule manual override).
  func rulesControlBegan() {
    guard configuration.enabled else { return }
    cancelDebounce()
    if status.phase != .off {
      status.phase = .rulesPaused
      status.error = nil
    }
  }

  /// Rules engine released EQ; force a read/evaluation of the current track so
  /// Smart EQ can resume without waiting for a track change.
  func rulesControlEnded() {
    guard configuration.enabled else { return }
    lastHandledTrackKey = nil
    guard delegate?.smartEQIsDeviceReady() == true else { return }
    Task { [weak self] in
      await self?.refreshNowPlaying()
    }
  }

  // MARK: - Polling

  private func startPollingIfNeeded() {
    cancelPolling()
    guard configuration.enabled, panelOpen, delegate?.smartEQIsDeviceReady() == true else {
      return
    }
    let interval = pollInterval
    guard interval > .zero else { return }
    let clock = self.clock
    pollTask = Task { [weak self] in
      while !Task.isCancelled {
        do {
          try await clock.sleep(for: interval)
        } catch {
          return
        }
        guard !Task.isCancelled, let self else { return }
        guard self.configuration.enabled, self.panelOpen,
          self.delegate?.smartEQIsDeviceReady() == true
        else { return }
        await self.refreshNowPlaying()
      }
    }
  }

  // MARK: - Mapping editor / persistence

  func setMappingsPresented(_ presented: Bool) {
    showingMappings = presented
    if !presented {
      cancelMappingEditor()
    }
  }

  func showMappings() {
    showingMappings = true
  }

  func dismissMappings() {
    showingMappings = false
    cancelMappingEditor()
  }

  func presentNewMappingEditor() {
    let fallback = configuration.fallbackPreset.isStructurallyValid
      ? configuration.fallbackPreset : .flat
    mappingEditorDraft = SmartEQMappingEditorDraft(
      editingRuleID: nil,
      label: "",
      field: .genre,
      keyword: "",
      preset: fallback,
      enabled: true
    )
    mappingEditorError = nil
  }

  func presentMappingEditor(id: UUID) {
    guard let rule = configuration.mappings.first(where: { $0.id == id }) else { return }
    mappingEditorDraft = SmartEQMappingEditorDraft(
      editingRuleID: rule.id,
      label: rule.label ?? "",
      field: rule.field,
      keyword: rule.keyword,
      preset: rule.preset,
      enabled: rule.enabled
    )
    mappingEditorError = nil
  }

  func cancelMappingEditor() {
    mappingEditorDraft = nil
    mappingEditorError = nil
  }

  private func updateDraft(_ mutate: (inout SmartEQMappingEditorDraft) -> Void) {
    guard var draft = mappingEditorDraft else { return }
    mutate(&draft)
    mappingEditorDraft = draft
    mappingEditorError = nil
  }

  func setMappingEditorLabel(_ label: String) {
    updateDraft { $0.label = label }
  }

  func setMappingEditorField(_ field: SmartEQMatchField) {
    updateDraft { $0.field = field }
  }

  func setMappingEditorKeyword(_ keyword: String) {
    updateDraft { $0.keyword = keyword }
  }

  func setMappingEditorPreset(_ preset: SmartEQPresetReference) {
    updateDraft { $0.preset = preset }
  }

  func setMappingEditorEnabled(_ enabled: Bool) {
    updateDraft { $0.enabled = enabled }
  }

  func setMappingEditorPreset(_ preset: EQPreset) {
    updateDraft { $0.preset = SmartEQPresetReference(preset: preset) }
  }

  func saveMappingEditor() {
    guard let draft = mappingEditorDraft else { return }
    let existingPriority =
      draft.editingRuleID.flatMap { id in
        configuration.mappings.first(where: { $0.id == id })?.priority
      } ?? (configuration.mappings.count + 1)
    let rule = SmartEQMappingRule(
      id: draft.editingRuleID ?? UUID(),
      label: draft.label,
      enabled: draft.enabled,
      priority: existingPriority,
      field: draft.field,
      keyword: draft.keyword,
      preset: draft.preset
    )
    if let error = rule.validationError {
      mappingEditorError = error
      return
    }
    var updated = configuration
    if let index = updated.mappings.firstIndex(where: { $0.id == rule.id }) {
      updated.mappings[index] = rule
    } else {
      updated.mappings.append(rule)
    }
    guard persist(updated) else { return }
    mappingEditorDraft = nil
    mappingEditorError = nil
  }

  func addDefaultMappings() {
    let template = SmartEQDefaultMappings.templateRules(
      startingPriority: configuration.mappings.count + 1)
    var updated = configuration
    updated.mappings.append(contentsOf: template)
    _ = persist(updated)
  }

  func deleteMapping(id: UUID) {
    let updatedMappings = configuration.mappings.filter { $0.id != id }
    guard updatedMappings.count != configuration.mappings.count else { return }
    var updated = configuration
    updated.mappings = updatedMappings
    if persist(updated), mappingEditorDraft?.editingRuleID == id {
      cancelMappingEditor()
    }
  }

  func setMappingEnabled(id: UUID, enabled: Bool) {
    guard let index = configuration.mappings.firstIndex(where: { $0.id == id }) else { return }
    var updated = configuration
    updated.mappings[index].enabled = enabled
    _ = persist(updated)
  }

  func toggleMappingEnabled(id: UUID) {
    guard let rule = configuration.mappings.first(where: { $0.id == id }) else { return }
    setMappingEnabled(id: id, enabled: !rule.enabled)
  }

  func moveMappingUp(id: UUID) {
    guard let index = configuration.mappings.firstIndex(where: { $0.id == id }), index > 0 else {
      return
    }
    var updated = configuration
    updated.mappings.swapAt(index, index - 1)
    for position in updated.mappings.indices {
      updated.mappings[position].priority = position + 1
    }
    _ = persist(updated)
  }

  func moveMappingDown(id: UUID) {
    guard let index = configuration.mappings.firstIndex(where: { $0.id == id }),
      index + 1 < configuration.mappings.count
    else { return }
    var updated = configuration
    updated.mappings.swapAt(index, index + 1)
    for position in updated.mappings.indices {
      updated.mappings[position].priority = position + 1
    }
    _ = persist(updated)
  }

  @discardableResult
  private func persist(_ updated: SmartEQConfiguration) -> Bool {
    let normalized = SmartEQConfiguration(
      enabled: updated.enabled,
      fallbackPreset: updated.fallbackPreset,
      mappings: SmartEQPriority.normalize(updated.mappings)
    )
    do {
      try store.save(normalized)
      configuration = normalized
      storeError = nil
      return true
    } catch {
      storeError = String(describing: error)
      return false
    }
  }
}

struct SmartEQMappingEditorDraft: Equatable, Sendable {
  var editingRuleID: UUID?
  var label: String
  var field: SmartEQMatchField
  var keyword: String
  var preset: SmartEQPresetReference
  var enabled: Bool
}
