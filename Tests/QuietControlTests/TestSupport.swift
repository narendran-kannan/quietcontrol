import BmapCore
import BmapLink
import BmapSession
import Foundation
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
  timeout: Duration = .seconds(2),
  condition: () -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if condition() {
      return
    }
    try await Task.sleep(for: .milliseconds(1))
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

enum FakeBatteryOutcome: Sendable {
  case success(BatteryReadResult)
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

/// Controllable session double: records lifecycle calls and yields scripted
/// states/snapshots/battery/mode pushes to `AppModel` without CoreBluetooth or
/// SwiftUI.
actor FakeSession: HeadphoneSessionControlling {
  nonisolated let stateUpdates: AsyncStream<SessionState>
  nonisolated let batteryUpdates: AsyncStream<BatteryPush>
  nonisolated let modeUpdates: AsyncStream<ModePush>
  private let continuation: AsyncStream<SessionState>.Continuation
  private let batteryContinuation: AsyncStream<BatteryPush>.Continuation
  private let modeContinuation: AsyncStream<ModePush>.Continuation

  private var currentSnapshot: SessionSnapshot
  private(set) var callLog: [String] = []
  private var batteryOutcomes: [FakeBatteryOutcome] = []
  private var manualBatteryReads = false
  private var pendingBatteryReads: [CheckedContinuation<BatteryReadResult, Error>] = []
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
    finishPendingModeWork()
    finishPendingImmersiveWork()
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
    connectionGeneration: UInt64 = 0
  ) {
    emit(
      SessionSnapshot(
        state: state,
        deviceInfo: deviceInfo,
        capabilities: capabilities,
        lastError: lastError,
        connectionGeneration: connectionGeneration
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
    finishPendingModeWork()
    finishPendingImmersiveWork()
    continuation.finish()
    batteryContinuation.finish()
    modeContinuation.finish()
  }

  private func finishPendingBatteryReads() {
    let pending = pendingBatteryReads
    pendingBatteryReads.removeAll()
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
