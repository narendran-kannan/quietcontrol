import BmapCore
import BmapSession
import Foundation
import MacAudio

/// Pure presentation for the Mac audio row inside the Audio Sources section.
/// Shows the observed macOS default output (never inferred from headphone
/// connection), Bose candidate + match confidence, Use This Mac/Using This
/// Mac/missing/error states, recovery polling with Stop, active-source note,
/// and accessibility identifiers.
struct MacAudioPresentation: Equatable, Sendable {
  let title: String
  let accessibilityLabel: String
  let accessibilityValue: String
  let accessibilityIdentifier: String
  let defaultOutputText: String?
  let defaultOutputIdentifier: String?
  let defaultOutputDeviceName: String?
  let stateText: String?
  let stateIdentifier: String?
  let matchConfidenceText: String?
  let matchConfidenceIdentifier: String?
  let noteText: String?
  let noteIdentifier: String?
  let recoveryStatusText: String?
  let recoveryStatusIdentifier: String?
  let guidanceText: String?
  let guidanceIdentifier: String?
  let errorText: String?
  let errorIdentifier: String?
  let showsProgress: Bool
  let isUsingThisMac: Bool
  let hasBoseCandidate: Bool
  let isMissing: Bool
  let isRecovering: Bool
  let useThisMacAction: AudioSourcesActionPresentation?
  let refreshAction: AudioSourcesActionPresentation
  let openBluetoothSettingsAction: AudioSourcesActionPresentation?
  let retryAction: AudioSourcesActionPresentation?
  let stopAction: AudioSourcesActionPresentation?

  static func make(
    status: MacAudioStatus,
    sourcesSnapshot: AudioSourcesSnapshot?
  ) -> MacAudioPresentation? {
    guard !status.isEmpty else { return nil }
    let snapshot = status.snapshot
    let isUsing = status.isUsingThisMac
    let candidate = snapshot?.preferredBoseCandidate
    let match = snapshot?.boseMatch
    let hasCandidate = candidate != nil && match != nil
    let isMissing =
      snapshot != nil && !isUsing && !hasCandidate && status.failure == nil

    let defaultOutputText: String?
    if let snapshot {
      if let defaultName = snapshot.defaultOutputName {
        defaultOutputText = L10n.macAudioDefaultOutput(defaultName)
      } else {
        defaultOutputText = L10n.macAudioDefaultOutputNone
      }
    } else {
      defaultOutputText = nil
    }

    let stateText: String?
    let stateIdentifier: String?
    if isUsing {
      stateText = L10n.macAudioUsingThisMac
      stateIdentifier = "macAudio.usingThisMac"
    } else if let candidate {
      stateText = L10n.macAudioCandidate(candidate.name)
      stateIdentifier = "macAudio.candidate"
    } else if isMissing {
      stateText = L10n.macAudioUnavailable
      stateIdentifier = "macAudio.unavailable"
    } else {
      stateText = nil
      stateIdentifier = nil
    }

    let matchConfidenceText: String?
    let matchConfidenceIdentifier: String?
    if let match {
      matchConfidenceText = match.kind == .uidExact
        ? L10n.macAudioMatchUID : L10n.macAudioMatchName
      matchConfidenceIdentifier = "macAudio.matchConfidence"
    } else {
      matchConfidenceText = nil
      matchConfidenceIdentifier = nil
    }

    var recoveryStatusText: String?
    var recoveryStatusIdentifier: String?
    if status.isRecovering {
      recoveryStatusText = L10n.macAudioLookingForOutput
      recoveryStatusIdentifier = "macAudio.recoveryStatus"
    } else if case .requiresConfirmation(_, let requiredMatch) = status.recoveryResult {
      recoveryStatusText = L10n.macAudioConfirmByName(requiredMatch.deviceName)
      recoveryStatusIdentifier = "macAudio.recoveryStatus"
    } else if case .cancelled = status.recoveryResult {
      recoveryStatusText = L10n.macAudioStoppedLooking
      recoveryStatusIdentifier = "macAudio.recoveryStatus"
    } else if snapshot == nil && status.isRefreshing {
      recoveryStatusText = L10n.macAudioChecking
      recoveryStatusIdentifier = "macAudio.recoveryStatus"
    }

    let showsProgress =
      status.isRecovering || (snapshot == nil && status.isRefreshing)

    let guidanceText: String? = isMissing ? L10n.macAudioGuidanceMissing : nil
    let guidanceIdentifier: String? =
      guidanceText == nil ? nil : "macAudio.guidance"

    let errorText: String? = status.failure.map(errorCopy)
    let errorIdentifier: String? = errorText == nil ? nil : "macAudio.error"

    let noteText = activeSourceNote(sourcesSnapshot)
    let noteIdentifier: String? = noteText == nil ? nil : "macAudio.note"

    let actionsEnabled = !status.isRecovering && !status.isRefreshing
    let refreshAction = AudioSourcesActionPresentation(
      title: L10n.macAudioRefreshButton,
      help: L10n.macAudioRefreshHelp,
      systemImage: "arrow.clockwise",
      accessibilityIdentifier: "macAudio.refreshButton",
      isEnabled: actionsEnabled,
      showsProgress: status.isRefreshing
    )
    let useThisMacAction: AudioSourcesActionPresentation?
    if hasCandidate && !isUsing, let candidate {
      useThisMacAction = AudioSourcesActionPresentation(
        title: L10n.macAudioUseThisMacButton,
        help: L10n.macAudioUseThisMacHelp(candidate.name),
        systemImage: "laptopcomputer",
        accessibilityIdentifier: "macAudio.useThisMacButton",
        isEnabled: actionsEnabled,
        showsProgress: false
      )
    } else {
      useThisMacAction = nil
    }
    let openBluetoothSettingsAction: AudioSourcesActionPresentation?
    if isMissing || status.failure != nil {
      openBluetoothSettingsAction = AudioSourcesActionPresentation(
        title: L10n.macAudioOpenBluetoothSettingsButton,
        help: L10n.macAudioOpenBluetoothSettingsHelp,
        systemImage: "gearshape",
        accessibilityIdentifier: "macAudio.openBluetoothSettingsButton",
        isEnabled: true,
        showsProgress: false
      )
    } else {
      openBluetoothSettingsAction = nil
    }
    let retryAction: AudioSourcesActionPresentation?
    if isMissing || status.failure != nil {
      retryAction = AudioSourcesActionPresentation(
        title: L10n.macAudioRetryButton,
        help: L10n.macAudioRetryHelp,
        systemImage: "arrow.clockwise",
        accessibilityIdentifier: "macAudio.retryButton",
        isEnabled: actionsEnabled,
        showsProgress: false
      )
    } else {
      retryAction = nil
    }
    let stopAction: AudioSourcesActionPresentation?
    if status.isRecovering {
      stopAction = AudioSourcesActionPresentation(
        title: L10n.macAudioStopButton,
        help: L10n.macAudioStopHelp,
        systemImage: "stop.circle",
        accessibilityIdentifier: "macAudio.stopButton",
        isEnabled: true,
        showsProgress: false
      )
    } else {
      stopAction = nil
    }

    let valueParts: [String] = [
      defaultOutputText,
      stateText,
      matchConfidenceText,
      recoveryStatusText,
      guidanceText,
      errorText,
      noteText,
    ].compactMap { $0 }
    let accessibilityValue = valueParts.isEmpty
      ? L10n.macAudioAccessibilityLabel : valueParts.joined(separator: ", ")

    return MacAudioPresentation(
      title: L10n.sectionMacAudioTitle,
      accessibilityLabel: L10n.macAudioAccessibilityLabel,
      accessibilityValue: accessibilityValue,
      accessibilityIdentifier: "macAudio.row",
      defaultOutputText: defaultOutputText,
      defaultOutputIdentifier: defaultOutputText == nil ? nil : "macAudio.defaultOutput",
      defaultOutputDeviceName: snapshot?.defaultOutputName,
      stateText: stateText,
      stateIdentifier: stateIdentifier,
      matchConfidenceText: matchConfidenceText,
      matchConfidenceIdentifier: matchConfidenceIdentifier,
      noteText: noteText,
      noteIdentifier: noteIdentifier,
      recoveryStatusText: recoveryStatusText,
      recoveryStatusIdentifier: recoveryStatusIdentifier,
      guidanceText: guidanceText,
      guidanceIdentifier: guidanceIdentifier,
      errorText: errorText,
      errorIdentifier: errorIdentifier,
      showsProgress: showsProgress,
      isUsingThisMac: isUsing,
      hasBoseCandidate: hasCandidate,
      isMissing: isMissing,
      isRecovering: status.isRecovering,
      useThisMacAction: useThisMacAction,
      refreshAction: refreshAction,
      openBluetoothSettingsAction: openBluetoothSettingsAction,
      retryAction: retryAction,
      stopAction: stopAction
    )
  }

