import BmapCore
import BmapLink
import Foundation
import Testing

struct WaitTimeoutError: Error, CustomStringConvertible {
  let message: String
  var description: String { "timed out waiting for \(message)" }
}

/// Deterministic test clock. Sleeping suspends until `advance(by:)` moves time
/// past the deadline or the sleeping task is cancelled; no wall-clock sleeps.
final class FakeClock: BmapClock, @unchecked Sendable {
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

  /// Moves time forward and resumes every sleeper whose deadline is reached.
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
}

/// Controllable in-memory `BmapTransport` for deterministic broker tests.
actor FakeTransport: BmapTransport {
  nonisolated let notifications: AsyncStream<[UInt8]>
  private let continuation: AsyncStream<[UInt8]>.Continuation

  private var sentPackets: [[UInt8]] = []
  private var nextSendErrors: [Error] = []
  private var autoResponses: [[UInt8]] = []
  private var closeCount = 0

  init() {
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.notifications = stream
    self.continuation = continuation
  }

  func send(_ bytes: [UInt8]) async throws {
    sentPackets.append(bytes)
    if !nextSendErrors.isEmpty {
      let error = nextSendErrors.removeFirst()
      throw error
    }
    if !autoResponses.isEmpty {
      let response = autoResponses.removeFirst()
      continuation.yield(response)
    }
  }

  func emit(_ bytes: [UInt8]) {
    continuation.yield(bytes)
  }

  func emit(_ packet: BmapPacket) throws {
    continuation.yield(try packet.encoded())
  }

  func emitPackets(_ packets: [BmapPacket]) throws {
    let bytes = try packets.flatMap { try $0.encoded() }
    continuation.yield(bytes)
  }

  func finish() {
    continuation.finish()
  }

  func close() async {
    closeCount += 1
    continuation.finish()
  }

  func enqueueSendError(_ error: Error) {
    nextSendErrors.append(error)
  }

  func enqueueAutoResponse(_ bytes: [UInt8]) {
    autoResponses.append(bytes)
  }

  var sentCount: Int { sentPackets.count }
  var sent: [[UInt8]] { sentPackets }
  var closeCalls: Int { closeCount }
}

actor EventRecorder {
  private(set) var events: [BmapEvent] = []
  private var finished = false

  func run(_ stream: AsyncStream<BmapEvent>) async {
    for await event in stream {
      events.append(event)
    }
    finished = true
  }

  var count: Int { events.count }
  var isFinished: Bool { finished }
  func snapshot() -> [BmapEvent] { events }
}

final class TraceRecorder: @unchecked Sendable {
  struct Entry {
    let raw: BmapTraceEvent
    let redacted: BmapTraceEvent
  }

  private let lock = NSLock()
  private var entries: [Entry] = []

  func append(_ event: BmapTraceEvent, redacted: BmapTraceEvent) {
    lock.lock()
    entries.append(Entry(raw: event, redacted: redacted))
    lock.unlock()
  }

  var snapshot: [Entry] {
    lock.lock()
    defer { lock.unlock() }
    return entries
  }

  var count: Int { snapshot.count }
}

struct TestHarness {
  let link: BmapLink
  let transport: FakeTransport
  let clock: FakeClock
  let recorder: EventRecorder
  let eventsTask: Task<Void, Never>

  static func make(
    drainWindow: Duration = .milliseconds(50),
    maximumPayloadLength: Int = BmapPacket.maximumPayloadLength,
    trace: (@Sendable (BmapTraceEvent) -> Void)? = nil,
    clock: FakeClock = FakeClock()
  ) async -> TestHarness {
    let transport = FakeTransport()
    let link = BmapLink(
      transport: transport,
      clock: clock,
      drainWindow: drainWindow,
      maximumPayloadLength: maximumPayloadLength,
      trace: trace
    )
    let recorder = EventRecorder()
    let eventsTask = Task {
      await recorder.run(link.events)
    }
    return TestHarness(
      link: link,
      transport: transport,
      clock: clock,
      recorder: recorder,
      eventsTask: eventsTask
    )
  }
}

func waitUntil(
  _ description: String,
  maxYields: Int = 50_000,
  condition: @Sendable () async -> Bool
) async throws {
  for _ in 0..<maxYields {
    if await condition() { return }
    await Task.yield()
  }
  throw WaitTimeoutError(message: description)
}

func eventuallyEvents(_ recorder: EventRecorder, count: Int) async throws {
  try await waitUntil("\(count) event(s) (have \(await recorder.count))") {
    await recorder.count >= count
  }
}

func expectLinkError(
  _ body: () async throws -> Void,
  matches expected: (BmapLinkError) -> Bool,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  do {
    try await body()
    Issue.record("Expected BmapLinkError", sourceLocation: sourceLocation)
  } catch let error as BmapLinkError {
    #expect(expected(error), "unexpected error: \(error)", sourceLocation: sourceLocation)
  } catch {
    Issue.record("Unexpected error type: \(error)", sourceLocation: sourceLocation)
  }
}
