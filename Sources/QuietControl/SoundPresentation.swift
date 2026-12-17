import BmapCore
import BmapSession
import Foundation

/// Pure presentation for one Bass/Mid/Treble slider row. Confirmed values and
/// pending intended targets are kept strictly separate so the numeric value
/// display always reflects the last confirmed hardware read.
struct EQBandPresentation: Equatable, Sendable {
  let band: EQBand
  let id: String
  let title: String
  let systemImage: String
  let minimum: Int
  let maximum: Int
  let confirmedValue: Int?
  let confirmedText: String
  let pendingValue: Int?
  let pendingText: String?
  let isEnabled: Bool
  let accessibilityLabel: String
  let accessibilityValue: String
  let accessibilityHint: String
  let identifier: String
  let sliderIdentifier: String
  let valueIdentifier: String
  let pendingIdentifier: String
}

struct SoundActionPresentation: Equatable, Sendable {
  let title: String
  let help: String
  let systemImage: String
  let accessibilityIdentifier: String
  let isEnabled: Bool
  let showsProgress: Bool
}

struct SoundPresetPresentation: Equatable, Sendable {
  let preset: EQPreset
  let id: String
  let title: String
  let valuesText: String
  let isActive: Bool
  let isEnabled: Bool
  let isCustom: Bool
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let activeIdentifier: String
  let deleteIdentifier: String?
  let deleteHelp: String?
}

struct SoundErrorPresentation: Equatable, Sendable {
  let message: String
  let detail: String?
  let targetTitle: String?
  let retryTitle: String
  let cancelTitle: String
  let showsRetry: Bool
  let isRetryEnabled: Bool
  let showsCancel: Bool
  let accessibilityIdentifier: String
  let retryIdentifier: String
  let cancelIdentifier: String
}

/// Complete Sound section presentation derived from `EQStatus` and the local
/// custom preset list.
struct SoundPresentation: Equatable, Sendable {
  let title: String
  let bands: [EQBandPresentation]
  let presets: [SoundPresetPresentation]
  let refresh: SoundActionPresentation
  let resetFlat: SoundActionPresentation
  let savePreset: SoundActionPresentation
  let statusText: String?
  let statusIdentifier: String?
  let showsLoading: Bool
  let isUnavailable: Bool
  let isUnsupported: Bool
  let isApplying: Bool
  let pendingOperation: EQAdjustment?
  let error: SoundErrorPresentation?
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let unavailableIdentifier: String
  let loadingIdentifier: String

