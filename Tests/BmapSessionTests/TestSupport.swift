import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing

struct SessionWaitTimeoutError: Error, CustomStringConvertible {
  let message: String
  var description: String { "timed out waiting for \(message)" }
}

/// Deterministic clock copied from the BmapLink test support pattern: sleeps
/// suspend until `advance(by:)` crosses their deadline or the task is cancelled.
final class SessionFakeClock: BmapClock, @unchecked Sendable {
  private struct Sleeper {
    let deadline: UInt64
    let continuation: CheckedContinuation<Void, Error>
  }

  private let lock = NSLock()
  private var nowNanos: UInt64 = 0
  private var nextID: Int = 0
  private var sleepers: [Int: Sleeper] = [:]
  private var cancelledBeforeRegistration: Set<Int> = []

  init(startingAt startNanos: UInt64 = 0) {
    self.nowNanos = startNanos
  }

  var currentTimeNanos: UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  var sleeperCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return sleepers.count
  }

  var sleeperDeadlines: [UInt64] {
    lock.lock()
    defer { lock.unlock() }
    return sleepers.values.map(\.deadline).sorted()
  }

  func hasSleeper(deadline: UInt64) -> Bool {
    sleeperDeadlines.contains(deadline)
  }

  func now() -> UInt64 {
    currentTimeNanos
  }

  private func allocateSleep(nanos: UInt64) -> (id: Int, deadline: UInt64) {
    lock.lock()
    defer { lock.unlock() }
    nextID += 1
    let id = nextID
    let deadline = Self.saturatingAdd(nowNanos, nanos)
    return (id, deadline)
  }

  private func register(
    id: Int,
    deadline: UInt64,
    continuation: CheckedContinuation<Void, Error>
  ) {
    lock.lock()
    if cancelledBeforeRegistration.remove(id) != nil {
      lock.unlock()
      continuation.resume(throwing: CancellationError())
      return
    }
    if deadline <= nowNanos {
      lock.unlock()
      continuation.resume()
      return
    }
    sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
    lock.unlock()
  }

  func sleep(for duration: Duration) async throws {
    let nanos = Self.nanoseconds(duration)
    let allocation = allocateSleep(nanos: nanos)
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        register(id: allocation.id, deadline: allocation.deadline, continuation: continuation)
      }
    } onCancel: {
      self.cancel(id: allocation.id)
    }
  }

  private func cancel(id: Int) {
    lock.lock()
    if let sleeper = sleepers.removeValue(forKey: id) {
      lock.unlock()
      sleeper.continuation.resume(throwing: CancellationError())
    } else {
      cancelledBeforeRegistration.insert(id)
      lock.unlock()
    }
  }

  @discardableResult
  func advance(by duration: Duration) -> Int {
    let nanos = Self.nanoseconds(duration)
    lock.lock()
    nowNanos = Self.saturatingAdd(nowNanos, nanos)
    var ready: [Sleeper] = []
    for (id, sleeper) in sleepers where sleeper.deadline <= nowNanos {
      ready.append(sleeper)
      sleepers.removeValue(forKey: id)
    }
    lock.unlock()
    for sleeper in ready {
      sleeper.continuation.resume()
    }
    return ready.count
  }

  private static func saturatingAdd(_ a: UInt64, _ b: UInt64) -> UInt64 {
    let (sum, overflow) = a.addingReportingOverflow(b)
    return overflow ? UInt64.max : sum
  }

  static func nanoseconds(_ duration: Duration) -> UInt64 {
    let components = duration.components
    let seconds = max(Int64(0), components.seconds)
    let attoseconds = max(Int64(0), components.attoseconds)
    let secondsPart = UInt64(seconds).multipliedReportingOverflow(by: 1_000_000_000)
    if secondsPart.overflow { return UInt64.max }
    let fractionPart = UInt64(attoseconds / 1_000_000_000)
    let sum = secondsPart.partialValue.addingReportingOverflow(fractionPart)
    return sum.overflow ? UInt64.max : sum.partialValue
  }

  static func seconds(_ value: Double) -> UInt64 {
    UInt64(value * 1_000_000_000.0)
  }
}

struct FakeSessionTransportError: Error, Equatable, Sendable, CustomStringConvertible {
  let message: String
  var description: String { message }
}

