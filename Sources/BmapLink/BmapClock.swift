import Foundation

/// Injectable monotonic clock/sleeper used by `BmapLink` for timeouts, quiet
/// windows and trace elapsed time.
///
/// Production uses `BmapSystemClock` (`DispatchTime` + `Task.sleep(for:)`).
/// Tests inject a deterministic fake that advances time explicitly so no real
/// wall-clock sleeps are needed.
public protocol BmapClock: Sendable {
  /// Monotonic nanoseconds since an arbitrary fixed epoch. Must not go
  /// backwards during a link's lifetime.
  func now() -> UInt64

  /// Suspends for `duration`, throwing `CancellationError` promptly when the
  /// calling task is cancelled.
  func sleep(for duration: Duration) async throws
}

/// Default production clock backed by `DispatchTime` and `Task.sleep(for:)`.
public struct BmapSystemClock: BmapClock {
  public init() {}

  public func now() -> UInt64 {
    DispatchTime.now().uptimeNanoseconds
  }

  public func sleep(for duration: Duration) async throws {
    try await Task.sleep(for: duration)
  }
}
