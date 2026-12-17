import BmapCore
import BmapSession
import Foundation

/// Non-error post-operation notice for the Audio Sources section.
enum AudioSourceSwitchNotice: Equatable, Sendable {
  case stoppedWaiting(target: DeviceAddress)
}

/// Inline failure for a source switch, paired with its target and retryability.
struct AudioSourceSwitchFailureInfo: Equatable, Sendable {
  let target: DeviceAddress
  let failure: AudioSourceSwitchFailure
  let isRetryable: Bool

  init(target: DeviceAddress, failure: AudioSourceSwitchFailure) {
    self.target = target
    self.failure = failure
    self.isRetryable = failure.isRetryable
  }
}

/// Switching state owned by `AppModel` and rendered alongside the read-only
/// snapshot. Pending/consent/error/notice are kept separate from the snapshot so
/// no optimistic active highlight can ever be painted.
struct AudioSourceSwitchStatus: Equatable, Sendable {
  let pendingTarget: DeviceAddress?
  let progress: AudioSourceSwitchProgress?
  let isSwitching: Bool
  let prompt: AudioSourceSwitchPrompt?
  let failure: AudioSourceSwitchFailureInfo?
  let notice: AudioSourceSwitchNotice?
  let routingCapability: RoutingCapability

  init(
    pendingTarget: DeviceAddress? = nil,
    progress: AudioSourceSwitchProgress? = nil,
    isSwitching: Bool = false,
    prompt: AudioSourceSwitchPrompt? = nil,
    failure: AudioSourceSwitchFailureInfo? = nil,
    notice: AudioSourceSwitchNotice? = nil,
    routingCapability: RoutingCapability = .unknown
  ) {
    self.pendingTarget = pendingTarget
    self.progress = progress
    self.isSwitching = isSwitching
    self.prompt = prompt
    self.failure = failure
    self.notice = notice
    self.routingCapability = routingCapability
  }

  static let empty = AudioSourceSwitchStatus()

  var isWaitingForConfirmation: Bool {
    switch progress {
    case .waitingForLink, .waitingForActiveSource: return true
    default: return false
    }
  }

  func updatingRoutingCapability(_ capability: RoutingCapability) -> AudioSourceSwitchStatus {
    AudioSourceSwitchStatus(
      pendingTarget: pendingTarget,
      progress: progress,
      isSwitching: isSwitching,
      prompt: prompt,
      failure: failure,
      notice: notice,
      routingCapability: capability
    )
  }

  func cleared() -> AudioSourceSwitchStatus {
    AudioSourceSwitchStatus(routingCapability: routingCapability)
  }
}