/// Minimal controllable `BmapTransport` for QC-08 session tests. It answers the
/// read-only identity/status requests needed by the session and lets tests
/// silence or override addresses, drop the notification stream, and record all
/// outgoing packets. It is intentionally smaller than the QC-09 simulator.
actor SessionFakeTransport: BmapTransport {
  typealias ResponseOverride = @Sendable (BmapPacket) -> [BmapPacket]?

  nonisolated let notifications: AsyncStream<[UInt8]>
  private let continuation: AsyncStream<[UInt8]>.Continuation
  private let productID: UInt16
  private let variant: UInt8
  private let firmware: String
  private let responseOverride: ResponseOverride?

  private var sentRaw: [[UInt8]] = []
  private var sentPackets: [BmapPacket] = []
  private var closeCalls = 0
  private var finished = false
  private var dropCalls = 0

  init(
    productID: UInt16 = 0x4066,
    variant: UInt8 = 0,
    firmware: String = "1.2.3",
    responseOverride: ResponseOverride? = nil
  ) {
    self.productID = productID
    self.variant = variant
    self.firmware = firmware
    self.responseOverride = responseOverride
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.notifications = stream
    self.continuation = continuation
  }

  func send(_ bytes: [UInt8]) async throws {
    guard !finished else {
      throw FakeSessionTransportError(message: "transport closed")
    }
    guard let packet = try? BmapPacket(decoding: bytes) else {
      throw FakeSessionTransportError(message: "invalid BMAP packet bytes")
    }
    sentRaw.append(bytes)
    sentPackets.append(packet)

    if let responseOverride, let packets = responseOverride(packet) {
      emit(packets)
      return
    }
    emit(defaultResponse(for: packet))
  }

  private func defaultResponse(for packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [
        BmapPacket(
          block: packet.block,
          function: packet.function,
          operator: .error,
          payload: [BmapErrorCode.opNotSupported.rawValue]
        )
      ]
    }
    switch packet.address {
    case BmapRequests.productIDAddress:
      return [
        BmapPacket(
          block: 0,
          function: 3,
          operator: .status,
          payload: [UInt8(productID >> 8), UInt8(productID & 0xFF), variant]
        )
      ]
    case BmapRequests.firmwareAddress:
      return [
        BmapPacket(block: 0, function: 5, operator: .status, payload: Array(firmware.utf8))
      ]
    case BmapRequests.batteryAddress:
      return [
        BmapPacket(block: 2, function: 2, operator: .status, payload: [80, 0xFF, 0xFF, 0])
      ]
    case BmapRequests.currentModeAddress:
      return [
        BmapPacket(block: 31, function: 3, operator: .status, payload: [0])
      ]
    default:
      return [
        BmapPacket(
          block: packet.block,
          function: packet.function,
          operator: .status,
          payload: []
        )
      ]
    }
  }

  private func emit(_ packets: [BmapPacket]) {
    guard !finished else { return }
    var bytes: [UInt8] = []
    for packet in packets {
      if let encoded = try? packet.encoded() {
        bytes.append(contentsOf: encoded)
      }
    }
    if !bytes.isEmpty {
      continuation.yield(bytes)
    }
  }

  func emitRawPackets(_ packets: [BmapPacket]) throws {
    guard !finished else { return }
    let bytes = try packets.flatMap { try $0.encoded() }
    continuation.yield(bytes)
  }

  /// Simulates an unexpected peripheral disconnect: finishes the notification
  /// stream (so `BmapLink` emits `.transportClosed`) and fails later writes.
  func drop() {
    guard !finished else { return }
    dropCalls += 1
    finished = true
    continuation.finish()
  }

  func close() async {
    closeCalls += 1
    if !finished {
      finished = true
      continuation.finish()
    }
  }

  var sentCount: Int { sentPackets.count }
  var sent: [BmapPacket] { sentPackets }
  var sentRawBytes: [[UInt8]] { sentRaw }
  var closeCallCount: Int { closeCalls }
  var dropCallCount: Int { dropCalls }
  var isFinished: Bool { finished }
  var isClosed: Bool { closeCalls > 0 }
}

