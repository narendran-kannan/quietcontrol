import BmapCore
import BmapLink
import Foundation
import MacAudio

/// App-side Mac audio state owned by `AppModel` and rendered in the Audio
/// Sources section. `snapshot` is the last CoreAudio enumeration; `isRecovering`
/// is true only while a bounded "Use This Mac" / automatic recovery check is
/// polling for the Bose output. Missing/unavailable/error states are derived
/// from the snapshot/failure, never from headphone connection state.
struct MacAudioStatus: Equatable, Sendable {
  var snapshot: MacAudioOutputSnapshot?
  var lastUpdated: Date?
  var isRefreshing: Bool
  var isRecovering: Bool
  var recoveryTrigger: MacAudioRecoveryTrigger?
  var recoveryResult: MacAudioRecoveryResult?
  var failure: MacAudioFailure?

  init(
    snapshot: MacAudioOutputSnapshot? = nil,
    lastUpdated: Date? = nil,
    isRefreshing: Bool = false,
    isRecovering: Bool = false,
    recoveryTrigger: MacAudioRecoveryTrigger? = nil,
    recoveryResult: MacAudioRecoveryResult? = nil,
    failure: MacAudioFailure? = nil
  ) {
    self.snapshot = snapshot
    self.lastUpdated = lastUpdated
    self.isRefreshing = isRefreshing
    self.isRecovering = isRecovering
    self.recoveryTrigger = recoveryTrigger
    self.recoveryResult = recoveryResult
    self.failure = failure
  }

  static let empty = MacAudioStatus()

  var isEmpty: Bool {
    snapshot == nil && lastUpdated == nil && !isRefreshing && !isRecovering
      && recoveryResult == nil && failure == nil
  }

  var isUsingThisMac: Bool {
    snapshot?.isUsingBoseOutput == true
  }

  var hasBoseCandidate: Bool {
    snapshot?.boseMatch != nil && snapshot?.preferredBoseCandidate != nil
  }
}

/// Adapts the app's existing injectable `BmapClock` to `MacAudioClock` so
/// explicit test models keep deterministic time without a second clock.
struct BmapMacAudioClock: MacAudioClock {
  let clock: any BmapClock

  func now() -> UInt64 {
    clock.now()
  }

  func sleep(for duration: Duration) async throws {
    try await clock.sleep(for: duration)
  }
}
