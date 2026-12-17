import BmapCore
import BmapLink
import Foundation

/// Transport-agnostic failure associated with a battery reading (QC-11).
///
/// The UI keeps the last known reading and marks it stale with one of these
/// reasons; it never coerces unknown/error state to 0 %.
public enum BatteryFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case timeout
  case cancelled
  case disconnected
  case malformedResponse
  case protocolError(String)
  case failed(String)

  public var description: String {
    switch self {
    case .notReady:
      "Headphone session is not ready"
    case .timeout:
      "Battery request timed out"
    case .cancelled:
      "Battery request was cancelled"
    case .disconnected:
      "Connection closed before battery was read"
    case .malformedResponse:
      "Invalid battery response"
    case .protocolError(let detail):
      "Battery protocol error: \(detail)"
    case .failed(let detail):
      "Battery request failed: \(detail)"
    }
  }

  /// Classifies an error thrown by `HeadphoneSession.readBattery()` / `BmapLink`
  /// without leaking `BmapLinkError` into the app/UI layer.
  public static func map(_ error: Error) -> BatteryFailure {
    if let failure = error as? BatteryFailure {
      return failure
    }
    if let sessionError = error as? SessionError {
      switch sessionError {
      case .notReady:
        return .notReady
      case .timeout:
        return .timeout
      case .cancelled:
        return .cancelled
      case .transportClosed:
        return .disconnected
      case .protocolError(let detail):
        return .protocolError(detail.description)
      default:
        return .failed(sessionError.description)
      }
    }
    if let linkError = error as? BmapLinkError {
      switch linkError {
      case .timeout:
        return .timeout
      case .cancelled:
        return .cancelled
      case .notConnected, .transportClosed:
        return .disconnected
      case .protocolError(let detail):
        return .protocolError(detail.description)
      case .transportFailure(let detail):
        return .failed(detail)
      case .malformedResponse, .unexpectedResponse, .unconfirmed, .invalidRequest:
        return .malformedResponse
      }
    }
    if error is BmapDecodeError {
      return .malformedResponse
    }
    if error is CancellationError {
      return .cancelled
    }
    return .failed(String(describing: error))
  }
}

/// UI/read model for `2.2` battery records (QC-11).
///
/// Per-component levels are preserved verbatim (`percent == nil` for `0xFF`,
/// `minutesRemaining == nil` for `0xFFFF`). Per-bud UI and charging state are
/// intentionally left to QC-20; the optional `isCharging` field stays `nil`
/// until then.
///
/// ## Aggregate rule
///
/// The header shows one percentage. To keep headphones and earbuds honest:
/// 1. Prefer a known `primary` (`0`) record, then a known `combined` (`4`)
///    record. Headphones normally report only `primary`; earbuds report a
///    `combined` record that already represents the pair.
/// 2. Otherwise average the known body records (all components except `case`,
///    component `3`) and round to the nearest integer.
/// 3. If only the charging case reports a level, use its known percentage.
/// 4. Otherwise the aggregate is `nil` (unknown) — never `0`.
///
/// `remainingMinutes` comes from the record chosen as representative (the
/// primary/combined record, or the first average contributor); it is `nil`
/// when that record reports `0xFFFF`.
public struct BatteryStatus: Equatable, Sendable {
  public struct Component: Equatable, Sendable {
    public let component: UInt8
    public let percent: UInt8?
    public let minutesRemaining: UInt16?

    public init(component: UInt8, percent: UInt8?, minutesRemaining: UInt16?) {
      self.component = component
      self.percent = percent
      self.minutesRemaining = minutesRemaining
    }

    public var name: String {
      switch component {
      case 0: "primary"
      case 1: "right"
      case 2: "left"
      case 3: "case"
      case 4: "combined"
      default: "component \(component)"
      }
    }
  }

  public let components: [Component]
  public let percent: UInt8?
  public let remainingMinutes: UInt16?
  public let lastUpdated: Date?
  public let isStale: Bool
  public let failure: BatteryFailure?
  public let isCharging: Bool?

