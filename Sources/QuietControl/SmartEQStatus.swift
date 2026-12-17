import BmapCore
import BmapSession
import Foundation

/// Coarse UI phase for local Smart EQ (QC-23). Errors are carried separately so
/// an error row can be shown while the phase stays honest (off/idle/error).
enum SmartEQPhase: Equatable, Sendable {
  /// Smart EQ disabled (off by default).
  case off
  /// Enabled, waiting for the panel open/ready refresh or next track.
  case idle
  /// Metadata unsupported or device not ready; UI shows "Now playing unavailable".
  case unavailable
  /// Reading the current track from BMAP `5.6`.
  case readingTrack
  /// Track known, debounce/evaluation in progress ("choosing sound profile").
  case choosingProfile
  /// Applying the selected preset through the confirmed EQ path.
  case applying
  /// Mapped preset confirmed applied for the current track.
  case tuned
  /// No mapping matched (or no track); configured fallback applied.
  case noMatchFallback
  /// Manual EQ change paused auto until the next track.
  case manualPaused
  /// An active rule or rule manual override owns EQ; Smart EQ is deferred.
  case rulesPaused
  /// A metadata/EQ/mapping failure is waiting for Retry or Dismiss.
  case error
}

/// Privacy-safe failure categories for the Smart EQ status/error row. Raw
/// track metadata is never included.
enum SmartEQFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case metadata(NowPlayingFailure)
  case presetUnavailable
  case fallbackPresetUnavailable
  case eq(EQFailure)

  var description: String {
    switch self {
    case .metadata(let failure):
      return "Now-playing metadata failed: \(failure)"
    case .presetUnavailable:
      return "The mapped EQ preset is unavailable"
    case .fallbackPresetUnavailable:
      return "The configured fallback EQ preset is unavailable"
    case .eq(let failure):
      return "EQ apply failed: \(failure)"
    }
  }

  var isRetryable: Bool {
    switch self {
    case .metadata(let failure):
      return failure.isRetryable
    case .presetUnavailable, .fallbackPresetUnavailable:
      return false
    case .eq(let failure):
      return failure.isRetryable
    }
  }
}

struct SmartEQMatchInfo: Equatable, Sendable {
  let ruleID: UUID
  let label: String?
  let field: SmartEQMatchField
  let keyword: String
}

/// In-memory Smart EQ status. `track` is UI/debug only, never persisted or
/// logged; `description` omits it.
struct SmartEQStatus: Equatable, Sendable, CustomStringConvertible {
  var phase: SmartEQPhase
  var track: NowPlayingTrack?
  var matchedPreset: EQPreset?
  var match: SmartEQMatchInfo?
  var isUsingFallback: Bool
  var error: SmartEQFailure?
  var lastUpdated: Date?

  init(
    phase: SmartEQPhase = .off,
    track: NowPlayingTrack? = nil,
    matchedPreset: EQPreset? = nil,
    match: SmartEQMatchInfo? = nil,
    isUsingFallback: Bool = false,
    error: SmartEQFailure? = nil,
    lastUpdated: Date? = nil
  ) {
    self.phase = phase
    self.track = track
    self.matchedPreset = matchedPreset
    self.match = match
    self.isUsingFallback = isUsingFallback
    self.error = error
    self.lastUpdated = lastUpdated
  }

  static let off = SmartEQStatus()

  var description: String {
    var parts = ["phase=\(phase)"]
    if let track {
      parts.append("track=\(track.trackKey)")
    }
    if let matchedPreset {
      parts.append("preset=\(matchedPreset.id)")
    }
    if let error {
      parts.append("error=\(error)")
    }
    return "SmartEQStatus(\(parts.joined(separator: ", ")))"
  }
}

/// Outcome of asking AppModel to apply a preset through its verified EQ path.
enum SmartEQApplyOutcome: Equatable, Sendable {
  case applied
  case alreadySatisfied
  case skippedNotReady
  case unsupported
  case busy
  case failed(EQFailure)
}

/// App-layer hooks implemented by `AppModel`; keeps the controller free of
/// session/transport details and easy to test with a fake delegate.
@MainActor
protocol SmartEQDelegate: AnyObject {
  func smartEQReadNowPlaying() async throws -> NowPlayingReadResult
  func smartEQIsDeviceReady() -> Bool
  func smartEQIsEQSupported() -> Bool
  func smartEQIsEQStateUsable() -> Bool
  func smartEQIsEQControlledByRules() -> Bool
  func smartEQConfirmedEQProfile() -> EQProfile?
  func smartEQCustomPresets() -> [CustomEQPreset]
  func smartEQAppBundleID() -> String?
  func smartEQApplyPreset(_ preset: EQPreset) async -> SmartEQApplyOutcome
}
