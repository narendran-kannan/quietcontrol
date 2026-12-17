import BmapCore
import BmapSession
import Foundation

struct AudioSourcesActionPresentation: Equatable, Sendable {
  let title: String
  let help: String
  let systemImage: String
  let accessibilityIdentifier: String
  let isEnabled: Bool
  let showsProgress: Bool
  let disabledReason: String?

  init(
    title: String,
    help: String,
    systemImage: String,
    accessibilityIdentifier: String,
    isEnabled: Bool,
    showsProgress: Bool,
    disabledReason: String? = nil
  ) {
    self.title = title
    self.help = help
    self.systemImage = systemImage
    self.accessibilityIdentifier = accessibilityIdentifier
    self.isEnabled = isEnabled
    self.showsProgress = showsProgress
    self.disabledReason = disabledReason
  }
}

struct AudioSourcesBadgePresentation: Equatable, Sendable {
  let title: String
  let systemImage: String
  let accessibilityIdentifier: String
}

/// Presentation for one remembered/connected/active host row. QC-17 adds the
/// row Switch/Connect action (disabled with an explanation where unavailable),
/// pending spinner state, and duplicate-name numbering; the badges and
/// metadata loading/failure indicators remain from QC-16.
struct AudioSourcesRowPresentation: Equatable, Sendable {
  let address: DeviceAddress
  let id: String
  let identifier: String
  let displayName: String
  let addressText: String
  let nameText: String?
  let isActive: Bool
  let isConnected: Bool
  let isConnectionKnown: Bool
  let isThisMac: Bool
  let isMetadataLoaded: Bool
  let isMetadataLoading: Bool
  let isMetadataFailed: Bool
  let flags: UInt8
  let metadataText: String?
  let metadataIdentifier: String?
  let badges: [AudioSourcesBadgePresentation]
  let action: AudioSourcesActionPresentation
  let pendingSpinnerIdentifier: String?
  let accessibilityLabel: String
  let accessibilityValue: String
}

struct AudioSourcesIssuePresentation: Equatable, Sendable {
  let message: String
  let accessibilityIdentifier: String
}

struct AudioSourcesSwitchPromptPresentation: Equatable, Sendable {
  let message: String
  let detail: String?
  let confirmTitle: String
  let cancelTitle: String
  let accessibilityIdentifier: String
  let messageIdentifier: String
  let detailIdentifier: String?
  let confirmIdentifier: String
  let cancelIdentifier: String
}

struct AudioSourcesSwitchErrorPresentation: Equatable, Sendable {
  let headline: String
  let detail: String?
  let retryTitle: String
  let cancelTitle: String
  let accessibilityIdentifier: String
  let retryIdentifier: String
  let cancelIdentifier: String
  let isRetryEnabled: Bool
}

/// Active pairing card presentation (starting / waiting for new device /
/// stopping). Never shows success until the session confirms the `4.8` phase.
struct AudioSourcesPairingCardPresentation: Equatable, Sendable {
  let statusText: String
  let instructionsText: String?
  let detailText: String
  let showsSpinner: Bool
  let cancelAction: AudioSourcesActionPresentation?
  let accessibilityLabel: String
  let accessibilityValue: String
  let accessibilityIdentifier: String
  let statusIdentifier: String
  let instructionsIdentifier: String?
  let detailIdentifier: String?
  let spinnerIdentifier: String?
}

/// Distinct inline error for a failed pairing operation with Retry/Dismiss.
struct AudioSourcesPairingErrorPresentation: Equatable, Sendable {
  let headline: String
  let detail: String?
  let retryTitle: String
  let dismissTitle: String
  let retrySystemImage: String
  let retryHelp: String
  let dismissHelp: String
  let isRetryEnabled: Bool
  let isDismissEnabled: Bool
  let accessibilityLabel: String
  let accessibilityValue: String
  let accessibilityIdentifier: String
  let retryIdentifier: String
  let dismissIdentifier: String
  let detailIdentifier: String?
}

/// Complete Audio Sources section presentation. Rows preserve the snapshot's
/// canonical address order across metadata updates and never paint an
/// unconfirmed active highlight.
struct AudioSourcesPresentation: Equatable, Sendable {
  let title: String
  let rows: [AudioSourcesRowPresentation]
  let activeSummaryText: String?
  let activeSummaryIdentifier: String?
  let statusText: String?
  let statusIdentifier: String?
  let metadataLoadingText: String?
  let metadataLoadingIdentifier: String?
  let emptyText: String?
  let emptyIdentifier: String?
  let issues: [AudioSourcesIssuePresentation]
  let refresh: AudioSourcesActionPresentation
  let routingCapability: RoutingCapability
  let routingUnsupportedText: String?
  let routingUnsupportedIdentifier: String?
  let switchProgressText: String?
  let switchProgressIdentifier: String?
  let switchStopAction: AudioSourcesActionPresentation?
  let switchPrompt: AudioSourcesSwitchPromptPresentation?
  let switchError: AudioSourcesSwitchErrorPresentation?
  let switchNoticeText: String?
  let switchNoticeIdentifier: String?
  let pairingButton: AudioSourcesActionPresentation
  let pairingCard: AudioSourcesPairingCardPresentation?
  let pairingError: AudioSourcesPairingErrorPresentation?
  let pairingUnsupportedText: String?
  let pairingUnsupportedIdentifier: String?
  let macAudio: MacAudioPresentation?
  let showsLoading: Bool
  let isUnavailable: Bool
  let isUnsupported: Bool
  let isStale: Bool
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let sectionAccessibilityValue: String

