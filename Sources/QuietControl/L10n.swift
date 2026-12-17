import Foundation

/// Small localization helper so user-visible copy lives in
/// `Resources/en.lproj/Localizable.strings` rather than being scattered through
/// views and presentation models.
///
/// Lookup order:
/// 1. `Bundle.main` (the assembled `.app` bundle with `Contents/Resources/en.lproj`);
/// 2. `Bundle.module` (SwiftPM's `QuietControl_QuietControl.bundle`, used by
///    tests and by `swift run` without a hand-assembled app bundle).
///
/// Unknown keys fall back to the key itself so tests can catch missing copy.
enum L10n {
  static func string(_ key: String) -> String {
    let main = Bundle.main.localizedString(forKey: key, value: nil, table: "Localizable")
    if main != key, !main.isEmpty {
      return main
    }
    let module = Bundle.module.localizedString(forKey: key, value: nil, table: "Localizable")
    if module != key, !module.isEmpty {
      return module
    }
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

  // MARK: Placeholder sections

  static var sectionListeningModeTitle: String { string("section.listeningMode.title") }
  static var sectionListeningModeDetail: String { string("section.listeningMode.detail") }
  static var sectionSoundTitle: String { string("section.sound.title") }
  static var sectionSoundDetail: String { string("section.sound.detail") }
  static var sectionAudioSourcesTitle: String { string("section.audioSources.title") }
  static var sectionAudioSourcesDetail: String { string("section.audioSources.detail") }
  static var sectionPlaceholderBadge: String { string("section.placeholderBadge") }

  // MARK: Footer

  static var footerLaunchAtLogin: String { string("footer.launchAtLogin") }
  static var footerLaunchAtLoginComingSoon: String { string("footer.launchAtLoginComingSoon") }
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
  static var aboutClose: String { string("about.close") }
  static var aboutAppIconAccessibilityLabel: String {
    string("about.appIconAccessibilityLabel")
  }

  static func aboutVersion(_ shortVersion: String, _ build: String) -> String {
    format("about.versionFormat", shortVersion, build)
  }
}