  /// Derives the read model from decoded `2.2` records. `lastUpdated` is the
  /// wall-clock timestamp of the successful read/push (`nil` if never read).
  public init(
    records: [BatteryRecord],
    lastUpdated: Date? = nil,
    isStale: Bool = false,
    failure: BatteryFailure? = nil,
    isCharging: Bool? = nil
  ) {
    self.components = records.map {
      Component(
        component: $0.component,
        percent: $0.percentValue,
        minutesRemaining: $0.minutesRemaining
      )
    }
    let aggregate = Self.aggregate(records)
    self.percent = aggregate.percent
    self.remainingMinutes = aggregate.minutes
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.failure = failure
    self.isCharging = isCharging
  }

  public init(
    components: [Component],
    percent: UInt8?,
    remainingMinutes: UInt16?,
    lastUpdated: Date?,
    isStale: Bool,
    failure: BatteryFailure?,
    isCharging: Bool? = nil
  ) {
    self.components = components
    self.percent = percent
    self.remainingMinutes = remainingMinutes
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.failure = failure
    self.isCharging = isCharging
  }

  /// No reading yet (or associated with a different device). Marked stale so
  /// it is never presented as a current value.
  public static let empty = BatteryStatus(
    components: [],
    percent: nil,
    remainingMinutes: nil,
    lastUpdated: nil,
    isStale: true,
    failure: nil,
    isCharging: nil
  )

  /// `true` only when no component reports a known percentage.
  public var isUnknown: Bool { percent == nil }

  /// Low-battery threshold: `20` and below are low; `21` is not; unknown is
  /// never low. A real `0 %` reading is low (not unknown).
  public var isLow: Bool {
    guard let percent else { return false }
    return percent <= 20
  }

  public var isEmpty: Bool {
    components.isEmpty && lastUpdated == nil
  }

  /// Preserves every known field and timestamp while marking the reading as
  /// not current (disconnect, reconnect, failed refresh, …).
  public func markedStale(failure newFailure: BatteryFailure? = nil) -> BatteryStatus {
    BatteryStatus(
      components: components,
      percent: percent,
      remainingMinutes: remainingMinutes,
      lastUpdated: lastUpdated,
      isStale: true,
      failure: newFailure ?? failure,
      isCharging: isCharging
    )
  }

  private static func aggregate(
    _ records: [BatteryRecord]
  ) -> (percent: UInt8?, minutes: UInt16?) {
    // 1. Prefer primary (0), then combined (4).
    for preferredComponent: UInt8 in [0, 4] {
      if let record = records.first(where: { $0.component == preferredComponent }),
        let percent = record.percentValue
      {
        return (percent, record.minutesRemaining)
      }
    }

    // 2. Average known body components (exclude charging case, component 3).
    let body = records.filter { $0.component != 3 && $0.percentValue != nil }
    if !body.isEmpty {
      let sum = body.reduce(0) { $0 + Int($1.percentValue ?? 0) }
      let average = Int((Double(sum) / Double(body.count)).rounded())
      return (UInt8(clamping: average), body.first?.minutesRemaining)
    }

    // 3. Only the charging case reports a level.
    if let caseRecord = records.first(where: { $0.component == 3 }),
      let percent = caseRecord.percentValue
    {
      return (percent, caseRecord.minutesRemaining)
    }

    // 4. Nothing known: never invent 0 %.
    return (nil, nil)
  }
}

/// Validated unsolicited `2.2` STATUS push surfaced by `HeadphoneSession`.
///
/// `connectionGeneration` identifies the link/connection that produced the
/// push so `AppModel` can discard pushes from an older link after reconnect.
public struct BatteryPush: Equatable, Sendable {
  public let records: [BatteryRecord]
  public let connectionGeneration: UInt64

  public init(records: [BatteryRecord], connectionGeneration: UInt64) {
    self.records = records
    self.connectionGeneration = connectionGeneration
  }
}

/// Result of an explicit `2.2` GET battery read, tagged with the connection
/// generation it was read on so stale responses can be ignored.
public struct BatteryReadResult: Equatable, Sendable {
  public let records: [BatteryRecord]
  public let connectionGeneration: UInt64

  public init(records: [BatteryRecord], connectionGeneration: UInt64) {
    self.records = records
    self.connectionGeneration = connectionGeneration
  }

  /// Convenience derivation with a supplied timestamp and freshness metadata.
  public func status(
    lastUpdated: Date? = nil,
    isStale: Bool = false,
    failure: BatteryFailure? = nil
  ) -> BatteryStatus {
    BatteryStatus(
      records: records,
      lastUpdated: lastUpdated,
      isStale: isStale,
      failure: failure
    )
  }
}