  static func make(
    status: EQStatus,
    customPresets: [CustomEQPreset] = [],
    isReady: Bool,
    isRefreshing: Bool
  ) -> SoundPresentation {
    let profile = status.profile
    let isUnsupported = status.isUnsupported
    let freshConfirmed =
      isReady && !status.isStale && status.failure == nil && !status.isUnsupported
      && profile != nil && !status.isApplying && !isRefreshing
    let canEdit = freshConfirmed
    let activeProfile: EQProfile? = {
      guard isReady, !status.isStale, status.failure == nil, !status.isUnsupported else {
        return nil
      }
      return profile
    }()

    let activeBuiltIn = activeProfile.flatMap(EQPresetLogic.activeBuiltIn)
    let activeCustom = activeProfile.flatMap {
      EQPresetLogic.activeCustom(for: $0, customPresets: customPresets)
    }

    let bands = EQBand.allCases.map { band -> EQBandPresentation in
      let level = profile?[band]
      let minValue = Int(level?.min ?? Int8(BmapValidation.validEQRange.lowerBound))
      let maxValue = Int(level?.max ?? Int8(BmapValidation.validEQRange.upperBound))
      let confirmedValue = level.map { Int($0.current) }
      let confirmedText = confirmedValue.map(EQValueFormatter.format) ?? L10n.eqValueUnknown
      let title = bandTitle(band)
      let pendingValue = status.isApplying ? status.pendingTargets[band] : nil
      let showsPending = pendingValue != nil && pendingValue != confirmedValue
      let pendingText = showsPending ? L10n.eqPending(EQValueFormatter.format(pendingValue!)) : nil
      let accessibilityLabel: String
      if let pendingText {
        accessibilityLabel = L10n.eqBandPendingAccessibility(
          title: title, confirmed: confirmedText, pending: pendingText)
      } else if confirmedValue != nil {
        accessibilityLabel = L10n.eqBandAccessibility(title: title, value: confirmedText)
      } else {
        accessibilityLabel = L10n.eqBandAccessibility(
          title: title, value: L10n.eqValueUnknown)
      }
      let id = band.description
      return EQBandPresentation(
        band: band,
        id: id,
        title: title,
        systemImage: bandSystemImage(band),
        minimum: minValue,
        maximum: maxValue,
        confirmedValue: confirmedValue,
        confirmedText: confirmedText,
        pendingValue: showsPending ? pendingValue : nil,
        pendingText: pendingText,
        isEnabled: canEdit,
        accessibilityLabel: accessibilityLabel,
        accessibilityValue: confirmedText,
        accessibilityHint: L10n.eqBandHint(title),
        identifier: "eq.band.\(id)",
        sliderIdentifier: "eq.slider.\(id)",
        valueIdentifier: "eq.value.\(id)",
        pendingIdentifier: "eq.pending.\(id)"
      )
    }

    var presets: [SoundPresetPresentation] = []
    for builtIn in BuiltInEQPreset.allCases {
      let preset = EQPreset.builtIn(builtIn)
      presets.append(
        makePreset(
          preset: preset,
          title: builtIn.displayName,
          isActive: activeBuiltIn == builtIn && activeCustom == nil,
          isEnabled: canEdit
        )
      )
    }
    for custom in customPresets {
      let preset = EQPreset.custom(custom)
      presets.append(
        makePreset(
          preset: preset,
          title: custom.name,
          isActive: activeCustom?.id == custom.id,
          isEnabled: canEdit
        )
      )
    }

    let refresh = SoundActionPresentation(
      title: L10n.eqRefreshButton,
      help: L10n.eqRefreshHelp,
      systemImage: "arrow.clockwise",
      accessibilityIdentifier: "eq.refreshButton",
      isEnabled: isReady && !isRefreshing && !status.isApplying,
      showsProgress: isRefreshing
    )

    let resetFlat = SoundActionPresentation(
      title: L10n.eqResetFlatButton,
      help: L10n.eqResetFlatHelp,
      systemImage: "arrow.counterclockwise",
      accessibilityIdentifier: "eq.resetFlatButton",
      isEnabled: canEdit,
      showsProgress: false
    )

    let savePreset = SoundActionPresentation(
      title: L10n.eqSavePresetButton,
      help: L10n.eqSavePresetHelp,
      systemImage: "plus",
      accessibilityIdentifier: "eq.savePresetButton",
      isEnabled: canEdit,
      showsProgress: false
    )

    let showsLoading =
      isReady && isRefreshing && (profile == nil || status.isStale || status.failure != nil)

    let unavailableText: String? = {
      if status.isUnsupported { return L10n.eqUnavailable }
      if !isReady { return L10n.eqNotConnected }
      if status.failure != nil { return L10n.eqUnavailable }
      if status.isStale || profile == nil {
        return showsLoading ? nil : L10n.eqUnavailable
      }
      return nil
    }()

    let statusText: String?
    let statusIdentifier: String?
    if showsLoading {
      statusText = L10n.eqLoading
      statusIdentifier = "eq.loading"
    } else if let unavailableText {
      statusText = unavailableText
      statusIdentifier = "eq.unavailable"
    } else if status.isApplying {
      statusText = L10n.eqApplying
      statusIdentifier = "eq.applying"
    } else {
      statusText = nil
      statusIdentifier = nil
    }

    let isUnavailable = unavailableText != nil

    let error: SoundErrorPresentation? = {
      if let setFailure = status.setFailure {
        if case .smartEQ = setFailure.operation {
          // Smart EQ failures render in the Smart EQ status/error row (QC-23).
          return nil
        }
        let message = message(for: setFailure.failure)
        let targetTitle = operationTitle(setFailure.operation)
        let reason = failureDescription(setFailure.failure)
        let retryEnabled =
          isReady && !status.isApplying && !isRefreshing && !status.isUnsupported
          && !status.isStale && setFailure.isRetryable
        return SoundErrorPresentation(
          message: message,
          detail: L10n.eqErrorDetail(target: targetTitle, reason: reason),
          targetTitle: targetTitle,
          retryTitle: L10n.eqRetryButton,
          cancelTitle: L10n.eqCancelButton,
          showsRetry: true,
          isRetryEnabled: retryEnabled,
          showsCancel: true,
          accessibilityIdentifier: "eq.error",
          retryIdentifier: "eq.retryButton",
          cancelIdentifier: "eq.cancelButton"
        )
      }
      if isReady, let failure = status.failure, !status.isUnsupported,
        !failure.isUnsupported
      {
        return SoundErrorPresentation(
          message: L10n.eqReadError,
          detail: failureDescription(failure),
          targetTitle: nil,
          retryTitle: L10n.eqRetryButton,
          cancelTitle: L10n.eqCancelButton,
          showsRetry: true,
          isRetryEnabled: isReady && !status.isApplying && !isRefreshing
            && failure.isRetryable,
          showsCancel: true,
          accessibilityIdentifier: "eq.error",
          retryIdentifier: "eq.retryButton",
          cancelIdentifier: "eq.cancelButton"
        )
      }
      return nil
    }()

    let summary: String
    if let error {
      summary = error.message
    } else if let statusText, statusIdentifier == "eq.unavailable" {
      summary = statusText
    } else if let profile {
      summary = EQBand.allCases.compactMap { band -> String? in
        guard let level = profile[band] else { return nil }
        return "\(bandTitle(band)) \(EQValueFormatter.format(Int(level.current)))"
      }.joined(separator: ", ")
    } else if let statusText {
      summary = statusText
    } else {
      summary = L10n.eqUnavailable
    }

    return SoundPresentation(
      title: L10n.soundTitle,
      bands: bands,
      presets: presets,
      refresh: refresh,
      resetFlat: resetFlat,
      savePreset: savePreset,
      statusText: statusText,
      statusIdentifier: statusIdentifier,
      showsLoading: showsLoading,
      isUnavailable: isUnavailable,
      isUnsupported: isUnsupported,
      isApplying: status.isApplying,
      pendingOperation: status.pendingOperation,
      error: error,
      accessibilityLabel: L10n.eqSectionAccessibility(summary),
      accessibilityIdentifier: "section.sound",
      unavailableIdentifier: "eq.unavailable",
      loadingIdentifier: "eq.loading"
    )
  }

