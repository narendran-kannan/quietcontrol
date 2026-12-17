import Foundation

/// Injectable lifecycle timings for `HeadphoneSession`.
///
/// Defaults match QC-08/QC-11: 10 s connect timeout, 4 s read-only probe
/// timeout, 4 s battery read timeout, 50 ms link drain window, 45 s idle
/// disconnect, one immediate fresh retry after a drop, then 1 s, 2 s, 4 s,
/// 8 s, 16 s, 30 s (capped) backoff.
public struct SessionConfiguration: Equatable, Sendable {
  public var connectTimeout: Duration
  public var probeTimeout: Duration
  public var batteryTimeout: Duration
  public var drainWindow: Duration
  public var idleTimeout: Duration
  public var reconnectBaseDelay: Duration
  public var reconnectMaxDelay: Duration

  public init(
    connectTimeout: Duration = .seconds(10),
    probeTimeout: Duration = .seconds(4),
    batteryTimeout: Duration = .seconds(4),
    drainWindow: Duration = .milliseconds(50),
    idleTimeout: Duration = .seconds(45),
    reconnectBaseDelay: Duration = .seconds(1),
    reconnectMaxDelay: Duration = .seconds(30)
  ) {
    self.connectTimeout = connectTimeout
    self.probeTimeout = probeTimeout
    self.batteryTimeout = batteryTimeout
    self.drainWindow = drainWindow
    self.idleTimeout = idleTimeout
    self.reconnectBaseDelay = reconnectBaseDelay
    self.reconnectMaxDelay = reconnectMaxDelay
  }

  /// Backoff delay before reconnect attempt `attempt`.
  ///
  /// Attempt 1 is the immediate fresh retry (zero delay). Attempt 2 waits the
  /// base delay (1 s by default), attempt 3 doubles it (2 s), and so on, capped
  /// at `reconnectMaxDelay` (30 s by default).
  public func reconnectDelay(forAttempt attempt: Int) -> Duration {
    guard attempt >= 2 else { return .zero }
    let exponent = min(attempt - 2, 30)
    let multiplier = Int64(1) << Int64(exponent)

    func milliseconds(_ duration: Duration) -> Int64 {
      let components = duration.components
      let secondsPart = components.seconds.multipliedReportingOverflow(by: 1_000)
      if secondsPart.overflow { return Int64.max }
      let fractionMs = components.attoseconds / 1_000_000_000_000_000
      let sum = secondsPart.partialValue.addingReportingOverflow(fractionMs)
      return sum.overflow ? Int64.max : max(0, sum.partialValue)
    }

    let baseMs = milliseconds(reconnectBaseDelay)
    let maxMs = milliseconds(reconnectMaxDelay)
    let scaled: Int64
    if baseMs == Int64.max || multiplier > Int64.max / max(1, baseMs) {
      scaled = Int64.max
    } else {
      scaled = baseMs * multiplier
    }
    return .milliseconds(min(scaled, maxMs))
  }
}