  static func make(
    status: AudioSourcesStatus,
    isReady: Bool,
    isRefreshing: Bool,
    switchStatus: AudioSourceSwitchStatus = .empty,
    pairingStatus: PairingStatus = .initial,
    macAudioStatus: MacAudioStatus = .empty
  ) -> AudioSourcesPresentation {
    let snapshot = status.snapshot
    let isUnsupported = status.isUnsupported
    let hasStaleData = snapshot != nil && (status.isStale || !isReady)
    let isUnavailable = (!isReady && snapshot == nil) || isUnsupported

    let hosts = snapshot?.remembered ?? []
    let names = numberedDisplayNames(for: hosts)

    let rows = makeRows(
      from: hosts,
      activeAddress: snapshot?.activeAddress,
      names: names,
      status: status,
      isReady: isReady,
      isUnsupported: isUnsupported,
      switchStatus: switchStatus
    )

    let activeSummaryText = makeActiveSummary(from: snapshot, names: names)
    let activeSummaryIdentifier = snapshot == nil ? nil : "audioSources.active"

    let refresh = AudioSourcesActionPresentation(
      title: L10n.audioSourcesRefreshButton,
      help: L10n.audioSourcesRefreshHelp,
      systemImage: "arrow.clockwise",
      accessibilityIdentifier: "audioSources.refreshButton",
      isEnabled: isReady && !isRefreshing && !isUnsupported,
      showsProgress: isRefreshing
    )

    let showsLoading = isRefreshing || (isReady && snapshot == nil && !isUnsupported)

    var statusText: String?
    var statusIdentifier: String?
    if !isReady && snapshot == nil {
      statusText = L10n.audioSourcesUnavailable
      statusIdentifier = "audioSources.unavailable"
    } else if isUnsupported {
      statusText = L10n.audioSourcesUnsupported
      statusIdentifier = "audioSources.status"
    } else if !isReady {
      statusText = L10n.audioSourcesStale
      statusIdentifier = "audioSources.status"
    } else if let failure = status.failure, !failure.isUnsupported {
      statusText = L10n.audioSourcesFailed
      statusIdentifier = "audioSources.error"
    } else if snapshot == nil {
      statusText = L10n.audioSourcesLoading
      statusIdentifier = "audioSources.status"
    } else if status.isStale {
      statusText = L10n.audioSourcesStale
      statusIdentifier = "audioSources.status"
    } else if let updated = status.lastUpdated {
      statusText = L10n.audioSourcesUpdated(
        BatteryTimestampFormatter.time(updated)
      )
      statusIdentifier = "audioSources.status"
    }

    var issues: [AudioSourcesIssuePresentation] = []
    if let snapshot {
      if let failure = snapshot.hostListFailure {
        if failure.isUnsupported {
          if !snapshot.isUnsupported {
            issues.append(
              AudioSourcesIssuePresentation(
                message: L10n.audioSourcesHostListUnsupported,
                accessibilityIdentifier: "audioSources.error.hostList"
              )
            )
          }
        } else {
          issues.append(
            AudioSourcesIssuePresentation(
              message: L10n.audioSourcesHostListFailed,
              accessibilityIdentifier: "audioSources.error.hostList"
            )
          )
        }
      }
      if let failure = snapshot.activeSourceFailure {
        if failure.isUnsupported {
          if !snapshot.isUnsupported {
            issues.append(
              AudioSourcesIssuePresentation(
                message: L10n.audioSourcesActiveUnsupported,
                accessibilityIdentifier: "audioSources.error.activeSource"
              )
            )
          }
        } else {
          issues.append(
            AudioSourcesIssuePresentation(
              message: L10n.audioSourcesActiveFailed,
              accessibilityIdentifier: "audioSources.error.activeSource"
            )
          )
        }
      }
      if let failure = snapshot.localAddressFailure, !failure.isUnsupported {
        issues.append(
          AudioSourcesIssuePresentation(
            message: L10n.audioSourcesLocalAddressFailed,
            accessibilityIdentifier: "audioSources.error.localAddress"
          )
        )
      }
    }

    let emptyText: String?
    let emptyIdentifier: String?
    if let snapshot, snapshot.hostListFailure == nil, snapshot.remembered.isEmpty,
      !isUnsupported
    {
      emptyText = L10n.audioSourcesEmpty
      emptyIdentifier = "audioSources.empty"
    } else {
      emptyText = nil
      emptyIdentifier = nil
    }

    let metadataLoading =
      status.metadataPassInProgress
      || (snapshot?.remembered.contains(where: \.isMetadataLoading) == true && isReady && !hasStaleData)
    let metadataLoadingText = metadataLoading ? L10n.audioSourcesMetadataLoadingAll : nil
    let metadataLoadingIdentifier = metadataLoading ? "audioSources.metadataLoading" : nil

    let routingUnsupportedText =
      switchStatus.routingCapability == .unsupported && !isUnsupported
      ? L10n.audioSourcesRoutingUnsupportedNote : nil
    let routingUnsupportedIdentifier =
      routingUnsupportedText == nil ? nil : "audioSources.routing.unsupported"

    let switchProgressText: String? =
      switchStatus.isSwitching
      ? makeProgressText(switchStatus.progress, names: names) : nil
    let switchProgressIdentifier =
      switchProgressText == nil ? nil : "audioSources.switch.progress"

    let switchStopAction: AudioSourcesActionPresentation? =
      switchStatus.isSwitching
      ? makeStopAction(switchStatus: switchStatus) : nil
    let switchPrompt = makePrompt(switchStatus.prompt, names: names)
    let switchError = makeError(
      switchStatus.failure,
      names: names,
      isReady: isReady,
      isSwitching: switchStatus.isSwitching,
      isUnsupported: isUnsupported
    )
    let switchNoticeText: String?
    let switchNoticeIdentifier: String?
    if case .stoppedWaiting = switchStatus.notice {
      switchNoticeText = L10n.audioSourcesSwitchNoticeStoppedWaiting
      switchNoticeIdentifier = "audioSources.switch.notice"
    } else {
      switchNoticeText = nil
      switchNoticeIdentifier = nil
    }

    let pairingUnsupported =
      pairingStatus.stage == .unsupported || pairingStatus.capability == .unsupported
    let pairingButton = makePairingButton(
      pairingStatus: pairingStatus,
      isReady: isReady,
      pairingUnsupported: pairingUnsupported
    )
    let pairingCard = makePairingCard(pairingStatus: pairingStatus)
    let pairingError = makePairingError(pairingStatus: pairingStatus, isReady: isReady)
    let pairingUnsupportedText = pairingUnsupported ? L10n.pairingUnsupported : nil
    let pairingUnsupportedIdentifier: String? =
      pairingUnsupportedText == nil ? nil : "pairing.unsupported"

    let macAudio = MacAudioPresentation.make(
      status: macAudioStatus, sourcesSnapshot: snapshot)

    let summaryParts: [String] = [
      activeSummaryText,
      statusText,
      emptyText,
      metadataLoadingText,
      routingUnsupportedText,
      switchProgressText,
      switchPrompt?.message,
      switchError?.headline,
      switchNoticeText,
      pairingCard?.statusText,
      pairingError?.headline,
      pairingUnsupportedText,
      macAudio?.accessibilityValue,
    ].compactMap { $0 }
    let sectionAccessibilityValue =
      summaryParts.isEmpty ? L10n.audioSourcesEmpty : summaryParts.joined(separator: ", ")

    return AudioSourcesPresentation(
      title: L10n.sectionAudioSourcesTitle,
      rows: rows,
      activeSummaryText: activeSummaryText,
      activeSummaryIdentifier: activeSummaryIdentifier,
      statusText: statusText,
      statusIdentifier: statusIdentifier,
      metadataLoadingText: metadataLoadingText,
      metadataLoadingIdentifier: metadataLoadingIdentifier,
      emptyText: emptyText,
      emptyIdentifier: emptyIdentifier,
      issues: issues,
      refresh: refresh,
      routingCapability: switchStatus.routingCapability,
      routingUnsupportedText: routingUnsupportedText,
      routingUnsupportedIdentifier: routingUnsupportedIdentifier,
      switchProgressText: switchProgressText,
      switchProgressIdentifier: switchProgressIdentifier,
      switchStopAction: switchStopAction,
      switchPrompt: switchPrompt,
      switchError: switchError,
      switchNoticeText: switchNoticeText,
      switchNoticeIdentifier: switchNoticeIdentifier,
      pairingButton: pairingButton,
      pairingCard: pairingCard,
      pairingError: pairingError,
      pairingUnsupportedText: pairingUnsupportedText,
      pairingUnsupportedIdentifier: pairingUnsupportedIdentifier,
      macAudio: macAudio,
      showsLoading: showsLoading,
      isUnavailable: isUnavailable,
      isUnsupported: isUnsupported,
      isStale: hasStaleData,
      accessibilityLabel: L10n.audioSourcesAccessibilityLabel,
      accessibilityIdentifier: "section.audioSources",
      sectionAccessibilityValue: sectionAccessibilityValue
    )
  }