/// Scriptable connection factory with cancellation-aware/manual hangs and
/// concurrency accounting. Every call is recorded with the fake clock time so
/// backoff timing tests stay deterministic without sleeps.
final class FakeConnectionFactory: HeadphoneConnectionFactory, @unchecked Sendable {
  enum Behavior {
    case succeed(TransportConnection)
    case fail(Error)
    case hang(ignoreCancellation: Bool)
  }

  private enum CallPlan {
    case succeed(TransportConnection)
    case fail(Error)
    case hang(id: Int, ignoreCancellation: Bool)
  }

  private let clock: SessionFakeClock?
  private let lock = NSLock()
  private var behaviors: [Behavior] = []
  private var pendingHangs: [Int: CheckedContinuation<TransportConnection, Error>] = [:]
  private var cancelledBeforeRegistration: Set<Int> = []
  private var nextHangID = 0
  private var callCountStorage = 0
  private var inFlightStorage = 0
  private var maxInFlightStorage = 0
  private var times: [UInt64] = []
  private var timeouts: [Duration] = []
  private var cancelledHangs = 0

  init(clock: SessionFakeClock? = nil) {
    self.clock = clock
  }

  func enqueueSuccess(
    _ transport: SessionFakeTransport,
    diagnostics: LinkDiagnostics = LinkDiagnostics()
  ) {
    enqueue(.succeed(TransportConnection(transport: transport, diagnostics: diagnostics)))
  }

  func enqueueFailure(_ error: Error) {
    enqueue(.fail(error))
  }

  func enqueueHang(ignoreCancellation: Bool = false) {
    enqueue(.hang(ignoreCancellation: ignoreCancellation))
  }

  func enqueue(_ behavior: Behavior) {
    lock.lock()
    behaviors.append(behavior)
    lock.unlock()
  }

  private func beginCall(timeout: Duration) -> CallPlan {
    lock.lock()
    callCountStorage += 1
    inFlightStorage += 1
    maxInFlightStorage = max(maxInFlightStorage, inFlightStorage)
    times.append(clock?.now() ?? 0)
    timeouts.append(timeout)
    let behavior =
      behaviors.isEmpty
      ? Behavior.fail(HeadphoneConnectionError.connectionFailed("no scripted behavior"))
      : behaviors.removeFirst()
    let plan: CallPlan
    switch behavior {
    case .succeed(let connection):
      plan = .succeed(connection)
    case .fail(let error):
      plan = .fail(error)
    case .hang(let ignoreCancellation):
      nextHangID += 1
      plan = .hang(id: nextHangID, ignoreCancellation: ignoreCancellation)
    }
    lock.unlock()
    return plan
  }

  private func finishCall() {
    lock.lock()
    inFlightStorage -= 1
    lock.unlock()
  }

  func connect(timeout: Duration) async throws -> TransportConnection {
    let plan = beginCall(timeout: timeout)
    switch plan {
    case .succeed(let connection):
      finishCall()
      return connection
    case .fail(let error):
      finishCall()
      throw error
    case .hang(let id, let ignoreCancellation):
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<TransportConnection, Error>) in
          lock.lock()
          if cancelledBeforeRegistration.remove(id) != nil {
            lock.unlock()
            finishCall()
            continuation.resume(throwing: CancellationError())
            return
          }
          pendingHangs[id] = continuation
          lock.unlock()
        }
      } onCancel: {
        if !ignoreCancellation {
          self.cancelHang(id: id)
        }
      }
    }
  }

  private func cancelHang(id: Int) {
    lock.lock()
    if let continuation = pendingHangs.removeValue(forKey: id) {
      cancelledHangs += 1
      lock.unlock()
      finishCall()
      continuation.resume(throwing: CancellationError())
    } else {
      cancelledBeforeRegistration.insert(id)
      lock.unlock()
    }
  }

  /// Resolves the oldest pending hang. Returns false if there is none.
  @discardableResult
  func resolveHang(_ result: Result<TransportConnection, Error>) -> Bool {
    lock.lock()
    guard let id = pendingHangs.keys.sorted().first,
      let continuation = pendingHangs.removeValue(forKey: id)
    else {
      lock.unlock()
      return false
    }
    lock.unlock()
    finishCall()
    switch result {
    case .success(let connection):
      continuation.resume(returning: connection)
    case .failure(let error):
      continuation.resume(throwing: error)
    }
    return true
  }

  @discardableResult
  func resolveHangSuccess(
    _ transport: SessionFakeTransport,
    diagnostics: LinkDiagnostics = LinkDiagnostics()
  ) -> Bool {
    resolveHang(.success(TransportConnection(transport: transport, diagnostics: diagnostics)))
  }

  var callCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return callCountStorage
  }

  var concurrentCalls: Int {
    lock.lock()
    defer { lock.unlock() }
    return inFlightStorage
  }

  var maxConcurrentCalls: Int {
    lock.lock()
    defer { lock.unlock() }
    return maxInFlightStorage
  }

  var callTimes: [UInt64] {
    lock.lock()
    defer { lock.unlock() }
    return times
  }

  var recordedTimeouts: [Duration] {
    lock.lock()
    defer { lock.unlock() }
    return timeouts
  }

  var cancelledHangCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return cancelledHangs
  }

  var pendingHangCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return pendingHangs.count
  }
}

