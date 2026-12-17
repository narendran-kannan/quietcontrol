import Foundation

/// Injectable lifecycle timings for `HeadphoneSession`.
///
/// Defaults match QC-08/QC-11/QC-12: 10 s connect timeout, 4 s read-only probe
/// timeout, 4 s battery read timeout, 4 s listening-mode read timeout, 4 s
/// mode-switch RESULT timeout (matching the ~4 s confirmation window used by
/// community clients), 1 s bounded
/// read-back GET confirmation after a switch timeout, 50 ms link drain window,
/// 45 s idle disconnect, one immediate fresh retry after a drop, then 1 s,
/// 2 s, 4 s, 8 s, 16 s, 30 s (capped) backoff.
///
/// Mode-switch timeout policy: a `31.3` START waits up to `modeSwitchTimeout`
/// for a matching RESULT (PROCESSING may arrive first). If that expires, the
/// session performs exactly one read-only `31.3` GET bounded by
/// `modeConfirmReadTimeout` before declaring the switch unconfirmed; the whole
/// operation is bounded (~5 s worst case by default) and never retries writes.
///
/// EQ (QC-15): `eqReadTimeout` bounds each read-only `1.7` GET (initial read,
/// read-back after a write, and reconciliation reads) and `eqWriteTimeout`
/// bounds each `1.7` SETGET write step. Both default to 4 s.
///
/// Audio Sources (QC-16): `audioSourcesListTimeout` bounds each fast-pass GET
/// (`4.4`, `5.1`, and the once-per-connection `4.9`; default 4 s) and
/// `audioSourcesMetadataTimeout` bounds each sequential `4.5` metadata GET
/// (default 3 s). All requests are GET-only for the read model.
///
/// Audio source switching (QC-17): `audioSourceRouteCommandTimeout` (default
/// 4 s) bounds the `4.12` START response wait, `audioSourceCommandTimeout`
/// (default 4 s) bounds `4.1`/`4.2` START acknowledgement waits,
/// `audioSourceSwitchPollInterval` (default 500 ms) is the interval between
/// read-only `5.1`/`4.5` confirmation polls, `audioSourceConfirmTimeout`
/// (default 5 s) bounds active-source confirmation after an accepted `4.12`
/// command, and `audioSourceConnectTimeout` (default 15 s) bounds the `4.1`
/// connect polling window and post-disconnect takeover wait. All polling uses
/// only read-only GETs.
///
/// Pairing (QC-18): `pairingReadTimeout` (default 4 s) bounds read-only `4.8`
/// GET state reads/read-back polls, `pairingCommandTimeout` (default 4 s)
/// bounds the `4.8` START `[0x01]`/`[0x00]` RESULT wait,
/// `pairingConfirmTimeout` (default 5 s) bounds the read-only `4.8` GET
/// read-back window used after a PROCESSING-only/timeout START, and
/// `pairingPollInterval` (default 500 ms) is the interval between read-back
/// GETs.
///
/// Battery/charging (QC-20): `chargingReadTimeout` (default 4 s) bounds the
/// read-only `2.5` charging/cable GET; no writes are involved.
///
/// Smart EQ metadata (QC-23): `nowPlayingReadTimeout` (default 4 s) bounds the
/// whole `5.6` START STATUS-stream enumeration, `nowPlayingQuietWindow`
/// (default 120 ms) is the quiet period after the last collected attribute,
/// and `nowPlayingMaxAttributes` (default 32) caps collected STATUS records
/// (stopAfter) so a misbehaving device cannot stream unbounded attributes.
public struct SessionConfiguration: Equatable, Sendable {
  public var connectTimeout: Duration
  public var probeTimeout: Duration
  public var batteryTimeout: Duration
  public var modeReadTimeout: Duration
  public var modeSwitchTimeout: Duration
  public var modeConfirmReadTimeout: Duration
  public var drainWindow: Duration
  public var idleTimeout: Duration
  public var reconnectBaseDelay: Duration
  public var reconnectMaxDelay: Duration
  /// Per-request timeout for read-only Immersive reads/resolution (QC-14).
  public var immersiveReadTimeout: Duration
  /// Timeout for a guarded Immersive SETGET write step (QC-14).
  public var immersiveWriteTimeout: Duration
  /// Per-request timeout for read-only `1.7` EQ GET/read-back steps (QC-15).
  public var eqReadTimeout: Duration
  /// Timeout for a verified `1.7` EQ SETGET write step (QC-15).
  public var eqWriteTimeout: Duration
  /// Per-request timeout for fast-pass audio-source GETs `4.4`/`5.1`/`4.9`
  /// (QC-16).
  public var audioSourcesListTimeout: Duration
  /// Per-request timeout for each sequential `4.5` host metadata GET (QC-16).
  public var audioSourcesMetadataTimeout: Duration
  /// Timeout for the `4.12` route-source START response wait (QC-17).
  public var audioSourceRouteCommandTimeout: Duration
  /// Timeout for the `4.1`/`4.2` connect/disconnect START ack wait (QC-17).
  public var audioSourceCommandTimeout: Duration
  /// Interval between read-only `5.1`/`4.5` confirmation polls (QC-17).
  public var audioSourceSwitchPollInterval: Duration
  /// Confirmation window after an accepted `4.12` route command (QC-17).
  public var audioSourceConfirmTimeout: Duration
  /// Overall connect/takeover polling window for `4.1` and post-disconnect
  /// active-source confirmation (QC-17).
  public var audioSourceConnectTimeout: Duration
  /// Per-request timeout for read-only `4.8` pairing GET state reads (QC-18).
  public var pairingReadTimeout: Duration
  /// Timeout for `4.8` START `[0x01]`/`[0x00]` RESULT wait (QC-18).
  public var pairingCommandTimeout: Duration
  /// Read-only `4.8` GET read-back window after a PROCESSING-only/timeout START
  /// (QC-18).
  public var pairingConfirmTimeout: Duration
  /// Interval between read-only `4.8` GET read-back polls (QC-18).
  public var pairingPollInterval: Duration
  /// Per-request timeout for the read-only `2.5` charging/cable-state GET
  /// (QC-20). Defaults to 4 s.
  public var chargingReadTimeout: Duration
  /// Overall timeout for the read-only `5.6` now-playing enumeration (QC-23).
  public var nowPlayingReadTimeout: Duration
  /// Quiet window after the last collected `5.6` STATUS attribute (QC-23).
  public var nowPlayingQuietWindow: Duration
  /// Maximum collected `5.6` STATUS attributes before stopping early (QC-23).
  public var nowPlayingMaxAttributes: Int