  // MARK: - Display names

  private static func baseDisplayName(for host: RememberedHost) -> String {
    let trimmedName = host.name?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let trimmedName, !trimmedName.isEmpty {
      return trimmedName
    }
    if host.isMetadataLoaded {
      return L10n.audioSourcesUnnamed
    }
    return host.address.description
  }

  /// Localized duplicate-name numbering: the first occurrence keeps its name,
  /// subsequent duplicates become “Name (2)”, “Name (3)”, … in canonical order.
  private static func numberedDisplayNames(for hosts: [RememberedHost]) -> [DeviceAddress: String] {
    let bases = hosts.map { ($0.address, baseDisplayName(for: $0)) }
    var totals: [String: Int] = [:]
    for (_, base) in bases {
      totals[base, default: 0] += 1
    }
    var seen: [String: Int] = [:]
    var result: [DeviceAddress: String] = [:]
    for (address, base) in bases {
      let occurrence = (seen[base] ?? 0) + 1
      seen[base] = occurrence
      if (totals[base] ?? 0) > 1 && occurrence > 1 {
        result[address] = L10n.audioSourcesDuplicateName(base, occurrence)
      } else {
        result[address] = base
      }
    }
    return result
  }

  private static func displayName(
    for address: DeviceAddress,
    names: [DeviceAddress: String]
  ) -> String {
    names[address] ?? address.description
  }

