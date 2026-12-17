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

/// Controllable session double: records lifecycle calls and yields scripted
/// states/snapshots/battery pushes to `AppModel` without CoreBluetooth or
/// SwiftUI.
actor FakeSession: HeadphoneSessionControlling {
  nonisolated let stateUpdates: AsyncStream<SessionState>
  nonisolated let batteryUpdates: AsyncStream<BatteryPush>
  private let continuation: AsyncStream<SessionState>.Continuation
  private let batteryContinuation: AsyncStream<BatteryPush>.Continuation

  private var currentSnapshot: SessionSnapshot
  private(set) var callLog: [String] = []
  private var batteryOutcomes: [FakeBatteryOutcome] = []
  private var manualBatteryReads = false
  private var pendingBatteryReads: [CheckedContinuation<BatteryReadResult, Error>] = []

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
    continuation.finish()
    batteryContinuation.finish()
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
    continuation.finish()
    batteryContinuation.finish()
  }

  private func finishPendingBatteryReads() {
    let pending = pendingBatteryReads
    pendingBatteryReads.removeAll()
    for continuation in pending {
      continuation.resume(throwing: BatteryFailure.cancelled)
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
