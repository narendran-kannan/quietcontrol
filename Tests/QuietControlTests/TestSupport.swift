import BmapCore
import BmapLink
import BmapSession
import Foundation
import MacAudio
import Testing
import VirtualHeadphone

@testable import QuietControl

struct QuietControlTestTimeout: Error, CustomStringConvertible {
  let message: String
  var description: String { "Timed out waiting for \(message)" }
}

@MainActor
func waitUntil(
  _ description: String,
  // Generous wall-clock budget for loaded CI runners; passing waits return fast.
  timeout: Duration = .seconds(30),
  condition: () -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if condition() {
      return
    }
    try await Task.sleep(for: .milliseconds(5))
  }
  throw QuietControlTestTimeout(message: description)
}

@MainActor
final class FakeURLOpener: URLOpening {
  private(set) var openedURLs: [URL] = []

  func open(_ url: URL) {
    openedURLs.append(url)
  }
}

@MainActor
final class TerminatorRecorder {
  private(set) var count = 0

  func terminate() {
    count += 1
  }
}

final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0

  func increment() {
    lock.lock()
    value += 1
    lock.unlock()
  }

  var current: Int {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
}

/// Controllable fake CoreAudio provider for AppModel tests. Never touches
/// real macOS audio devices/settings.
final class FakeAudioDeviceProvider: AudioDeviceProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var devicesStorage: [AudioDeviceDescriptor]
  private var deviceSequences: [[AudioDeviceDescriptor]] = []
  private var defaultIDStorage: AudioOutputDeviceID?
  private var enumerationErrorStorage: MacAudioFailure?
  private var setErrorStorage: MacAudioFailure?
  private var updatesDefaultOnSet = true
  private var enumerationCountStorage = 0
  private var setCallsStorage: [AudioOutputDeviceID] = []
  private var listeners: [UUID: @Sendable () -> Void] = [:]

  init(devices: [AudioDeviceDescriptor] = [], defaultOutputID: AudioOutputDeviceID? = nil) {
    self.devicesStorage = devices
    self.defaultIDStorage = defaultOutputID
  }

  var enumerationCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return enumerationCountStorage
  }

  var setCalls: [AudioOutputDeviceID] {
    lock.lock()
    defer { lock.unlock() }
    return setCallsStorage
  }

  var listenerCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return listeners.count
  }

  func setDevices(_ devices: [AudioDeviceDescriptor]) {
    lock.lock()
    devicesStorage = devices
    lock.unlock()
  }

  func setDeviceSequences(_ sequences: [[AudioDeviceDescriptor]]) {
    lock.lock()
    deviceSequences = sequences
    lock.unlock()
  }

  func setDefaultOutputID(_ id: AudioOutputDeviceID?) {
    lock.lock()
    defaultIDStorage = id
    lock.unlock()
  }

  func setEnumerationError(_ failure: MacAudioFailure?) {
    lock.lock()
    enumerationErrorStorage = failure
    lock.unlock()
  }

  func setSetError(_ failure: MacAudioFailure?) {
    lock.lock()
    setErrorStorage = failure
    lock.unlock()
  }

  func setUpdatesDefaultOnSet(_ updates: Bool) {
    lock.lock()
    updatesDefaultOnSet = updates
    lock.unlock()
  }

  func emitChange() {
    lock.lock()
    let handlers = Array(listeners.values)
    lock.unlock()
    for handler in handlers {
      handler()
    }
  }

  func enumerateDevices() throws -> [AudioDeviceDescriptor] {
    lock.lock()
    defer { lock.unlock() }
    enumerationCountStorage += 1
    if let failure = enumerationErrorStorage {
      throw failure
    }
    if !deviceSequences.isEmpty {
      let next = deviceSequences.removeFirst()
      devicesStorage = next
      return next
    }
    return devicesStorage
  }

  func defaultOutputDeviceID() throws -> AudioOutputDeviceID? {
    lock.lock()
    defer { lock.unlock() }
    return defaultIDStorage
  }

  func setDefaultOutputDevice(_ id: AudioOutputDeviceID) throws {
    lock.lock()
    defer { lock.unlock() }
    setCallsStorage.append(id)
    if let failure = setErrorStorage {
      throw failure
    }
    if updatesDefaultOnSet {
      defaultIDStorage = id
    }
  }

  func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    let token = UUID()
    lock.lock()
    listeners[token] = handler
    lock.unlock()
    return token
  }

  func removeChangeListener(_ id: UUID) {
    lock.lock()
    listeners.removeValue(forKey: id)
    lock.unlock()
  }
}

enum FakeBatteryOutcome: Sendable {
  case success(BatteryReadResult)
  case failure(BatteryFailure)
}

enum FakeChargingOutcome: Sendable {
  case success(ChargingReadResult)
  case failure(BatteryFailure)
}

enum FakeModeReadOutcome: Sendable {
  case success(ModeReadResult)
  case failure(ListeningModeFailure)
}

enum FakeModeSwitchOutcome: Sendable {
  case success(ModeSwitchResult)
  case failure(ListeningModeFailure)
}

enum FakeImmersiveReadOutcome: Sendable {
  case success(ImmersiveAudioReadResult)
  case failure(ImmersiveAudioFailure)
}

enum FakeImmersiveResolutionOutcome: Sendable {
  case success(ImmersiveModeResolution)
  case failure(ImmersiveAudioFailure)
}

enum FakeImmersiveSetOutcome: Sendable {
  case success(ImmersiveAudioSetResult)
  case failure(ImmersiveAudioFailure)
}

enum FakeEQReadOutcome: Sendable {
  case success(EQReadResult)
  case failure(EQFailure)
}

enum FakeEQBandWriteOutcome: Sendable {
  case success(EQBandWriteResult)
  case failure(EQFailure)
}

enum FakeEQApplyOutcome: Sendable {
  case success(EQApplyResult)
  case failure(EQFailure)
}

enum FakeNowPlayingOutcome: Sendable {
  case success(NowPlayingReadResult)
  case failure(NowPlayingFailure)
}

enum FakeAudioSourcesFastOutcome: Sendable {
  case success(AudioSourcesFastResult)
  case failure(AudioSourcesFailure)
}

enum FakeHostMetadataOutcome: Sendable {
  case success(HostMetadataReadResult)
  case failure(AudioSourcesFailure)
}

enum FakeAudioSourceSwitchOutcome: Sendable {
  case result(AudioSourceSwitchResult)
  case failure(AudioSourceSwitchFailure)
}

enum FakePairingOutcome: Sendable {
  case result(PairingOperationResult)
  case failure(PairingFailure)
}

enum FakePairingRefreshOutcome: Sendable {
  case success(PairingReadResult)
  case failure(PairingFailure)
}

struct RecordedEQBandWrite: Equatable, Sendable {
  let band: EQBand
  let value: Int
}

func makeEQProfile(levels: [Int8] = [0, 0, 0], min: Int8 = -10, max: Int8 = 10) -> EQProfile {
  var payload: [UInt8] = []
  for band in 0..<3 {
    let current: Int8 = band < levels.count ? levels[band] : 0
    payload.append(UInt8(bitPattern: min))
    payload.append(UInt8(bitPattern: max))
    payload.append(UInt8(bitPattern: current))
    payload.append(UInt8(band))
  }
  return try! EQProfile(payload: payload)
}

private func eqProfilePayload(_ profile: EQProfile) -> [UInt8] {
  var payload: [UInt8] = []
  for band in 0..<3 {
    guard let level = profile[EQBand(rawValue: UInt8(band))!] else { continue }
    payload.append(UInt8(bitPattern: level.min))
    payload.append(UInt8(bitPattern: level.max))
    payload.append(UInt8(bitPattern: level.current))
    payload.append(UInt8(band))
  }
  return payload
}