  // MARK: - Summary/rows

  private static func makeActiveSummary(
    from snapshot: AudioSourcesSnapshot?,
    names: [DeviceAddress: String]
  ) -> String? {
    guard let snapshot else { return nil }
    if let active = snapshot.activeAddress {
      let display = displayName(for: active, names: names)
      return L10n.audioSourcesActivePlaying(display)
    }
    if snapshot.auxiliaryActive {
      return L10n.audioSourcesActiveAuxiliary
    }
    if !snapshot.activeReported {
      return L10n.audioSourcesActiveNotReported
    }
    return L10n.audioSourcesActiveNone
  }

  private static func makeRows(
    from hosts: [RememberedHost],
    activeAddress: DeviceAddress?,
    names: [DeviceAddress: String],
    status: AudioSourcesStatus,
    isReady: Bool,
    isUnsupported: Bool,
    switchStatus: AudioSourceSwitchStatus
  ) -> [AudioSourcesRowPresentation] {
    let hasFreshSnapshot =
      isReady && !isUnsupported && !status.isStale && status.failure == nil
      && status.snapshot != nil

    return hosts.map { host in
      let addressText = host.address.description
      let effectiveActive = host.isActive || (activeAddress != nil && host.address == activeAddress)
      let id = addressText
      let trimmedName = host.name?.trimmingCharacters(in: .whitespacesAndNewlines)
      let nameText = (trimmedName?.isEmpty == true) ? nil : trimmedName
      let displayName = displayName(for: host.address, names: names)

      let metadataText: String?
      let metadataIdentifier: String?
      switch host.metadataState {
      case .loading:
        metadataText = L10n.audioSourcesMetadataLoading
        metadataIdentifier = "audioSources.metadataLoading.\(id)"
      case .loaded:
        metadataText = nil
        metadataIdentifier = nil
      case .failed(let failure):
        metadataText = failure.isUnsupported
          ? L10n.audioSourcesMetadataUnsupported : L10n.audioSourcesMetadataFailed
        metadataIdentifier = "audioSources.metadataFailed.\(id)"
      }

      let isConnected = host.isConnected && host.isConnectionKnown
      let pending = switchStatus.isSwitching && switchStatus.pendingTarget == host.address
      let action = makeAction(
        host: host,
        displayName: displayName,
        id: id,
        effectiveActive: effectiveActive,
        isReady: isReady,
        isUnsupported: isUnsupported,
        hasFreshSnapshot: hasFreshSnapshot,
        switchStatus: switchStatus,
        isPending: pending
      )

      var badges: [AudioSourcesBadgePresentation] = []
      if effectiveActive {
        badges.append(
          AudioSourcesBadgePresentation(
            title: L10n.audioSourcesBadgeActive,
            systemImage: "waveform",
            accessibilityIdentifier: "audioSources.activeBadge"
          )
        )
      }
      if isConnected {
        badges.append(
          AudioSourcesBadgePresentation(
            title: L10n.audioSourcesBadgeConnected,
            systemImage: "link",
            accessibilityIdentifier: "audioSources.connected"
          )
        )
      }
      if !effectiveActive && !isConnected {
        badges.append(
          AudioSourcesBadgePresentation(
            title: L10n.audioSourcesBadgeRemembered,
            systemImage: "tray.full",
            accessibilityIdentifier: "audioSources.remembered"
          )
        )
      }
      if host.isThisMac {
        badges.append(
          AudioSourcesBadgePresentation(
            title: L10n.audioSourcesBadgeThisMac,
            systemImage: "laptopcomputer",
            accessibilityIdentifier: "audioSources.thisMac"
          )
        )
      }

      var stateDescriptions = badges.map(\.title)
      if let metadataText { stateDescriptions.append(metadataText) }
      if pending { stateDescriptions.append(action.title) }
      let accessibilityValue =
        stateDescriptions.isEmpty ? addressText : stateDescriptions.joined(separator: ", ")
      let accessibilityLabel = L10n.audioSourcesRowAccessibility(
        name: displayName, state: accessibilityValue)

      return AudioSourcesRowPresentation(
        address: host.address,
        id: id,
        identifier: "audioSources.row.\(id)",
        displayName: displayName,
        addressText: addressText,
        nameText: nameText,
        isActive: effectiveActive,
        isConnected: isConnected,
        isConnectionKnown: host.isConnectionKnown,
        isThisMac: host.isThisMac,
        isMetadataLoaded: host.isMetadataLoaded,
        isMetadataLoading: host.isMetadataLoading,
        isMetadataFailed: host.isMetadataFailed,
        flags: host.flags,
        metadataText: metadataText,
        metadataIdentifier: metadataIdentifier,
        badges: badges,
        action: action,
        pendingSpinnerIdentifier: pending ? "audioSources.switch.spinner.\(id)" : nil,
        accessibilityLabel: accessibilityLabel,
        accessibilityValue: accessibilityValue
      )
    }
  }

