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

/// Charging/cable state exposed by the battery read model (QC-20).
///
/// `2.5` value `1` means the charging cable is connected (not necessarily a
/// measured charging rate); `0` means running on battery. `.unsupported` is
/// kept distinct from `.unknown` so the UI can omit the indicator silently on
/// firmware/devices that do not implement `2.5`.
public enum BatteryChargingStatus: Equatable, Sendable, CustomStringConvertible {
  case unknown
  case onBattery
  case cableConnected
  case unsupported

  public init(isCharging: Bool?) {
    switch isCharging {
    case .some(true): self = .cableConnected
    case .some(false): self = .onBattery
    case .none: self = .unknown
    }
  }

  public var isKnown: Bool {
    switch self {
    case .onBattery, .cableConnected: true
    case .unknown, .unsupported: false
    }
  }

  public var isCableConnected: Bool? {
    switch self {
    case .cableConnected: true
    case .onBattery: false
    case .unknown, .unsupported: nil
    }
  }

  public var isOnBattery: Bool? {
    switch self {
    case .onBattery: true
    case .cableConnected: false
    case .unknown, .unsupported: nil
    }
  }

  public var isUnsupported: Bool { self == .unsupported }

  public var description: String {
    switch self {
    case .unknown: "unknown"
    case .onBattery: "on battery"
    case .cableConnected: "cable connected"
    case .unsupported: "unsupported"
    }
  }
}

/// UI/read model for `2.2` battery records plus `2.5` cable state (QC-11/QC-20).
///
/// Per-component levels are grouped by component ID and preserve unknowns
/// verbatim (`percent == nil` for `0xFF`, `minutesRemaining == nil` for
/// `0xFFFF`). Components are exposed in canonical component-ID order; duplicate
/// component records are ignored after the first and unknown component IDs are
/// preserved but never used for the aggregate.
///
/// ## Aggregate rule
///
/// The header/menu-bar shows one percentage derived by `BatterySnapshot`:
/// 1. Known `combined` (`4`) record.
/// 2. Otherwise lower known right (`1`) / left (`2`) bud level (a lone known
///    bud falls back to that single value).
/// 3. Otherwise known legacy/primary (`0`) single/headphones record.
/// 4. Otherwise unknown (`nil`) — never `0 %`, and never the charging case
///    (component `3`).
///
/// `remainingMinutes` comes from the record selected as the aggregate
/// representative and is `nil` when that record reports `0xFFFF`.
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

    public var isUnknown: Bool { percent == nil }
    public var isTimeUnknown: Bool { minutesRemaining == nil }
    public var isLow: Bool {
      guard let percent else { return false }
      return percent <= 20
    }
  }

  public let components: [Component]
  public let percent: UInt8?
  public let remainingMinutes: UInt16?
  public let lastUpdated: Date?
  public let isStale: Bool
  public let failure: BatteryFailure?
  public let charging: BatteryChargingStatus

  /// Compatibility view of `charging`: `true` = cable connected, `false` = on
  /// battery, `nil` when unknown/unsupported.
  public var isCharging: Bool? { charging.isCableConnected }

  /// Derives the read model from decoded `2.2` records. `lastUpdated` is the
  /// wall-clock timestamp of the successful read/push (`nil` if never read).
  public init(
    records: [BatteryRecord],
    lastUpdated: Date? = nil,
    isStale: Bool = false,
    failure: BatteryFailure? = nil,
    isCharging: Bool? = nil,
    charging: BatteryChargingStatus? = nil
  ) {
    let snapshot = BatterySnapshot(records: records)
    self.components = snapshot.components.map {
      Component(
        component: $0.component,
        percent: $0.percent,
        minutesRemaining: $0.minutesRemaining
      )
    }
    self.percent = snapshot.aggregatePercent
    self.remainingMinutes = snapshot.aggregateMinutesRemaining
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.failure = failure
    self.charging = charging ?? BatteryChargingStatus(isCharging: isCharging)
  }

  public init(
    components: [Component],
    percent: UInt8?,
    remainingMinutes: UInt16?,
    lastUpdated: Date?,
    isStale: Bool,
    failure: BatteryFailure?,
    isCharging: Bool? = nil,
    charging: BatteryChargingStatus? = nil
  ) {
    self.components = components
    self.percent = percent
    self.remainingMinutes = remainingMinutes
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.failure = failure
    self.charging = charging ?? BatteryChargingStatus(isCharging: isCharging)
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
    charging: .unknown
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

  /// True when the snapshot contains any non-primary component record, so the
  /// UI can group generic multi-record devices by component ID.
  public var hasComponentBreakdown: Bool {
    components.contains { $0.component != 0 }
  }

  public func component(_ id: UInt8) -> Component? {
    components.first { $0.component == id }
  }

  public var primary: Component? { component(0) }
  public var right: Component? { component(1) }
  public var left: Component? { component(2) }
  public var chargingCase: Component? { component(3) }
  public var combined: Component? { component(4) }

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
      charging: charging
    )
  }

  /// Returns a copy with only the charging/cable state replaced (used when an
  /// independent `2.5` read completes without discarding the `2.2` reading).
  public func withCharging(_ newCharging: BatteryChargingStatus) -> BatteryStatus {
    BatteryStatus(
      components: components,
      percent: percent,
      remainingMinutes: remainingMinutes,
      lastUpdated: lastUpdated,
      isStale: isStale,
      failure: failure,
      charging: newCharging
    )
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
    failure: BatteryFailure? = nil,
    charging: BatteryChargingStatus? = nil
  ) -> BatteryStatus {
    BatteryStatus(
      records: records,
      lastUpdated: lastUpdated,
      isStale: isStale,
      failure: failure,
      charging: charging
    )
  }
}

/// Result of a read-only `2.5` charging/cable-state GET (QC-20).
///
/// `state` is non-nil only for a valid one-byte `0`/`1` STATUS reply. Unsupported
/// firmware (`FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported`) returns
/// `state == nil` with `isUnsupported == true` so the app can silently omit the
/// charging indicator. Malformed/timeout/fault/disconnect results likewise
/// return `state == nil` with a mapped `failure` (the session stays ready);
/// only a not-ready/stale session throws `SessionError.notReady`.
public struct ChargingReadResult: Equatable, Sendable {
  public let state: ChargingState?
  public let isUnsupported: Bool
  public let failure: BatteryFailure?
  public let connectionGeneration: UInt64

  public init(
    state: ChargingState?,
    connectionGeneration: UInt64,
    isUnsupported: Bool = false,
    failure: BatteryFailure? = nil
  ) {
    self.state = state
    self.connectionGeneration = connectionGeneration
    self.isUnsupported = isUnsupported
    self.failure = failure
  }

  public var charging: BatteryChargingStatus {
    if let state {
      return state.isCableConnected ? .cableConnected : .onBattery
    }
    if isUnsupported {
      return .unsupported
    }
    return .unknown
  }

  public var isKnown: Bool { state != nil }
}