actor SessionStateRecorder {
  private(set) var states: [SessionState] = []
  private var finished = false

  func run(_ stream: AsyncStream<SessionState>) async {
    for await state in stream {
      states.append(state)
    }
    finished = true
  }

  var snapshot: [SessionState] { states }
  var isFinished: Bool { finished }
}

final class SessionLogRecorder: SessionLogger, @unchecked Sendable {
  private let lock = NSLock()
  private var entries: [SessionLogEntry] = []

  func log(_ entry: SessionLogEntry) {
    lock.lock()
    entries.append(entry)
    lock.unlock()
  }

  var snapshot: [SessionLogEntry] {
    lock.lock()
    defer { lock.unlock() }
    return entries
  }

  var messages: [String] { snapshot.map(\.message) }
}

struct SessionHarness {
  let clock: SessionFakeClock
  let factory: FakeConnectionFactory
  let logger: SessionLogRecorder
  let session: HeadphoneSession
  let recorder: SessionStateRecorder
  let stateTask: Task<Void, Never>

  static func make(
    configuration: SessionConfiguration = SessionConfiguration(),
    capabilityOverrides: [UInt16: DeviceCapabilityOverride] = [:],
    clock: SessionFakeClock = SessionFakeClock()
  ) -> SessionHarness {
    let factory = FakeConnectionFactory(clock: clock)
    let logger = SessionLogRecorder()
    let session = HeadphoneSession(
      connectionFactory: factory,
      clock: clock,
      configuration: configuration,
      capabilityOverrides: capabilityOverrides,
      logger: logger
    )
    let recorder = SessionStateRecorder()
    let stateTask = Task { await recorder.run(session.stateUpdates) }
    return SessionHarness(
      clock: clock,
      factory: factory,
      logger: logger,
      session: session,
      recorder: recorder,
      stateTask: stateTask
    )
  }

  func stop() async {
    await session.shutdown()
    await stateTask.value
  }
}

func waitUntil(
  _ description: String,
  maxYields: Int = 100_000,
  condition: @Sendable () async -> Bool
) async throws {
  for _ in 0..<maxYields {
    if await condition() { return }
    await Task.yield()
  }
  throw SessionWaitTimeoutError(message: description)
}

func waitForState(
  _ session: HeadphoneSession,
  _ description: String,
  matching predicate: @escaping @Sendable (SessionState) -> Bool
) async throws {
  try await waitUntil(description) {
    predicate(await session.state)
  }
}

func waitForReady(_ session: HeadphoneSession) async throws {
  try await waitForState(session, "ready state") { state in
    if case .ready = state { return true }
    return false
  }
}

func waitForFactoryCallCount(_ factory: FakeConnectionFactory, _ count: Int) async throws {
  try await waitUntil("factory callCount == \(count) (have \(factory.callCount))") {
    factory.callCount == count
  }
}

func waitForSleeper(_ clock: SessionFakeClock, deadline: UInt64) async throws {
  try await waitUntil("sleeper with deadline \(deadline) (have \(clock.sleeperDeadlines))") {
    clock.hasSleeper(deadline: deadline)
  }
}

func isReady(_ state: SessionState) -> Bool {
  if case .ready = state { return true }
  return false
}