  private static func makeAction(
    host: RememberedHost,
    displayName: String,
    id: String,
    effectiveActive: Bool,
    isReady: Bool,
    isUnsupported: Bool,
    hasFreshSnapshot: Bool,
    switchStatus: AudioSourceSwitchStatus,
    isPending: Bool
  ) -> AudioSourcesActionPresentation {
    let identifier = "audioSources.switch.action.\(id)"
    let baseTitle: String
    let baseIcon: String
    let baseHelp: String
    let isConnect = host.isConnectionKnown && !host.isConnected && !effectiveActive
    if isConnect {
      baseTitle = L10n.audioSourcesSwitchActionConnect
      baseIcon = "link"
      baseHelp = L10n.audioSourcesSwitchHelpConnect(displayName)
    } else {
      baseTitle = L10n.audioSourcesSwitchActionSwitch
      baseIcon = "arrow.left.arrow.right"
      if host.isMetadataFailed || !host.isConnectionKnown && !host.isMetadataLoading {
        baseHelp = L10n.audioSourcesSwitchHelpUnknownState(displayName)
      } else {
        baseHelp = L10n.audioSourcesSwitchHelpSwitch(displayName)
      }
    }

    if isPending {
      let connecting: Bool
      switch switchStatus.progress {
      case .connecting, .waitingForLink:
        connecting = true
      default:
        connecting = false
      }
      let title =
        connecting ? L10n.audioSourcesSwitchActionConnecting : L10n.audioSourcesSwitchActionSwitching
      let progressText = makeProgressText(switchStatus.progress, names: [host.address: displayName])
      return AudioSourcesActionPresentation(
        title: title,
        help: progressText ?? title,
        systemImage: baseIcon,
        accessibilityIdentifier: identifier,
        isEnabled: false,
        showsProgress: true,
        disabledReason: nil
      )
    }

    let disabledReason: String?
    if switchStatus.isSwitching {
      disabledReason = L10n.audioSourcesSwitchDisabledBusy
    } else if isUnsupported {
      disabledReason = L10n.audioSourcesSwitchDisabledUnsupported
    } else if !isReady {
      disabledReason = L10n.audioSourcesSwitchDisabledNotReady
    } else if !hasFreshSnapshot {
      disabledReason = L10n.audioSourcesSwitchDisabledStale
    } else if effectiveActive {
      disabledReason = L10n.audioSourcesSwitchDisabledActive
    } else if host.isMetadataLoading {
      disabledReason = L10n.audioSourcesSwitchDisabledLoading
    } else if host.isMetadataFailed || !host.isConnectionKnown {
      disabledReason = nil
    } else {
      disabledReason = nil
    }

    return AudioSourcesActionPresentation(
      title: baseTitle,
      help: disabledReason ?? baseHelp,
      systemImage: baseIcon,
      accessibilityIdentifier: identifier,
      isEnabled: disabledReason == nil,
      showsProgress: false,
      disabledReason: disabledReason
    )
  }

  // MARK: - Switching presentations

