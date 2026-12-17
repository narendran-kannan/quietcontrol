import BmapCore
import BmapSession
import Foundation

/// UI/read model for the Audio Sources section (QC-16, read-only).
///
/// `snapshot` is the reconciled fast-pass result with per-host metadata merged
/// as the sequential metadata pass reports. `isStale` marks retained data that
/// must not be presented as current (disconnect/reconnect/read failure);
/// `failure` is a whole fast-pass failure (partial per-request failures live on
/// `snapshot`). `isUnsupported` covers both whole-pass and all-unsupported
/// partial states. Metadata loading/failure per host lives in
/// `RememberedHost.metadataState`.
struct AudioSourcesStatus: Equatable, Sendable {
  let snapshot: AudioSourcesSnapshot?
  let lastUpdated: Date?
  let isStale: Bool
  let failure: AudioSourcesFailure?
  let metadataPassInProgress: Bool

  init(
    snapshot: AudioSourcesSnapshot? = nil,
    lastUpdated: Date? = nil,
    isStale: Bool = true,
    failure: AudioSourcesFailure? = nil,
    metadataPassInProgress: Bool = false
  ) {
    self.snapshot = snapshot
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.failure = failure
    self.metadataPassInProgress = metadataPassInProgress
  }

  static let empty = AudioSourcesStatus()

  var isEmpty: Bool {
    snapshot == nil && lastUpdated == nil && failure == nil
  }

  var isUnsupported: Bool {
    if failure?.isUnsupported == true { return true }
    return snapshot?.isUnsupported == true
  }

  /// Keeps the last snapshot/timestamp while marking it not current and
  /// stopping metadata UI (disconnect/reconnect/shutdown).
  func markedStale(failure newFailure: AudioSourcesFailure? = nil) -> AudioSourcesStatus {
    AudioSourcesStatus(
      snapshot: snapshot,
      lastUpdated: lastUpdated,
      isStale: true,
      failure: newFailure,
      metadataPassInProgress: false
    )
  }

  func withMetadataPassInProgress(_ inProgress: Bool) -> AudioSourcesStatus {
    AudioSourcesStatus(
      snapshot: snapshot,
      lastUpdated: lastUpdated,
      isStale: isStale,
      failure: failure,
      metadataPassInProgress: inProgress
    )
  }

  func withSnapshot(_ newSnapshot: AudioSourcesSnapshot?) -> AudioSourcesStatus {
    AudioSourcesStatus(
      snapshot: newSnapshot,
      lastUpdated: lastUpdated,
      isStale: isStale,
      failure: failure,
      metadataPassInProgress: metadataPassInProgress
    )
  }

  /// Clears retained data/errors (product change).
  func cleared() -> AudioSourcesStatus {
    AudioSourcesStatus()
  }
}
