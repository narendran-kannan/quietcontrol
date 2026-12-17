import BmapCore
import Foundation

/// Injectable monotonic clock/sleeper for the recovery polling window.
/// Mirrors `BmapClock`'s shape without taking a `BmapLink` dependency.
public protocol MacAudioClock: Sendable {
  /// Monotonic nanoseconds since an arbitrary fixed epoch.
  func now() -> UInt64

  /// Suspends for `duration`, throwing `CancellationError` when cancelled.
  func sleep(for duration: Duration) async throws
}

public struct MacAudioSystemClock: MacAudioClock {
  public init() {}

  public func now() -> UInt64 {
    DispatchTime.now().uptimeNanoseconds
  }

  public func sleep(for duration: Duration) async throws {
    try await Task.sleep(for: duration)
  }
}

/// Why a recovery check was started. Automatic switches are allowed only for
/// high-confidence exact UID matches after an explicit source switch to this
/// Mac; explicit user actions may also switch a low-confidence name-only
/// candidate because the user sees which device will be selected.
public enum MacAudioRecoveryTrigger: String, Equatable, Sendable {
  case explicitUserAction
  case automaticSourceSwitch
}

/// Recovery polling configuration. Default window is 8 seconds with a 500 ms
/// poll interval (within the 5–10 s guidance); both are injectable.
public struct MacAudioRecoveryConfiguration: Equatable, Sendable {
  public var pollInterval: Duration
  public var timeout: Duration

  public init(
    pollInterval: Duration = .milliseconds(500),
    timeout: Duration = .seconds(8)
  ) {
    self.pollInterval = pollInterval
    self.timeout = timeout
  }
}

/// Result of a "Use This Mac" / automatic recovery check.
public enum MacAudioRecoveryResult: Equatable, Sendable {
  /// A matched Bose output was already the macOS default; no write was sent.
  case alreadyUsingBose(snapshot: MacAudioOutputSnapshot, match: BoseOutputMatch)
  /// Default output was switched to the matched Bose candidate and verified
  /// by read-back.
  case switched(snapshot: MacAudioOutputSnapshot, match: BoseOutputMatch)
  /// Polling ended with no matched Bose output. `snapshot` is the last
  /// observed macOS state (never implies headphones audio is active).
  case missingOutput(snapshot: MacAudioOutputSnapshot)
  /// Automatic recovery found only a low-confidence name match and refused to
  /// switch silently; the UI offers an explicit "Use This Mac" action.
  case requiresConfirmation(snapshot: MacAudioOutputSnapshot, match: BoseOutputMatch)
  case cancelled
  case failed(MacAudioFailure)

  public var snapshot: MacAudioOutputSnapshot? {
    switch self {
    case .alreadyUsingBose(let snapshot, _),
      .switched(let snapshot, _),
      .missingOutput(let snapshot),
      .requiresConfirmation(let snapshot, _):
      snapshot
    case .cancelled, .failed:
      nil
    }
  }

  public var match: BoseOutputMatch? {
    switch self {
    case .alreadyUsingBose(_, let match),
      .switched(_, let match),
      .requiresConfirmation(_, let match):
      match
    case .missingOutput, .cancelled, .failed:
      nil
    }
  }
}

/// Bounded "Use This Mac" recovery service over a [`MacAudioMonitor`].
///
/// Polls the provider until a usable Bose output appears or the bounded window
/// expires, switches only to a matched Bose candidate, verifies the default
/// output by read-back, and is cancellable via Task cancellation (checked
/// before every enumeration/set/sleep). It never switches to a non-Bose
/// device. When no local address is known, matching is name-heuristic only
/// (low confidence):
/// - explicit user action: switches to the deterministic preferred candidate;
/// - automatic source-switch recovery: returns `.requiresConfirmation` with
///   zero writes so the user must explicitly choose.
public struct MacAudioRecoveryController: Sendable {
  private let monitor: MacAudioMonitor
  private let clock: any MacAudioClock
  private let configuration: MacAudioRecoveryConfiguration