  private static func makeProgressText(
    _ progress: AudioSourceSwitchProgress?,
    names: [DeviceAddress: String]
  ) -> String? {
    guard let progress else { return nil }
    switch progress {
    case .preparing:
      return L10n.audioSourcesSwitchProgressPreparing
    case .routing(let target):
      return L10n.audioSourcesSwitchProgressRouting(displayName(for: target, names: names))
    case .connecting(let target):
      return L10n.audioSourcesSwitchProgressConnecting(displayName(for: target, names: names))
    case .disconnecting(let host):
      return L10n.audioSourcesSwitchProgressDisconnecting(displayName(for: host, names: names))
    case .waitingForLink(let target, _):
      return L10n.audioSourcesSwitchGuidanceWaitingForLink(
        displayName(for: target, names: names))
    case .waitingForActiveSource(let target, _):
      return L10n.audioSourcesSwitchGuidanceWaitingForActive(
        displayName(for: target, names: names))
    case .confirming:
      return L10n.audioSourcesSwitchProgressConfirming
    }
  }

  private static func makeStopAction(
    switchStatus: AudioSourceSwitchStatus
  ) -> AudioSourcesActionPresentation {
    let waiting = switchStatus.isWaitingForConfirmation
    return AudioSourcesActionPresentation(
      title: waiting
        ? L10n.audioSourcesSwitchStopWaitingButton : L10n.audioSourcesSwitchCancelButton,
      help: waiting
        ? L10n.audioSourcesSwitchStopWaitingHelp : L10n.audioSourcesSwitchCancelHelp,
      systemImage: waiting ? "stop.circle" : "xmark.circle",
      accessibilityIdentifier: waiting
        ? "audioSources.switch.stopWaitingButton" : "audioSources.switch.cancelButton",
      isEnabled: true,
      showsProgress: false
    )
  }

  private static func makePrompt(
    _ prompt: AudioSourceSwitchPrompt?,
    names: [DeviceAddress: String]
  ) -> AudioSourcesSwitchPromptPresentation? {
    guard let prompt else { return nil }
    switch prompt {
    case .twoHostsWarning(let target, _):
      let targetName = displayName(for: target, names: names)
      return AudioSourcesSwitchPromptPresentation(
        message: L10n.audioSourcesSwitchPromptTwoHosts(targetName),
        detail: L10n.audioSourcesSwitchPromptTwoHostsDetail,
        confirmTitle: L10n.audioSourcesSwitchPromptConfirmConnectButton,
        cancelTitle: L10n.audioSourcesSwitchPromptCancelButton,
        accessibilityIdentifier: "audioSources.switch.prompt",
        messageIdentifier: "audioSources.switch.prompt.message",
        detailIdentifier: "audioSources.switch.prompt.detail",
        confirmIdentifier: "audioSources.switch.prompt.confirmButton",
        cancelIdentifier: "audioSources.switch.prompt.cancelButton"
      )
    case .disconnectFallback(let host, let target):
      let hostName = displayName(for: host, names: names)
      let targetName = displayName(for: target, names: names)
      return AudioSourcesSwitchPromptPresentation(
        message: L10n.audioSourcesSwitchPromptDisconnect(host: hostName, target: targetName),
        detail: L10n.audioSourcesSwitchPromptDisconnectDetail(hostName),
        confirmTitle: L10n.audioSourcesSwitchPromptConfirmDisconnectButton,
        cancelTitle: L10n.audioSourcesSwitchPromptCancelButton,
        accessibilityIdentifier: "audioSources.switch.prompt",
        messageIdentifier: "audioSources.switch.prompt.message",
        detailIdentifier: "audioSources.switch.prompt.detail",
        confirmIdentifier: "audioSources.switch.prompt.confirmButton",
        cancelIdentifier: "audioSources.switch.prompt.cancelButton"
      )
    }
  }