  public init(
    connectTimeout: Duration = .seconds(10),
    probeTimeout: Duration = .seconds(4),
    batteryTimeout: Duration = .seconds(4),
    modeReadTimeout: Duration = .seconds(4),
    modeSwitchTimeout: Duration = .seconds(4),
    modeConfirmReadTimeout: Duration = .seconds(1),
    drainWindow: Duration = .milliseconds(50),
    idleTimeout: Duration = .seconds(45),
    reconnectBaseDelay: Duration = .seconds(1),
    reconnectMaxDelay: Duration = .seconds(30),
    immersiveReadTimeout: Duration = .seconds(4),
    immersiveWriteTimeout: Duration = .seconds(4),
    eqReadTimeout: Duration = .seconds(4),
    eqWriteTimeout: Duration = .seconds(4),
    audioSourcesListTimeout: Duration = .seconds(4),
    audioSourcesMetadataTimeout: Duration = .seconds(3),
    audioSourceRouteCommandTimeout: Duration = .seconds(4),
    audioSourceCommandTimeout: Duration = .seconds(4),
    audioSourceSwitchPollInterval: Duration = .milliseconds(500),
    audioSourceConfirmTimeout: Duration = .seconds(5),
    audioSourceConnectTimeout: Duration = .seconds(15),
    pairingReadTimeout: Duration = .seconds(4),
    pairingCommandTimeout: Duration = .seconds(4),
    pairingConfirmTimeout: Duration = .seconds(5),
    pairingPollInterval: Duration = .milliseconds(500),
    chargingReadTimeout: Duration = .seconds(4),
    nowPlayingReadTimeout: Duration = .seconds(4),
    nowPlayingQuietWindow: Duration = .milliseconds(120),
    nowPlayingMaxAttributes: Int = 32
  ) {
    self.connectTimeout = connectTimeout
    self.probeTimeout = probeTimeout
    self.batteryTimeout = batteryTimeout
    self.modeReadTimeout = modeReadTimeout
    self.modeSwitchTimeout = modeSwitchTimeout
    self.modeConfirmReadTimeout = modeConfirmReadTimeout
    self.drainWindow = drainWindow
    self.idleTimeout = idleTimeout
    self.reconnectBaseDelay = reconnectBaseDelay
    self.reconnectMaxDelay = reconnectMaxDelay
    self.immersiveReadTimeout = immersiveReadTimeout
    self.immersiveWriteTimeout = immersiveWriteTimeout
    self.eqReadTimeout = eqReadTimeout
    self.eqWriteTimeout = eqWriteTimeout
    self.audioSourcesListTimeout = audioSourcesListTimeout
    self.audioSourcesMetadataTimeout = audioSourcesMetadataTimeout
    self.audioSourceRouteCommandTimeout = audioSourceRouteCommandTimeout
    self.audioSourceCommandTimeout = audioSourceCommandTimeout
    self.audioSourceSwitchPollInterval = audioSourceSwitchPollInterval
    self.audioSourceConfirmTimeout = audioSourceConfirmTimeout
    self.audioSourceConnectTimeout = audioSourceConnectTimeout
    self.pairingReadTimeout = pairingReadTimeout
    self.pairingCommandTimeout = pairingCommandTimeout
    self.pairingConfirmTimeout = pairingConfirmTimeout
    self.pairingPollInterval = pairingPollInterval
    self.chargingReadTimeout = chargingReadTimeout
    self.nowPlayingReadTimeout = nowPlayingReadTimeout
    self.nowPlayingQuietWindow = nowPlayingQuietWindow
    self.nowPlayingMaxAttributes = nowPlayingMaxAttributes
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