  public init(
    monitor: MacAudioMonitor,
    clock: any MacAudioClock = MacAudioSystemClock(),
    configuration: MacAudioRecoveryConfiguration = MacAudioRecoveryConfiguration()
  ) {
    self.monitor = monitor
    self.clock = clock
    self.configuration = configuration
  }

  public init(
    provider: any AudioDeviceProviding,
    clock: any MacAudioClock = MacAudioSystemClock(),
    configuration: MacAudioRecoveryConfiguration = MacAudioRecoveryConfiguration()
  ) {
    self.init(
      monitor: MacAudioMonitor(provider: provider),
      clock: clock,
      configuration: configuration
    )
  }

  public func snapshot(localAddress: DeviceAddress?) throws -> MacAudioOutputSnapshot {
    try monitor.currentSnapshot(localAddress: localAddress)
  }

  public func recover(
    localAddress: DeviceAddress?,
    trigger: MacAudioRecoveryTrigger
  ) async -> MacAudioRecoveryResult {
    let timeoutNanos = configuration.timeout.macAudioNanoseconds
    let start = clock.now()
    let (deadline, overflow) = start.addingReportingOverflow(timeoutNanos)
    let pollInterval = configuration.pollInterval

    while true {
      if Task.isCancelled { return .cancelled }
      let snapshot: MacAudioOutputSnapshot
      do {
        snapshot = try monitor.currentSnapshot(localAddress: localAddress)
      } catch {
        let failure = MacAudioFailure.map(error)
        return failure == .cancelled ? .cancelled : .failed(failure)
      }
      if Task.isCancelled { return .cancelled }

      if let match = snapshot.boseMatch,
        let candidate = snapshot.preferredBoseCandidate
      {
        let allowed: Bool
        switch (trigger, match.kind) {
        case (.explicitUserAction, _):
          allowed = true
        case (.automaticSourceSwitch, .uidExact):
          allowed = true
        case (.automaticSourceSwitch, .nameHeuristic):
          allowed = false
        }
        if !allowed {
          return .requiresConfirmation(snapshot: snapshot, match: match)
        }
        if snapshot.defaultOutputID == candidate.id {
          return .alreadyUsingBose(snapshot: snapshot, match: match)
        }
        if Task.isCancelled { return .cancelled }
        do {
          let refreshed = try monitor.setDefaultOutput(
            candidate.id, localAddress: localAddress)
          guard refreshed.defaultOutputID == candidate.id else {
            throw MacAudioFailure.readBackMismatch(
              expectedDeviceName: candidate.name,
              actualDeviceName: refreshed.defaultOutput?.name
            )
          }
          let refreshedMatch = refreshed.boseMatch ?? match
          return .switched(snapshot: refreshed, match: refreshedMatch)
        } catch {
          let failure = MacAudioFailure.map(error)
          return failure == .cancelled ? .cancelled : .failed(failure)
        }
      }

      let expired = overflow || clock.now() >= deadline
      if expired {
        return .missingOutput(snapshot: snapshot)
      }
      if Task.isCancelled { return .cancelled }
      do {
        try await clock.sleep(for: pollInterval)
      } catch {
        if Task.isCancelled || error is CancellationError {
          return .cancelled
        }
        return .failed(MacAudioFailure.map(error))
      }
    }
  }
}

extension Duration {
  /// Converts a non-negative Duration to saturating nanoseconds for the
  /// injectable recovery clock.
  var macAudioNanoseconds: UInt64 {
    let components = self.components
    let seconds = max(components.seconds, 0)
    let attoseconds = max(components.attoseconds, 0)
    let wholeSeconds = UInt64(seconds)
    let fractionalNanos = UInt64(attoseconds / 1_000_000_000)
    let (scaled, overflow) = wholeSeconds.multipliedReportingOverflow(by: 1_000_000_000)
    if overflow { return .max }
    let (total, addOverflow) = scaled.addingReportingOverflow(fractionalNanos)
    return addOverflow ? .max : total
  }
}