  private static func makeError(
    _ info: AudioSourceSwitchFailureInfo?,
    names: [DeviceAddress: String],
    isReady: Bool,
    isSwitching: Bool,
    isUnsupported: Bool
  ) -> AudioSourcesSwitchErrorPresentation? {
    guard let info else { return nil }
    let targetName = displayName(for: info.target, names: names)
    let headline: String
    var detail: String?
    switch info.failure {
    case .unconfirmed(.activeSourceNotTarget):
      headline = L10n.audioSourcesSwitchErrorUnconfirmed
    case .unconfirmed(.hostNotLinked):
      headline = L10n.audioSourcesSwitchErrorCouldNotConfirm
      detail = L10n.audioSourcesSwitchErrorDetailTarget(targetName)
    case .connectTimeout:
      headline = L10n.audioSourcesSwitchErrorConnectTimeout
      detail = L10n.audioSourcesSwitchGuidanceWaitingForLink(targetName)
    case .routeTimeout:
      headline = L10n.audioSourcesSwitchErrorRouteTimeout
      detail = L10n.audioSourcesSwitchErrorDetailTarget(targetName)
    case .disconnectTimeout:
      headline = L10n.audioSourcesSwitchErrorDisconnectTimeout
    case .hostListUnavailable:
      headline = L10n.audioSourcesSwitchErrorHostList
    case .activeSourceUnavailable:
      headline = L10n.audioSourcesSwitchErrorActiveSource
    case .targetNotRemembered:
      headline = L10n.audioSourcesSwitchErrorTargetNotRemembered
    case .connectionStateUnknown:
      headline = L10n.audioSourcesSwitchErrorConnectionStateUnknown
    case .routingUnsupported:
      headline = L10n.audioSourcesSwitchErrorRoutingUnsupported
      detail = L10n.audioSourcesSwitchRoutingUnsupportedDetail(targetName)
    case .unsupported:
      headline = L10n.audioSourcesSwitchErrorUnsupported
    case .busy:
      headline = L10n.audioSourcesSwitchErrorBusy
    case .notReady:
      headline = L10n.audioSourcesSwitchErrorNotReady
    case .disconnected:
      headline = L10n.audioSourcesSwitchErrorDisconnected
    case .timeout:
      headline = L10n.audioSourcesSwitchErrorTimeout
    case .malformedResponse, .deviceError, .protocolError, .unexpectedResponse, .failed:
      headline = L10n.audioSourcesSwitchErrorCouldNotConfirm
      detail = L10n.audioSourcesSwitchErrorDetailTarget(targetName)
    case .cancelled:
      headline = L10n.audioSourcesSwitchErrorCouldNotConfirm
    }
    let retryEnabled = info.isRetryable && isReady && !isSwitching && !isUnsupported
    return AudioSourcesSwitchErrorPresentation(
      headline: headline,
      detail: detail,
      retryTitle: L10n.audioSourcesSwitchRetryButton,
      cancelTitle: L10n.audioSourcesSwitchCancelButton,
      accessibilityIdentifier: "audioSources.switch.error",
      retryIdentifier: "audioSources.switch.retryButton",
      cancelIdentifier: "audioSources.switch.cancelButton",
      isRetryEnabled: retryEnabled
    )
  }

  // MARK: - Pairing presentations (QC-18)

  private static func makePairingButton(
    pairingStatus: PairingStatus,
    isReady: Bool,
    pairingUnsupported: Bool
  ) -> AudioSourcesActionPresentation {
    let disabledReason: String?
    if pairingUnsupported {
      disabledReason = L10n.pairingDisabledUnsupported
    } else if !isReady {
      disabledReason = L10n.pairingDisabledNotReady
    } else {
      switch pairingStatus.stage {
      case .idle:
        disabledReason = nil
      case .pairing:
        disabledReason = L10n.pairingDisabledAlreadyPairing
      case .starting, .canceling:
        disabledReason = L10n.pairingDisabledBusy
      case .failed:
        disabledReason = L10n.pairingDisabledFailed
      case .unsupported:
        disabledReason = L10n.pairingDisabledUnsupported
      }
    }
    return AudioSourcesActionPresentation(
      title: L10n.pairingPairNewDeviceButton,
      help: disabledReason ?? L10n.pairingPairNewDeviceHelp,
      systemImage: "plus.circle",
      accessibilityIdentifier: "audioSources.pairNewDeviceButton",
      isEnabled: disabledReason == nil,
      showsProgress: false,
      disabledReason: disabledReason
    )
  }

  private static func makePairingCancelAction(
    stage: PairingStage
  ) -> AudioSourcesActionPresentation? {
    let enabled: Bool
    let help: String
    switch stage {
    case .starting:
      enabled = false
      help = L10n.pairingCancelDisabledStarting
    case .pairing:
      enabled = true
      help = L10n.pairingCancelHelp
    case .canceling:
      enabled = false
      help = L10n.pairingCancelDisabledStopping
    case .idle, .failed, .unsupported:
      return nil
    }
    return AudioSourcesActionPresentation(
      title: L10n.pairingCancelButton,
      help: help,
      systemImage: "xmark.circle",
      accessibilityIdentifier: "pairing.cancelButton",
      isEnabled: enabled,
      showsProgress: false
    )
  }

