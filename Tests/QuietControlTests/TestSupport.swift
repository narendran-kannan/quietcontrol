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

/// Controllable session double: records lifecycle calls and yields scripted
/// states/snapshots to `AppModel` without CoreBluetooth or SwiftUI.
actor FakeSession: HeadphoneSessionControlling {
  nonisolated let stateUpdates: AsyncStream<SessionState>
  private let continuation: AsyncStream<SessionState>.Continuation

  private var currentSnapshot: SessionSnapshot
  private(set) var callLog: [String] = []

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
    continuation.finish()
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
    lastError: SessionError? = nil
  ) {
    emit(
      SessionSnapshot(
        state: state,
        deviceInfo: deviceInfo,
        capabilities: capabilities,
        lastError: lastError
      )
    )
  }

  func finish() {
    continuation.finish()
  }
}

/// Test `HeadphoneConnectionFactory` returning a deterministic in-memory
/// `VirtualHeadphone`, used only for the live-session integration test.
final class VirtualHeadphoneConnectionFactory: HeadphoneConnectionFactory, @unchecked Sendable {
  private let lock = NSLock()
  private var factoryCalls = 0
  private let clock: VirtualClock
  private let state: VirtualHeadphoneState
  private let diagnostics: LinkDiagnostics
  private let makeHeadphone: @Sendable (VirtualClock, VirtualHeadphoneState) -> VirtualHeadphone

  init(
    clock: VirtualClock,
    state: VirtualHeadphoneState = .qcUltraGen1,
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

  private func recordCall() {
    lock.lock()
    factoryCalls += 1
    lock.unlock()
  }

  func connect(timeout: Duration) async throws -> TransportConnection {
    recordCall()
    let headphone = makeHeadphone(clock, state)
    return TransportConnection(transport: headphone, diagnostics: diagnostics)
  }
}
