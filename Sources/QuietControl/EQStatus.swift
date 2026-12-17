import BmapCore
import BmapSession
import Foundation

/// User action that produced an EQ write (used for pending display, error
/// context, and Retry).
enum EQAdjustment: Equatable, Sendable {
  case band(EQBand, Int)
  case preset(EQPreset)
  case resetFlat
  case ruleRestore([Int])
  /// Automatic Smart EQ apply (QC-23); does not mark a manual override and its
  /// failure is surfaced through the Smart EQ status row instead of duplicating
  /// the manual EQ error row.
  case smartEQ(EQPreset)

  /// Target values for the affected bands before device-range clamping (band
  /// values are already validated, preset/reset values are raw table values).
  var rawValues: [Int]? {
    switch self {
    case .band: nil
    case .preset(let preset): preset.values
    case .smartEQ(let preset): preset.values
    case .resetFlat: BuiltInEQPreset.flat.values
    case .ruleRestore(let values): values
    }
  }
}

/// A failed EQ write with the original operation so Retry can re-attempt it.
struct EQSetFailure: Equatable, Sendable {
  let operation: EQAdjustment
  let failure: EQFailure
  let isRetryable: Bool

  init(operation: EQAdjustment, failure: EQFailure) {
    self.operation = operation
    self.failure = failure
    self.isRetryable = failure.isRetryable
  }
}

/// UI/read model for the 3-band equalizer (QC-15).
///
/// Truthfulness rules:
/// - `profile` holds only confirmed hardware values from a fresh `1.7` GET,
///   a verified SETGET/read-back result, or a read-only reconciliation read.
/// - While a write is pending, confirmed values remain unchanged; the intended
///   values live in `pendingTargets` and are shown only as pending intent.
/// - `isStale` marks retained readings that must not be presented as current
///   (disconnect/reconnect/read failure). `isUnsupported` marks a device that
///   rejected `1.7` with an unsupported error and disables all writes.
/// - Failed writes keep the last confirmed profile (or update it from a
///   reconciliation read) and attach `setFailure` for the error row/Retry.
struct EQStatus: Equatable, Sendable {
  let profile: EQProfile?
  let lastUpdated: Date?
  let isStale: Bool
  let isUnsupported: Bool
  /// Last read-refresh failure (not a write failure).
  let failure: EQFailure?
  let pendingTargets: [EQBand: Int]
  let pendingOperation: EQAdjustment?
  let isApplying: Bool
  let setFailure: EQSetFailure?

  init(
    profile: EQProfile? = nil,
    lastUpdated: Date? = nil,
    isStale: Bool = true,
    isUnsupported: Bool = false,
    failure: EQFailure? = nil,
    pendingTargets: [EQBand: Int] = [:],
    pendingOperation: EQAdjustment? = nil,
    isApplying: Bool = false,
    setFailure: EQSetFailure? = nil
  ) {
    self.profile = profile
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.isUnsupported = isUnsupported
    self.failure = failure
    self.pendingTargets = pendingTargets
    self.pendingOperation = pendingOperation
    self.isApplying = isApplying
    self.setFailure = setFailure
  }

  static let empty = EQStatus()

  var isEmpty: Bool {
    profile == nil && lastUpdated == nil && failure == nil && !isUnsupported
      && pendingTargets.isEmpty && pendingOperation == nil && !isApplying && setFailure == nil
  }

  /// Fresh confirmed hardware profile usable for UI editing and custom saves.
  var isFreshConfirmed: Bool {
    !isStale && !isUnsupported && failure == nil && profile != nil && !isApplying
  }

  static func unsupported() -> EQStatus {
    EQStatus(
      profile: nil,
      lastUpdated: nil,
      isStale: false,
      isUnsupported: true,
      failure: nil,
      pendingTargets: [:],
      pendingOperation: nil,
      isApplying: false,
      setFailure: nil
    )
  }

  /// Keeps the last confirmed profile/timestamp while marking it not current
  /// and cancelling pending/error UI (disconnect/reconnect/state change).
  func markedStale(failure newFailure: EQFailure? = nil) -> EQStatus {
    EQStatus(
      profile: profile,
      lastUpdated: lastUpdated,
      isStale: true,
      isUnsupported: isUnsupported,
      failure: newFailure,
      pendingTargets: [:],
      pendingOperation: nil,
      isApplying: false,
      setFailure: nil
    )
  }

  /// Clears the last known profile (product change) and pending/error UI.
  func cleared() -> EQStatus {
    EQStatus()
  }
}
