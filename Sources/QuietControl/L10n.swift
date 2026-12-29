import Foundation

/// Small localization helper so user-visible copy lives in
/// `Resources/en.lproj/Localizable.strings` rather than being scattered through
/// views and presentation models.
///
/// Lookup order:
/// 1. `Bundle.main` (the assembled `.app` bundle or Xcode app target with
///    `Contents/Resources/en.lproj`);
/// 2. `Bundle.module` under SwiftPM (SwiftPM's `QuietControl_QuietControl.bundle`,
///    used by tests and by `swift run` without a hand-assembled app bundle).
///    Xcode app targets copy `en.lproj/Localizable.strings` into the main bundle
///    and do not generate a `Bundle.module` accessor.
///
/// Unknown keys fall back to the key itself so tests can catch missing copy.
enum L10n {
  static func string(_ key: String) -> String {
    let main = Bundle.main.localizedString(forKey: key, value: nil, table: "Localizable")
    if main != key, !main.isEmpty {
      return main
    }
    #if SWIFT_PACKAGE
      let module = Bundle.module.localizedString(forKey: key, value: nil, table: "Localizable")
      if module != key, !module.isEmpty {
        return module
      }
    #endif
    return key
  }

  static func format(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: string(key), locale: Locale.current, arguments: arguments)
  }

  // MARK: App / panel

  static var appName: String { string("app.name") }
  static var panelAccessibilityLabel: String { string("panel.accessibilityLabel") }

  // MARK: Header

  static var headerFallbackTitle: String { string("header.fallbackTitle") }
  static var headerStatusReady: String { string("header.status.ready") }
  static var headerStatusIdle: String { string("header.status.idle") }
  static var headerStatusConnecting: String { string("header.status.connecting") }
  static var headerStatusHeadphonesNotFound: String {
    string("header.status.headphonesNotFound")
  }
  static var headerStatusBluetoothUnavailable: String {
    string("header.status.bluetoothUnavailable")
  }
  static var headerDisconnectButton: String { string("header.disconnectButton") }
  static var headerDisconnectHelp: String { string("header.disconnectHelp") }
  static var headerRefreshButton: String { string("header.refreshButton") }
  static var headerRefreshHelp: String { string("header.refreshHelp") }
  static var headerConnectButton: String { string("header.connectButton") }
  static var headerConnectHelp: String { string("header.connectHelp") }
  static var headerRetryButton: String { string("header.retryButton") }
  static var headerRetryHelp: String { string("header.retryHelp") }
  static var headerCancelButton: String { string("header.cancelButton") }
  static var headerCancelHelp: String { string("header.cancelHelp") }
  static var headerOpenBluetoothSettingsHelp: String {
    string("header.openBluetoothSettingsHelp")
  }

  static func headerFirmware(_ firmware: String) -> String {
    format("header.firmwareFormat", firmware)
  }

  static func headerSubtitle(model: String, firmware: String) -> String {
    format("header.subtitleFormat", model, firmware)
  }

  static func headerReconnectingStatus(attempt: Int) -> String {
    format("header.status.reconnectingFormat", attempt)
  }

  static func headerTimedOutStatus(operation: String) -> String {
    format("header.status.timedOutFormat", operation)
  }

  static func headerFailedConnectionStatus(detail: String) -> String {
    format("header.status.failedConnectionFormat", detail)
  }

  static func headerFailedProbeStatus(detail: String) -> String {
    format("header.status.failedProbeFormat", detail)
  }

  static func headerFailedProtocolStatus(detail: String) -> String {
    format("header.status.failedProtocolFormat", detail)
  }

  static func headerFailedUnexpectedStatus(detail: String) -> String {
    format("header.status.failedUnexpectedFormat", detail)
  }

  static func headerReadyAccessibility(name: String, model: String, firmware: String) -> String {
    format("header.readyAccessibilityFormat", name, model, firmware)
  }

  static func headerNotReadyAccessibility(title: String, status: String) -> String {
    format("header.notReadyAccessibilityFormat", title, status)
  }

  // MARK: Battery

  static var batteryUnknown: String { string("battery.unknown") }
  static var batteryUnavailable: String { string("battery.unavailable") }
  static var batteryLevelUnknown: String { string("battery.levelUnknown") }
  static var batteryLow: String { string("battery.low") }
  static var batteryNoRecentReading: String { string("battery.noRecentReading") }
  static var batteryAccessibilityUnknown: String { string("battery.accessibilityUnknown") }
  static var batteryAccessibilityUnavailable: String { string("battery.accessibilityUnavailable") }

  static func batteryPercent(_ percent: Int) -> String {
    format("battery.percentFormat", percent)
  }

  static func batteryUnavailableWithReason(_ reason: String) -> String {
    format("battery.unavailableWithReasonFormat", reason)
  }

  static func batteryHelpKnown(_ percentText: String) -> String {
    format("battery.helpKnownFormat", percentText)
  }

  static func batteryLastKnown(_ percentText: String) -> String {
    format("battery.lastKnownFormat", percentText)
  }

  static func batteryLastKnownAt(_ percentText: String, time: String) -> String {
    format("battery.lastKnownAtFormat", percentText, time)
  }

  static func batteryUpdated(_ time: String) -> String {
    format("battery.updatedFormat", time)
  }

  static func batteryRemainingMinutes(_ minutes: Int) -> String {
    format("battery.remainingMinutesFormat", minutes)
  }

  static func batteryRemainingHours(_ hours: Int) -> String {
    format("battery.remainingHoursFormat", hours)
  }

  static func batteryRemainingHoursMinutes(_ hours: Int, _ minutes: Int) -> String {
    format("battery.remainingHoursMinutesFormat", hours, minutes)
  }

  static func batteryAccessibilityKnown(_ percentText: String) -> String {
    format("battery.accessibilityKnownFormat", percentText)
  }

  static func batteryAccessibilityKnownLow(_ percentText: String) -> String {
    format("battery.accessibilityKnownLowFormat", percentText)
  }

  static func batteryAccessibilityKnownRemaining(_ percentText: String, remaining: String)
    -> String
  {
    format("battery.accessibilityKnownRemainingFormat", percentText, remaining)
  }

  static func batteryAccessibilityKnownRemainingLow(
    _ percentText: String, remaining: String
  ) -> String {
    format("battery.accessibilityKnownRemainingLowFormat", percentText, remaining)
  }

  static func batteryAccessibilityUpdated(_ base: String, time: String) -> String {
    format("battery.accessibilityUpdatedFormat", base, time)
  }

  static func batteryAccessibilityUnavailableReason(_ base: String, reason: String) -> String {
    format("battery.accessibilityUnavailableReasonFormat", base, reason)
  }

  static func batteryAccessibilityLastKnown(_ base: String, percentText: String) -> String {
    format("battery.accessibilityLastKnownFormat", base, percentText)
  }

  static func batteryAccessibilityLastKnownAt(
    _ base: String, percentText: String, time: String
  ) -> String {
    format("battery.accessibilityLastKnownAtFormat", base, percentText, time)
  }

  static var batteryFailureNotReady: String { string("battery.failure.notReady") }
  static var batteryFailureTimeout: String { string("battery.failure.timeout") }
  static var batteryFailureCancelled: String { string("battery.failure.cancelled") }
  static var batteryFailureDisconnected: String { string("battery.failure.disconnected") }
  static var batteryFailureMalformedResponse: String {
    string("battery.failure.malformedResponse")
  }

  static func batteryFailureProtocolError(_ detail: String) -> String {
    format("battery.failure.protocolErrorFormat", detail)
  }

  static func batteryFailureFailed(_ detail: String) -> String {
    format("battery.failure.failedFormat", detail)
  }

  // MARK: Battery components and charging (QC-20)

  static var batteryComponentRight: String { string("battery.component.right") }
  static var batteryComponentLeft: String { string("battery.component.left") }
  static var batteryComponentCase: String { string("battery.component.case") }
  static var batteryComponentCombined: String { string("battery.component.combined") }
  static func batteryComponentOther(_ component: Int) -> String {
    format("battery.component.otherFormat", component)
  }

  static func batteryComponentKnown(label: String, value: String) -> String {
    format("battery.component.accessibilityKnownFormat", label, value)
  }

  static func batteryComponentKnownLow(label: String, value: String) -> String {
    format("battery.component.accessibilityKnownLowFormat", label, value)
  }

  static func batteryComponentUnknown(label: String) -> String {
    format("battery.component.accessibilityUnknownFormat", label)
  }

  static func batteryComponentHelpKnown(label: String, value: String) -> String {
    format("battery.component.helpKnownFormat", label, value)
  }

  static func batteryComponentHelpKnownRemaining(
    label: String,
    value: String,
    remaining: String
  ) -> String {
    format("battery.component.helpKnownRemainingFormat", label, value, remaining)
  }

  static var batteryChargingCableConnected: String {
    string("battery.charging.cableConnected")
  }
  static var batteryChargingOnBattery: String {
    string("battery.charging.onBattery")
  }
  static var batteryChargingCableAccessibility: String {
    string("battery.charging.accessibilityCableConnected")
  }
  static var batteryChargingOnBatteryAccessibility: String {
    string("battery.charging.accessibilityOnBattery")
  }
  static var batteryChargingCableHelp: String {
    string("battery.charging.helpCableConnected")
  }
  static var batteryChargingOnBatteryHelp: String {
    string("battery.charging.helpOnBattery")
  }

  // MARK: Menu bar

  static func menuBarAccessibilityStatus(_ status: String) -> String {
    format("menubar.accessibilityStatusFormat", status)
  }

  static func menuBarAccessibilityReadyKnown(_ percentText: String) -> String {
    format("menubar.accessibilityReadyKnownFormat", percentText)
  }

  static func menuBarAccessibilityReadyLow(_ percentText: String) -> String {
    format("menubar.accessibilityReadyLowFormat", percentText)
  }

  static var menuBarAccessibilityReadyUnknown: String {
    string("menubar.accessibilityReadyUnknown")
  }

  static var menuBarAccessibilityReadyUnavailable: String {
    string("menubar.accessibilityReadyUnavailable")
  }

  // MARK: Onboarding

  static var onboardingIdleTitle: String { string("onboarding.idle.title") }
  static var onboardingIdleMessage: String { string("onboarding.idle.message") }
  static var onboardingConnectingTitle: String { string("onboarding.connecting.title") }
  static var onboardingConnectingMessage: String { string("onboarding.connecting.message") }
  static var onboardingReconnectingTitle: String { string("onboarding.reconnecting.title") }
  static var onboardingReconnectingGuidance: String { string("onboarding.reconnecting.guidance") }
  static var onboardingBluetoothOffTitle: String { string("onboarding.bluetoothOff.title") }
  static var onboardingBluetoothOffMessage: String { string("onboarding.bluetoothOff.message") }
  static var onboardingBluetoothOffGuidance: String { string("onboarding.bluetoothOff.guidance") }
  static var onboardingBluetoothUnauthorizedTitle: String {
    string("onboarding.bluetoothUnauthorized.title")
  }
  static var onboardingBluetoothUnauthorizedMessage: String {
    string("onboarding.bluetoothUnauthorized.message")
  }
  static var onboardingBluetoothUnauthorizedGuidance: String {
    string("onboarding.bluetoothUnauthorized.guidance")
  }
  static var onboardingBluetoothUnsupportedTitle: String {
    string("onboarding.bluetoothUnsupported.title")
  }
  static var onboardingBluetoothUnsupportedMessage: String {
    string("onboarding.bluetoothUnsupported.message")
  }
  static var onboardingBluetoothUnsupportedGuidance: String {
    string("onboarding.bluetoothUnsupported.guidance")
  }
  static var onboardingBluetoothUnavailableTitle: String {
    string("onboarding.bluetoothUnavailable.title")
  }
  static var onboardingBluetoothUnavailableGuidance: String {
    string("onboarding.bluetoothUnavailable.guidance")
  }
  static var onboardingNotFoundTitle: String { string("onboarding.notFound.title") }
  static var onboardingNotFoundMessage: String { string("onboarding.notFound.message") }
  static var onboardingNotFoundGuidance: String { string("onboarding.notFound.guidance") }
  static var onboardingTimeoutTitle: String { string("onboarding.timeout.title") }
  static var onboardingTimeoutGuidance: String { string("onboarding.timeout.guidance") }
  static var onboardingFailedConnectionTitle: String {
    string("onboarding.failed.connection.title")
  }
  static var onboardingFailedConnectionGuidance: String {
    string("onboarding.failed.connection.guidance")
  }
  static var onboardingFailedProbeTitle: String { string("onboarding.failed.probe.title") }
  static var onboardingFailedProbeGuidance: String { string("onboarding.failed.probe.guidance") }
  static var onboardingFailedProtocolTitle: String { string("onboarding.failed.protocol.title") }
  static var onboardingFailedProtocolGuidance: String {
    string("onboarding.failed.protocol.guidance")
  }
  static var onboardingFailedUnexpectedTitle: String { string("onboarding.failed.unexpected.title") }
  static var onboardingFailedUnexpectedGuidance: String {
    string("onboarding.failed.unexpected.guidance")
  }
  static var onboardingReadyTitle: String { string("onboarding.ready.title") }
  static var onboardingRetryButton: String { string("onboarding.retryButton") }
  static var onboardingRetryHelp: String { string("onboarding.retryHelp") }
  static var onboardingRetryDisabledHint: String { string("onboarding.retryDisabledHint") }
  static var onboardingOpenBluetoothSettingsButton: String {
    string("onboarding.openBluetoothSettingsButton")
  }
  static var onboardingProgressAccessibilityLabel: String {
    string("onboarding.progressAccessibilityLabel")
  }

  static func onboardingReconnectingMessage(attempt: Int) -> String {
    format("onboarding.reconnecting.messageFormat", attempt)
  }

  static func onboardingBluetoothUnavailableMessage(detail: String) -> String {
    format("onboarding.bluetoothUnavailable.messageFormat", detail)
  }

  static func onboardingTimeoutMessage(operation: String) -> String {
    format("onboarding.timeout.messageFormat", operation)
  }

  static func onboardingFailedConnectionMessage(detail: String) -> String {
    format("onboarding.failed.connection.messageFormat", detail)
  }

  static func onboardingFailedProbeMessage(detail: String) -> String {
    format("onboarding.failed.probe.messageFormat", detail)
  }

  static func onboardingFailedProtocolMessage(detail: String) -> String {
    format("onboarding.failed.protocol.messageFormat", detail)
  }

  static func onboardingFailedUnexpectedMessage(detail: String) -> String {
    format("onboarding.failed.unexpected.messageFormat", detail)
  }

  static func onboardingReadyMessage(deviceName: String) -> String {
    format("onboarding.ready.messageFormat", deviceName)
  }

  // MARK: Listening Mode (QC-12)

  static var listeningModeTitle: String { string("section.listeningMode.title") }
  static var listeningModeRefreshButton: String { string("listeningMode.refreshButton") }
  static var listeningModeRefreshHelp: String { string("listeningMode.refreshHelp") }
  static var listeningModeQuietTitle: String { string("listeningMode.quiet.title") }
  static var listeningModeQuietDescription: String {
    string("listeningMode.quiet.description")
  }
  static var listeningModeAwareTitle: String { string("listeningMode.aware.title") }
  static var listeningModeAwareDescription: String {
    string("listeningMode.aware.description")
  }
  static var listeningModeImmersionTitle: String { string("listeningMode.immersion.title") }
  static var listeningModeImmersionDescription: String {
    string("listeningMode.immersion.description")
  }
  static var listeningModeModifiedBanner: String { string("listeningMode.modifiedBanner") }
  static var listeningModeLoading: String { string("listeningMode.loading") }
  static var listeningModeUnavailable: String { string("listeningMode.unavailable") }
  static var listeningModeNotConnected: String { string("listeningMode.notConnected") }
  static var listeningModeSwitchError: String { string("listeningMode.switchError") }
  static var listeningModeReadError: String { string("listeningMode.readError") }
  static var listeningModeRetryButton: String { string("listeningMode.retryButton") }
  static var listeningModeRetryHelp: String { string("listeningMode.retryHelp") }
  static var listeningModeCancelButton: String { string("listeningMode.cancelButton") }
  static var listeningModeCancelHelp: String { string("listeningMode.cancelHelp") }
  static var listeningModeRowStateSelected: String { string("listeningMode.rowStateSelected") }
  static var listeningModeRowStateSwitching: String { string("listeningMode.rowStateSwitching") }
  static var listeningModeRowStateUnavailable: String {
    string("listeningMode.rowStateUnavailable")
  }
  static var listeningModeRowStateNotSelected: String {
    string("listeningMode.rowStateNotSelected")
  }

  static func listeningModeOtherPresetBanner(_ label: String) -> String {
    format("listeningMode.otherPresetBannerFormat", label)
  }

  static func listeningModeFailureNotReady() -> String { string("listeningMode.failure.notReady") }
  static func listeningModeFailureInProgress() -> String {
    string("listeningMode.failure.inProgress")
  }
  static func listeningModeFailureInvalidMode() -> String {
    string("listeningMode.failure.invalidMode")
  }
  static func listeningModeFailureTimeout() -> String { string("listeningMode.failure.timeout") }
  static func listeningModeFailureCancelled() -> String { string("listeningMode.failure.cancelled") }
  static func listeningModeFailureDisconnected() -> String {
    string("listeningMode.failure.disconnected")
  }
  static func listeningModeFailureMalformedResponse() -> String {
    string("listeningMode.failure.malformedResponse")
  }
  static func listeningModeFailureDeviceError(_ detail: String) -> String {
    format("listeningMode.failure.deviceErrorFormat", detail)
  }
  static func listeningModeFailureUnexpectedResponse(_ detail: String) -> String {
    format("listeningMode.failure.unexpectedResponseFormat", detail)
  }
  static func listeningModeFailureMismatched(requested: Int, actual: Int) -> String {
    format("listeningMode.failure.mismatchedFormat", actual, requested)
  }
  static func listeningModeFailureFailed(_ detail: String) -> String {
    format("listeningMode.failure.failedFormat", detail)
  }
  static func listeningModeRowAccessibility(
    title: String, description: String, state: String
  ) -> String {
    format("listeningMode.rowAccessibilityFormat", title, description, state)
  }
  static func listeningModeRowHint(_ title: String) -> String {
    format("listeningMode.rowHintFormat", title)
  }
  static func listeningModeSwitchingSpinner(_ title: String) -> String {
    format("listeningMode.switchingSpinnerFormat", title)
  }
  static func listeningModeConfirmedCheckmark(_ title: String) -> String {
    format("listeningMode.confirmedCheckmarkFormat", title)
  }
  static func listeningModeSectionAccessibility(_ status: String) -> String {
    format("listeningMode.sectionAccessibilityFormat", status)
  }
  static func listeningModeErrorDetail(target: String, reason: String) -> String {
    format("listeningMode.errorDetailFormat", target, reason)
  }

  // MARK: Immersive Audio (QC-14)

  static var immersiveTitle: String { string("immersiveAudio.title") }
  static var immersiveStill: String { string("immersiveAudio.still") }
  static var immersiveMotion: String { string("immersiveAudio.motion") }
  static var immersiveUnavailable: String { string("immersiveAudio.unavailable") }
  static var immersiveRejected: String { string("immersiveAudio.rejected") }
  static var immersiveUnconfirmed: String { string("immersiveAudio.unconfirmed") }
  static var immersiveRetryButton: String { string("immersiveAudio.retryButton") }
  static var immersiveRetryHelp: String { string("immersiveAudio.retryHelp") }
  static var immersiveCancelButton: String { string("immersiveAudio.cancelButton") }
  static var immersiveCancelHelp: String { string("immersiveAudio.cancelHelp") }
  static var immersiveSegmentSelected: String { string("immersiveAudio.segmentSelected") }
  static var immersiveSegmentNotSelected: String { string("immersiveAudio.segmentNotSelected") }
  static var immersiveSegmentSwitching: String { string("immersiveAudio.segmentSwitching") }

  static func immersiveModifiedBanner(_ setting: String) -> String {
    format("immersiveAudio.modifiedBannerFormat", setting)
  }

  static func immersiveErrorDetail(target: String, reason: String) -> String {
    format("immersiveAudio.errorDetailFormat", target, reason)
  }

  static func immersiveSegmentAccessibility(label: String, state: String) -> String {
    format("immersiveAudio.segmentAccessibilityFormat", label, state)
  }

  static func immersivePendingAccessibility(_ label: String) -> String {
    format("immersiveAudio.pendingAccessibilityFormat", label)
  }

  static func immersiveSectionAccessibility(_ status: String) -> String {
    format("immersiveAudio.sectionAccessibilityFormat", status)
  }

  static var immersiveFailureNotReady: String { string("immersiveAudio.failure.notReady") }
  static var immersiveFailureDisconnected: String { string("immersiveAudio.failure.disconnected") }
  static var immersiveFailureCancelled: String { string("immersiveAudio.failure.cancelled") }
  static var immersiveFailureTimeout: String { string("immersiveAudio.failure.timeout") }
  static var immersiveFailureBusy: String { string("immersiveAudio.failure.busy") }
  static var immersiveFailureUnsupportedPath: String {
    string("immersiveAudio.failure.unsupportedPath")
  }
  static var immersiveFailureWritesDisabled: String {
    string("immersiveAudio.failure.writesDisabled")
  }
  static var immersiveFailureNotInImmersion: String {
    string("immersiveAudio.failure.notInImmersion")
  }
  static var immersiveFailureMalformedResponse: String {
    string("immersiveAudio.failure.malformedResponse")
  }
  static var immersiveFailureEchoMismatch: String {
    string("immersiveAudio.failure.echoMismatch")
  }

  static func immersiveFailureAutoCNC(_ value: Int) -> String {
    format("immersiveAudio.failure.autoCNCActiveFormat", value)
  }

  static func immersiveFailureInvalidTarget(_ value: Int) -> String {
    format("immersiveAudio.failure.invalidTargetFormat", value)
  }

  static func immersiveFailureInvalidPayloadLength(field: String, actual: Int, expected: Int)
    -> String
  {
    format("immersiveAudio.failure.invalidPayloadLengthFormat", field, actual, expected)
  }

  static func immersiveFailureUnsupportedSpatial(_ value: Int) -> String {
    format("immersiveAudio.failure.unsupportedSpatialValueFormat", value)
  }

  static func immersiveFailureReadBackMismatch(expected: String, actual: String) -> String {
    format("immersiveAudio.failure.readBackMismatchFormat", actual, expected)
  }

  static func immersiveFailureProtectedField(field: String, expected: Int, actual: Int) -> String {
    format("immersiveAudio.failure.protectedFieldChangedFormat", field, expected, actual)
  }

  static func immersiveFailureModeChanged(_ actual: String) -> String {
    format("immersiveAudio.failure.modeChangedUnexpectedlyFormat", actual)
  }

  static func immersiveFailureDeviceError(_ detail: String) -> String {
    format("immersiveAudio.failure.deviceErrorFormat", detail)
  }

  static func immersiveFailureProtocolError(_ detail: String) -> String {
    format("immersiveAudio.failure.protocolErrorFormat", detail)
  }

  static func immersiveFailureUnexpectedResponse(_ detail: String) -> String {
    format("immersiveAudio.failure.unexpectedResponseFormat", detail)
  }

  static func immersiveFailureFailed(_ detail: String) -> String {
    format("immersiveAudio.failure.failedFormat", detail)
  }

  // MARK: Sound / Manual EQ (QC-15)

  static var soundTitle: String { string("section.sound.title") }
  static var eqBandBass: String { string("eq.band.bass") }
  static var eqBandMid: String { string("eq.band.mid") }
  static var eqBandTreble: String { string("eq.band.treble") }
  static var eqValueZero: String { string("eq.value.zero") }
  static var eqValueUnknown: String { string("eq.value.unknown") }
  static var eqPresetFlat: String { string("eq.preset.flat") }
  static var eqPresetBassPlus: String { string("eq.preset.bassPlus") }
  static var eqPresetVocal: String { string("eq.preset.vocal") }
  static var eqPresetPodcast: String { string("eq.preset.podcast") }
  static var eqPresetBright: String { string("eq.preset.bright") }
  static var eqRefreshButton: String { string("eq.refreshButton") }
  static var eqRefreshHelp: String { string("eq.refreshHelp") }
  static var eqResetFlatButton: String { string("eq.resetFlatButton") }
  static var eqResetFlatHelp: String { string("eq.resetFlatHelp") }
  static var eqSavePresetButton: String { string("eq.savePresetButton") }
  static var eqSavePresetHelp: String { string("eq.savePresetHelp") }
  static var eqLoading: String { string("eq.loading") }
  static var eqApplying: String { string("eq.applying") }
  static var eqUnavailable: String { string("eq.unavailable") }
  static var eqNotConnected: String { string("eq.notConnected") }
  static var eqReadError: String { string("eq.readError") }
  static var eqUnconfirmed: String { string("eq.unconfirmed") }
  static var eqRejected: String { string("eq.rejected") }
  static var eqRetryButton: String { string("eq.retryButton") }
  static var eqRetryHelp: String { string("eq.retryHelp") }
  static var eqCancelButton: String { string("eq.cancelButton") }
  static var eqCancelHelp: String { string("eq.cancelHelp") }
  static var eqPresetSelected: String { string("eq.presetSelected") }
  static var eqPresetNotSelected: String { string("eq.presetNotSelected") }
  static var eqPresetNameEmpty: String { string("eq.presetNameEmpty") }
  static var eqPresetNameTooLong: String { string("eq.presetNameTooLong") }
  static var eqPresetInvalidValues: String { string("eq.presetInvalidValues") }
  static var eqPresetNameDuplicate: String { string("eq.presetNameDuplicate") }
  static var eqPresetSaveFailed: String { string("eq.presetSaveFailed") }
  static var eqSavePresetSheetTitle: String { string("eq.savePresetSheetTitle") }
  static var eqPresetNameLabel: String { string("eq.presetNameLabel") }
  static var eqPresetNamePlaceholder: String { string("eq.presetNamePlaceholder") }
  static var eqSavePresetConfirm: String { string("eq.savePresetConfirm") }
  static var eqCancelPreset: String { string("eq.cancelPreset") }
  static var eqFailureNotReady: String { string("eq.failure.notReady") }
  static var eqFailureDisconnected: String { string("eq.failure.disconnected") }
  static var eqFailureCancelled: String { string("eq.failure.cancelled") }
  static var eqFailureTimeout: String { string("eq.failure.timeout") }
  static var eqFailureBusy: String { string("eq.failure.busy") }
  static var eqFailureUnsupported: String { string("eq.failure.unsupported") }
  static var eqFailureMalformedResponse: String { string("eq.failure.malformedResponse") }
  static var eqFailureEchoMismatch: String { string("eq.failure.echoMismatch") }

  static func eqValuePositive(_ value: Int) -> String {
    format("eq.value.positiveFormat", value)
  }

  static func eqValueNegative(_ magnitude: Int) -> String {
    format("eq.value.negativeFormat", magnitude)
  }

  static func eqPending(_ value: String) -> String {
    format("eq.pendingFormat", value)
  }

  static func eqBandAccessibility(title: String, value: String) -> String {
    format("eq.bandAccessibilityFormat", title, value)
  }

  static func eqBandPendingAccessibility(title: String, confirmed: String, pending: String)
    -> String
  {
    format("eq.bandPendingAccessibilityFormat", title, confirmed, pending)
  }

  static func eqBandHint(_ title: String) -> String {
    format("eq.bandHintFormat", title)
  }

  static func eqErrorDetail(target: String, reason: String) -> String {
    format("eq.errorDetailFormat", target, reason)
  }

  static func eqSectionAccessibility(_ summary: String) -> String {
    format("eq.sectionAccessibilityFormat", summary)
  }

  static func eqPresetAccessibility(title: String, values: String, state: String) -> String {
    format("eq.presetAccessibilityFormat", title, values, state)
  }

  static func eqPresetDeleteHelp(_ title: String) -> String {
    format("eq.presetDeleteHelpFormat", title)
  }

  static func eqFailureInvalidValue(_ value: Int) -> String {
    format("eq.failure.invalidValueFormat", value)
  }

  static func eqFailureInvalidBand(_ band: Int) -> String {
    format("eq.failure.invalidBandFormat", band)
  }

  static func eqFailureOutOfRange(title: String, value: String, range: String) -> String {
    format("eq.failure.outOfRangeFormat", title, value, range)
  }

  static func eqFailureDeviceError(_ detail: String) -> String {
    format("eq.failure.deviceErrorFormat", detail)
  }

  static func eqFailureProtocolError(_ detail: String) -> String {
    format("eq.failure.protocolErrorFormat", detail)
  }

  static func eqFailureUnexpectedResponse(_ detail: String) -> String {
    format("eq.failure.unexpectedResponseFormat", detail)
  }

  static func eqFailureReadBackMismatch(band: String, expected: String, actual: String) -> String {
    format("eq.failure.readBackMismatchFormat", band, expected, actual)
  }

  static func eqFailureSiblingChanged(band: String, expected: String, actual: String) -> String {
    format("eq.failure.siblingChangedFormat", band, expected, actual)
  }

  static func eqFailurePartialApply(band: String, reason: String) -> String {
    format("eq.failure.partialApplyFormat", band, reason)
  }

  static func eqFailureFailed(_ detail: String) -> String {
    format("eq.failure.failedFormat", detail)
  }

  // MARK: Audio Sources (QC-16, read-only)

  static var audioSourcesRefreshButton: String { string("audioSources.refreshButton") }
  static var audioSourcesRefreshHelp: String { string("audioSources.refreshHelp") }
  static var audioSourcesUnavailable: String { string("audioSources.status.unavailable") }
  static var audioSourcesLoading: String { string("audioSources.status.loading") }
  static var audioSourcesUnsupported: String { string("audioSources.status.unsupported") }
  static var audioSourcesStale: String { string("audioSources.status.stale") }
  static var audioSourcesFailed: String { string("audioSources.status.failed") }
  static var audioSourcesMetadataLoadingAll: String {
    string("audioSources.status.metadataLoading")
  }
  static var audioSourcesActiveAuxiliary: String { string("audioSources.active.auxiliary") }
  static var audioSourcesActiveNone: String { string("audioSources.active.none") }
  static var audioSourcesActiveNotReported: String {
    string("audioSources.active.notReported")
  }
  static var audioSourcesHostListUnsupported: String {
    string("audioSources.hostList.unsupported")
  }
  static var audioSourcesHostListFailed: String { string("audioSources.hostList.failed") }
  static var audioSourcesActiveUnsupported: String { string("audioSources.activeSource.unsupported") }
  static var audioSourcesActiveFailed: String { string("audioSources.activeSource.failed") }
  static var audioSourcesLocalAddressFailed: String {
    string("audioSources.localAddress.failed")
  }
  static var audioSourcesEmpty: String { string("audioSources.empty") }
  static var audioSourcesBadgeActive: String { string("audioSources.badge.active") }
  static var audioSourcesBadgeConnected: String { string("audioSources.badge.connected") }
  static var audioSourcesBadgeRemembered: String { string("audioSources.badge.remembered") }
  static var audioSourcesBadgeThisMac: String { string("audioSources.badge.thisMac") }
  static var audioSourcesMetadataLoading: String { string("audioSources.metadata.loading") }
  static var audioSourcesMetadataFailed: String { string("audioSources.metadata.failed") }
  static var audioSourcesMetadataUnsupported: String { string("audioSources.metadata.unsupported") }
  static var audioSourcesUnnamed: String { string("audioSources.unnamed") }
  static var audioSourcesAccessibilityLabel: String {
    string("audioSources.accessibility.label")
  }

  static func audioSourcesUpdated(_ time: String) -> String {
    format("audioSources.status.updatedFormat", time)
  }

  static func audioSourcesActivePlaying(_ name: String) -> String {
    format("audioSources.active.playingFormat", name)
  }

  static func audioSourcesRowAccessibility(name: String, state: String) -> String {
    format("audioSources.row.accessibilityFormat", name, state)
  }

  static func audioSourcesSectionAccessibility(_ summary: String) -> String {
    format("audioSources.sectionAccessibilityFormat", summary)
  }

  // MARK: Audio Sources switching (QC-17)

  static var audioSourcesSwitchActionSwitch: String {
    string("audioSources.switch.action.switch")
  }
  static var audioSourcesSwitchActionConnect: String {
    string("audioSources.switch.action.connect")
  }
  static var audioSourcesSwitchActionSwitching: String {
    string("audioSources.switch.action.switching")
  }
  static var audioSourcesSwitchActionConnecting: String {
    string("audioSources.switch.action.connecting")
  }
  static var audioSourcesSwitchDisabledBusy: String {
    string("audioSources.switch.disabled.busy")
  }
  static var audioSourcesSwitchDisabledUnsupported: String {
    string("audioSources.switch.disabled.unsupported")
  }
  static var audioSourcesSwitchDisabledNotReady: String {
    string("audioSources.switch.disabled.notReady")
  }
  static var audioSourcesSwitchDisabledStale: String {
    string("audioSources.switch.disabled.stale")
  }
  static var audioSourcesSwitchDisabledActive: String {
    string("audioSources.switch.disabled.active")
  }
  static var audioSourcesSwitchDisabledLoading: String {
    string("audioSources.switch.disabled.loading")
  }
  static var audioSourcesSwitchProgressPreparing: String {
    string("audioSources.switch.progress.preparing")
  }
  static var audioSourcesSwitchProgressConfirming: String {
    string("audioSources.switch.progress.confirming")
  }
  static var audioSourcesSwitchStopWaitingButton: String {
    string("audioSources.switch.stopWaitingButton")
  }
  static var audioSourcesSwitchStopWaitingHelp: String {
    string("audioSources.switch.stopWaitingHelp")
  }
  static var audioSourcesSwitchCancelButton: String {
    string("audioSources.switch.cancelButton")
  }
  static var audioSourcesSwitchCancelHelp: String {
    string("audioSources.switch.cancelHelp")
  }
  static var audioSourcesSwitchRetryButton: String {
    string("audioSources.switch.retryButton")
  }
  static var audioSourcesSwitchRetryHelp: String {
    string("audioSources.switch.retryHelp")
  }
  static var audioSourcesSwitchErrorCouldNotConfirm: String {
    string("audioSources.switch.error.couldNotConfirm")
  }
  static var audioSourcesSwitchErrorUnconfirmed: String {
    string("audioSources.switch.error.unconfirmed")
  }
  static var audioSourcesSwitchErrorRoutingUnsupported: String {
    string("audioSources.switch.error.routingUnsupported")
  }
  static var audioSourcesSwitchErrorConnectTimeout: String {
    string("audioSources.switch.error.connectTimeout")
  }
  static var audioSourcesSwitchErrorRouteTimeout: String {
    string("audioSources.switch.error.routeTimeout")
  }
  static var audioSourcesSwitchErrorDisconnectTimeout: String {
    string("audioSources.switch.error.disconnectTimeout")
  }
  static var audioSourcesSwitchErrorHostList: String {
    string("audioSources.switch.error.hostList")
  }
  static var audioSourcesSwitchErrorActiveSource: String {
    string("audioSources.switch.error.activeSource")
  }
  static var audioSourcesSwitchErrorTargetNotRemembered: String {
    string("audioSources.switch.error.targetNotRemembered")
  }
  static var audioSourcesSwitchErrorConnectionStateUnknown: String {
    string("audioSources.switch.error.connectionStateUnknown")
  }
  static var audioSourcesSwitchErrorUnsupported: String {
    string("audioSources.switch.error.unsupported")
  }
  static var audioSourcesSwitchErrorBusy: String {
    string("audioSources.switch.error.busy")
  }
  static var audioSourcesSwitchErrorNotReady: String {
    string("audioSources.switch.error.notReady")
  }
  static var audioSourcesSwitchErrorDisconnected: String {
    string("audioSources.switch.error.disconnected")
  }
  static var audioSourcesSwitchErrorTimeout: String {
    string("audioSources.switch.error.timeout")
  }
  static var audioSourcesSwitchPromptTwoHostsDetail: String {
    string("audioSources.switch.prompt.twoHosts.detail")
  }
  static var audioSourcesSwitchPromptConfirmConnectButton: String {
    string("audioSources.switch.prompt.confirmConnectButton")
  }
  static var audioSourcesSwitchPromptConfirmDisconnectButton: String {
    string("audioSources.switch.prompt.confirmDisconnectButton")
  }
  static var audioSourcesSwitchPromptCancelButton: String {
    string("audioSources.switch.prompt.cancelButton")
  }
  static var audioSourcesSwitchNoticeStoppedWaiting: String {
    string("audioSources.switch.notice.stoppedWaiting")
  }
  static var audioSourcesRoutingUnsupportedNote: String {
    string("audioSources.routing.unsupportedNote")
  }

  static func audioSourcesDuplicateName(_ name: String, _ number: Int) -> String {
    format("audioSources.duplicateNameFormat", name, number)
  }

  static func audioSourcesSwitchHelpSwitch(_ name: String) -> String {
    format("audioSources.switch.help.switchFormat", name)
  }

  static func audioSourcesSwitchHelpConnect(_ name: String) -> String {
    format("audioSources.switch.help.connectFormat", name)
  }

  static func audioSourcesSwitchHelpUnknownState(_ name: String) -> String {
    format("audioSources.switch.help.unknownStateFormat", name)
  }

  static func audioSourcesSwitchProgressRouting(_ name: String) -> String {
    format("audioSources.switch.progress.routingFormat", name)
  }

  static func audioSourcesSwitchProgressConnecting(_ name: String) -> String {
    format("audioSources.switch.progress.connectingFormat", name)
  }

  static func audioSourcesSwitchProgressDisconnecting(_ name: String) -> String {
    format("audioSources.switch.progress.disconnectingFormat", name)
  }

  static func audioSourcesSwitchGuidanceWaitingForLink(_ name: String) -> String {
    format("audioSources.switch.guidance.waitingForLinkFormat", name)
  }

  static func audioSourcesSwitchGuidanceWaitingForActive(_ name: String) -> String {
    format("audioSources.switch.guidance.waitingForActiveFormat", name)
  }

  static func audioSourcesSwitchRoutingUnsupportedDetail(_ name: String) -> String {
    format("audioSources.switch.error.routingUnsupportedDetailFormat", name)
  }

  static func audioSourcesSwitchErrorDetailTarget(_ name: String) -> String {
    format("audioSources.switch.error.detailTargetFormat", name)
  }

  static func audioSourcesSwitchPromptTwoHosts(_ name: String) -> String {
    format("audioSources.switch.prompt.twoHosts.messageFormat", name)
  }

  static func audioSourcesSwitchPromptDisconnect(host: String, target: String) -> String {
    format("audioSources.switch.prompt.disconnect.messageFormat", host, target)
  }

  static func audioSourcesSwitchPromptDisconnectDetail(_ host: String) -> String {
    format("audioSources.switch.prompt.disconnect.detailFormat", host)
  }

  // MARK: Pairing (QC-18)

  static var pairingPairNewDeviceButton: String {
    string("pairing.pairNewDeviceButton")
  }
  static var pairingPairNewDeviceHelp: String {
    string("pairing.pairNewDeviceHelp")
  }
  static var pairingDisabledNotReady: String {
    string("pairing.disabled.notReady")
  }
  static var pairingDisabledUnsupported: String {
    string("pairing.disabled.unsupported")
  }
  static var pairingDisabledAlreadyPairing: String {
    string("pairing.disabled.alreadyPairing")
  }
  static var pairingDisabledBusy: String {
    string("pairing.disabled.busy")
  }
  static var pairingDisabledFailed: String {
    string("pairing.disabled.failed")
  }
  static var pairingCancelButton: String { string("pairing.cancelButton") }
  static var pairingCancelHelp: String { string("pairing.cancelHelp") }
  static var pairingCancelDisabledStarting: String {
    string("pairing.cancelDisabled.starting")
  }
  static var pairingCancelDisabledStopping: String {
    string("pairing.cancelDisabled.stopping")
  }
  static var pairingStatusStarting: String { string("pairing.status.starting") }
  static var pairingStatusPairing: String { string("pairing.status.pairing") }
  static var pairingStatusCanceling: String { string("pairing.status.canceling") }
  static var pairingInstructions: String { string("pairing.instructions") }
  static var pairingDetailStarting: String { string("pairing.detail.starting") }
  static var pairingDetailPairing: String { string("pairing.detail.pairing") }
  static var pairingDetailCanceling: String { string("pairing.detail.canceling") }
  static var pairingUnsupported: String { string("pairing.unsupported") }
  static var pairingErrorUnconfirmedStart: String {
    string("pairing.error.unconfirmedStart")
  }
  static var pairingErrorUnconfirmedStartDetail: String {
    string("pairing.error.unconfirmedStartDetail")
  }
  static var pairingErrorUnconfirmedCancel: String {
    string("pairing.error.unconfirmedCancel")
  }
  static var pairingErrorUnconfirmedCancelStillPairing: String {
    string("pairing.error.unconfirmedCancelStillPairing")
  }
  static var pairingErrorUnconfirmedCancelDetail: String {
    string("pairing.error.unconfirmedCancelDetail")
  }
  static var pairingErrorRejected: String { string("pairing.error.rejected") }
  static var pairingErrorRejectedDetail: String {
    string("pairing.error.rejectedDetail")
  }
  static var pairingErrorTimeoutStart: String {
    string("pairing.error.timeoutStart")
  }
  static var pairingErrorTimeoutStartDetail: String {
    string("pairing.error.timeoutStartDetail")
  }
  static var pairingErrorTimeoutCancel: String {
    string("pairing.error.timeoutCancel")
  }
  static var pairingErrorTimeoutCancelDetail: String {
    string("pairing.error.timeoutCancelDetail")
  }
  static var pairingErrorTimeoutOther: String {
    string("pairing.error.timeoutOther")
  }
  static var pairingErrorTimeoutOtherDetail: String {
    string("pairing.error.timeoutOtherDetail")
  }
  static var pairingErrorDisconnected: String {
    string("pairing.error.disconnected")
  }
  static var pairingErrorDisconnectedDetail: String {
    string("pairing.error.disconnectedDetail")
  }
  static var pairingErrorNotReady: String { string("pairing.error.notReady") }
  static var pairingErrorBusy: String { string("pairing.error.busy") }
  static var pairingErrorMalformed: String { string("pairing.error.malformed") }
  static var pairingErrorMalformedDetail: String {
    string("pairing.error.malformedDetail")
  }
  static var pairingErrorUnexpected: String { string("pairing.error.unexpected") }
  static var pairingErrorUnexpectedDetail: String {
    string("pairing.error.unexpectedDetail")
  }
  static var pairingErrorGeneric: String { string("pairing.error.generic") }
  static var pairingErrorGenericDetail: String {
    string("pairing.error.genericDetail")
  }
  static var pairingRetryButton: String { string("pairing.retryButton") }
  static var pairingRetryHelp: String { string("pairing.retryHelp") }
  static var pairingDismissButton: String { string("pairing.dismissButton") }
  static var pairingDismissHelp: String { string("pairing.dismissHelp") }

  // MARK: Placeholder sections

  static var sectionListeningModeTitle: String { string("section.listeningMode.title") }
  static var sectionSoundTitle: String { string("section.sound.title") }
  static var sectionAudioSourcesTitle: String { string("section.audioSources.title") }
  static var sectionAudioSourcesDetail: String { string("section.audioSources.detail") }
  static var sectionPlaceholderBadge: String { string("section.placeholderBadge") }

  // MARK: Mac audio (QC-19)

  static var sectionMacAudioTitle: String { string("section.macAudio.title") }
  static var macAudioAccessibilityLabel: String { string("macAudio.accessibility.label") }
  static var macAudioUsingThisMac: String { string("macAudio.usingThisMac") }
  static var macAudioRefreshButton: String { string("macAudio.refreshButton") }
  static var macAudioRefreshHelp: String { string("macAudio.refreshHelp") }
  static var macAudioUseThisMacButton: String { string("macAudio.useThisMacButton") }
  static var macAudioUnavailable: String { string("macAudio.unavailable") }
  static var macAudioGuidanceMissing: String { string("macAudio.guidance.missing") }
  static var macAudioOpenBluetoothSettingsButton: String {
    string("macAudio.openBluetoothSettingsButton")
  }
  static var macAudioOpenBluetoothSettingsHelp: String {
    string("macAudio.openBluetoothSettingsHelp")
  }
  static var macAudioRetryButton: String { string("macAudio.retryButton") }
  static var macAudioRetryHelp: String { string("macAudio.retryHelp") }
  static var macAudioStopButton: String { string("macAudio.stopButton") }
  static var macAudioStopHelp: String { string("macAudio.stopHelp") }
  static var macAudioLookingForOutput: String { string("macAudio.lookingForOutput") }
  static var macAudioChecking: String { string("macAudio.checking") }
  static var macAudioStoppedLooking: String { string("macAudio.stoppedLooking") }
  static var macAudioDefaultOutputNone: String { string("macAudio.defaultOutput.none") }
  static var macAudioMatchUID: String { string("macAudio.match.uid") }
  static var macAudioMatchName: String { string("macAudio.match.name") }
  static var macAudioNoteOtherSource: String { string("macAudio.note.otherSource") }
  static var macAudioNoteUnreported: String { string("macAudio.note.unreported") }
  static var macAudioErrorEnumeration: String { string("macAudio.error.enumeration") }
  static var macAudioErrorDefaultOutputRead: String { string("macAudio.error.defaultOutputRead") }
  static var macAudioErrorSwitch: String { string("macAudio.error.switch") }
  static var macAudioErrorDeviceNotFound: String { string("macAudio.error.deviceNotFound") }
  static var macAudioErrorNotOutput: String { string("macAudio.error.notOutput") }
  static var macAudioErrorMissing: String { string("macAudio.error.missing") }
  static var macAudioErrorCancelled: String { string("macAudio.error.cancelled") }
  static var macAudioErrorBusy: String { string("macAudio.error.busy") }
  static var macAudioErrorGeneric: String { string("macAudio.error.generic") }

  static func macAudioDefaultOutput(_ name: String) -> String {
    format("macAudio.defaultOutputFormat", name)
  }

  static func macAudioCandidate(_ name: String) -> String {
    format("macAudio.candidateFormat", name)
  }

  static func macAudioUseThisMacHelp(_ name: String) -> String {
    format("macAudio.useThisMacHelpFormat", name)
  }

  static func macAudioConfirmByName(_ name: String) -> String {
    format("macAudio.confirmByNameFormat", name)
  }

  // MARK: Connection settings / Classic RFCOMM fallback (QC-24)

  static var footerConnectionButton: String { string("footer.connectionButton") }
  static var footerConnectionButtonHelp: String { string("footer.connectionButtonHelp") }
  static var footerConnectionButtonAccessibilityLabel: String {
    string("footer.connectionButtonAccessibilityLabel")
  }
  static var connectionTitle: String { string("connection.title") }
  static var connectionSubtitle: String { string("connection.subtitle") }
  static var connectionAccessibilityLabel: String { string("connection.accessibilityLabel") }
  static var connectionCloseButton: String { string("connection.closeButton") }
  static var connectionCloseHelp: String { string("connection.closeHelp") }
  static var connectionToggleTitle: String { string("connection.toggle.title") }
  static var connectionToggleHelp: String { string("connection.toggle.help") }
  static var connectionToggleOn: String { string("connection.toggle.on") }
  static var connectionToggleOff: String { string("connection.toggle.off") }
  static var connectionTradeoffNote: String { string("connection.tradeoff") }
  static var connectionPersistenceNote: String { string("connection.persistence") }
  static var connectionDiagnosticsTitle: String { string("connection.diagnostics.title") }
  static var connectionActiveTransportLabel: String { string("connection.activeTransport.label") }
  static var connectionTransportBLE: String { string("connection.activeTransport.ble") }
  static var connectionTransportRFCOMM: String { string("connection.activeTransport.rfcomm") }
  static var connectionTransportUnknown: String { string("connection.activeTransport.unknown") }
  static var connectionTransportNotActive: String {
    string("connection.activeTransport.notActive")
  }
  static var connectionLastFallbackLabel: String { string("connection.lastFallback.label") }
  static var connectionLastFallbackNone: String { string("connection.lastFallback.none") }
  static var connectionExplicitNote: String { string("connection.explicitNote") }
  static var connectionConnectViaClassicButton: String {
    string("connection.connectViaClassicButton")
  }
  static var connectionConnectViaClassicHelp: String {
    string("connection.connectViaClassicHelp")
  }
  static var connectionFailureChannelBusy: String { string("connection.failure.channelBusy") }
  static var connectionFailureNotPaired: String { string("connection.failure.notPaired") }
  static var connectionOnboardingTitle: String { string("connection.onboarding.title") }
  static var connectionOnboardingGuidance: String { string("connection.onboarding.guidance") }

  static func connectionStoreCorrupt(_ detail: String) -> String {
    format("connection.storeCorruptFormat", detail)
  }

  static func connectionStoreSaveFailed(_ detail: String) -> String {
    format("connection.storeSaveFailedFormat", detail)
  }

  static func connectionFailureRefused(_ detail: String) -> String {
    format("connection.failure.refusedFormat", detail)
  }

  static func connectionFailureChannelUnavailable(_ detail: String) -> String {
    format("connection.failure.channelUnavailableFormat", detail)
  }

  static func connectionFailureTimeout(_ operation: String) -> String {
    format("connection.failure.timeoutFormat", operation)
  }

  static func connectionFailureUnavailable(_ detail: String) -> String {
    format("connection.failure.unavailableFormat", detail)
  }

  static func connectionOnboardingMessage(_ failure: String) -> String {
    format("connection.onboarding.messageFormat", failure)
  }

  static func headerClassicFallbackStatus(_ failure: String) -> String {
    format("header.status.classicFallbackFormat", failure)
  }

  // MARK: Footer

  static var footerLaunchAtLogin: String { string("footer.launchAtLogin") }
  static var footerLaunchAtLoginHelp: String { string("footer.launchAtLoginHelp") }
  static var launchAtLoginStateOn: String { string("launchAtLogin.state.on") }
  static var launchAtLoginStateOff: String { string("launchAtLogin.state.off") }
  static var launchAtLoginStateRequiresApproval: String {
    string("launchAtLogin.state.requiresApproval")
  }
  static var launchAtLoginStateUnavailable: String { string("launchAtLogin.state.unavailable") }
  static var launchAtLoginStateUnknown: String { string("launchAtLogin.state.unknown") }
  static var launchAtLoginOpenSettingsButton: String {
    string("launchAtLogin.openSettingsButton")
  }
  static var launchAtLoginOpenSettingsHelp: String { string("launchAtLogin.openSettingsHelp") }
  static var launchAtLoginOpenSettingsAccessibilityLabel: String {
    string("launchAtLogin.openSettingsAccessibilityLabel")
  }
  static var launchAtLoginBusy: String { string("launchAtLogin.busy") }

  static func launchAtLoginErrorEnable(_ detail: String) -> String {
    format("launchAtLogin.errorEnableFormat", detail)
  }

  static func launchAtLoginErrorDisable(_ detail: String) -> String {
    format("launchAtLogin.errorDisableFormat", detail)
  }

  static func launchAtLoginAccessibility(_ state: String) -> String {
    format("launchAtLogin.accessibilityFormat", state)
  }

  static var footerAbout: String { string("footer.about") }
  static var footerAboutAccessibilityLabel: String { string("footer.aboutAccessibilityLabel") }
  static var footerQuit: String { string("footer.quit") }
  static var footerQuitAccessibilityLabel: String { string("footer.quitAccessibilityLabel") }
  static var footerRepository: String { string("footer.repository") }
  static var footerRepositoryAccessibilityLabel: String {
    string("footer.repositoryAccessibilityLabel")
  }
  static var footerRepositoryHelp: String { string("footer.repositoryHelp") }

  // MARK: About

  static var aboutTitle: String { string("about.title") }
  static var aboutTagline: String { string("about.tagline") }
  static var aboutDisclaimer: String { string("about.disclaimer") }
  static var aboutLicense: String { string("about.license") }
  static var aboutRepository: String { string("about.repository") }
  static var aboutDocumentation: String { string("about.documentation") }
  static var aboutAcknowledgements: String { string("about.acknowledgements") }
  static var aboutClose: String { string("about.close") }
  static var aboutAppIconAccessibilityLabel: String {
    string("about.appIconAccessibilityLabel")
  }

  static func aboutVersion(_ shortVersion: String, _ build: String) -> String {
    format("about.versionFormat", shortVersion, build)
  }

  // MARK: Rules (QC-21)

  static var rulesButton: String { string("rules.button") }
  static var rulesButtonHelp: String { string("rules.buttonHelp") }
  static var rulesButtonAccessibilityLabel: String { string("rules.buttonAccessibilityLabel") }
  static var rulesTitle: String { string("rules.title") }
  static var rulesAccessibilityLabel: String { string("rules.accessibilityLabel") }
  static var rulesCloseButton: String { string("rules.closeButton") }
  static var rulesCloseHelp: String { string("rules.closeHelp") }
  static var rulesAddButton: String { string("rules.addButton") }
  static var rulesAddHelp: String { string("rules.addHelp") }
  static var rulesAddCustomButton: String { string("rules.addCustomButton") }
  static var rulesTemplatesTitle: String { string("rules.templatesTitle") }
  static var rulesListTitle: String { string("rules.listTitle") }
  static var rulesEmpty: String { string("rules.empty") }
  static var rulesActivityTitle: String { string("rules.activityTitle") }
  static var rulesActivityEmpty: String { string("rules.activityEmpty") }
  static var rulesClearActivityButton: String { string("rules.clearActivityButton") }
  static var rulesClearActivityHelp: String { string("rules.clearActivityHelp") }
  static var rulesFocusUnavailableNote: String { string("rules.focusUnavailableNote") }
  static var ruleAddTemplateButton: String { string("rules.addTemplateButton") }
  static var ruleEditButton: String { string("rules.editButton") }
  static var ruleTestButton: String { string("rules.testButton") }
  static var ruleDeleteButton: String { string("rules.deleteButton") }
  static var rulePriorityUpButton: String { string("rules.priorityUpButton") }
  static var rulePriorityDownButton: String { string("rules.priorityDownButton") }
  static var rulePriorityUpHelp: String { string("rules.priorityUpHelp") }
  static var rulePriorityDownHelp: String { string("rules.priorityDownHelp") }
  static var ruleStatusInactive: String { string("rules.status.inactive") }
  static var ruleStatusActive: String { string("rules.status.active") }
  static var ruleStatusApplying: String { string("rules.status.applying") }
  static var ruleReasonNotReady: String { string("rules.reason.notReady") }
  static var ruleReasonBusy: String { string("rules.reason.busy") }
  static var ruleReasonUnsupported: String { string("rules.reason.unsupported") }
  static var ruleReasonRejected: String { string("rules.reason.rejected") }
  static var ruleReasonTimeout: String { string("rules.reason.timeout") }
  static var ruleReasonDisconnected: String { string("rules.reason.disconnected") }
  static var ruleReasonInvalidRule: String { string("rules.reason.invalidRule") }
  static var ruleReasonUnknownPreset: String { string("rules.reason.unknownPreset") }
  static var ruleReasonNotInImmersion: String { string("rules.reason.notInImmersion") }
  static var ruleReasonFailed: String { string("rules.reason.failed") }
  static var ruleFieldMode: String { string("rules.field.mode") }
  static var ruleFieldImmersive: String { string("rules.field.immersive") }
  static var ruleFieldEQ: String { string("rules.field.eq") }
  static var ruleActionNone: String { string("rules.action.none") }
  static var ruleUnknownValue: String { string("rules.unknownValue") }
  static var ruleMissingPreset: String { string("rules.missingPreset") }
  static var ruleTriggerNone: String { string("rules.trigger.none") }
  static var ruleTriggerMicrophone: String { string("rules.trigger.microphone") }
  static var ruleTriggerAppPickerTitle: String { string("rules.trigger.appPickerTitle") }
  static var ruleTriggerAppEmpty: String { string("rules.trigger.appEmpty") }
  static var ruleTriggerHeadphones: String { string("rules.trigger.headphones") }
  static var ruleTriggerBoseOutput: String { string("rules.trigger.boseOutput") }
  static var ruleTriggerFocus: String { string("rules.trigger.focus") }
  static var ruleTriggerFocusGated: String { string("rules.trigger.focusGated") }
  static var ruleTriggerUnknown: String { string("rules.trigger.unknown") }
  static var ruleActivityMicrophoneOn: String { string("rules.activity.microphoneOn") }
  static var ruleActivityMicrophoneOff: String { string("rules.activity.microphoneOff") }
  static var ruleActivityAppChangedUnknown: String { string("rules.activity.appChangedUnknown") }
  static var ruleActivityHeadphonesConnected: String { string("rules.activity.headphonesConnected") }
  static var ruleActivityHeadphonesDisconnected: String {
    string("rules.activity.headphonesDisconnected")
  }
  static var ruleActivityBoseOutputOn: String { string("rules.activity.boseOutputOn") }
  static var ruleActivityBoseOutputOff: String { string("rules.activity.boseOutputOff") }
  static var ruleActivityFocusOn: String { string("rules.activity.focusOn") }
  static var ruleActivityFocusOff: String { string("rules.activity.focusOff") }
  static var ruleSkipAlreadySatisfied: String { string("rules.skip.alreadySatisfied") }
  static var ruleSkipManualOverride: String { string("rules.skip.manualOverride") }
  static var ruleSkipUnsupported: String { string("rules.skip.unsupported") }
  static var ruleEditorNewTitle: String { string("rules.editor.newTitle") }
  static var ruleEditorEditTitle: String { string("rules.editor.editTitle") }
  static var ruleEditorSave: String { string("rules.editor.saveButton") }
  static var ruleEditorSaveHelp: String { string("rules.editor.saveHelp") }
  static var ruleEditorCancel: String { string("rules.editor.cancelButton") }
  static var ruleEditorCancelHelp: String { string("rules.editor.cancelHelp") }
  static var ruleEditorTestHelp: String { string("rules.editor.testHelp") }
  static var ruleEditorNameLabel: String { string("rules.editor.nameLabel") }
  static var ruleEditorNamePlaceholder: String { string("rules.editor.namePlaceholder") }
  static var ruleEditorEnabledLabel: String { string("rules.editor.enabledLabel") }
  static var ruleEditorTriggerLabel: String { string("rules.editor.triggerLabel") }
  static var ruleEditorAppBundleIDLabel: String { string("rules.editor.appBundleIDLabel") }
  static var ruleEditorAppBundleIDPlaceholder: String {
    string("rules.editor.appBundleIDPlaceholder")
  }
  static var ruleEditorAppNameLabel: String { string("rules.editor.appNameLabel") }
  static var ruleEditorAppNamePlaceholder: String { string("rules.editor.appNamePlaceholder") }
  static var ruleEditorPickRunningAppTitle: String { string("rules.editor.pickRunningAppTitle") }
  static var ruleEditorNoRunningApps: String { string("rules.editor.noRunningApps") }
  static var ruleEditorModeLabel: String { string("rules.editor.modeLabel") }
  static var ruleEditorImmersiveLabel: String { string("rules.editor.immersiveLabel") }
  static var ruleEditorEQLabel: String { string("rules.editor.eqLabel") }
  static var ruleEditorRestoreLabel: String { string("rules.editor.restoreLabel") }
  static var ruleEditorRestoreHelp: String { string("rules.editor.restoreHelp") }
  static var ruleEditorDisabledLabel: String { string("rules.editor.disabledLabel") }
  static var ruleTemplateMeetingName: String { string("rules.template.meeting.name") }
  static var ruleTemplateMeetingDescription: String {
    string("rules.template.meeting.description")
  }
  static var ruleTemplateMusicName: String { string("rules.template.music.name") }
  static var ruleTemplateMusicDescription: String { string("rules.template.music.description") }
  static var ruleTemplatePodcastsName: String { string("rules.template.podcasts.name") }
  static var ruleTemplatePodcastsDescription: String {
    string("rules.template.podcasts.description")
  }
  static var ruleTemplateConnectName: String { string("rules.template.connect.name") }
  static var ruleTemplateConnectDescription: String {
    string("rules.template.connect.description")
  }
  static var ruleErrorEmptyName: String { string("rules.error.emptyName") }
  static var ruleErrorNameTooLong: String { string("rules.error.nameTooLong") }
  static var ruleErrorNoTriggers: String { string("rules.error.noTriggers") }
  static var ruleErrorInvalidTrigger: String { string("rules.error.invalidTrigger") }
  static var ruleErrorAppNeedsIdentifier: String { string("rules.error.appNeedsIdentifier") }
  static var ruleErrorNoActions: String { string("rules.error.noActions") }
  static var ruleErrorInvalidMode: String { string("rules.error.invalidMode") }
  static var ruleErrorInvalidImmersive: String { string("rules.error.invalidImmersive") }
  static var ruleErrorImmersiveNeedsImmersion: String {
    string("rules.error.immersiveNeedsImmersion")
  }
  static var ruleErrorInvalidEQ: String { string("rules.error.invalidEQ") }
  static var ruleErrorMissingPreset: String { string("rules.error.missingPreset") }
  static var eqRuleRestoreTitle: String { string("eq.ruleRestoreTitle") }

  static func rulesStoreError(_ detail: String) -> String {
    format("rules.storeErrorFormat", detail)
  }

  static func ruleRowAccessibilityLabel(_ name: String, _ priority: Int) -> String {
    format("rules.row.accessibilityLabelFormat", name, priority)
  }

  static func ruleRowAccessibilityValue(
    _ trigger: String, _ actions: String, _ status: String
  ) -> String {
    format("rules.row.accessibilityValueFormat", trigger, actions, status)
  }

  static func ruleToggleAccessibilityLabel(_ name: String) -> String {
    format("rules.toggle.accessibilityLabelFormat", name)
  }

  static func ruleEditHelp(_ name: String) -> String {
    format("rules.editHelpFormat", name)
  }

  static func ruleTestHelp(_ name: String) -> String {
    format("rules.testHelpFormat", name)
  }

  static func ruleDeleteHelp(_ name: String) -> String {
    format("rules.deleteHelpFormat", name)
  }

  static func ruleStatusFailed(_ reason: String) -> String {
    format("rules.status.failedFormat", reason)
  }

  static func ruleTriggerApp(_ apps: String) -> String {
    format("rules.trigger.appFormat", apps)
  }

  static func ruleActionMode(_ mode: String) -> String {
    format("rules.action.modeFormat", mode)
  }

  static func ruleActionImmersive(_ target: String) -> String {
    format("rules.action.immersiveFormat", target)
  }

  static func ruleActionEQ(_ preset: String) -> String {
    format("rules.action.eqFormat", preset)
  }

  static func ruleActivityAppChanged(_ bundleID: String) -> String {
    format("rules.activity.appChangedFormat", bundleID)
  }

  static func ruleActivityApplied(_ ruleName: String, _ actions: String) -> String {
    format("rules.activity.appliedFormat", ruleName, actions)
  }

  static func ruleActivityRestored(_ ruleName: String, _ field: String) -> String {
    format("rules.activity.restoredFormat", ruleName, field)
  }

  static func ruleActivityRestoreFailed(
    _ ruleName: String, _ field: String, _ reason: String
  ) -> String {
    format("rules.activity.restoreFailedFormat", ruleName, field, reason)
  }

  static func ruleActivityFailed(_ ruleName: String, _ reason: String) -> String {
    format("rules.activity.failedFormat", ruleName, reason)
  }

  static func ruleActivitySkipped(_ ruleName: String, _ reason: String) -> String {
    format("rules.activity.skippedFormat", ruleName, reason)
  }

  static func ruleActivityManualOverride(_ field: String) -> String {
    format("rules.activity.manualOverrideFormat", field)
  }

  static func ruleActivityDryRunNoMatch(_ ruleName: String) -> String {
    format("rules.activity.dryRunNoMatchFormat", ruleName)
  }

  static func ruleActivityDryRunMatched(_ ruleName: String, _ plan: String) -> String {
    format("rules.activity.dryRunMatchedFormat", ruleName, plan)
  }

  static func ruleActivityDryRunNotReady(_ ruleName: String, _ plan: String) -> String {
    format("rules.activity.dryRunNotReadyFormat", ruleName, plan)
  }

  // MARK: Automation (QC-22)

  static var automationModeSwitchedFormat: String { string("automation.modeSwitchedFormat") }
  static func automationModeSwitched(_ mode: String) -> String {
    format("automation.modeSwitchedFormat", mode)
  }
  static func automationModeUnconfirmed(expected: String, actual: String) -> String {
    format("automation.modeUnconfirmedFormat", expected, actual)
  }
  static func automationModeSwitchFailed(_ detail: String) -> String {
    format("automation.modeSwitchFailedFormat", detail)
  }
  static var automationNotReady: String { string("automation.notReady") }
  static var automationAppQuitting: String { string("automation.appQuitting") }
  static var automationCurrentModeUnknown: String { string("automation.currentModeUnknown") }
  static func automationCurrentModeNotCyclable(_ label: String) -> String {
    format("automation.currentModeNotCyclableFormat", label)
  }
  static var automationImmersiveUnsupported: String { string("automation.immersiveUnsupported") }
  static var automationImmersiveWritesDisabled: String {
    string("automation.immersiveWritesDisabled")
  }
  static var automationImmersiveNotInImmersion: String {
    string("automation.immersiveNotInImmersion")
  }
  static func automationImmersiveFailed(_ detail: String) -> String {
    format("automation.immersiveFailedFormat", detail)
  }
  static func automationImmersiveSet(_ name: String) -> String {
    format("automation.immersiveSetFormat", name)
  }
  static var automationEQNameEmpty: String { string("automation.eqNameEmpty") }
  static func automationEQPresetNotFound(name: String, available: String) -> String {
    format("automation.eqPresetNotFoundFormat", name, available)
  }
  static var automationEQUnsupported: String { string("automation.eqUnsupported") }
  static var automationEQNotReadyValue: String { string("automation.eqNotReady") }
  static func automationEQFailed(_ detail: String) -> String {
    format("automation.eqFailedFormat", detail)
  }
  static func automationEQUnconfirmed(_ name: String) -> String {
    format("automation.eqUnconfirmedFormat", name)
  }
  static func automationEQPresetSet(_ name: String) -> String {
    format("automation.eqPresetSetFormat", name)
  }
  static func automationBattery(deviceName: String, percentage: Int) -> String {
    format("automation.batteryFormat", deviceName, percentage)
  }
  static func automationBatteryUnknown(_ deviceName: String) -> String {
    format("automation.batteryUnknownFormat", deviceName)
  }
  static func automationBatteryUnavailable(_ reason: String) -> String {
    format("automation.batteryUnavailableFormat", reason)
  }
  static var automationBatteryNoDevice: String { string("automation.batteryNoDevice") }
  static func automationCurrentMode(_ label: String) -> String {
    format("automation.currentModeFormat", label)
  }
  static var automationCurrentModeUnknownResult: String {
    string("automation.currentModeUnknownResult")
  }
  static var automationCurrentModeUnknownValue: String {
    string("automation.currentModeUnknownValue")
  }
  static var automationModeCinema: String { string("automation.mode.cinema") }
  static func automationModeCustom(_ value: Int) -> String {
    format("automation.mode.customFormat", value)
  }
  static var automationModeModified: String { string("automation.mode.modified") }
  static func automationModeUnknown(_ value: Int) -> String {
    format("automation.mode.unknownFormat", value)
  }
  static var automationModeUnknownValue: String { string("automation.mode.unknownValue") }
  static var automationRuleIdentifierEmpty: String { string("automation.ruleIdentifierEmpty") }
  static func automationRuleNotFound(_ query: String) -> String {
    format("automation.ruleNotFoundFormat", query)
  }
  static func automationRuleAmbiguous(name: String, count: Int) -> String {
    format("automation.ruleAmbiguousFormat", name, count)
  }
  static func automationRuleEnabled(_ name: String) -> String {
    format("automation.ruleEnabledFormat", name)
  }
  static func automationRuleDisabled(_ name: String) -> String {
    format("automation.ruleDisabledFormat", name)
  }
  static func automationRuleSaveFailed(_ detail: String) -> String {
    format("automation.ruleSaveFailedFormat", detail)
  }
  static func automationRuleRunApplied(_ name: String) -> String {
    format("automation.ruleRunAppliedFormat", name)
  }
  static func automationRuleRunSkipped(_ name: String) -> String {
    format("automation.ruleRunSkippedFormat", name)
  }
  static func automationRuleRunDisabled(_ name: String) -> String {
    format("automation.ruleRunDisabledFormat", name)
  }
  static func automationRuleRunInvalid(name: String, detail: String) -> String {
    format("automation.ruleRunInvalidFormat", name, detail)
  }
  static func automationRuleRunFailed(name: String, detail: String) -> String {
    format("automation.ruleRunFailedFormat", name, detail)
  }
  static var automationPanelShown: String { string("automation.panelShown") }

  // MARK: Global hotkeys (QC-22)

  static var footerHotkeysButton: String { string("footer.hotkeysButton") }
  static var footerHotkeysButtonHelp: String { string("footer.hotkeysButtonHelp") }
  static var footerHotkeysButtonAccessibilityLabel: String {
    string("footer.hotkeysButtonAccessibilityLabel")
  }
  static var hotkeysTitle: String { string("hotkeys.title") }
  static var hotkeysSubtitle: String { string("hotkeys.subtitle") }
  static var hotkeysAccessibilityLabel: String { string("hotkeys.accessibilityLabel") }
  static var hotkeysCloseButton: String { string("hotkeys.closeButton") }
  static var hotkeysCloseHelp: String { string("hotkeys.closeHelp") }
  static var hotkeysResetButton: String { string("hotkeys.resetButton") }
  static var hotkeysResetHelp: String { string("hotkeys.resetHelp") }
  static var hotkeysEnableTitle: String { string("hotkeys.enableTitle") }
  static var hotkeysEnableHelp: String { string("hotkeys.enableHelp") }
  static var hotkeysEnabledStateOn: String { string("hotkeys.enabledStateOn") }
  static var hotkeysEnabledStateOff: String { string("hotkeys.enabledStateOff") }
  static var hotkeysSummaryDisabled: String { string("hotkeys.summaryDisabled") }
  static var hotkeysSummaryActive: String { string("hotkeys.summaryActive") }
  static func hotkeysSummaryPartial(_ count: Int) -> String {
    format("hotkeys.summaryPartialFormat", count)
  }
  static var hotkeyActionQuiet: String { string("hotkeys.action.quiet") }
  static var hotkeyActionAware: String { string("hotkeys.action.aware") }
  static var hotkeyActionImmersion: String { string("hotkeys.action.immersion") }
  static var hotkeyActionCycle: String { string("hotkeys.action.cycle") }
  static var hotkeyActionQuietDetail: String { string("hotkeys.action.quietDetail") }
  static var hotkeyActionAwareDetail: String { string("hotkeys.action.awareDetail") }
  static var hotkeyActionImmersionDetail: String { string("hotkeys.action.immersionDetail") }
  static var hotkeyActionCycleDetail: String { string("hotkeys.action.cycleDetail") }
  static var hotkeysStatusRegistered: String { string("hotkeys.status.registered") }
  static var hotkeysStatusDisabled: String { string("hotkeys.status.disabled") }
  static var hotkeysStatusNotSet: String { string("hotkeys.status.notSet") }
  static var hotkeysNotSet: String { string("hotkeys.notSet") }
  static var hotkeysRecording: String { string("hotkeys.recording") }
  static var hotkeysRecordButton: String { string("hotkeys.recordButton") }
  static func hotkeysRecordHelp(_ title: String) -> String {
    format("hotkeys.recordHelpFormat", title)
  }
  static var hotkeysClearButton: String { string("hotkeys.clearButton") }
  static func hotkeysClearHelp(_ title: String) -> String {
    format("hotkeys.clearHelpFormat", title)
  }
  static func hotkeysRowState(_ shortcut: String, _ status: String) -> String {
    format("hotkeys.rowStateFormat", shortcut, status)
  }
  static func hotkeysRowStateNotSet(_ title: String) -> String {
    format("hotkeys.rowStateNotSetFormat", title)
  }
  static var hotkeysRecordingPrompt: String { string("hotkeys.recordingPrompt") }
  static func hotkeysConflict(shortcut: String, action: String) -> String {
    format("hotkeys.conflictFormat", shortcut, action)
  }
  static var hotkeysPersistenceNote: String { string("hotkeys.persistenceNote") }
  static var hotkeysErrorInvalidKey: String { string("hotkeys.error.invalidKey") }
  static var hotkeysErrorMissingModifier: String { string("hotkeys.error.missingModifier") }
  static var hotkeysErrorShiftOnly: String { string("hotkeys.error.shiftOnly") }
  static var hotkeysErrorUnsupportedModifier: String {
    string("hotkeys.error.unsupportedModifier")
  }
  static func hotkeysStoreCorrupt(_ detail: String) -> String {
    format("hotkeys.store.corruptFormat", detail)
  }
  static func hotkeysStoreSaveFailed(_ detail: String) -> String {
    format("hotkeys.store.saveFailedFormat", detail)
  }
  static var hotkeysRegistrationConflict: String { string("hotkeys.registration.conflict") }
  static func hotkeysRegistrationDuplicate(shortcut: String, otherActions: String) -> String {
    format("hotkeys.registration.duplicateFormat", shortcut, otherActions)
  }
  static func hotkeysRegistrationFailed(_ detail: String) -> String {
    format("hotkeys.registration.failedFormat", detail)
  }

  // MARK: Smart EQ (QC-23)

  static var smartEQTitle: String { string("smartEQ.title") }
  static var smartEQToggleTitle: String { string("smartEQ.toggleTitle") }
  static var smartEQToggleHelp: String { string("smartEQ.toggleHelp") }
  static var smartEQPrivacyNote: String { string("smartEQ.privacyNote") }
  static var smartEQStatusOff: String { string("smartEQ.statusOff") }
  static var smartEQStatusIdle: String { string("smartEQ.statusIdle") }
  static var smartEQStatusUnavailable: String { string("smartEQ.statusUnavailable") }
  static var smartEQStatusReading: String { string("smartEQ.statusReading") }
  static var smartEQStatusChoosing: String { string("smartEQ.statusChoosing") }
  static var smartEQStatusApplying: String { string("smartEQ.statusApplying") }
  static var smartEQStatusTuned: String { string("smartEQ.statusTuned") }
  static var smartEQStatusManualPaused: String { string("smartEQ.statusManualPaused") }
  static var smartEQStatusRulesPaused: String { string("smartEQ.statusRulesPaused") }
  static var smartEQStatusError: String { string("smartEQ.statusError") }
  static var smartEQNoTrack: String { string("smartEQ.noTrack") }
  static var smartEQMatchApp: String { string("smartEQ.match.app") }
  static var smartEQMatchGenre: String { string("smartEQ.match.genre") }
  static var smartEQMatchTitle: String { string("smartEQ.match.title") }
  static var smartEQMatchArtist: String { string("smartEQ.match.artist") }
  static var smartEQFallbackPickerTitle: String { string("smartEQ.fallbackPickerTitle") }
  static var smartEQFallbackPickerHelp: String { string("smartEQ.fallbackPickerHelp") }
  static var smartEQRefreshButton: String { string("smartEQ.refreshButton") }
  static var smartEQRefreshHelp: String { string("smartEQ.refreshHelp") }
  static var smartEQRulesPausedText: String { smartEQStatusRulesPaused }
  static var smartEQMappingsButton: String { string("smartEQ.mappingsButton") }
  static var smartEQMappingsHelp: String { string("smartEQ.mappingsHelp") }
  static var smartEQMappingsTitle: String { string("smartEQ.mappingsTitle") }
  static var smartEQMappingsSubtitle: String { string("smartEQ.mappingsSubtitle") }
  static var smartEQMappingsPrivacyNote: String { string("smartEQ.mappingsPrivacyNote") }
  static var smartEQMappingsAccessibilityLabel: String {
    string("smartEQ.mappingsAccessibilityLabel")
  }
  static var smartEQMappingsCloseButton: String { string("smartEQ.mappingsCloseButton") }
  static var smartEQMappingsCloseHelp: String { string("smartEQ.mappingsCloseHelp") }
  static var smartEQMappingsEmpty: String { string("smartEQ.mappingsEmpty") }
  static var smartEQMappingsAddButton: String { string("smartEQ.mappingsAddButton") }
  static var smartEQMappingsAddHelp: String { string("smartEQ.mappingsAddHelp") }
  static var smartEQMappingsDefaultsButton: String { string("smartEQ.mappingsDefaultsButton") }
  static var smartEQMappingsDefaultsHelp: String { string("smartEQ.mappingsDefaultsHelp") }
  static var smartEQMappingsEnabled: String { string("smartEQ.mappingsEnabled") }
  static var smartEQMappingsDisabled: String { string("smartEQ.mappingsDisabled") }
  static var smartEQMappingsUnavailablePreset: String {
    string("smartEQ.mappingsUnavailablePreset")
  }
  static var smartEQMappingMoveUp: String { string("smartEQ.mappingMoveUp") }
  static var smartEQMappingMoveDown: String { string("smartEQ.mappingMoveDown") }
  static var smartEQMappingDelete: String { string("smartEQ.mappingDelete") }
  static var smartEQMappingEdit: String { string("smartEQ.mappingEdit") }
  static var smartEQMappingPriorityUpHelp: String { string("smartEQ.mappingPriorityUpHelp") }
  static var smartEQMappingPriorityDownHelp: String { string("smartEQ.mappingPriorityDownHelp") }
  static var smartEQErrorEmptyKeyword: String { string("smartEQ.errorEmptyKeyword") }
  static var smartEQErrorKeywordTooLong: String { string("smartEQ.errorKeywordTooLong") }
  static var smartEQErrorLabelTooLong: String { string("smartEQ.errorLabelTooLong") }
  static var smartEQErrorInvalidPreset: String { string("smartEQ.errorInvalidPreset") }
  static var smartEQErrorMetadata: String { string("smartEQ.errorMetadata") }
  static var smartEQErrorPresetUnavailable: String { string("smartEQ.errorPresetUnavailable") }
  static var smartEQErrorFallbackUnavailable: String { string("smartEQ.errorFallbackUnavailable") }
  static var smartEQErrorEQ: String { string("smartEQ.errorEQ") }
  static var smartEQErrorEQUnavailable: String { string("smartEQ.errorEQUnavailable") }
  static var smartEQRetryButton: String { string("smartEQ.retryButton") }
  static var smartEQRetryHelp: String { string("smartEQ.retryHelp") }
  static var smartEQDismissButton: String { string("smartEQ.dismissButton") }
  static var smartEQDismissHelp: String { string("smartEQ.dismissHelp") }
  static var smartEQAccessibilityLabel: String { string("smartEQ.accessibilityLabel") }
  static var smartEQTemplateElectronic: String { string("smartEQ.template.electronic") }
  static var smartEQTemplateDance: String { string("smartEQ.template.dance") }
  static var smartEQTemplateJazz: String { string("smartEQ.template.jazz") }
  static var smartEQTemplateClassical: String { string("smartEQ.template.classical") }
  static var smartEQTemplatePodcast: String { string("smartEQ.template.podcast") }
  static var smartEQTemplatePodcastTitle: String { string("smartEQ.template.podcastTitle") }
  static var smartEQTemplateRock: String { string("smartEQ.template.rock") }
  static var smartEQFailureNotReady: String { string("smartEQ.failure.notReady") }
  static var smartEQFailureDisconnected: String { string("smartEQ.failure.disconnected") }
  static var smartEQFailureTimeout: String { string("smartEQ.failure.timeout") }
  static var smartEQFailureCancelled: String { string("smartEQ.failure.cancelled") }
  static var smartEQFailureUnsupported: String { string("smartEQ.failure.unsupported") }
  static var smartEQFailureUnavailable: String { string("smartEQ.failure.unavailable") }
  static var smartEQFailureMalformed: String { string("smartEQ.failure.malformed") }

  static func smartEQMatchedPreset(_ name: String) -> String {
    format("smartEQ.matchedPresetFormat", name)
  }
  static func smartEQReason(field: String, keyword: String) -> String {
    format("smartEQ.reasonFormat", field, keyword)
  }
  static func smartEQReasonApp(_ bundleID: String) -> String {
    format("smartEQ.reasonAppFormat", bundleID)
  }
  static func smartEQNoMatchFallback(_ preset: String) -> String {
    format("smartEQ.noMatchFallbackFormat", preset)
  }
  static func smartEQMappingsRowDefaultTitle(_ index: Int) -> String {
    format("smartEQ.mappingsRowDefaultTitleFormat", index)
  }
  static func smartEQMappingRuleDetail(field: String, keyword: String) -> String {
    format("smartEQ.mappingRuleDetailFormat", field, keyword)
  }
  static func smartEQMappingRuleAppDetail(_ bundleID: String) -> String {
    format("smartEQ.mappingRuleAppDetailFormat", bundleID)
  }
  static func smartEQMappingToggleLabel(_ title: String) -> String {
    format("smartEQ.mappingToggleLabelFormat", title)
  }
  static func smartEQMappingEditHelp(_ title: String) -> String {
    format("smartEQ.mappingEditHelpFormat", title)
  }
  static func smartEQMappingDeleteHelp(_ title: String) -> String {
    format("smartEQ.mappingDeleteHelpFormat", title)
  }
  static func smartEQMappingsStoreError(_ detail: String) -> String {
    format("smartEQ.mappingsStoreErrorFormat", detail)
  }
  static let smartEQMappingEditorTitleNewKey = "smartEQ.mappingEditorTitleNew"
  static let smartEQMappingEditorTitleEditKey = "smartEQ.mappingEditorTitleEdit"
  static var smartEQMappingEditorLabelLabel: String {
    string("smartEQ.mappingEditorLabelLabel")
  }
  static var smartEQMappingEditorLabelPlaceholder: String {
    string("smartEQ.mappingEditorLabelPlaceholder")
  }
  static var smartEQMappingEditorFieldLabel: String {
    string("smartEQ.mappingEditorFieldLabel")
  }
  static var smartEQMappingEditorKeywordLabel: String {
    string("smartEQ.mappingEditorKeywordLabel")
  }
  static var smartEQMappingEditorKeywordPlaceholder: String {
    string("smartEQ.mappingEditorKeywordPlaceholder")
  }
  static var smartEQMappingEditorPresetLabel: String {
    string("smartEQ.mappingEditorPresetLabel")
  }
  static var smartEQMappingEditorEnabledLabel: String {
    string("smartEQ.mappingEditorEnabledLabel")
  }
  static var smartEQMappingEditorSave: String { string("smartEQ.mappingEditorSave") }
  static var smartEQMappingEditorCancel: String { string("smartEQ.mappingEditorCancel") }
  static var smartEQMappingEditorSaveHelp: String { string("smartEQ.mappingEditorSaveHelp") }
  static var smartEQMappingEditorCancelHelp: String { string("smartEQ.mappingEditorCancelHelp") }
  static func smartEQSectionAccessibility(_ summary: String) -> String {
    format("smartEQ.sectionAccessibilityFormat", summary)
  }
  static func smartEQTrackAccessibility(_ track: String) -> String {
    format("smartEQ.trackAccessibilityFormat", track)
  }
}