  private static func makePreset(
    preset: EQPreset,
    title: String,
    isActive: Bool,
    isEnabled: Bool
  ) -> SoundPresetPresentation {
    let id = preset.id
    let valuesText = preset.values.map(EQValueFormatter.format).joined(separator: " / ")
    let stateText = isActive ? L10n.eqPresetSelected : L10n.eqPresetNotSelected
    var deleteIdentifier: String?
    var deleteHelp: String?
    if case .custom = preset {
      deleteIdentifier = "eq.preset.delete.\(id)"
      deleteHelp = L10n.eqPresetDeleteHelp(title)
    }
    return SoundPresetPresentation(
      preset: preset,
      id: id,
      title: title,
      valuesText: valuesText,
      isActive: isActive,
      isEnabled: isEnabled,
      isCustom: !preset.isBuiltIn,
      accessibilityLabel: L10n.eqPresetAccessibility(
        title: title, values: valuesText, state: stateText),
      accessibilityIdentifier: "eq.preset.\(id)",
      activeIdentifier: "eq.preset.active.\(id)",
      deleteIdentifier: deleteIdentifier,
      deleteHelp: deleteHelp
    )
  }

  static func bandTitle(_ band: EQBand) -> String {
    switch band {
    case .bass: L10n.eqBandBass
    case .mid: L10n.eqBandMid
    case .treble: L10n.eqBandTreble
    }
  }