  private static func makePairingCard(
    pairingStatus: PairingStatus
  ) -> AudioSourcesPairingCardPresentation? {
    let statusText: String
    let instructionsText: String?
    let detailText: String
    switch pairingStatus.stage {
    case .starting:
      statusText = L10n.pairingStatusStarting
      instructionsText = L10n.pairingInstructions
      detailText = L10n.pairingDetailStarting
    case .pairing:
      statusText = L10n.pairingStatusPairing
      instructionsText = L10n.pairingInstructions
      detailText = L10n.pairingDetailPairing
    case .canceling:
      statusText = L10n.pairingStatusCanceling
      instructionsText = nil
      detailText = L10n.pairingDetailCanceling
    case .idle, .failed, .unsupported:
      return nil
    }
    let cancelAction = makePairingCancelAction(stage: pairingStatus.stage)
    let valueParts = [statusText, instructionsText, detailText].compactMap { $0 }
    return AudioSourcesPairingCardPresentation(
      statusText: statusText,
      instructionsText: instructionsText,
      detailText: detailText,
      showsSpinner: true,
      cancelAction: cancelAction,
      accessibilityLabel: statusText,
      accessibilityValue: valueParts.joined(separator: ", "),
      accessibilityIdentifier: "pairing.card",
      statusIdentifier: "pairing.status",
      instructionsIdentifier: instructionsText == nil ? nil : "pairing.instructions",
      detailIdentifier: "pairing.detail",
      spinnerIdentifier: "pairing.spinner"
    )
  }

  private static func makePairingError(
    pairingStatus: PairingStatus,
    isReady: Bool
  ) -> AudioSourcesPairingErrorPresentation? {
    guard case .failed(let failure) = pairingStatus.stage else { return nil }
    let confirmedPairing = pairingStatus.confirmedPhase == .pairing
    let operation = pairingStatus.failedOperation
    let headline: String
    var detail: String?
    switch failure {
    case .unconfirmed(let reason):
      switch reason {
      case .startNotConfirmed:
        headline = L10n.pairingErrorUnconfirmedStart
        detail = L10n.pairingErrorUnconfirmedStartDetail
      case .cancelNotConfirmed:
        headline = L10n.pairingErrorUnconfirmedCancel
        detail = confirmedPairing
          ? L10n.pairingErrorUnconfirmedCancelStillPairing
          : L10n.pairingErrorUnconfirmedCancelDetail
      case .unexpectedPhase, .unexpectedConfirmation:
        if operation == .cancel {
          headline = L10n.pairingErrorUnconfirmedCancel
          detail = confirmedPairing
            ? L10n.pairingErrorUnconfirmedCancelStillPairing
            : L10n.pairingErrorUnconfirmedCancelDetail
        } else {
          headline = L10n.pairingErrorUnconfirmedStart
          detail = L10n.pairingErrorUnconfirmedStartDetail
        }
      }
    case .rejected:
      headline = L10n.pairingErrorRejected
      detail = L10n.pairingErrorRejectedDetail
    case .timeout(let failedOperation):
      switch failedOperation {
      case .start:
        headline = L10n.pairingErrorTimeoutStart
        detail = L10n.pairingErrorTimeoutStartDetail
      case .cancel:
        headline = L10n.pairingErrorTimeoutCancel
        detail = confirmedPairing
          ? L10n.pairingErrorUnconfirmedCancelStillPairing
          : L10n.pairingErrorTimeoutCancelDetail
      case .refresh:
        headline = L10n.pairingErrorTimeoutOther
        detail = L10n.pairingErrorTimeoutOtherDetail
      }
    case .disconnected:
      headline = L10n.pairingErrorDisconnected
      detail = L10n.pairingErrorDisconnectedDetail
    case .notReady:
      headline = L10n.pairingErrorNotReady
      detail = nil
    case .busy:
      headline = L10n.pairingErrorBusy
      detail = nil
    case .malformedResponse:
      headline = L10n.pairingErrorMalformed
      detail = L10n.pairingErrorMalformedDetail
    case .unexpectedResponse, .deviceError, .protocolError:
      headline = L10n.pairingErrorUnexpected
      detail = L10n.pairingErrorUnexpectedDetail
    case .unsupported, .cancelled:
      headline = L10n.pairingErrorGeneric
      detail = L10n.pairingErrorGenericDetail
    case .failed:
      headline = L10n.pairingErrorGeneric
      detail = L10n.pairingErrorGenericDetail
    }
    let retryEnabled = failure.isRetryable && isReady
    let valueParts = [headline, detail].compactMap { $0 }
    return AudioSourcesPairingErrorPresentation(
      headline: headline,
      detail: detail,
      retryTitle: L10n.pairingRetryButton,
      dismissTitle: L10n.pairingDismissButton,
      retrySystemImage: "arrow.clockwise",
      retryHelp: L10n.pairingRetryHelp,
      dismissHelp: L10n.pairingDismissHelp,
      isRetryEnabled: retryEnabled,
      isDismissEnabled: true,
      accessibilityLabel: headline,
      accessibilityValue: valueParts.joined(separator: ", "),
      accessibilityIdentifier: "pairing.error",
      retryIdentifier: "pairing.retryButton",
      dismissIdentifier: "pairing.dismissButton",
      detailIdentifier: detail == nil ? nil : "pairing.error.detail"
    )
  }
}
