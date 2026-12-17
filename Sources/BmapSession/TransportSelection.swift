import Foundation

/// Transport kind exposed in diagnostics/UI without importing Bluetooth
/// frameworks. `bluetoothLE` is the default; `classicRFCOMM` is opt-in.
public enum TransportKind: String, Equatable, Sendable, CustomStringConvertible {
  case bluetoothLE = "ble"
  case classicRFCOMM = "rfcomm"
  case unknown

  public init(transport: String?) {
    switch transport?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "ble", "bluetoothle", "bluetooth le":
      self = .bluetoothLE
    case "rfcomm", "classic", "classicrfcomm", "classic rfcomm":
      self = .classicRFCOMM
    default:
      self = .unknown
    }
  }

  public var description: String { rawValue }
}

/// Typed Classic RFCOMM failure details surfaced by the session/app.
public enum ClassicFallbackFailure: Equatable, Sendable, CustomStringConvertible {
  case channelBusy
  case connectionRefused(String)
  case notPaired
  case channelUnavailable(String)
  case timeout(String)
  case unavailable(String)

  public var description: String {
    switch self {
    case .channelBusy:
      "Classic channel busy"
    case .connectionRefused(let detail):
      "Classic connection refused: \(detail)"
    case .notPaired:
      "Headphones are not paired for Classic Bluetooth"
    case .channelUnavailable(let detail):
      "Classic channel unavailable: \(detail)"
    case .timeout(let operation):
      "Classic connection timed out during \(operation)"
    case .unavailable(let detail):
      "Classic Bluetooth unavailable: \(detail)"
    }
  }
}

public extension HeadphoneConnectionError {
  /// Typed Classic failure detail, or nil for BLE/general errors.
  var classicFailure: ClassicFallbackFailure? {
    switch self {
    case .classicChannelBusy:
      return .channelBusy
    case .classicConnectionRefused(let detail):
      return .connectionRefused(detail)
    case .classicNotPaired:
      return .notPaired
    case .classicChannelUnavailable(let detail):
      return .channelUnavailable(detail)
    case .classicTimeout(let operation):
      return .timeout(operation)
    case .classicUnavailable(let detail):
      return .unavailable(detail)
    default:
      return nil
    }
  }
}

public enum TransportAttempt: Equatable, Sendable, CustomStringConvertible {
  case bluetoothLE
  case classicRFCOMM

  public var description: String {
    switch self {
    case .bluetoothLE: "ble"
    case .classicRFCOMM: "rfcomm"
    }
  }
}

/// Pure transport-selection policy (QC-24).
///
/// Truth table:
/// - fallback disabled (default): always `[.bluetoothLE]`, even if an explicit
///   Classic request arrives; **never** selects RFCOMM when disabled.
/// - fallback enabled, explicit Classic: `[.classicRFCOMM]` only.
/// - fallback enabled, normal: `[.bluetoothLE, .classicRFCOMM]`, BLE first,
///   and RFCOMM only after a non-cancellation BLE failure.
public struct TransportSelectionPolicy: Equatable, Sendable {
  public let allowClassicFallback: Bool
  public let explicitClassicOnly: Bool

  public init(allowClassicFallback: Bool, explicitClassicOnly: Bool = false) {
    self.allowClassicFallback = allowClassicFallback
    self.explicitClassicOnly = explicitClassicOnly
  }

  public var attempts: [TransportAttempt] {
    guard allowClassicFallback else { return [.bluetoothLE] }
    if explicitClassicOnly { return [.classicRFCOMM] }
    return [.bluetoothLE, .classicRFCOMM]
  }

  public var usesClassicRFCOMM: Bool {
    attempts.contains(.classicRFCOMM)
  }

  /// Whether the primary BLE failure should be followed by one Classic attempt.
  /// Cancellation and Classic failures never trigger a retry/loop. Every
  /// scheduled Classic attempt is bounded to one per connect call.
  public func shouldTryClassicAfter(_ error: HeadphoneConnectionError) -> Bool {
    guard attempts.count > 1 else { return false }
    switch error {
    case .cancelled:
      return false
    case .classicChannelBusy, .classicConnectionRefused, .classicNotPaired,
      .classicChannelUnavailable, .classicTimeout, .classicUnavailable:
      return false
    default:
      return true
    }
  }
}