  static func bandSystemImage(_ band: EQBand) -> String {
    switch band {
    case .bass: "speaker.wave.1"
    case .mid: "speaker.wave.2"
    case .treble: "speaker.wave.3"
    }
  }

  static func operationTitle(_ operation: EQAdjustment) -> String {
    switch operation {
    case .band(let band, let value):
      return "\(bandTitle(band)) \(EQValueFormatter.format(value))"
    case .preset(let preset):
      return preset.displayName
    case .smartEQ(let preset):
      return preset.displayName
    case .resetFlat:
      return L10n.eqPresetFlat
    case .ruleRestore:
      return L10n.eqRuleRestoreTitle
    }
  }

  static func message(for failure: EQFailure) -> String {
    switch failure {
    case .partialApply(_, _, let inner):
      return message(for: inner)
    case .outOfRange, .invalidValue, .invalidBand, .deviceError, .protocolError:
      return L10n.eqRejected
    case .notReady, .unsupported:
      return L10n.eqUnavailable
    case .timeout, .busy, .disconnected, .cancelled, .malformedResponse,
      .unexpectedResponse, .echoMismatch, .readBackMismatch, .siblingBandChanged, .failed:
      return L10n.eqUnconfirmed
    }
  }

  static func failureDescription(_ failure: EQFailure) -> String {
    switch failure {
    case .notReady:
      return L10n.eqFailureNotReady
    case .disconnected:
      return L10n.eqFailureDisconnected
    case .cancelled:
      return L10n.eqFailureCancelled
    case .timeout:
      return L10n.eqFailureTimeout
    case .busy:
      return L10n.eqFailureBusy
    case .unsupported:
      return L10n.eqFailureUnsupported
    case .invalidValue(let value):
      return L10n.eqFailureInvalidValue(value)
    case .invalidBand(let band):
      return L10n.eqFailureInvalidBand(Int(band))
    case .outOfRange(let band, let value, let min, let max):
      return L10n.eqFailureOutOfRange(
        title: bandTitle(band),
        value: EQValueFormatter.format(value),
        range: EQValueFormatter.range(min: min, max: max)
      )
    case .malformedResponse:
      return L10n.eqFailureMalformedResponse
    case .deviceError(let detail):
      return L10n.eqFailureDeviceError(detail)
    case .protocolError(let detail):
      return L10n.eqFailureProtocolError(detail)
    case .unexpectedResponse(let detail):
      return L10n.eqFailureUnexpectedResponse(detail)
    case .echoMismatch:
      return L10n.eqFailureEchoMismatch
    case .readBackMismatch(let band, let expected, let actual):
      return L10n.eqFailureReadBackMismatch(
        band: bandTitle(band),
        expected: EQValueFormatter.format(expected),
        actual: EQValueFormatter.format(actual)
      )
    case .siblingBandChanged(let band, let expected, let actual):
      return L10n.eqFailureSiblingChanged(
        band: bandTitle(band),
        expected: EQValueFormatter.format(expected),
        actual: EQValueFormatter.format(actual)
      )
    case .partialApply(let failedBand, _, let inner):
      return L10n.eqFailurePartialApply(
        band: bandTitle(failedBand), reason: failureDescription(inner))
    case .failed(let detail):
      return L10n.eqFailureFailed(detail)
    }
  }

  static func presetErrorMessage(_ error: CustomEQPresetValidationError) -> String {
    switch error {
    case .emptyName: L10n.eqPresetNameEmpty
    case .nameTooLong: L10n.eqPresetNameTooLong
    case .invalidValues: L10n.eqPresetInvalidValues
    case .duplicateName: L10n.eqPresetNameDuplicate
    case .unavailable: L10n.eqUnavailable
    case .storageFailed: L10n.eqPresetSaveFailed
    }
  }
}