  private static func activeSourceNote(_ snapshot: AudioSourcesSnapshot?) -> String? {
    guard let snapshot else {
      return L10n.macAudioNoteUnreported
    }
    if !snapshot.activeReported {
      return L10n.macAudioNoteUnreported
    }
    if let active = snapshot.activeAddress,
      let thisMac = snapshot.thisMacAddress,
      active == thisMac
    {
      return nil
    }
    if snapshot.activeAddress != nil && snapshot.thisMacAddress == nil {
      return L10n.macAudioNoteUnreported
    }
    if snapshot.activeAddress == nil && !snapshot.auxiliaryActive
      && snapshot.thisMacAddress == nil
    {
      return L10n.macAudioNoteUnreported
    }
    return L10n.macAudioNoteOtherSource
  }

  private static func errorCopy(_ failure: MacAudioFailure) -> String {
    switch failure {
    case .enumerationFailed:
      L10n.macAudioErrorEnumeration
    case .defaultOutputReadFailed:
      L10n.macAudioErrorDefaultOutputRead
    case .defaultOutputSwitchFailed, .readBackMismatch:
      L10n.macAudioErrorSwitch
    case .deviceNotFound:
      L10n.macAudioErrorDeviceNotFound
    case .notOutputDevice:
      L10n.macAudioErrorNotOutput
    case .missingBoseOutput:
      L10n.macAudioErrorMissing
    case .cancelled:
      L10n.macAudioErrorCancelled
    case .busy:
      L10n.macAudioErrorBusy
    case .failed:
      L10n.macAudioErrorGeneric
    }
  }
}
