import CoreAudio
import Foundation
import Testing

@testable import MacAudio

private final class FakeMicrophoneActivityProvider: MicrophoneActivityProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var active = false
  private var failure: MacAudioFailure?
  private var listeners: [UUID: @Sendable () -> Void] = [:]
  private(set) var addListenerCount = 0

  init(initialActive: Bool = false) {
    self.active = initialActive
  }

  var listenerCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return listeners.count
  }

  func setActive(_ newValue: Bool, notify: Bool = true) {
    lock.lock()
    active = newValue
    let handlers = Array(listeners.values)
    lock.unlock()
    guard notify else { return }
    for handler in handlers { handler() }
  }

  func setFailure(_ failure: MacAudioFailure?) {
    lock.lock()
    self.failure = failure
    lock.unlock()
  }

  func emitChange() {
    lock.lock()
    let handlers = Array(listeners.values)
    lock.unlock()
    for handler in handlers { handler() }
  }

  func isAnyInputDeviceRunning() throws -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if let failure { throw failure }
    return active
  }

  func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    let token = UUID()
    lock.lock()
    addListenerCount += 1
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

private final class ManualMacAudioClock: MacAudioClock, @unchecked Sendable {
  private struct Waiter {
    let id: Int
    let deadline: UInt64
    let continuation: CheckedContinuation<Void, Error>
  }

  private let lock = NSLock()
  private var nowNanos: UInt64 = 0
  private var nextID = 0
  private var waiters: [Int: Waiter] = [:]
  private var cancelledBeforeRegistration: Set<Int> = []

  var sleeperCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return waiters.count
  }

  func now() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  private func allocate(nanos: UInt64) -> (id: Int, deadline: UInt64) {
    lock.lock()
    nextID += 1
    let id = nextID
    let deadline = nowNanos &+ nanos
    lock.unlock()
    return (id, deadline)
  }

  func sleep(for duration: Duration) async throws {
    let nanos = Self.nanos(duration)
    let (id, deadline) = allocate(nanos: nanos)
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        let shouldResumeNow: Bool
        let shouldCancel: Bool
        lock.lock()
        if cancelledBeforeRegistration.remove(id) != nil {
          shouldCancel = true
          shouldResumeNow = false
        } else if deadline <= nowNanos {
          shouldCancel = false
          shouldResumeNow = true
        } else {
          waiters[id] = Waiter(id: id, deadline: deadline, continuation: continuation)
          shouldCancel = false
          shouldResumeNow = false
        }
        lock.unlock()
        if shouldCancel {
          continuation.resume(throwing: CancellationError())
        } else if shouldResumeNow {
          continuation.resume()
        }
      }
    } onCancel: {
      cancel(id: id)
    }
  }

  private func cancel(id: Int) {
    lock.lock()
    if let waiter = waiters.removeValue(forKey: id) {
      lock.unlock()
      waiter.continuation.resume(throwing: CancellationError())
    } else {
      cancelledBeforeRegistration.insert(id)
      lock.unlock()
    }
  }

  func advance(by duration: Duration) {
    let nanos = Self.nanos(duration)
    lock.lock()
    nowNanos &+= nanos
    let ready = waiters.values.filter { $0.deadline <= nowNanos }.sorted {
      if $0.deadline != $1.deadline { return $0.deadline < $1.deadline }
      return $0.id < $1.id
    }
    for waiter in ready {
      waiters.removeValue(forKey: waiter.id)
    }
    lock.unlock()
    for waiter in ready {
      waiter.continuation.resume()
    }
  }

  private static func nanos(_ duration: Duration) -> UInt64 {
    let components = duration.components
    let seconds = UInt64(max(components.seconds, 0)) &* 1_000_000_000
    let attos = UInt64(max(components.attoseconds, 0) / 1_000_000_000)
    return seconds &+ attos
  }
}

private final class MicCallbackRecorder: @unchecked Sendable {
  private let lock = NSLock()
  private var values: [Bool] = []

  func append(_ value: Bool) {
    lock.lock()
    values.append(value)
    lock.unlock()
  }

  var recorded: [Bool] {
    lock.lock()
    defer { lock.unlock() }
    return values
  }
}

private func waitUntil(
  _ description: String,
  // Generous wall-clock budget for loaded CI runners; passing waits return fast.
  timeout: Duration = .seconds(30),
  condition: () -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if condition() { return }
    try await Task.sleep(for: .milliseconds(5))
  }
  Issue.record("Timed out waiting for \(description)")
}

private func waitForSleepers(_ clock: ManualMacAudioClock, count: Int = 1) async throws {
  try await waitUntil("clock sleepers \(count)") { clock.sleeperCount >= count }
}

