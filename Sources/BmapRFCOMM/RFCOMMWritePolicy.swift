import Foundation

/// Injectable sleeper for RFCOMM retry delays (tests use a fake clock/sleeper).
public protocol RFCOOMSleeper: Sendable {
  func sleep(for duration: Duration) async throws
}

public struct SystemRFCOOMSleeper: RFCOOMSleeper {
  public init() {}

  public func sleep(for duration: Duration) async throws {
    try await Task.sleep(for: duration)
  }
}

/// Bounded retry schedule for RFCOMM writes.
///
/// Only `kIOReturnUnderrun` is retried: per IOBluetooth's `writeSync` contract,
/// an error means none of the bytes were sent, so retrying the same bytes is
/// safe. Any other write error is surfaced immediately with no retry. The
/// schedule has `retryDelays.count` retries after the initial attempt, so the
/// default is at most 4 write attempts with 50 ms / 100 ms / 200 ms delays.
public struct RFCOMMWritePolicy: Equatable, Sendable {
  public let retryDelays: [Duration]

  public init(
    retryDelays: [Duration] = [
      .milliseconds(50),
      .milliseconds(100),
      .milliseconds(200),
    ]
  ) {
    self.retryDelays = retryDelays
  }

  public static let `default` = RFCOMMWritePolicy()

  /// Total attempts allowed including the initial write.
  public var maxAttempts: Int { retryDelays.count + 1 }

  /// Delay before the retry following `failureCount` failed attempts, or nil
  /// once the bound is exceeded. `failureCount == 1` is the first failure.
  public func delayAfterFailure(_ failureCount: Int) -> Duration? {
    guard failureCount >= 1, failureCount <= retryDelays.count else { return nil }
    return retryDelays[failureCount - 1]
  }

  public func shouldRetry(failureCount: Int, error: RFCOMMError) -> Bool {
    error == .underrun && delayAfterFailure(failureCount) != nil
  }
}

/// Executes a channel write with the bounded underrun retry policy.
public struct RFCOMMWriteRetrier: Sendable {
  public let policy: RFCOMMWritePolicy
  public let sleeper: any RFCOOMSleeper

  public init(
    policy: RFCOMMWritePolicy = .default,
    sleeper: any RFCOOMSleeper = SystemRFCOOMSleeper()
  ) {
    self.policy = policy
    self.sleeper = sleeper
  }

  /// Writes `bytes` to `channel`. Retries only underrun with the policy's
  /// delays; non-underrun errors throw immediately. Cancellation surfaces as
  /// `RFCOMMError.cancelled`.
  public func write(_ bytes: [UInt8], to channel: any RFCOMMChannel) async throws {
    guard !bytes.isEmpty else { return }
    var failures = 0
    while true {
      if Task.isCancelled {
        throw RFCOMMError.cancelled
      }
      do {
        try channel.write(bytes)
        return
      } catch let error as RFCOMMError where error == .underrun {
        failures += 1
        guard
          let delay = policy.delayAfterFailure(failures),
          policy.shouldRetry(failureCount: failures, error: error)
        else {
          throw RFCOMMError.underrunExhausted(attempts: failures)
        }
        do {
          try await sleeper.sleep(for: delay)
        } catch {
          throw RFCOMMError.cancelled
        }
      } catch let error as RFCOMMError {
        throw error
      } catch {
        throw RFCOMMError.writeFailed(String(describing: error))
      }
    }
  }
}
