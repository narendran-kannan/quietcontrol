import AppKit
import BmapCore
import BmapSession
import Foundation

/// Static project links and system-settings URLs used by the About sheet,
/// footer, and onboarding actions.
enum QuietControlLinks {
  static let repositoryURLString = "https://github.com/narendran-kannan/quietcontrol"
  static let documentationURLString =
    "https://github.com/narendran-kannan/quietcontrol/tree/main/docs"
  static let issuesURLString = "https://github.com/narendran-kannan/quietcontrol/issues"

  /// Opens the Bluetooth pane in System Settings (macOS 13+ URL scheme).
  static let bluetoothSettingsURLString =
    "x-apple.systempreferences:com.apple.BluetoothSettings"

  static var repositoryURL: URL { URL(string: repositoryURLString)! }
  static var documentationURL: URL { URL(string: documentationURLString)! }
  static var issuesURL: URL { URL(string: issuesURLString)! }
  static var bluetoothSettingsURL: URL { URL(string: bluetoothSettingsURLString)! }
}

/// Small injectable wrapper around `NSWorkspace.open` so AppModel tests can
/// assert which URL a button would open without launching System Settings.
@MainActor
protocol URLOpening: Sendable {
  func open(_ url: URL)
}

@MainActor
struct SystemURLOpener: URLOpening {
  init() {}

  func open(_ url: URL) {
    NSWorkspace.shared.open(url)
  }
}

/// Version/build resolved from an app bundle's Info.plist with a fallback to
/// `QuietControlBuild` when running unbundled (`swift run` / tests).
struct AppVersion: Equatable, Sendable {
  let shortVersion: String
  let build: String

  init(shortVersion: String?, build: String?) {
    let trimmedVersion = shortVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedBuild = build?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.shortVersion =
      (trimmedVersion?.isEmpty == false) ? trimmedVersion! : QuietControlBuild.version
    self.build = (trimmedBuild?.isEmpty == false) ? trimmedBuild! : QuietControlBuild.buildNumber
  }

  init(infoDictionary: [String: Any]?) {
    self.init(
      shortVersion: infoDictionary?["CFBundleShortVersionString"] as? String,
      build: infoDictionary?["CFBundleVersion"] as? String
    )
  }

  static func current(bundle: Bundle = .main) -> AppVersion {
    AppVersion(infoDictionary: bundle.infoDictionary)
  }

  static let fallback = AppVersion(shortVersion: nil, build: nil)

  var displayString: String {
    L10n.aboutVersion(shortVersion, build)
  }
}

/// About/settings stub copy and links. Deliberately contains no licence,
/// trial, purchase, or update UI.
struct AboutInfo: Equatable, Sendable {
  let appName: String
  let tagline: String
  let disclaimer: String
  let license: String
  let repositoryURL: URL
  let documentationURL: URL
  let issuesURL: URL

  static func current() -> AboutInfo {
    AboutInfo(
      appName: L10n.appName,
      tagline: L10n.aboutTagline,
      disclaimer: L10n.aboutDisclaimer,
      license: L10n.aboutLicense,
      repositoryURL: QuietControlLinks.repositoryURL,
      documentationURL: QuietControlLinks.documentationURL,
      issuesURL: QuietControlLinks.issuesURL
    )
  }
}

/// Pure formatting helpers for device names shown in the header.
enum DeviceNameFormatter {
  static let defaultMaxLength = 48

  /// Collapses whitespace/newlines and trims; returns nil for empty input.
  static func normalized(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return collapsed.isEmpty ? nil : collapsed
  }

  /// Shortens a long device name with a trailing ellipsis. The full name is
  /// still exposed through `.help` and VoiceOver.
  static func format(
    _ raw: String?,
    fallback: String,
    maxLength: Int = defaultMaxLength
  ) -> String {
    guard let normalized = normalized(raw) else { return fallback }
    guard maxLength > 1, normalized.count > maxLength else { return normalized }
    return String(normalized.prefix(maxLength - 1)) + "…"
  }
}

/// Header presentation derived from `SessionState` / `DeviceInfo`.
struct DeviceHeaderPresentation: Equatable, Sendable {
  let title: String
  let fullTitle: String
  let subtitle: String
  let status: String
  let systemImage: String
  let showsProgress: Bool
  let showsDisconnect: Bool
  let accessibilityLabel: String

