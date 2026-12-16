import BmapLink
import Foundation

/// Deterministic virtual clock and sleeper for `VirtualHeadphone`, `BmapLink`,
/// and `HeadphoneSession` tests.
///
/// Sleeping tasks suspend until `advance(by:)` moves time past their deadline
/// or the task is cancelled. No wall-clock sleeps are used, so tests run in
/// milliseconds and timing is fully controlled by the test.
public final class VirtualClock: BmapClock, @unchecked Sendable {
  private struct Sleeper {
    let id: Int
    let deadline: UInt64
    let continuation: CheckedContinuation<Void, Error>
  }

  private let lock = NSLock()
  private var nowNanos: UInt64 = 0
  private var nextID: Int = 0
  private var sleepers: [Int: Sleeper] = [:]
  private var cancelledBeforeRegistration: Set<Int> = []

  public init(startingAt startNanos: UInt64 = 0) {
    self.nowNanos = startNanos
  }

  public var currentTimeNanos: UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  public var sleeperCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return sleepers.count
  }

  public var sleeperDeadlines: [UInt64] {
    lock.lock()
    defer { lock.unlock() }
    return sleepers.values.map(\.deadline).sorted()
  }

  public func hasSleeper(deadline: UInt64) -> Bool {
    sleeperDeadlines.contains(deadline)
  }

  public func now() -> UInt64 {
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
    sleepers[id] = Sleeper(id: id, deadline: deadline, continuation: continuation)
    lock.unlock()
  }

  public func sleep(for duration: Duration) async throws {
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
  ///
  /// Sleepers are resumed in `(deadline, registration id)` order so tests with
  /// multiple timers firing in one advance are deterministic.
  @discardableResult
  public func advance(by duration: Duration) -> Int {
    let nanos = Self.nanoseconds(duration)
    lock.lock()
    nowNanos = Self.saturatingAdd(nowNanos, nanos)
    var ready: [Sleeper] = []
    for (id, sleeper) in sleepers where sleeper.deadline <= nowNanos {
      ready.append(sleeper)
      sleepers.removeValue(forKey: id)
    }
    ready.sort { lhs, rhs in
      if lhs.deadline != rhs.deadline { return lhs.deadline < rhs.deadline }
      return lhs.id < rhs.id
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

  public static func nanoseconds(_ duration: Duration) -> UInt64 {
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
