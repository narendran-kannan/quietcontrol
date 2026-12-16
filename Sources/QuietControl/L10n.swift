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
  static var headerDisconnectButton: String { string("header.disconnectButton") }
  static var headerDisconnectHelp: String { string("header.disconnectHelp") }

  static func headerFirmware(_ firmware: String) -> String {
    format("header.firmwareFormat", firmware)
  }

  static func headerSubtitle(model: String, firmware: String) -> String {
    format("header.subtitleFormat", model, firmware)
  }

  static func headerReadyAccessibility(name: String, model: String, firmware: String) -> String {
    format("header.readyAccessibilityFormat", name, model, firmware)
  }

  static func headerNotReadyAccessibility(title: String, status: String) -> String {
    format("header.notReadyAccessibilityFormat", title, status)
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