  static func make(for state: SessionState) -> DeviceHeaderPresentation {
    switch state {
    case .ready(let info):
      let modelName = info.model.description
      let advertised = DeviceNameFormatter.normalized(info.diagnostics.advertisedName)
      let fullName = advertised ?? modelName
      let title = DeviceNameFormatter.format(fullName, fallback: modelName)
      let subtitle: String
      if advertised != nil {
        subtitle = L10n.headerSubtitle(model: modelName, firmware: info.firmware)
      } else {
        subtitle = L10n.headerFirmware(info.firmware)
      }
      return DeviceHeaderPresentation(
        title: title,
        fullTitle: fullName,
        subtitle: subtitle,
        status: L10n.headerStatusReady,
        systemImage: "headphones",
        showsProgress: false,
        showsDisconnect: true,
        accessibilityLabel: L10n.headerReadyAccessibility(
          name: fullName,
          model: modelName,
          firmware: info.firmware
        )
      )

    case .idle, .connecting, .reconnecting, .unavailable, .failed:
      let onboarding = OnboardingPresentation.make(for: state)
      let title = L10n.headerFallbackTitle
      return DeviceHeaderPresentation(
        title: title,
        fullTitle: title,
        subtitle: onboarding.title,
        status: onboarding.title,
        systemImage: onboarding.systemImage,
        showsProgress: onboarding.showsProgress,
        showsDisconnect: false,
        accessibilityLabel: L10n.headerNotReadyAccessibility(
          title: title,
          status: onboarding.title
        )
      )
    }
  }
}

