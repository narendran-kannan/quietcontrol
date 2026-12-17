import BmapCore
import BmapLink
import Foundation

/// The three listening-mode presets controlled by the MVP UI (QC-12).
///
/// Cinema (`3`), custom slots (`4...10`), live-modified (`0xFF`), and unknown
/// indices are decoded/represented by `ListeningMode` for display, but this UI
/// only sends `31.3` START for `0/1/2`.
public enum ListeningModePreset: UInt8, Equatable, Hashable, Sendable, CaseIterable {
  case quiet = 0
  case aware = 1
  case immersion = 2

  public init?(index: UInt8) {
    self.init(rawValue: index)
  }

  public var index: UInt8 { rawValue }

  public var listeningMode: ListeningMode {
    switch self {
    case .quiet: .quiet
    case .aware: .aware
    case .immersion: .immersion
    }
  }

  /// Stable identifier used for accessibility identifiers and presentation.
  public var identifier: String {
    switch self {
    case .quiet: "quiet"
    case .aware: "aware"
    case .immersion: "immersion"
    }
  }
}

/// Transport-agnostic failure associated with a mode read or switch (QC-12).
///
/// `AppModel` and the UI only see this typed failure; `BmapLinkError`,
/// `SessionError`, and decode errors are mapped at the session boundary.
public enum ListeningModeFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case modeSwitchInProgress
  case invalidMode(UInt8)
  case timeout
  case cancelled
  case disconnected
  case malformedResponse
  case deviceError(String)
  case unexpectedResponse(String)
  case mismatchedMode(requested: UInt8, actual: UInt8)
  case failed(String)

  public var description: String {
    switch self {
    case .notReady:
      "Headphone session is not ready"
    case .modeSwitchInProgress:
      "Another listening-mode switch is already in progress"
    case .invalidMode(let index):
      "Mode index \(index) is not a Quiet, Aware, or Immersion preset"
    case .timeout:
      "Listening-mode request timed out"
    case .cancelled:
      "Listening-mode request was cancelled"
    case .disconnected:
      "Connection closed before the listening-mode request completed"
    case .malformedResponse:
      "Invalid listening-mode response"
    case .deviceError(let detail):
      "Device error: \(detail)"
    case .unexpectedResponse(let detail):
      "Unexpected listening-mode response: \(detail)"
    case .mismatchedMode(let requested, let actual):
      "Headphones reported mode index \(actual) instead of requested index \(requested)"
    case .failed(let detail):
      "Listening-mode request failed: \(detail)"
    }
  }

  /// Whether retrying the same operation can reasonably help. Transport/state
  /// failures are retryable; cancellation and invalid input are not.
  public var isRetryable: Bool {
    switch self {
    case .notReady, .modeSwitchInProgress, .cancelled, .disconnected, .invalidMode:
      false
    case .timeout, .malformedResponse, .deviceError, .unexpectedResponse,
      .mismatchedMode, .failed:
      true
    }
  }

  /// Classifies an error thrown by `HeadphoneSession` / `BmapLink` /
  /// `BmapCore` decode without leaking transport types into the app layer.
  public static func map(_ error: Error) -> ListeningModeFailure {
    if let failure = error as? ListeningModeFailure {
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
        return .deviceError(detail.description)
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
        return .deviceError(detail.description)
      case .transportFailure(let detail):
        return .failed(detail)
      case .malformedResponse, .unconfirmed:
        return .malformedResponse
      case .unexpectedResponse(let response):
        return .unexpectedResponse("\(response.operator) payload [\(hexString(response.payload))]")
      case .invalidRequest(let detail):
        return .failed(detail)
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

/// Result of an explicit read-only `31.3` GET mode read, tagged with the
/// connection generation it was read on so stale responses can be ignored.
public struct ModeReadResult: Equatable, Sendable {
  public let mode: ListeningMode
  public let connectionGeneration: UInt64

  public init(mode: ListeningMode, connectionGeneration: UInt64) {
    self.mode = mode
    self.connectionGeneration = connectionGeneration
  }
}

/// Result of a confirmed `31.3` START mode switch.
///
/// `mode` always equals the requested preset; `confirmedByFreshRead` records
/// whether confirmation came from the START RESULT or a single read-back GET
/// after the RESULT window timed out.
public struct ModeSwitchResult: Equatable, Sendable {
  public let requestedIndex: UInt8
  public let mode: ListeningMode
  public let connectionGeneration: UInt64
  public let confirmedByFreshRead: Bool

  public init(
    requestedIndex: UInt8,
    mode: ListeningMode,
    connectionGeneration: UInt64,
    confirmedByFreshRead: Bool
  ) {
    self.requestedIndex = requestedIndex
    self.mode = mode
    self.connectionGeneration = connectionGeneration
    self.confirmedByFreshRead = confirmedByFreshRead
  }
}

/// Validated unsolicited `31.3` STATUS mode push surfaced by `HeadphoneSession`.
///
/// `connectionGeneration` identifies the link/connection that produced the
/// push so `AppModel` can discard pushes from an older link after reconnect.
public struct ModePush: Equatable, Sendable {
  public let mode: ListeningMode
  public let connectionGeneration: UInt64

  public init(mode: ListeningMode, connectionGeneration: UInt64) {
    self.mode = mode
    self.connectionGeneration = connectionGeneration
  }
}

/// A failed mode switch surfaced by the UI: the target preset, typed failure,
/// and whether retrying the same target is reasonable.
public struct ListeningModeSwitchFailure: Equatable, Sendable {
  public let target: ListeningModePreset
  public let failure: ListeningModeFailure
  public let isRetryable: Bool

  public init(target: ListeningModePreset, failure: ListeningModeFailure) {
    self.target = target
    self.failure = failure
    self.isRetryable = failure.isRetryable
  }
}

/// UI/read model for the current listening mode (QC-12), analogous to
/// `BatteryStatus`.
///
/// It keeps the last confirmed mode separately from pending switch intent and
/// switch/read errors so the panel can show an honest pending spinner, a
/// confirmed checkmark, rollback to the previous confirmed row on failure, and
/// a neutral modified banner for `0xFF`/unknown indices.
public struct ListeningModeStatus: Equatable, Sendable {
  /// Last confirmed mode from a read, confirmed switch, or validated push.
  /// For non-presets (`cinema`, `custom`, `liveModified`, `unknown`) this is
  /// preserved verbatim and never highlighted as a Quiet/Aware/Immersion row.
  public let mode: ListeningMode?
  public let lastUpdated: Date?
  /// `true` when the last known mode must not be shown as current
  /// (disconnected, reconnecting, refresh failure, product change).
  public let isStale: Bool
  /// Last read-refresh failure (not a switch failure).
  public let failure: ListeningModeFailure?
  /// Target preset of an in-flight switch, shown as a spinner. Cleared early
  /// if a matching push confirms the target while the operation is still
  /// finishing; `isSwitching` stays true until the session call returns.
  public let pendingTarget: ListeningModePreset?
  /// `true` for the whole duration of a mode switch operation (including the
  /// fresh-GET fallback and after an early confirming push), so UI rows cannot
  /// issue overlapping START commands.
  public let isSwitching: Bool
  /// Last failed switch target and reason, shown as an inline error row.
  public let switchFailure: ListeningModeSwitchFailure?

  public init(
    mode: ListeningMode? = nil,
    lastUpdated: Date? = nil,
    isStale: Bool = true,
    failure: ListeningModeFailure? = nil,
    pendingTarget: ListeningModePreset? = nil,
    isSwitching: Bool = false,
    switchFailure: ListeningModeSwitchFailure? = nil
  ) {
    self.mode = mode
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.failure = failure
    self.pendingTarget = pendingTarget
    self.isSwitching = isSwitching
    self.switchFailure = switchFailure
  }

  /// No confirmed mode yet (or cleared due to a different device).
  public static let empty = ListeningModeStatus()

  public var isEmpty: Bool {
    mode == nil && lastUpdated == nil && failure == nil && switchFailure == nil
      && pendingTarget == nil && !isSwitching
  }

  /// Preset index (`0/1/2`) only when the confirmed mode is currently fresh
  /// and one of the three controlled presets. Cinema/custom/modified/unknown
  /// return `nil` and never highlight a preset row.
  public var freshPreset: ListeningModePreset? {
    guard !isStale, failure == nil, let mode else { return nil }
    return ListeningModePreset(index: mode.rawValue)
  }

  /// Preserves the last known mode and timestamp while marking it not current
  /// and cancelling any pending switch/error UI (disconnect, reconnect, ready
  /// transition, etc.).
  public func markedStale(failure newFailure: ListeningModeFailure? = nil) -> ListeningModeStatus {
    ListeningModeStatus(
      mode: mode,
      lastUpdated: lastUpdated,
      isStale: true,
      failure: newFailure,
      pendingTarget: nil,
      isSwitching: false,
      switchFailure: nil
    )
  }

  /// Clears the last known mode (product change) and any pending/error state.
  public func cleared() -> ListeningModeStatus {
    ListeningModeStatus(
      mode: nil,
      lastUpdated: nil,
      isStale: true,
      failure: nil,
      pendingTarget: nil,
      isSwitching: false,
      switchFailure: nil
    )
  }
}