@Test func microphoneMonitorStartDelayIgnoresQuickProbes() async throws {
  let provider = FakeMicrophoneActivityProvider()
  let clock = ManualMacAudioClock()
  let recorder = MicCallbackRecorder()
  let monitor = MicrophoneActivityMonitor(
    provider: provider,
    clock: clock,
    configuration: MicrophoneActivityConfiguration(
      startDelay: .milliseconds(1_500), endDelay: .seconds(3))
  ) { recorder.append($0) }

  monitor.start()
  #expect(provider.listenerCount == 1)
  #expect(monitor.isMicrophoneActive == false)

  // Quick 1 s mic probe must not confirm in-use.
  provider.setActive(true)
  try await waitForSleepers(clock)
  clock.advance(by: .milliseconds(1_000))
  provider.setActive(false)
  try await waitUntil("start timer cancelled") { clock.sleeperCount == 0 }
  clock.advance(by: .seconds(5))
  #expect(monitor.isMicrophoneActive == false)
  #expect(recorder.recorded.isEmpty)

  // Sustained mic use confirms only after 1.5 s.
  provider.setActive(true)
  try await waitForSleepers(clock)
  clock.advance(by: .milliseconds(1_400))
  try await Task.sleep(for: .milliseconds(5))
  #expect(monitor.isMicrophoneActive == false)
  clock.advance(by: .milliseconds(100))
  try await waitUntil("mic confirmed active") { monitor.isMicrophoneActive }
  #expect(recorder.recorded == [true])

  // Repeated raw events while active do not duplicate callbacks.
  provider.emitChange()
  #expect(recorder.recorded == [true])
  monitor.stop()
  #expect(provider.listenerCount == 0)
  #expect(monitor.isRunning == false)
}

@Test func microphoneMonitorEndDelayIgnoresBriefGapsAndConfirmsAfterThreeSeconds() async throws {
  let provider = FakeMicrophoneActivityProvider(initialActive: true)
  let clock = ManualMacAudioClock()
  let recorder = MicCallbackRecorder()
  let monitor = MicrophoneActivityMonitor(
    provider: provider,
    clock: clock,
    configuration: MicrophoneActivityConfiguration(
      startDelay: .milliseconds(1_500), endDelay: .seconds(3))
  ) { recorder.append($0) }

  monitor.start()
  try await waitForSleepers(clock)
  clock.advance(by: .milliseconds(1_500))
  try await waitUntil("initial active") { monitor.isMicrophoneActive }

  // Brief 2 s gap returns before the 3 s end delay -> stays active.
  provider.setActive(false)
  try await waitForSleepers(clock)
  clock.advance(by: .seconds(2))
  provider.setActive(true)
  try await waitUntil("end timer cancelled") { clock.sleeperCount == 0 }
  clock.advance(by: .seconds(4))
  #expect(monitor.isMicrophoneActive == true)
  #expect(recorder.recorded == [true])

  // A real end confirms only after 3 s.
  provider.setActive(false)
  try await waitForSleepers(clock)
  clock.advance(by: .milliseconds(2_900))
  try await Task.sleep(for: .milliseconds(5))
  #expect(monitor.isMicrophoneActive == true)
  clock.advance(by: .milliseconds(100))
  try await waitUntil("inactive after end delay") { !monitor.isMicrophoneActive }
  #expect(recorder.recorded == [true, false])

  // Stopping cleans up listener and pending timers.
  provider.setActive(true)
  try await waitForSleepers(clock)
  monitor.stop()
  #expect(provider.listenerCount == 0)
  #expect(clock.sleeperCount == 0)
}

@Test func microphoneMonitorHandlesProviderFailureGracefully() async throws {
  let provider = FakeMicrophoneActivityProvider()
  provider.setFailure(.enumerationFailed(code: -50))
  let clock = ManualMacAudioClock()
  let monitor = MicrophoneActivityMonitor(
    provider: provider,
    clock: clock,
    configuration: .default
  ) { _ in }

  monitor.start()
  #expect(monitor.isRunning)
  #expect(monitor.isMicrophoneActive == false)
  #expect(monitor.lastFailure == .enumerationFailed(code: -50))
  #expect(clock.sleeperCount == 0)
  monitor.stop()
  #expect(provider.listenerCount == 0)
}

@Test func coreAudioMicrophoneProviderDoesNotCrashAndCleansUpListener() throws {
  let provider = CoreAudioMicrophoneActivityProvider()
  // Read-only query; environment-dependent failure is typed, never a crash.
  do {
    _ = try provider.isAnyInputDeviceRunning()
  } catch let failure as MacAudioFailure {
    #expect(failure != .cancelled)
  }
  let token = provider.addChangeListener {}
  provider.removeChangeListener(token)
}