/// Controllable session double: records lifecycle calls and yields scripted
/// states/snapshots/battery/mode pushes to `AppModel` without CoreBluetooth or
/// SwiftUI.
actor FakeSession: HeadphoneSessionControlling {
  nonisolated let stateUpdates: AsyncStream<SessionState>
  nonisolated let batteryUpdates: AsyncStream<BatteryPush>
  nonisolated let modeUpdates: AsyncStream<ModePush>
  nonisolated let audioSourceSwitchEvents: AsyncStream<AudioSourceSwitchEvent>
  nonisolated let pairingEvents: AsyncStream<PairingEvent>
  private let continuation: AsyncStream<SessionState>.Continuation
  private let batteryContinuation: AsyncStream<BatteryPush>.Continuation
  private let modeContinuation: AsyncStream<ModePush>.Continuation
  private let audioSourceSwitchContinuation: AsyncStream<AudioSourceSwitchEvent>.Continuation
  private let pairingContinuation: AsyncStream<PairingEvent>.Continuation

  private var currentSnapshot: SessionSnapshot
  private(set) var callLog: [String] = []
  private var batteryOutcomes: [FakeBatteryOutcome] = []
  private var manualBatteryReads = false
  private var pendingBatteryReads: [CheckedContinuation<BatteryReadResult, Error>] = []
  private var chargingOutcomes: [FakeChargingOutcome] = []
  private var manualChargingReads = false
  private var pendingChargingReads: [CheckedContinuation<ChargingReadResult, Error>] = []
  private var modeReadOutcomes: [FakeModeReadOutcome] = []
  private var manualModeReads = false
  private var pendingModeReads: [CheckedContinuation<ModeReadResult, Error>] = []
  private var modeSwitchOutcomes: [FakeModeSwitchOutcome] = []
  private var manualModeSwitches = false
  private var pendingModeSwitches: [CheckedContinuation<ModeSwitchResult, Error>] = []
  private var selectedModeIndicesStorage: [UInt8] = []
  private var selectedModeAnnouncementsStorage: [Bool] = []
  private var defaultMode: ListeningMode = .quiet
  private var lastKnownMode: ListeningMode = .quiet
  private var immersiveReadOutcomes: [FakeImmersiveReadOutcome] = []
  private var manualImmersiveReads = false
  private var pendingImmersiveReads: [CheckedContinuation<ImmersiveAudioReadResult, Error>] = []
  private var immersiveResolutionOutcomes: [FakeImmersiveResolutionOutcome] = []
  private var manualImmersiveResolutions = false
  private var pendingImmersiveResolutions: [CheckedContinuation<ImmersiveModeResolution, Error>] = []
  private var immersiveSetOutcomes: [FakeImmersiveSetOutcome] = []
  private var manualImmersiveSets = false
  private var pendingImmersiveSets: [CheckedContinuation<ImmersiveAudioSetResult, Error>] = []
  private var immersiveTargetsStorage: [ImmersiveSpatialTarget] = []
  private var eqReadOutcomes: [FakeEQReadOutcome] = []
  private var manualEQReads = false
  private var pendingEQReads: [CheckedContinuation<EQReadResult, Error>] = []
  private var eqBandWriteOutcomes: [FakeEQBandWriteOutcome] = []
  private var manualEQBandWrites = false
  private var pendingEQBandWrites: [CheckedContinuation<EQBandWriteResult, Error>] = []
  private var eqBandWritesStorage: [RecordedEQBandWrite] = []
  private var eqApplyOutcomes: [FakeEQApplyOutcome] = []
  private var manualEQApplies = false
  private var pendingEQApplies: [CheckedContinuation<EQApplyResult, Error>] = []
  private var eqApplyTargetsStorage: [[EQBand: Int]] = []
  private var currentEQProfile: EQProfile = makeEQProfile()
  private var nowPlayingOutcomes: [FakeNowPlayingOutcome] = []
  private var manualNowPlayingReads = false
  private var pendingNowPlayingReads: [CheckedContinuation<NowPlayingReadResult, Error>] = []
  private var audioSourcesFastOutcomes: [FakeAudioSourcesFastOutcome] = []
  private var manualAudioSourcesFast = false
  private var pendingAudioSourcesFast:
    [(id: UUID, continuation: CheckedContinuation<AudioSourcesFastResult, Error>)] = []
  private var hostMetadataOutcomes: [DeviceAddress: [FakeHostMetadataOutcome]] = [:]
  private var manualHostMetadataReads = false
  private var pendingHostMetadata:
    [(id: UUID, address: DeviceAddress, continuation: CheckedContinuation<HostMetadataReadResult, Error>)] = []
  private var requestedHostMetadataAddressesStorage: [DeviceAddress] = []
  private var audioSourcesFastRequestCount = 0
  private var currentAudioSourcesSnapshot: AudioSourcesSnapshot?
  private var switchOutcomes: [FakeAudioSourceSwitchOutcome] = []
  private var manualAudioSourceSwitches = false
  private var pendingAudioSourceSwitches:
    [(id: UUID, target: DeviceAddress, consent: AudioSourceSwitchConsent?, continuation: CheckedContinuation<AudioSourceSwitchResult, Error>)] = []
  private var recordedSwitchTargets: [DeviceAddress] = []
  private var recordedSwitchConsents: [AudioSourceSwitchConsent?] = []
  private var pairingStartOutcomes: [FakePairingOutcome] = []
  private var pairingCancelOutcomes: [FakePairingOutcome] = []
  private var pairingRefreshOutcomes: [FakePairingRefreshOutcome] = []
  private var manualPairingStarts = false
  private var manualPairingCancels = false
  private var pendingPairingStarts:
    [(id: UUID, priorStatus: PairingStatus, continuation: CheckedContinuation<PairingOperationResult, Error>)] = []
  private var pendingPairingCancels:
    [(id: UUID, priorStatus: PairingStatus, continuation: CheckedContinuation<PairingOperationResult, Error>)] = []
  private var recordedPairingDismisses = 0

  init(
    initialSnapshot: SessionSnapshot = SessionSnapshot(
      state: .idle,
      deviceInfo: nil,
      capabilities: nil,
      lastError: nil
    )
  ) {
    self.currentSnapshot = initialSnapshot
    let (stream, continuation) = AsyncStream<SessionState>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.stateUpdates = stream
    self.continuation = continuation
    let (batteryStream, batteryCont) = AsyncStream<BatteryPush>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.batteryUpdates = batteryStream
    self.batteryContinuation = batteryCont
    let (modeStream, modeCont) = AsyncStream<ModePush>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.modeUpdates = modeStream
    self.modeContinuation = modeCont
    let (switchStream, switchCont) = AsyncStream<AudioSourceSwitchEvent>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.audioSourceSwitchEvents = switchStream
    self.audioSourceSwitchContinuation = switchCont
    let (pairingStream, pairingCont) = AsyncStream<PairingEvent>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.pairingEvents = pairingStream
    self.pairingContinuation = pairingCont
  }

  func recordedCalls() -> [String] {
    callLog
  }

  func count(of call: String) -> Int {
    callLog.filter { $0 == call }.count
  }

  func snapshot() async -> SessionSnapshot {
    currentSnapshot
  }

  func readBattery() async throws -> BatteryReadResult {
    callLog.append("readBattery")
    if !batteryOutcomes.isEmpty {
      let outcome = batteryOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualBatteryReads {
      return try await withCheckedThrowingContinuation { continuation in
        pendingBatteryReads.append(continuation)
      }
    }
    return BatteryReadResult(
      records: [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)],
      connectionGeneration: currentSnapshot.connectionGeneration
    )
  }

  func enqueueBatteryOutcome(_ outcome: FakeBatteryOutcome) {
    batteryOutcomes.append(outcome)
  }

  func setBatteryReadsManual(_ manual: Bool) {
    manualBatteryReads = manual
  }

  func pendingBatteryReadCount() -> Int {
    pendingBatteryReads.count
  }

  @discardableResult
  func resolveNextPendingBatteryRead(_ outcome: FakeBatteryOutcome) -> Bool {
    guard !pendingBatteryReads.isEmpty else { return false }
    let continuation = pendingBatteryReads.removeFirst()
    switch outcome {
    case .success(let result):
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  // MARK: Charging state (QC-20)

  func readChargingState() async throws -> ChargingReadResult {
    callLog.append("readChargingState")
    if !chargingOutcomes.isEmpty {
      let outcome = chargingOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualChargingReads {
      return try await withCheckedThrowingContinuation { continuation in
        pendingChargingReads.append(continuation)
      }
    }
    // Default: model an unsupported/omitted `2.5` so existing tests that do
    // not opt into charging state see no indicator change.
    return ChargingReadResult(
      state: nil,
      connectionGeneration: currentSnapshot.connectionGeneration,
      isUnsupported: true,
      failure: nil
    )
  }

  func enqueueChargingOutcome(_ outcome: FakeChargingOutcome) {
    chargingOutcomes.append(outcome)
  }

  func setChargingReadsManual(_ manual: Bool) {
    manualChargingReads = manual
  }

  func pendingChargingReadCount() -> Int {
    pendingChargingReads.count
  }

  @discardableResult
  func resolveNextPendingChargingRead(_ outcome: FakeChargingOutcome) -> Bool {
    guard !pendingChargingReads.isEmpty else { return false }
    let continuation = pendingChargingReads.removeFirst()
    switch outcome {
    case .success(let result):
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  // MARK: Mode read/switch (QC-12)

  func readMode() async throws -> ModeReadResult {
    callLog.append("readMode")
    if !modeReadOutcomes.isEmpty {
      let outcome = modeReadOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        lastKnownMode = result.mode
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualModeReads {
      return try await withCheckedThrowingContinuation { continuation in
        pendingModeReads.append(continuation)
      }
    }
    lastKnownMode = defaultMode
    return ModeReadResult(
      mode: defaultMode,
      connectionGeneration: currentSnapshot.connectionGeneration
    )
  }

  func selectMode(index: UInt8, announce: Bool) async throws -> ModeSwitchResult {
    callLog.append("selectMode")
    selectedModeIndicesStorage.append(index)
    selectedModeAnnouncementsStorage.append(announce)
    if !modeSwitchOutcomes.isEmpty {
      let outcome = modeSwitchOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        lastKnownMode = result.mode
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualModeSwitches {
      return try await withCheckedThrowingContinuation { continuation in
        pendingModeSwitches.append(continuation)
      }
    }
    guard let preset = ListeningModePreset(index: index) else {
      throw ListeningModeFailure.invalidMode(index)
    }
    lastKnownMode = preset.listeningMode
    return ModeSwitchResult(
      requestedIndex: index,
      mode: preset.listeningMode,
      connectionGeneration: currentSnapshot.connectionGeneration,
      confirmedByFreshRead: false
    )
  }

  func selectedModeIndices() -> [UInt8] {
    selectedModeIndicesStorage
  }

  func selectedModeAnnouncements() -> [Bool] {
    selectedModeAnnouncementsStorage
  }

  func enqueueModeReadOutcome(_ outcome: FakeModeReadOutcome) {
    modeReadOutcomes.append(outcome)
  }

  func setModeReadsManual(_ manual: Bool) {
    manualModeReads = manual
  }

  func pendingModeReadCount() -> Int {
    pendingModeReads.count
  }

  @discardableResult
  func resolveNextPendingModeRead(_ outcome: FakeModeReadOutcome) -> Bool {
    guard !pendingModeReads.isEmpty else { return false }
    let continuation = pendingModeReads.removeFirst()
    switch outcome {
    case .success(let result):
      lastKnownMode = result.mode
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  func enqueueModeSwitchOutcome(_ outcome: FakeModeSwitchOutcome) {
    modeSwitchOutcomes.append(outcome)
  }

  func setModeSwitchesManual(_ manual: Bool) {
    manualModeSwitches = manual
  }

  func pendingModeSwitchCount() -> Int {
    pendingModeSwitches.count
  }

  @discardableResult
  func resolveNextPendingModeSwitch(_ outcome: FakeModeSwitchOutcome) -> Bool {
    guard !pendingModeSwitches.isEmpty else { return false }
    let continuation = pendingModeSwitches.removeFirst()
    switch outcome {
    case .success(let result):
      lastKnownMode = result.mode
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  // MARK: Immersive Audio (QC-14)

  private func defaultImmersiveReadResult() -> ImmersiveAudioReadResult {
    let generation = currentSnapshot.connectionGeneration
    let path = currentSnapshot.capabilities?.immersivePath ?? .spatialAudio5_15
    switch path {
    case .audioModesSettings31_10:
      let settings = AudioModesSettings(cnc: 3, autoCNC: 0, spatial: .still, windBlock: 0, anc: 1)
      return ImmersiveAudioReadResult(
        path: path,
        connectionGeneration: generation,
        spatial: nil,
        liveSettings: settings,
        rawPayload: settings.payload
      )
    default:
      return ImmersiveAudioReadResult(
        path: path == .none ? .spatialAudio5_15 : path,
        connectionGeneration: generation,
        spatial: .still,
        liveSettings: nil,
        rawPayload: [SpatialAudioSetting.still.rawValue]
      )
    }
  }

  func readImmersive() async throws -> ImmersiveAudioReadResult {
    callLog.append("readImmersive")
    if !immersiveReadOutcomes.isEmpty {
      let outcome = immersiveReadOutcomes.removeFirst()
      switch outcome {
      case .success(let result): return result
      case .failure(let failure): throw failure
      }
    }
    if manualImmersiveReads {
      return try await withCheckedThrowingContinuation { continuation in
        pendingImmersiveReads.append(continuation)
      }
    }
    return defaultImmersiveReadResult()
  }

  func resolveImmersiveMode() async throws -> ImmersiveModeResolution {
    callLog.append("resolveImmersiveMode")
    if !immersiveResolutionOutcomes.isEmpty {
      let outcome = immersiveResolutionOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        lastKnownMode = result.mode
        return result
      case .failure(let failure): throw failure
      }
    }
    if manualImmersiveResolutions {
      return try await withCheckedThrowingContinuation { continuation in
        pendingImmersiveResolutions.append(continuation)
      }
    }
    let generation = currentSnapshot.connectionGeneration
    let path = currentSnapshot.capabilities?.immersivePath ?? .spatialAudio5_15
    let reading: ImmersiveAudioReadResult? = lastKnownMode == .immersion
      ? defaultImmersiveReadResult() : nil
    return ImmersiveModeResolution(
      mode: lastKnownMode,
      path: path,
      connectionGeneration: generation,
      reading: reading,
      resolvedModifiedSpatial: nil,
      readFailure: nil
    )
  }

  func setImmersive(_ target: ImmersiveSpatialTarget) async throws -> ImmersiveAudioSetResult {
    callLog.append("setImmersive")
    immersiveTargetsStorage.append(target)
    if !immersiveSetOutcomes.isEmpty {
      let outcome = immersiveSetOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        lastKnownMode = result.modeAfter
        return result
      case .failure(let failure): throw failure
      }
    }
    if manualImmersiveSets {
      return try await withCheckedThrowingContinuation { continuation in
        pendingImmersiveSets.append(continuation)
      }
    }
    let generation = currentSnapshot.connectionGeneration
    let path = currentSnapshot.capabilities?.immersivePath ?? .spatialAudio5_15
    let mode = lastKnownMode == .liveModified ? ListeningMode.liveModified : .immersion
    let readingAfter = defaultImmersiveReadResult()
    return ImmersiveAudioSetResult(
      target: target,
      path: path,
      connectionGeneration: generation,
      initialMode: lastKnownMode,
      modeAfter: mode,
      startedFromLiveModified: lastKnownMode == .liveModified,
      readingAfter: readingAfter
    )
  }

  func setDefaultMode(_ mode: ListeningMode) {
    defaultMode = mode
    lastKnownMode = mode
  }

  func immersiveTargets() -> [ImmersiveSpatialTarget] {
    immersiveTargetsStorage
  }

  func enqueueImmersiveReadOutcome(_ outcome: FakeImmersiveReadOutcome) {
    immersiveReadOutcomes.append(outcome)
  }

  func enqueueImmersiveResolutionOutcome(_ outcome: FakeImmersiveResolutionOutcome) {
    immersiveResolutionOutcomes.append(outcome)
  }

  func enqueueImmersiveSetOutcome(_ outcome: FakeImmersiveSetOutcome) {
    immersiveSetOutcomes.append(outcome)
  }

  func setImmersiveSetsManual(_ manual: Bool) {
    manualImmersiveSets = manual
  }

  func pendingImmersiveSetCount() -> Int {
    pendingImmersiveSets.count
  }

  @discardableResult
  func resolveNextPendingImmersiveSet(_ outcome: FakeImmersiveSetOutcome) -> Bool {
    guard !pendingImmersiveSets.isEmpty else { return false }
    let continuation = pendingImmersiveSets.removeFirst()
    switch outcome {
    case .success(let result): continuation.resume(returning: result)
    case .failure(let failure): continuation.resume(throwing: failure)
    }
    return true
  }

  func setImmersiveResolutionsManual(_ manual: Bool) {
    manualImmersiveResolutions = manual
  }

  func pendingImmersiveResolutionCount() -> Int {
    pendingImmersiveResolutions.count
  }

  @discardableResult
  func resolveNextPendingImmersiveResolution(_ outcome: FakeImmersiveResolutionOutcome) -> Bool {
    guard !pendingImmersiveResolutions.isEmpty else { return false }
    let continuation = pendingImmersiveResolutions.removeFirst()
    switch outcome {
    case .success(let result): continuation.resume(returning: result)
    case .failure(let failure): continuation.resume(throwing: failure)
    }
    return true
  }

  func emitModePush(_ mode: ListeningMode, generation: UInt64) {
    lastKnownMode = mode
    modeContinuation.yield(ModePush(mode: mode, connectionGeneration: generation))
  }

  // MARK: EQ (QC-15)

  func readEQ() async throws -> EQReadResult {
    callLog.append("readEQ")
    if !eqReadOutcomes.isEmpty {
      let outcome = eqReadOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        currentEQProfile = result.profile
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualEQReads {
      return try await withCheckedThrowingContinuation { continuation in
        pendingEQReads.append(continuation)
      }
    }
    return EQReadResult(
      profile: currentEQProfile,
      connectionGeneration: currentSnapshot.connectionGeneration,
      rawPayload: eqProfilePayload(currentEQProfile)
    )
  }

  func setEQBand(_ band: EQBand, value: Int) async throws -> EQBandWriteResult {
    callLog.append("setEQBand")
    eqBandWritesStorage.append(RecordedEQBandWrite(band: band, value: value))
    if !eqBandWriteOutcomes.isEmpty {
      let outcome = eqBandWriteOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        currentEQProfile = result.profileAfter
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualEQBandWrites {
      return try await withCheckedThrowingContinuation { continuation in
        pendingEQBandWrites.append(continuation)
      }
    }
    let generation = currentSnapshot.connectionGeneration
    let before = currentEQProfile
    guard let level = before[band] else { throw EQFailure.malformedResponse }
    guard BmapValidation.validEQRange.contains(value) else {
      throw EQFailure.invalidValue(value)
    }
    guard value >= Int(level.min), value <= Int(level.max) else {
      throw EQFailure.outOfRange(
        band: band, value: value, min: Int(level.min), max: Int(level.max))
    }
    let changed = Int(level.current) != value
    let after: EQProfile
    if changed {
      let levels = EQBand.allCases.map { currentBand -> Int8 in
        if currentBand == band { return Int8(value) }
        return before[currentBand]?.current ?? 0
      }
      after = makeEQProfile(
        levels: levels,
        min: Int8(before[.bass]?.min ?? -10),
        max: Int8(before[.bass]?.max ?? 10)
      )
      currentEQProfile = after
    } else {
      after = before
    }
    return EQBandWriteResult(
      band: band,
      requestedValue: value,
      didWrite: changed,
      profileBefore: before,
      profileAfter: after,
      connectionGeneration: generation
    )
  }

  func applyEQ(_ targets: [EQBand: Int]) async throws -> EQApplyResult {
    callLog.append("applyEQ")
    eqApplyTargetsStorage.append(targets)
    if !eqApplyOutcomes.isEmpty {
      let outcome = eqApplyOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        currentEQProfile = result.profileAfter
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualEQApplies {
      return try await withCheckedThrowingContinuation { continuation in
        pendingEQApplies.append(continuation)
      }
    }
    let generation = currentSnapshot.connectionGeneration
    let before = currentEQProfile
    for band in EQBand.allCases {
      if let value = targets[band], !BmapValidation.validEQRange.contains(value) {
        throw EQFailure.invalidValue(value)
      }
    }
    for band in EQBand.allCases {
      guard let value = targets[band] else { continue }
      guard let level = before[band] else { throw EQFailure.malformedResponse }
      guard value >= Int(level.min), value <= Int(level.max) else {
        throw EQFailure.outOfRange(
          band: band, value: value, min: Int(level.min), max: Int(level.max))
      }
    }
    var currentProfile = before
    var results: [EQBandWriteResult] = []
    for band in EQBand.allCases {
      guard let value = targets[band], let level = currentProfile[band] else { continue }
      if Int(level.current) == value { continue }
      let levels = EQBand.allCases.map { currentBand -> Int8 in
        if currentBand == band { return Int8(value) }
        return currentProfile[currentBand]?.current ?? 0
      }
      let after = makeEQProfile(
        levels: levels,
        min: Int8(level.min),
        max: Int8(level.max)
      )
      results.append(
        EQBandWriteResult(
          band: band,
          requestedValue: value,
          didWrite: true,
          profileBefore: currentProfile,
          profileAfter: after,
          connectionGeneration: generation
        )
      )
      currentProfile = after
    }
    currentEQProfile = currentProfile
    return EQApplyResult(
      targets: targets,
      bandResults: results,
      profileBefore: before,
      profileAfter: currentProfile,
      connectionGeneration: generation
    )
  }

  func setCurrentEQProfile(_ profile: EQProfile) {
    currentEQProfile = profile
  }

  func enqueueEQReadOutcome(_ outcome: FakeEQReadOutcome) {
    eqReadOutcomes.append(outcome)
  }

  func setEQReadsManual(_ manual: Bool) {
    manualEQReads = manual
  }

  func pendingEQReadCount() -> Int {
    pendingEQReads.count
  }

  @discardableResult
  func resolveNextPendingEQRead(_ outcome: FakeEQReadOutcome) -> Bool {
    guard !pendingEQReads.isEmpty else { return false }
    let continuation = pendingEQReads.removeFirst()
    switch outcome {
    case .success(let result):
      currentEQProfile = result.profile
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  func enqueueEQBandWriteOutcome(_ outcome: FakeEQBandWriteOutcome) {
    eqBandWriteOutcomes.append(outcome)
  }

  func setEQBandWritesManual(_ manual: Bool) {
    manualEQBandWrites = manual
  }

  func pendingEQBandWriteCount() -> Int {
    pendingEQBandWrites.count
  }

  @discardableResult
  func resolveNextPendingEQBandWrite(_ outcome: FakeEQBandWriteOutcome) -> Bool {
    guard !pendingEQBandWrites.isEmpty else { return false }
    let continuation = pendingEQBandWrites.removeFirst()
    switch outcome {
    case .success(let result):
      currentEQProfile = result.profileAfter
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  func enqueueEQApplyOutcome(_ outcome: FakeEQApplyOutcome) {
    eqApplyOutcomes.append(outcome)
  }

  func setEQApplyManual(_ manual: Bool) {
    manualEQApplies = manual
  }

  func pendingEQApplyCount() -> Int {
    pendingEQApplies.count
  }

  @discardableResult
  func resolveNextPendingEQApply(_ outcome: FakeEQApplyOutcome) -> Bool {
    guard !pendingEQApplies.isEmpty else { return false }
    let continuation = pendingEQApplies.removeFirst()
    switch outcome {
    case .success(let result):
      currentEQProfile = result.profileAfter
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  func eqBandWrites() -> [RecordedEQBandWrite] {
    eqBandWritesStorage
  }

  func eqApplyTargets() -> [[EQBand: Int]] {
    eqApplyTargetsStorage
  }

  // MARK: Now playing (QC-23)

  func readNowPlaying() async throws -> NowPlayingReadResult {
    callLog.append("readNowPlaying")
    if !nowPlayingOutcomes.isEmpty {
      let outcome = nowPlayingOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualNowPlayingReads {
      return try await withCheckedThrowingContinuation { continuation in
        pendingNowPlayingReads.append(continuation)
      }
    }
    return NowPlayingReadResult(
      track: nil,
      connectionGeneration: currentSnapshot.connectionGeneration
    )
  }

  func enqueueNowPlayingOutcome(_ outcome: FakeNowPlayingOutcome) {
    nowPlayingOutcomes.append(outcome)
  }

  func setNowPlayingReadsManual(_ manual: Bool) {
    manualNowPlayingReads = manual
  }

  func pendingNowPlayingReadCount() -> Int {
    pendingNowPlayingReads.count
  }

  @discardableResult
  func resolveNextPendingNowPlayingRead(_ outcome: FakeNowPlayingOutcome) -> Bool {
    guard !pendingNowPlayingReads.isEmpty else { return false }
    let continuation = pendingNowPlayingReads.removeFirst()
    switch outcome {
    case .success(let result):
      continuation.resume(returning: result)
    case .failure(let failure):
      continuation.resume(throwing: failure)
    }
    return true
  }

  // MARK: Audio Sources (QC-16)

  private func defaultAudioSourcesSnapshot() -> AudioSourcesSnapshot {
    if let currentAudioSourcesSnapshot {
      return currentAudioSourcesSnapshot
    }
    return AudioSourcesSnapshot(
      remembered: [],
      activeAddress: nil,
      activeAddresses: [],
      auxiliaryActive: false,
      thisMacAddress: nil,
      activeReported: true,
      lastUpdated: Date(timeIntervalSince1970: 1_700_000_000)
    )
  }

  private func defaultHostInfo(for address: DeviceAddress) -> HostInfo? {
    let suffix = String(format: "%02X", address.bytes.last ?? 0)
    let payload = address.bytes + [0x01, 0x00, 0x00] + Array("Synthetic Host \(suffix)".utf8)
    return try? HostInfo(payload: payload)
  }

  func readAudioSourcesFast() async throws -> AudioSourcesFastResult {
    callLog.append("readAudioSourcesFast")
    audioSourcesFastRequestCount += 1
    if !audioSourcesFastOutcomes.isEmpty {
      let outcome = audioSourcesFastOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        currentAudioSourcesSnapshot = result.snapshot
        return result
      case .failure(let failure): throw failure
      }
    }
    if manualAudioSourcesFast {
      let id = UUID()
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          pendingAudioSourcesFast.append((id: id, continuation: continuation))
        }
      } onCancel: {
        Task { await self.cancelPendingAudioSourcesFast(id: id) }
      }
    }
    return AudioSourcesFastResult(
      snapshot: defaultAudioSourcesSnapshot(),
      connectionGeneration: currentSnapshot.connectionGeneration
    )
  }

  func enqueueAudioSourcesFastOutcome(_ outcome: FakeAudioSourcesFastOutcome) {
    audioSourcesFastOutcomes.append(outcome)
  }

  func setAudioSourcesFastManual(_ manual: Bool) {
    manualAudioSourcesFast = manual
  }

  func pendingAudioSourcesFastCount() -> Int {
    pendingAudioSourcesFast.count
  }

  func audioSourcesFastCount() -> Int {
    audioSourcesFastRequestCount
  }

  @discardableResult
  func resolveNextPendingAudioSourcesFast(_ outcome: FakeAudioSourcesFastOutcome) -> Bool {
    guard !pendingAudioSourcesFast.isEmpty else { return false }
    let pending = pendingAudioSourcesFast.removeFirst()
    switch outcome {
    case .success(let result):
      currentAudioSourcesSnapshot = result.snapshot
      pending.continuation.resume(returning: result)
    case .failure(let failure):
      pending.continuation.resume(throwing: failure)
    }
    return true
  }

  private func cancelPendingAudioSourcesFast(id: UUID) {
    guard let index = pendingAudioSourcesFast.firstIndex(where: { $0.id == id }) else { return }
    let pending = pendingAudioSourcesFast.remove(at: index)
    pending.continuation.resume(throwing: AudioSourcesFailure.cancelled)
  }

  func readHostMetadata(address: DeviceAddress) async throws -> HostMetadataReadResult {
    callLog.append("readHostMetadata")
    requestedHostMetadataAddressesStorage.append(address)
    if var queue = hostMetadataOutcomes[address], !queue.isEmpty {
      let outcome = queue.removeFirst()
      hostMetadataOutcomes[address] = queue
      switch outcome {
      case .success(let result): return result
      case .failure(let failure): throw failure
      }
    }
    if manualHostMetadataReads {
      let id = UUID()
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          pendingHostMetadata.append((id: id, address: address, continuation: continuation))
        }
      } onCancel: {
        Task { await self.cancelPendingHostMetadata(id: id) }
      }
    }
    guard let info = defaultHostInfo(for: address) else {
      throw AudioSourcesFailure.malformedResponse
    }
    return HostMetadataReadResult(
      address: address,
      info: info,
      rawPayload: info.rawPayload,
      connectionGeneration: currentSnapshot.connectionGeneration
    )
  }

  func enqueueHostMetadataOutcome(_ outcome: FakeHostMetadataOutcome, for address: DeviceAddress) {
    hostMetadataOutcomes[address, default: []].append(outcome)
  }

  func setHostMetadataReadsManual(_ manual: Bool) {
    manualHostMetadataReads = manual
  }

  func pendingHostMetadataCount() -> Int {
    pendingHostMetadata.count
  }

  func pendingHostMetadataAddresses() -> [DeviceAddress] {
    pendingHostMetadata.map(\.address)
  }

  func requestedHostMetadataAddresses() -> [DeviceAddress] {
    requestedHostMetadataAddressesStorage
  }

  @discardableResult
  func resolveNextPendingHostMetadata(_ outcome: FakeHostMetadataOutcome) -> Bool {
    guard !pendingHostMetadata.isEmpty else { return false }
    let pending = pendingHostMetadata.removeFirst()
    switch outcome {
    case .success(let result):
      pending.continuation.resume(returning: result)
    case .failure(let failure):
      pending.continuation.resume(throwing: failure)
    }
    return true
  }

  private func cancelPendingHostMetadata(id: UUID) {
    guard let index = pendingHostMetadata.firstIndex(where: { $0.id == id }) else { return }
    let pending = pendingHostMetadata.remove(at: index)
    pending.continuation.resume(throwing: AudioSourcesFailure.cancelled)
  }

  // MARK: Audio Sources switching (QC-17)

  private func updateSnapshotCapability(_ capability: RoutingCapability) {
    currentSnapshot = SessionSnapshot(
      state: currentSnapshot.state,
      deviceInfo: currentSnapshot.deviceInfo,
      capabilities: currentSnapshot.capabilities,
      lastError: currentSnapshot.lastError,
      connectionGeneration: currentSnapshot.connectionGeneration,
      audioSourceRoutingCapability: capability
    )
  }

  func switchAudioSource(
    to target: DeviceAddress,
    consent: AudioSourceSwitchConsent?,
    knownSnapshot: AudioSourcesSnapshot?
  ) async throws -> AudioSourceSwitchResult {
    callLog.append("switchAudioSource")
    recordedSwitchTargets.append(target)
    recordedSwitchConsents.append(consent)
    _ = knownSnapshot
    if !switchOutcomes.isEmpty {
      let outcome = switchOutcomes.removeFirst()
      switch outcome {
      case .result(let result):
        applyFakeSwitchResultCapability(result)
        return result
      case .failure(let failure):
        throw failure
      }
    }
    if manualAudioSourceSwitches {
      let id = UUID()
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          pendingAudioSourceSwitches.append(
            (id: id, target: target, consent: consent, continuation: continuation))
        }
      } onCancel: {
        Task { await self.cancelPendingAudioSourceSwitch(id: id) }
      }
    }
    let generation = currentSnapshot.connectionGeneration
    let snapshot = defaultAudioSourcesSnapshot()
    let outcome: AudioSourceSwitchOutcome
    let confirmation: AudioSourceSwitchConfirmation
    if snapshot.activeAddress == target {
      outcome = .alreadyActive
      confirmation = .alreadyActive
    } else {
      outcome = .routed
      confirmation = .routingCommandAndActiveSourceReadback
    }
    return .completed(
      AudioSourceSwitchCompletion(
        target: target,
        outcome: outcome,
        confirmation: confirmation,
        routingCapability: currentSnapshot.audioSourceRoutingCapability,
        connectionGeneration: generation,
        snapshot: snapshot
      )
    )
  }

  private func applyFakeSwitchResultCapability(_ result: AudioSourceSwitchResult) {
    switch result {
    case .completed(let completion):
      updateSnapshotCapability(completion.routingCapability)
      currentAudioSourcesSnapshot = completion.snapshot
    case .requiresConsent(_, let capability, _):
      updateSnapshotCapability(capability)
    case .unsupported(_, _, let capability, _):
      updateSnapshotCapability(capability)
    }
  }

  func enqueueAudioSourceSwitchOutcome(_ outcome: FakeAudioSourceSwitchOutcome) {
    switchOutcomes.append(outcome)
  }

  func setAudioSourceSwitchesManual(_ manual: Bool) {
    manualAudioSourceSwitches = manual
  }

  func pendingAudioSourceSwitchCount() -> Int {
    pendingAudioSourceSwitches.count
  }

  func pendingAudioSourceSwitchTargets() -> [DeviceAddress] {
    pendingAudioSourceSwitches.map(\.target)
  }

  func requestedAudioSourceSwitchTargets() -> [DeviceAddress] {
    recordedSwitchTargets
  }

  func requestedAudioSourceSwitchConsents() -> [AudioSourceSwitchConsent?] {
    recordedSwitchConsents
  }

  @discardableResult
  func resolveNextPendingAudioSourceSwitch(_ outcome: FakeAudioSourceSwitchOutcome) -> Bool {
    guard !pendingAudioSourceSwitches.isEmpty else { return false }
    let pending = pendingAudioSourceSwitches.removeFirst()
    switch outcome {
    case .result(let result):
      applyFakeSwitchResultCapability(result)
      pending.continuation.resume(returning: result)
    case .failure(let failure):
      pending.continuation.resume(throwing: failure)
    }
    return true
  }

  private func cancelPendingAudioSourceSwitch(id: UUID) {
    guard let index = pendingAudioSourceSwitches.firstIndex(where: { $0.id == id }) else {
      return
    }
    let pending = pendingAudioSourceSwitches.remove(at: index)
    pending.continuation.resume(throwing: AudioSourceSwitchFailure.cancelled)
  }

  func cancelAudioSourceSwitch() async -> Bool {
    callLog.append("cancelAudioSourceSwitch")
    let pending = pendingAudioSourceSwitches
    pendingAudioSourceSwitches.removeAll()
    for item in pending {
      item.continuation.resume(throwing: AudioSourceSwitchFailure.cancelled)
    }
    return !pending.isEmpty
  }

  func emitAudioSourceSwitchProgress(
    target: DeviceAddress,
    generation: UInt64,
    progress: AudioSourceSwitchProgress
  ) {
    audioSourceSwitchContinuation.yield(
      AudioSourceSwitchEvent(
        operationID: UUID(),
        target: target,
        connectionGeneration: generation,
        kind: .progress(progress)
      ))
  }

  func setAudioSourceRoutingCapability(_ capability: RoutingCapability) {
    updateSnapshotCapability(capability)
  }

  // MARK: Pairing (QC-18)

  private static let fakePairingDate = Date(timeIntervalSince1970: 1_700_000_000)

  private func updateSnapshotPairingStatus(_ status: PairingStatus) {
    currentSnapshot = SessionSnapshot(
      state: currentSnapshot.state,
      deviceInfo: currentSnapshot.deviceInfo,
      capabilities: currentSnapshot.capabilities,
      lastError: currentSnapshot.lastError,
      connectionGeneration: currentSnapshot.connectionGeneration,
      audioSourceRoutingCapability: currentSnapshot.audioSourceRoutingCapability,
      pairingStatus: status
    )
  }

  private func applyPairingStatusEvent(_ status: PairingStatus, emit: Bool = true) {
    updateSnapshotPairingStatus(status)
    guard emit else { return }
    pairingContinuation.yield(
      PairingEvent(
        connectionGeneration: status.connectionGeneration,
        kind: .statusChanged(status)
      ))
  }

  private func makePairingFailureStatus(
    _ failure: PairingFailure,
    operation: PairingOperation,
    prior: PairingStatus
  ) -> PairingStatus {
    let unsupported = failure == .unsupported
    let confirmed = failure == .disconnected ? nil : prior.confirmedPhase
    return PairingStatus(
      stage: unsupported ? .unsupported : .failed(failure),
      confirmedPhase: confirmed,
      lastUpdated: Self.fakePairingDate,
      lastConfirmedAt: failure == .disconnected ? nil : prior.lastConfirmedAt,
      pairingStartedAt: confirmed == .pairing ? prior.pairingStartedAt : nil,
      failure: unsupported ? nil : failure,
      failedOperation: unsupported || failure == .disconnected ? nil : operation,
      connectionGeneration: currentSnapshot.connectionGeneration,
      capability: unsupported
        ? .unsupported : (prior.capability == .unknown ? .supported : prior.capability)
    )
  }

  func startPairing() async throws -> PairingOperationResult {
    callLog.append("startPairing")
    let generation = currentSnapshot.connectionGeneration
    let prior = currentSnapshot.pairingStatus
    if !pairingStartOutcomes.isEmpty {
      let outcome = pairingStartOutcomes.removeFirst()
      switch outcome {
      case .result(let result):
        applyPairingStatusEvent(result.status)
        return result
      case .failure(let failure):
        let status = makePairingFailureStatus(failure, operation: .start, prior: prior)
        applyPairingStatusEvent(status)
        throw failure
      }
    }
    if manualPairingStarts {
      let starting = PairingStatus(
        stage: .starting,
        confirmedPhase: prior.confirmedPhase,
        lastUpdated: Self.fakePairingDate,
        lastConfirmedAt: prior.lastConfirmedAt,
        pairingStartedAt: prior.pairingStartedAt,
        failure: nil,
        failedOperation: nil,
        connectionGeneration: generation,
        capability: prior.capability == .unknown ? .supported : prior.capability
      )
      applyPairingStatusEvent(starting)
      let id = UUID()
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          pendingPairingStarts.append(
            (id: id, priorStatus: prior, continuation: continuation))
        }
      } onCancel: {
        Task { await self.cancelPendingPairingStart(id: id) }
      }
    }
    if prior.stage == .pairing {
      let result = PairingOperationResult(
        operation: .start,
        outcome: .alreadyPairing,
        phase: .pairing,
        confirmation: .alreadyPairing,
        connectionGeneration: generation,
        status: prior
      )
      return result
    }
    let status = PairingStatus(
      stage: .pairing,
      confirmedPhase: .pairing,
      lastUpdated: Self.fakePairingDate,
      lastConfirmedAt: Self.fakePairingDate,
      pairingStartedAt: Self.fakePairingDate,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: .supported
    )
    applyPairingStatusEvent(status)
    return PairingOperationResult(
      operation: .start,
      outcome: .pairingStarted,
      phase: .pairing,
      confirmation: .result,
      connectionGeneration: generation,
      status: status
    )
  }

  func cancelPairing() async throws -> PairingOperationResult {
    callLog.append("cancelPairing")
    let generation = currentSnapshot.connectionGeneration
    let prior = currentSnapshot.pairingStatus
    if !pairingCancelOutcomes.isEmpty {
      let outcome = pairingCancelOutcomes.removeFirst()
      switch outcome {
      case .result(let result):
        applyPairingStatusEvent(result.status)
        return result
      case .failure(let failure):
        let status = makePairingFailureStatus(failure, operation: .cancel, prior: prior)
        applyPairingStatusEvent(status)
        throw failure
      }
    }
    if manualPairingCancels {
      let canceling = PairingStatus(
        stage: .canceling,
        confirmedPhase: prior.confirmedPhase,
        lastUpdated: Self.fakePairingDate,
        lastConfirmedAt: prior.lastConfirmedAt,
        pairingStartedAt: prior.pairingStartedAt,
        failure: nil,
        failedOperation: nil,
        connectionGeneration: generation,
        capability: prior.capability == .unknown ? .supported : prior.capability
      )
      applyPairingStatusEvent(canceling)
      let id = UUID()
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          pendingPairingCancels.append(
            (id: id, priorStatus: prior, continuation: continuation))
        }
      } onCancel: {
        Task { await self.cancelPendingPairingCancel(id: id) }
      }
    }
    let canCancel =
      prior.stage == .pairing
      || (prior.stage.isFailed && prior.confirmedPhase == .pairing)
    if !canCancel {
      return PairingOperationResult(
        operation: .cancel,
        outcome: .notPairing,
        phase: prior.confirmedPhase ?? .idle,
        confirmation: .notPairing,
        connectionGeneration: generation,
        status: prior
      )
    }
    let status = PairingStatus(
      stage: .idle,
      confirmedPhase: .idle,
      lastUpdated: Self.fakePairingDate,
      lastConfirmedAt: Self.fakePairingDate,
      pairingStartedAt: nil,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: prior.capability == .unknown ? .supported : prior.capability
    )
    applyPairingStatusEvent(status)
    return PairingOperationResult(
      operation: .cancel,
      outcome: .pairingStopped,
      phase: .idle,
      confirmation: .result,
      connectionGeneration: generation,
      status: status
    )
  }

  func refreshPairingState() async throws -> PairingReadResult {
    callLog.append("refreshPairingState")
    let generation = currentSnapshot.connectionGeneration
    let prior = currentSnapshot.pairingStatus
    if !pairingRefreshOutcomes.isEmpty {
      let outcome = pairingRefreshOutcomes.removeFirst()
      switch outcome {
      case .success(let result):
        applyPairingStatusEvent(result.status)
        return result
      case .failure(let failure):
        let status = makePairingFailureStatus(failure, operation: .refresh, prior: prior)
        applyPairingStatusEvent(status)
        throw failure
      }
    }
    let phase: PairingPhase = prior.stage == .pairing ? .pairing : .idle
    let status = PairingStatus(
      stage: phase == .pairing ? .pairing : .idle,
      confirmedPhase: phase,
      lastUpdated: Self.fakePairingDate,
      lastConfirmedAt: Self.fakePairingDate,
      pairingStartedAt: phase == .pairing ? prior.pairingStartedAt : nil,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: .supported
    )
    applyPairingStatusEvent(status)
    return PairingReadResult(
      phase: phase,
      confirmationByte: nil,
      rawPayload: [phase.rawValue],
      connectionGeneration: generation,
      status: status
    )
  }

  func dismissPairingFailure() async -> PairingStatus {
    callLog.append("dismissPairingFailure")
    recordedPairingDismisses += 1
    let prior = currentSnapshot.pairingStatus
    guard case .failed = prior.stage else { return prior }
    let stage: PairingStage = prior.confirmedPhase == .pairing ? .pairing : .idle
    let status = PairingStatus(
      stage: stage,
      confirmedPhase: prior.confirmedPhase,
      lastUpdated: Self.fakePairingDate,
      lastConfirmedAt: prior.lastConfirmedAt,
      pairingStartedAt: stage == .pairing ? prior.pairingStartedAt : nil,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: prior.connectionGeneration,
      capability: prior.capability
    )
    applyPairingStatusEvent(status)
    return status
  }

  func enqueuePairingStartOutcome(_ outcome: FakePairingOutcome) {
    pairingStartOutcomes.append(outcome)
  }

  func enqueuePairingCancelOutcome(_ outcome: FakePairingOutcome) {
    pairingCancelOutcomes.append(outcome)
  }

  func enqueuePairingRefreshOutcome(_ outcome: FakePairingRefreshOutcome) {
    pairingRefreshOutcomes.append(outcome)
  }

  func setPairingStartsManual(_ manual: Bool) {
    manualPairingStarts = manual
  }

  func setPairingCancelsManual(_ manual: Bool) {
    manualPairingCancels = manual
  }

  func pendingPairingStartCount() -> Int {
    pendingPairingStarts.count
  }

  func pendingPairingCancelCount() -> Int {
    pendingPairingCancels.count
  }

  func pairingDismissCount() -> Int {
    recordedPairingDismisses
  }

  @discardableResult
  func resolveNextPendingPairingStart(_ outcome: FakePairingOutcome) -> Bool {
    guard !pendingPairingStarts.isEmpty else { return false }
    let pending = pendingPairingStarts.removeFirst()
    let generation = currentSnapshot.connectionGeneration
    switch outcome {
    case .result(let result):
      if result.connectionGeneration == generation {
        applyPairingStatusEvent(result.status)
      }
      pending.continuation.resume(returning: result)
    case .failure(let failure):
      if failure != .cancelled {
        let status = makePairingFailureStatus(
          failure, operation: .start, prior: pending.priorStatus)
        applyPairingStatusEvent(status)
      }
      pending.continuation.resume(throwing: failure)
    }
    return true
  }

  @discardableResult
  func resolveNextPendingPairingCancel(_ outcome: FakePairingOutcome) -> Bool {
    guard !pendingPairingCancels.isEmpty else { return false }
    let pending = pendingPairingCancels.removeFirst()
    let generation = currentSnapshot.connectionGeneration
    switch outcome {
    case .result(let result):
      if result.connectionGeneration == generation {
        applyPairingStatusEvent(result.status)
      }
      pending.continuation.resume(returning: result)
    case .failure(let failure):
      if failure != .cancelled {
        let status = makePairingFailureStatus(
          failure, operation: .cancel, prior: pending.priorStatus)
        applyPairingStatusEvent(status)
      }
      pending.continuation.resume(throwing: failure)
    }
    return true
  }

  private func cancelPendingPairingStart(id: UUID) {
    guard let index = pendingPairingStarts.firstIndex(where: { $0.id == id }) else { return }
    let pending = pendingPairingStarts.remove(at: index)
    if !Task.isCancelled {
      // Caller cancelled the operation; restore the prior truthful stage.
      applyPairingStatusEvent(pending.priorStatus)
    }
    pending.continuation.resume(throwing: PairingFailure.cancelled)
  }

  private func cancelPendingPairingCancel(id: UUID) {
    guard let index = pendingPairingCancels.firstIndex(where: { $0.id == id }) else { return }
    let pending = pendingPairingCancels.remove(at: index)
    if !Task.isCancelled {
      applyPairingStatusEvent(pending.priorStatus)
    }
    pending.continuation.resume(throwing: PairingFailure.cancelled)
  }

  func setPairingStatus(_ status: PairingStatus, emit: Bool = true) {
    applyPairingStatusEvent(status, emit: emit)
  }

  func emitPairingEvent(_ event: PairingEvent) {
    if case .statusChanged(let status) = event.kind {
      updateSnapshotPairingStatus(status)
    }
    pairingContinuation.yield(event)
  }

  func emitPairingSourcesMayHaveChanged(
    trigger: PairingSourceRefreshTrigger,
    generation: UInt64
  ) {
    pairingContinuation.yield(
      PairingEvent(
        connectionGeneration: generation,
        kind: .sourcesMayHaveChanged(trigger)
      ))
  }

  func setClassicFallbackEnabled(_ enabled: Bool) async {
    callLog.append("setClassicFallbackEnabled:\(enabled)")
  }

  func connectViaClassic() async {
    callLog.append("connectViaClassic")
  }

  func panelDidOpen() async {
    callLog.append("panelDidOpen")
  }

  func panelDidClose() async {
    callLog.append("panelDidClose")
  }

  func activate() async {
    callLog.append("activate")
  }

  func retryNow() async {
    callLog.append("retryNow")
  }

  func deactivate() async {
    callLog.append("deactivate")
  }

  func shutdown() async {
    callLog.append("shutdown")
    finishPendingBatteryReads()
    finishPendingChargingReads()
    finishPendingModeWork()
    finishPendingImmersiveWork()
    finishPendingEQWork()
    finishPendingNowPlayingWork()
    finishPendingAudioSourcesWork()
    finishPendingPairingWork()
    continuation.finish()
    batteryContinuation.finish()
    modeContinuation.finish()
  }

  /// Publishes a full snapshot and state transition to any stream consumer.
  func emit(_ snapshot: SessionSnapshot) {
    currentSnapshot = snapshot
    continuation.yield(snapshot.state)
  }

  func emit(
    state: SessionState,
    deviceInfo: DeviceInfo? = nil,
    capabilities: DeviceCapabilities? = nil,
    lastError: SessionError? = nil,
    connectionGeneration: UInt64 = 0,
    pairingStatus: PairingStatus? = nil,
    lastFallbackFailure: ClassicFallbackFailure? = nil
  ) {
    emit(
      SessionSnapshot(
        state: state,
        deviceInfo: deviceInfo,
        capabilities: capabilities,
        lastError: lastError,
        connectionGeneration: connectionGeneration,
        pairingStatus: pairingStatus ?? .initial,
        lastFallbackFailure: lastFallbackFailure
      )
    )
  }

  func emitBatteryPush(_ records: [BatteryRecord], generation: UInt64) {
    batteryContinuation.yield(
      BatteryPush(records: records, connectionGeneration: generation)
    )
  }

  func finish() {
    finishPendingBatteryReads()
    finishPendingChargingReads()
    finishPendingModeWork()
    finishPendingImmersiveWork()
    finishPendingEQWork()
    finishPendingNowPlayingWork()
    finishPendingAudioSourcesWork()
    finishPendingPairingWork()
    continuation.finish()
    batteryContinuation.finish()
    modeContinuation.finish()
    audioSourceSwitchContinuation.finish()
    pairingContinuation.finish()
  }

  private func finishPendingNowPlayingWork() {
    let reads = pendingNowPlayingReads
    pendingNowPlayingReads.removeAll()
    for continuation in reads {
      continuation.resume(throwing: NowPlayingFailure.cancelled)
    }
  }

  private func finishPendingPairingWork() {
    let starts = pendingPairingStarts
    pendingPairingStarts.removeAll()
    for pending in starts {
      pending.continuation.resume(throwing: PairingFailure.cancelled)
    }
    let cancels = pendingPairingCancels
    pendingPairingCancels.removeAll()
    for pending in cancels {
      pending.continuation.resume(throwing: PairingFailure.cancelled)
    }
  }

  private func finishPendingAudioSourcesWork() {
    let fast = pendingAudioSourcesFast
    pendingAudioSourcesFast.removeAll()
    for pending in fast {
      pending.continuation.resume(throwing: AudioSourcesFailure.cancelled)
    }
    let metadata = pendingHostMetadata
    pendingHostMetadata.removeAll()
    for pending in metadata {
      pending.continuation.resume(throwing: AudioSourcesFailure.cancelled)
    }
    let switches = pendingAudioSourceSwitches
    pendingAudioSourceSwitches.removeAll()
    for pending in switches {
      pending.continuation.resume(throwing: AudioSourceSwitchFailure.cancelled)
    }
  }

  private func finishPendingEQWork() {
    let reads = pendingEQReads
    pendingEQReads.removeAll()
    for continuation in reads {
      continuation.resume(throwing: EQFailure.cancelled)
    }
    let writes = pendingEQBandWrites
    pendingEQBandWrites.removeAll()
    for continuation in writes {
      continuation.resume(throwing: EQFailure.cancelled)
    }
    let applies = pendingEQApplies
    pendingEQApplies.removeAll()
    for continuation in applies {
      continuation.resume(throwing: EQFailure.cancelled)
    }
  }

  private func finishPendingBatteryReads() {
    let pending = pendingBatteryReads
    pendingBatteryReads.removeAll()
    for continuation in pending {
      continuation.resume(throwing: BatteryFailure.cancelled)
    }
  }

  private func finishPendingChargingReads() {
    let pending = pendingChargingReads
    pendingChargingReads.removeAll()
    for continuation in pending {
      continuation.resume(throwing: BatteryFailure.cancelled)
    }
  }

  private func finishPendingModeWork() {
    let pendingReads = pendingModeReads
    pendingModeReads.removeAll()
    for continuation in pendingReads {
      continuation.resume(throwing: ListeningModeFailure.cancelled)
    }
    let pendingSwitches = pendingModeSwitches
    pendingModeSwitches.removeAll()
    for continuation in pendingSwitches {
      continuation.resume(throwing: ListeningModeFailure.cancelled)
    }
  }

  private func finishPendingImmersiveWork() {
    let reads = pendingImmersiveReads
    pendingImmersiveReads.removeAll()
    for continuation in reads {
      continuation.resume(throwing: ImmersiveAudioFailure.cancelled)
    }
    let resolutions = pendingImmersiveResolutions
    pendingImmersiveResolutions.removeAll()
    for continuation in resolutions {
      continuation.resume(throwing: ImmersiveAudioFailure.cancelled)
    }
    let sets = pendingImmersiveSets
    pendingImmersiveSets.removeAll()
    for continuation in sets {
      continuation.resume(throwing: ImmersiveAudioFailure.cancelled)
    }
  }
}

/// Test `HeadphoneConnectionFactory` returning a deterministic in-memory
/// `VirtualHeadphone`, used only for the live-session integration test.
final class VirtualHeadphoneConnectionFactory: HeadphoneConnectionFactory, @unchecked Sendable {
  private let lock = NSLock()
  private var factoryCalls = 0
  private var stateQueue: [VirtualHeadphoneState]
  private var created: [VirtualHeadphone] = []
  private let clock: VirtualClock
  private let state: VirtualHeadphoneState
  private let diagnostics: LinkDiagnostics
  private let makeHeadphone: @Sendable (VirtualClock, VirtualHeadphoneState) -> VirtualHeadphone

  init(
    clock: VirtualClock,
    state: VirtualHeadphoneState = .qcUltraGen1,
    states: [VirtualHeadphoneState] = [],
    diagnostics: LinkDiagnostics = LinkDiagnostics(
      transport: "ble",
      characteristicRole: "secure",
      characteristicUUID: "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8",
      discoveryPath: "serviceScan",
      rssi: -40,
      peripheralIdentifier: UUID(),
      advertisedName: "QuietComfort Ultra Demo"
    ),
    makeHeadphone: @escaping @Sendable (VirtualClock, VirtualHeadphoneState) -> VirtualHeadphone = {
      VirtualHeadphone(clock: $0, state: $1)
    }
  ) {
    self.clock = clock
    self.state = state
    self.stateQueue = states
    self.diagnostics = diagnostics
    self.makeHeadphone = makeHeadphone
  }

  var callCount: Int {
    readCallCount()
  }

  private func readCallCount() -> Int {
    lock.lock()
    defer { lock.unlock() }
    return factoryCalls
  }

  func headphone(at index: Int) -> VirtualHeadphone? {
    lock.lock()
    defer { lock.unlock() }
    guard created.indices.contains(index) else { return nil }
    return created[index]
  }

  private func beginCall() -> VirtualHeadphoneState {
    lock.lock()
    defer { lock.unlock() }
    factoryCalls += 1
    if !stateQueue.isEmpty {
      return stateQueue.removeFirst()
    }
    return state
  }

  private func recordCreated(_ headphone: VirtualHeadphone) {
    lock.lock()
    created.append(headphone)
    lock.unlock()
  }

  func connect(timeout: Duration) async throws -> TransportConnection {
    let chosenState = beginCall()
    let headphone = makeHeadphone(clock, chosenState)
    recordCreated(headphone)
    return TransportConnection(transport: headphone, diagnostics: diagnostics)
  }
}
