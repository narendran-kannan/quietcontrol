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
}

struct AudioSourcesBadgePresentation: Equatable, Sendable {
  let title: String
  let systemImage: String
  let accessibilityIdentifier: String
}

/// Read-only presentation for one remembered host row. Actions (switch/
/// connect/disconnect) are deferred to QC-17; rows only display state markers,
/// metadata loading/failure, and a local address/name.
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
  let accessibilityLabel: String
  let accessibilityValue: String
}

struct AudioSourcesIssuePresentation: Equatable, Sendable {
  let message: String
  let accessibilityIdentifier: String
}

/// Complete read-only Audio Sources section presentation. Rows preserve the
/// snapshot's canonical address order across metadata updates.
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
    isRefreshing: Bool
  ) -> AudioSourcesPresentation {
    let snapshot = status.snapshot
    let isUnsupported = status.isUnsupported
    let hasStaleData = snapshot != nil && (status.isStale || !isReady)
    let isUnavailable = (!isReady && snapshot == nil) || isUnsupported

    let rows = makeRows(
      from: snapshot?.remembered ?? [],
      activeAddress: snapshot?.activeAddress
    )

    let activeSummaryText = makeActiveSummary(from: snapshot)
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

    let summaryParts: [String] = [
      activeSummaryText,
      statusText,
      emptyText,
      metadataLoadingText,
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
      showsLoading: showsLoading,
      isUnavailable: isUnavailable,
      isUnsupported: isUnsupported,
      isStale: hasStaleData,
      accessibilityLabel: L10n.audioSourcesAccessibilityLabel,
      accessibilityIdentifier: "section.audioSources",
      sectionAccessibilityValue: sectionAccessibilityValue
    )
  }

  private static func makeActiveSummary(from snapshot: AudioSourcesSnapshot?) -> String? {
    guard let snapshot else { return nil }
    if let active = snapshot.activeAddress {
      let host = snapshot.remembered.first { $0.address == active }
      let display: String
      if let name = host?.name, !name.isEmpty {
        display = name
      } else if let host, host.isMetadataLoaded {
        display = L10n.audioSourcesUnnamed
      } else {
        display = active.description
      }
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
    activeAddress: DeviceAddress?
  ) -> [AudioSourcesRowPresentation] {
    hosts.map { host in
      let addressText = host.address.description
      let effectiveActive = host.isActive || (activeAddress != nil && host.address == activeAddress)
      let id = addressText
      let trimmedName = host.name?.trimmingCharacters(in: .whitespacesAndNewlines)
      let nameText = (trimmedName?.isEmpty == true) ? nil : trimmedName

      let displayName: String
      if let nameText {
        displayName = nameText
      } else if host.isMetadataLoaded {
        displayName = L10n.audioSourcesUnnamed
      } else {
        displayName = addressText
      }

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

      let stateDescriptions = badges.map(\.title) + [metadataText].compactMap { $0 }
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
        accessibilityLabel: accessibilityLabel,
        accessibilityValue: accessibilityValue
      )
    }
  }
}