/// Complete onboarding/permission presentation for every `SessionState`.
///
/// Copy, icon, progress indicator, and button availability are all derived in
/// one pure function so the panel never falls through to a blank state and the
/// mapping is directly unit-testable without SwiftUI or CoreBluetooth.
struct OnboardingPresentation: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case idle
    case connecting
    case reconnecting
    case bluetoothOff
    case bluetoothUnauthorized
    case bluetoothUnsupported
    case bluetoothUnavailable
    case headphonesNotFound
    case timedOut
    case connectionFailed
    case capabilityProbeFailed
    case protocolViolation
    case unexpected
    case ready
  }

  let kind: Kind
  let systemImage: String
  let title: String
  let message: String
  let guidance: String?
  let showsProgress: Bool
  let showsRetry: Bool
  let retryEnabled: Bool
  let showsOpenBluetoothSettings: Bool

  static func make(for state: SessionState) -> OnboardingPresentation {
    switch state {
    case .idle:
      return OnboardingPresentation(
        kind: .idle,
        systemImage: "headphones",
        title: L10n.onboardingIdleTitle,
        message: L10n.onboardingIdleMessage,
        guidance: nil,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )

    case .connecting:
      return OnboardingPresentation(
        kind: .connecting,
        systemImage: "dot.radiowaves.left.and.right",
        title: L10n.onboardingConnectingTitle,
        message: L10n.onboardingConnectingMessage,
        guidance: nil,
        showsProgress: true,
        showsRetry: true,
        retryEnabled: false,
        showsOpenBluetoothSettings: false
      )

    case .reconnecting(let attempt):
      return OnboardingPresentation(
        kind: .reconnecting,
        systemImage: "arrow.triangle.2.circlepath",
        title: L10n.onboardingReconnectingTitle,
        message: L10n.onboardingReconnectingMessage(attempt: attempt),
        guidance: L10n.onboardingReconnectingGuidance,
        showsProgress: true,
        showsRetry: true,
        retryEnabled: false,
        showsOpenBluetoothSettings: false
      )

    case .unavailable(let reason):
      return makeUnavailable(reason)

    case .failed(let reason):
      return makeFailed(reason)

    case .ready(let info):
      let modelName = info.model.description
      let name =
        DeviceNameFormatter.normalized(info.diagnostics.advertisedName) ?? modelName
      let displayName = DeviceNameFormatter.format(name, fallback: modelName)
      return OnboardingPresentation(
        kind: .ready,
        systemImage: "checkmark.circle.fill",
        title: L10n.onboardingReadyTitle,
        message: L10n.onboardingReadyMessage(deviceName: displayName),
        guidance: nil,
        showsProgress: false,
        showsRetry: false,
        retryEnabled: false,
        showsOpenBluetoothSettings: false
      )
    }
  }

  private static func makeUnavailable(_ reason: UnavailableReason) -> OnboardingPresentation {
    switch reason {
    case .bluetoothOff:
      return OnboardingPresentation(
        kind: .bluetoothOff,
        systemImage: "exclamationmark.triangle",
        title: L10n.onboardingBluetoothOffTitle,
        message: L10n.onboardingBluetoothOffMessage,
        guidance: L10n.onboardingBluetoothOffGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: true
      )

    case .bluetoothUnauthorized:
      return OnboardingPresentation(
        kind: .bluetoothUnauthorized,
        systemImage: "lock.slash",
        title: L10n.onboardingBluetoothUnauthorizedTitle,
        message: L10n.onboardingBluetoothUnauthorizedMessage,
        guidance: L10n.onboardingBluetoothUnauthorizedGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: true
      )

    case .bluetoothUnsupported:
      return OnboardingPresentation(
        kind: .bluetoothUnsupported,
        systemImage: "exclamationmark.triangle",
        title: L10n.onboardingBluetoothUnsupportedTitle,
        message: L10n.onboardingBluetoothUnsupportedMessage,
        guidance: L10n.onboardingBluetoothUnsupportedGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )

    case .bluetoothUnavailable(let detail):
      return OnboardingPresentation(
        kind: .bluetoothUnavailable,
        systemImage: "exclamationmark.triangle",
        title: L10n.onboardingBluetoothUnavailableTitle,
        message: L10n.onboardingBluetoothUnavailableMessage(detail: detail),
        guidance: L10n.onboardingBluetoothUnavailableGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )

    case .headphonesNotFound:
      return OnboardingPresentation(
        kind: .headphonesNotFound,
        systemImage: "headphones",
        title: L10n.onboardingNotFoundTitle,
        message: L10n.onboardingNotFoundMessage,
        guidance: L10n.onboardingNotFoundGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )

    case .timedOut(let operation):
      return OnboardingPresentation(
        kind: .timedOut,
        systemImage: "clock",
        title: L10n.onboardingTimeoutTitle,
        message: L10n.onboardingTimeoutMessage(operation: operation),
        guidance: L10n.onboardingTimeoutGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )
    }
  }

  private static func makeFailed(_ reason: SessionFailureReason) -> OnboardingPresentation {
    switch reason {
    case .connectionFailed(let detail):
      return OnboardingPresentation(
        kind: .connectionFailed,
        systemImage: "exclamationmark.triangle",
        title: L10n.onboardingFailedConnectionTitle,
        message: L10n.onboardingFailedConnectionMessage(detail: detail),
        guidance: L10n.onboardingFailedConnectionGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )

    case .capabilityProbeFailed(let detail):
      return OnboardingPresentation(
        kind: .capabilityProbeFailed,
        systemImage: "exclamationmark.triangle",
        title: L10n.onboardingFailedProbeTitle,
        message: L10n.onboardingFailedProbeMessage(detail: detail),
        guidance: L10n.onboardingFailedProbeGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )

    case .protocolViolation(let detail):
      return OnboardingPresentation(
        kind: .protocolViolation,
        systemImage: "exclamationmark.triangle",
        title: L10n.onboardingFailedProtocolTitle,
        message: L10n.onboardingFailedProtocolMessage(detail: detail),
        guidance: L10n.onboardingFailedProtocolGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )

    case .unexpected(let detail):
      return OnboardingPresentation(
        kind: .unexpected,
        systemImage: "exclamationmark.triangle",
        title: L10n.onboardingFailedUnexpectedTitle,
        message: L10n.onboardingFailedUnexpectedMessage(detail: detail),
        guidance: L10n.onboardingFailedUnexpectedGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )
    }
  }
}

/// Clearly-marked placeholder section for features delivered by later M3+
/// issues. Wired to `AppModel.placeholders`.
struct PlaceholderSection: Equatable, Sendable {
  let id: String
  let title: String
  let detail: String
  let systemImage: String

  static func defaults() -> [PlaceholderSection] {
    [
      PlaceholderSection(
        id: "listeningMode",
        title: L10n.sectionListeningModeTitle,
        detail: L10n.sectionListeningModeDetail,
        systemImage: "waveform"
      ),
      PlaceholderSection(
        id: "sound",
        title: L10n.sectionSoundTitle,
        detail: L10n.sectionSoundDetail,
        systemImage: "slider.horizontal.3"
      ),
      PlaceholderSection(
        id: "audioSources",
        title: L10n.sectionAudioSourcesTitle,
        detail: L10n.sectionAudioSourcesDetail,
        systemImage: "hifispeaker.2"
      ),
    ]
  }
}
