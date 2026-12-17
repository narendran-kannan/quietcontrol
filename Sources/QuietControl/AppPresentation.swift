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
  static let acknowledgementsURLString =
    "https://github.com/narendran-kannan/quietcontrol/blob/main/THIRD_PARTY_NOTICES.md"

  /// Opens the Bluetooth pane in System Settings (macOS 13+ URL scheme).
  static let bluetoothSettingsURLString =
    "x-apple.systempreferences:com.apple.BluetoothSettings"

  static var repositoryURL: URL { URL(string: repositoryURLString)! }
  static var documentationURL: URL { URL(string: documentationURLString)! }
  static var issuesURL: URL { URL(string: issuesURLString)! }
  static var acknowledgementsURL: URL { URL(string: acknowledgementsURLString)! }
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
  let acknowledgementsURL: URL

  static func current() -> AboutInfo {
    AboutInfo(
      appName: L10n.appName,
      tagline: L10n.aboutTagline,
      disclaimer: L10n.aboutDisclaimer,
      license: L10n.aboutLicense,
      repositoryURL: QuietControlLinks.repositoryURL,
      documentationURL: QuietControlLinks.documentationURL,
      issuesURL: QuietControlLinks.issuesURL,
      acknowledgementsURL: QuietControlLinks.acknowledgementsURL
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

/// Localized short time / date-time formatting for battery freshness UI.
enum BatteryTimestampFormatter {
  static func time(
    _ date: Date,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = timeZone
    formatter.dateStyle = .none
    formatter.timeStyle = .short
    return formatter.string(from: date)
  }

  static func dateTime(
    _ date: Date,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = timeZone
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter.string(from: date)
  }
}

/// Localized remaining-time formatting for known `2.2` minutes.
enum BatteryDurationFormatter {
  static func format(minutes: UInt16) -> String {
    let total = Int(minutes)
    if total < 60 {
      return L10n.batteryRemainingMinutes(total)
    }
    let hours = total / 60
    let remainder = total % 60
    if remainder == 0 {
      return L10n.batteryRemainingHours(hours)
    }
    return L10n.batteryRemainingHoursMinutes(hours, remainder)
  }
}

/// Charging/cable indicator presentation (QC-20). Copy is deliberately
/// accurate: `2.5 == 1` means "Cable connected" (no charge-rate claim);
/// `0` means "On battery".
struct BatteryChargingPresentation: Equatable, Sendable {
  enum State: Equatable, Sendable {
    case cableConnected
    case onBattery
  }

  let state: State
  let text: String
  let systemImage: String
  let helpText: String
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let containerAccessibilityIdentifier: String

  static func make(for state: State) -> BatteryChargingPresentation {
    switch state {
    case .cableConnected:
      return BatteryChargingPresentation(
        state: .cableConnected,
        text: L10n.batteryChargingCableConnected,
        systemImage: "powerplug.fill",
        helpText: L10n.batteryChargingCableHelp,
        accessibilityLabel: L10n.batteryChargingCableAccessibility,
        accessibilityIdentifier: "battery.cableConnected",
        containerAccessibilityIdentifier: "battery.charging"
      )
    case .onBattery:
      return BatteryChargingPresentation(
        state: .onBattery,
        text: L10n.batteryChargingOnBattery,
        systemImage: "battery.75",
        helpText: L10n.batteryChargingOnBatteryHelp,
        accessibilityLabel: L10n.batteryChargingOnBatteryAccessibility,
        accessibilityIdentifier: "battery.onBattery",
        containerAccessibilityIdentifier: "battery.charging"
      )
    }
  }
}

/// Per-component battery pill presentation for earbuds/generic multi-record
/// devices (QC-20). Missing or `0xFF` components show `—`, never `0%`.
struct BatteryComponentPresentation: Equatable, Sendable {
  let component: UInt8
  let key: String
  let label: String
  let valueText: String
  let percent: UInt8?
  let isUnknown: Bool
  let isLow: Bool
  let isStale: Bool
  let systemImage: String
  let helpText: String
  let accessibilityLabel: String
  let accessibilityIdentifier: String
}

/// Pure mapping from `BatteryStatus` into header/accessibility copy.
///
/// Freshness rules:
/// - Fresh + known percent -> `80%` (low styling only when fresh and <= 20%).
/// - Fresh + no known percent (`0xFF`) -> `—`, never `0%`.
/// - Stale / not ready / failed -> value is kept (dimmed) with
///   `caption == "Battery unavailable"`, and help/accessibility include the
///   old value + timestamp; a never-read battery shows `—`.
///
/// QC-20: for earbuds (from `DeviceCapabilities.earbudsBatteryComponents`) or
/// generic multi-component record devices, `showsComponents` is true and
/// `components` exposes Right/Left/Case (plus unknown component IDs when
/// present) with per-component freshness/low styling; `charging` is present
/// only when fresh and known. Headphones keep the single aggregate pill with
/// no component/charging additions.
struct BatteryPresentation: Equatable, Sendable {
  let valueText: String
  let percent: UInt8?
  let isUnknown: Bool
  let isLow: Bool
  let isStale: Bool
  let isUnavailable: Bool
  let isFresh: Bool
  let systemImage: String
  let caption: String?
  let remainingText: String?
  let helpText: String
  let accessibilityLabel: String
  /// Canonical identifier for the aggregate percentage pill (QC-20). The
  /// existing `header.battery` identifier remains on the same control for
  /// automation compatibility.
  let aggregateAccessibilityIdentifier: String
  let showsComponents: Bool
  let components: [BatteryComponentPresentation]
  let charging: BatteryChargingPresentation?

  static func make(
    status: BatteryStatus?,
    isReady: Bool,
    capabilities: DeviceCapabilities? = nil,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> BatteryPresentation {
    let status = status ?? BatteryStatus.empty
    let hasReading =
      status.lastUpdated != nil || !status.components.isEmpty || status.percent != nil
    let effectiveStale = !isReady || status.isStale || status.failure != nil
    let isFresh = !effectiveStale
    let percentText = status.percent.map { L10n.batteryPercent(Int($0)) } ?? L10n.batteryUnknown
    let timeText = status.lastUpdated.map {
      BatteryTimestampFormatter.time($0, locale: locale, timeZone: timeZone)
    }
    let updatedText = timeText.map(L10n.batteryUpdated)
    let remainingText = status.remainingMinutes.map(BatteryDurationFormatter.format(minutes:))
    let failureText = status.failure.map(failureDescription)

    let showsComponents = usesComponentPresentation(status: status, capabilities: capabilities)
    let componentPresentations = showsComponents
      ? makeComponents(status: status, capabilities: capabilities, isFresh: isFresh, isStale: effectiveStale)
      : []
    let chargingState: BatteryChargingPresentation.State?
    if showsComponents, isFresh {
      switch status.charging {
      case .cableConnected: chargingState = .cableConnected
      case .onBattery: chargingState = .onBattery
      case .unknown, .unsupported: chargingState = nil
      }
    } else {
      chargingState = nil
    }
    let chargingPresentation = chargingState.map(BatteryChargingPresentation.make(for:))

    var helpText: String
    var accessibilityLabel: String

    if isFresh, status.percent != nil {
      var helpParts = [L10n.batteryHelpKnown(percentText)]
      if let remainingText { helpParts.append(remainingText) }
      if let updatedText { helpParts.append(updatedText) }
      helpText = sentence(helpParts)

      var base: String
      if status.isLow {
        if let remainingText {
          base = L10n.batteryAccessibilityKnownRemainingLow(percentText, remaining: remainingText)
        } else {
          base = L10n.batteryAccessibilityKnownLow(percentText)
        }
      } else if let remainingText {
        base = L10n.batteryAccessibilityKnownRemaining(percentText, remaining: remainingText)
      } else {
        base = L10n.batteryAccessibilityKnown(percentText)
      }
      if let timeText {
        accessibilityLabel = L10n.batteryAccessibilityUpdated(base, time: timeText)
      } else {
        accessibilityLabel = base
      }
    } else if isFresh {
      var helpParts = [L10n.batteryLevelUnknown]
      if let updatedText { helpParts.append(updatedText) }
      helpText = sentence(helpParts)
      if let timeText {
        accessibilityLabel = L10n.batteryAccessibilityUpdated(
          L10n.batteryAccessibilityUnknown, time: timeText)
      } else {
        accessibilityLabel = L10n.batteryAccessibilityUnknown
      }
    } else {
      let unavailable = failureText.map(L10n.batteryUnavailableWithReason)
        ?? L10n.batteryUnavailable
      var helpParts = [unavailable]
      if let percentTextValue = status.percent.map({ L10n.batteryPercent(Int($0)) }) {
        if let timeText {
          helpParts.append(L10n.batteryLastKnownAt(percentTextValue, time: timeText))
        } else {
          helpParts.append(L10n.batteryLastKnown(percentTextValue))
        }
      } else if hasReading || failureText != nil {
        helpParts.append(L10n.batteryNoRecentReading)
      }
      helpText = sentence(helpParts)

      let base = L10n.batteryAccessibilityUnavailable
      let withReason =
        failureText.map { L10n.batteryAccessibilityUnavailableReason(base, reason: $0) } ?? base
      if let percentTextValue = status.percent.map({ L10n.batteryPercent(Int($0)) }) {
        if let timeText {
          accessibilityLabel = L10n.batteryAccessibilityLastKnownAt(
            withReason, percentText: percentTextValue, time: timeText)
        } else {
          accessibilityLabel = L10n.batteryAccessibilityLastKnown(
            withReason, percentText: percentTextValue)
        }
      } else {
        accessibilityLabel = withReason
      }
    }

    // Augment the aggregate help/accessibility with per-component and charging
    // details only for component-capable devices. Headphones keep their exact
    // existing copy.
    if !componentPresentations.isEmpty {
      helpText = combinedSentences(helpText, componentPresentations.map(\.helpText))
      accessibilityLabel = combinedSentences(
        accessibilityLabel, componentPresentations.map(\.accessibilityLabel))
    }
    if let chargingPresentation {
      helpText = combinedSentences(helpText, [chargingPresentation.helpText])
      accessibilityLabel = combinedSentences(
        accessibilityLabel, [chargingPresentation.accessibilityLabel])
    }

    return BatteryPresentation(
      valueText: percentText,
      percent: status.percent,
      isUnknown: status.percent == nil,
      isLow: isFresh && status.isLow,
      isStale: effectiveStale,
      isUnavailable: effectiveStale,
      isFresh: isFresh,
      systemImage: batterySystemImage(percent: status.percent),
      caption: effectiveStale && (hasReading || failureText != nil || !isReady)
        ? L10n.batteryUnavailable : nil,
      remainingText: remainingText,
      helpText: helpText,
      accessibilityLabel: accessibilityLabel,
      aggregateAccessibilityIdentifier: "battery.aggregate",
      showsComponents: showsComponents,
      components: componentPresentations,
      charging: chargingPresentation
    )
  }

  private static func usesComponentPresentation(
    status: BatteryStatus,
    capabilities: DeviceCapabilities?
  ) -> Bool {
    if let capabilities, !capabilities.earbudsBatteryComponents.isEmpty {
      return true
    }
    // Generic unknown multi-record devices are grouped by component ID when
    // they report right/left/case or unknown component IDs.
    return status.components.contains { component in
      component.component == 1 || component.component == 2 || component.component == 3
        || component.component > 4
    }
  }

  private static func displayComponentIDs(
    status: BatteryStatus,
    capabilities: DeviceCapabilities?
  ) -> [UInt8] {
    if let capabilities, !capabilities.earbudsBatteryComponents.isEmpty {
      var ids: [UInt8] = []
      for component in capabilities.earbudsBatteryComponents {
        let id: UInt8
        switch component {
        case .right: id = 1
        case .left: id = 2
        case .chargingCase: id = 3
        case .combined: id = 4
        }
        if id != 4, !ids.contains(id) {
          ids.append(id)
        }
      }
      return ids.isEmpty ? [1, 2, 3] : ids
    }
    let ids = status.components.map(\.component)
      .filter { $0 != 0 && $0 != 4 }
      .sorted()
    return ids.isEmpty ? [1, 2, 3] : ids
  }

  private static func makeComponents(
    status: BatteryStatus,
    capabilities: DeviceCapabilities?,
    isFresh: Bool,
    isStale: Bool
  ) -> [BatteryComponentPresentation] {
    let ids = displayComponentIDs(status: status, capabilities: capabilities)
    return ids.map { id in
      let component = status.component(id)
      let percent = component?.percent
      let isUnknown = percent == nil
      let isLow = isFresh && (percent.map { $0 <= 20 } ?? false)
      let valueText = percent.map { L10n.batteryPercent(Int($0)) } ?? L10n.batteryUnknown
      let key: String
      let label: String
      switch id {
      case 1:
        key = "right"
        label = L10n.batteryComponentRight
      case 2:
        key = "left"
        label = L10n.batteryComponentLeft
      case 3:
        key = "case"
        label = L10n.batteryComponentCase
      case 4:
        key = "combined"
        label = L10n.batteryComponentCombined
      default:
        key = "\(id)"
        label = L10n.batteryComponentOther(Int(id))
      }
      let accessibilityLabel: String
      let helpText: String
      if component?.percent != nil {
        accessibilityLabel = isLow
          ? L10n.batteryComponentKnownLow(label: label, value: valueText)
          : L10n.batteryComponentKnown(label: label, value: valueText)
        if let minutes = component?.minutesRemaining {
          helpText = L10n.batteryComponentHelpKnownRemaining(
            label: label,
            value: valueText,
            remaining: BatteryDurationFormatter.format(minutes: minutes))
        } else {
          helpText = L10n.batteryComponentHelpKnown(label: label, value: valueText)
        }
      } else {
        accessibilityLabel = L10n.batteryComponentUnknown(label: label)
        helpText = accessibilityLabel
      }
      return BatteryComponentPresentation(
        component: id,
        key: key,
        label: label,
        valueText: valueText,
        percent: percent,
        isUnknown: isUnknown,
        isLow: isLow,
        isStale: isStale,
        systemImage: batterySystemImage(percent: percent),
        helpText: helpText,
        accessibilityLabel: accessibilityLabel,
        accessibilityIdentifier: "battery.component.\(key)"
      )
    }
  }

  /// Appends extra sentence fragments to an existing sentence without double
  /// periods and without changing the base when there are no extras.
  private static func combinedSentences(_ base: String, _ extras: [String]) -> String {
    let filtered = extras.filter { !$0.isEmpty }
    guard !filtered.isEmpty else { return base }
    var parts: [String] = []
    if !base.isEmpty {
      parts.append(base.hasSuffix(".") ? String(base.dropLast()) : base)
    }
    for extra in filtered {
      parts.append(extra.hasSuffix(".") ? String(extra.dropLast()) : extra)
    }
    return parts.joined(separator: ". ") + "."
  }

  static func failureDescription(_ failure: BatteryFailure) -> String {
    switch failure {
    case .notReady:
      L10n.batteryFailureNotReady
    case .timeout:
      L10n.batteryFailureTimeout
    case .cancelled:
      L10n.batteryFailureCancelled
    case .disconnected:
      L10n.batteryFailureDisconnected
    case .malformedResponse:
      L10n.batteryFailureMalformedResponse
    case .protocolError(let detail):
      L10n.batteryFailureProtocolError(detail)
    case .failed(let detail):
      L10n.batteryFailureFailed(detail)
    }
  }

  private static func sentence(_ parts: [String]) -> String {
    let filtered = parts.filter { !$0.isEmpty }
    guard !filtered.isEmpty else { return "" }
    return filtered.joined(separator: ". ") + "."
  }

  private static func batterySystemImage(percent: UInt8?) -> String {
    guard let percent else { return "battery.0" }
    switch percent {
    case 88...:
      return "battery.100"
    case 63...:
      return "battery.75"
    case 38...:
      return "battery.50"
    case 13...:
      return "battery.25"
    default:
      return "battery.0"
    }
  }
}

/// State-dependent header actions (logic only; `HeaderView` dispatches them
/// through `AppModel` methods).
enum HeaderActionKind: String, Equatable, Sendable, CaseIterable {
  case connect
  case retry
  case cancel
  case disconnect
  case refresh
  case openBluetoothSettings
}

struct HeaderAction: Equatable, Sendable {
  let kind: HeaderActionKind
  let title: String
  let help: String
  let systemImage: String?
  let accessibilityIdentifier: String
  let isEnabled: Bool
  let showsProgress: Bool
}

/// Header presentation derived from `SessionState`, `DeviceInfo` and battery.
struct DeviceHeaderPresentation: Equatable, Sendable {
  let title: String
  let fullTitle: String
  let subtitle: String
  let status: String
  let systemImage: String
  let showsProgress: Bool
  let showsDisconnect: Bool
  let battery: BatteryPresentation
  let actions: [HeaderAction]
  let accessibilityLabel: String

  static func make(
    for state: SessionState,
    battery: BatteryStatus? = nil,
    capabilities: DeviceCapabilities? = nil,
    isRefreshingBattery: Bool = false,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> DeviceHeaderPresentation {
    let onboarding = OnboardingPresentation.make(for: state)
    let status = statusText(for: state)
    let isReady: Bool
    if case .ready = state { isReady = true } else { isReady = false }
    let batteryPresentation = BatteryPresentation.make(
      status: battery,
      isReady: isReady,
      capabilities: capabilities,
      locale: locale,
      timeZone: timeZone
    )
    let actions = actions(for: state, onboarding: onboarding, isRefreshingBattery: isRefreshingBattery)
    let showsDisconnect = actions.contains { $0.kind == .disconnect }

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
      let baseAccessibility = L10n.headerReadyAccessibility(
        name: fullName,
        model: modelName,
        firmware: info.firmware
      )
      return DeviceHeaderPresentation(
        title: title,
        fullTitle: fullName,
        subtitle: subtitle,
        status: status,
        systemImage: "headphones",
        showsProgress: false,
        showsDisconnect: showsDisconnect,
        battery: batteryPresentation,
        actions: actions,
        accessibilityLabel: "\(baseAccessibility). \(batteryPresentation.accessibilityLabel)"
      )

    case .idle, .connecting, .reconnecting, .unavailable, .failed:
      let title = L10n.headerFallbackTitle
      let baseAccessibility = L10n.headerNotReadyAccessibility(title: title, status: status)
      return DeviceHeaderPresentation(
        title: title,
        fullTitle: title,
        subtitle: onboarding.title,
        status: status,
        systemImage: onboarding.systemImage,
        showsProgress: onboarding.showsProgress,
        showsDisconnect: showsDisconnect,
        battery: batteryPresentation,
        actions: actions,
        accessibilityLabel:
          "\(baseAccessibility). \(onboarding.title). \(batteryPresentation.accessibilityLabel)"
      )
    }
  }

  /// Explicit header status copy for every `SessionState`.
  static func statusText(for state: SessionState) -> String {
    switch state {
    case .ready:
      return L10n.headerStatusReady
    case .idle:
      return L10n.headerStatusIdle
    case .connecting:
      return L10n.headerStatusConnecting
    case .reconnecting(let attempt):
      return L10n.headerReconnectingStatus(attempt: attempt)
    case .unavailable(let reason):
      switch reason {
      case .headphonesNotFound:
        return L10n.headerStatusHeadphonesNotFound
      case .bluetoothOff, .bluetoothUnauthorized, .bluetoothUnsupported, .bluetoothUnavailable:
        return L10n.headerStatusBluetoothUnavailable
      case .timedOut(let operation):
        return L10n.headerTimedOutStatus(operation: operation)
      }
    case .failed(let reason):
      switch reason {
      case .connectionFailed(let detail):
        return L10n.headerFailedConnectionStatus(detail: detail)
      case .capabilityProbeFailed(let detail):
        return L10n.headerFailedProbeStatus(detail: detail)
      case .protocolViolation(let detail):
        return L10n.headerFailedProtocolStatus(detail: detail)
      case .unexpected(let detail):
        return L10n.headerFailedUnexpectedStatus(detail: detail)
      case .classicFallback(let failure):
        return L10n.headerClassicFallbackStatus(ConnectionSettingsPresentation.describe(failure))
      }
    }
  }

  private static func actions(
    for state: SessionState,
    onboarding: OnboardingPresentation,
    isRefreshingBattery: Bool
  ) -> [HeaderAction] {
    switch state {
    case .idle:
      return [
        HeaderAction(
          kind: .connect,
          title: L10n.headerConnectButton,
          help: L10n.headerConnectHelp,
          systemImage: "link",
          accessibilityIdentifier: "header.connectButton",
          isEnabled: true,
          showsProgress: false
        )
      ]
    case .connecting, .reconnecting:
      return [
        HeaderAction(
          kind: .cancel,
          title: L10n.headerCancelButton,
          help: L10n.headerCancelHelp,
          systemImage: "xmark",
          accessibilityIdentifier: "header.cancelButton",
          isEnabled: true,
          showsProgress: false
        )
      ]
    case .ready:
      return [
        HeaderAction(
          kind: .refresh,
          title: L10n.headerRefreshButton,
          help: L10n.headerRefreshHelp,
          systemImage: "arrow.clockwise",
          accessibilityIdentifier: "header.refreshButton",
          isEnabled: !isRefreshingBattery,
          showsProgress: isRefreshingBattery
        ),
        HeaderAction(
          kind: .disconnect,
          title: L10n.headerDisconnectButton,
          help: L10n.headerDisconnectHelp,
          systemImage: "xmark.circle",
          accessibilityIdentifier: "header.disconnectButton",
          isEnabled: true,
          showsProgress: false
        ),
      ]
    case .unavailable:
      var result = [
        HeaderAction(
          kind: .retry,
          title: L10n.headerRetryButton,
          help: L10n.headerRetryHelp,
          systemImage: "arrow.clockwise",
          // Retained from the QC-10 onboarding card after moving actions to
          // the header so existing automation/VoiceOver identifiers stay stable.
          accessibilityIdentifier: "onboarding.retryButton",
          isEnabled: onboarding.retryEnabled,
          showsProgress: false
        )
      ]
      if onboarding.showsOpenBluetoothSettings {
        result.append(
          HeaderAction(
            kind: .openBluetoothSettings,
            title: L10n.onboardingOpenBluetoothSettingsButton,
            help: L10n.headerOpenBluetoothSettingsHelp,
            systemImage: "gearshape",
            // Retained from the QC-10 onboarding card; see retry above.
            accessibilityIdentifier: "onboarding.openBluetoothSettingsButton",
            isEnabled: true,
            showsProgress: false
          )
        )
      }
      return result
    case .failed:
      return [
        HeaderAction(
          kind: .retry,
          title: L10n.headerRetryButton,
          help: L10n.headerRetryHelp,
          systemImage: "arrow.clockwise",
          accessibilityIdentifier: "onboarding.retryButton",
          isEnabled: true,
          showsProgress: false
        )
      ]
    }
  }
}

/// Pure menu-bar label mapping (QC-11).
///
/// Template menu-bar images cannot be tinted red reliably on macOS, so low
/// battery (fresh, known, <= 20%) is signalled with a template warning glyph
/// (`exclamationmark.triangle`) beside the headphones glyph plus the
/// percentage text. The percentage text is shown only when ready with a
/// known fresh reading; unknown/stale/not-ready readings hide it.
struct MenuBarPresentation: Equatable, Sendable {
  let systemImage: String
  let warningSystemImage: String?
  let percentageText: String?
  let isLow: Bool
  let accessibilityLabel: String

  var showsPercentage: Bool { percentageText != nil }

  static func make(
    for state: SessionState,
    battery: BatteryStatus? = nil
  ) -> MenuBarPresentation {
    let isReady: Bool
    if case .ready = state { isReady = true } else { isReady = false }
    guard isReady else {
      return MenuBarPresentation(
        systemImage: "headphones",
        warningSystemImage: nil,
        percentageText: nil,
        isLow: false,
        accessibilityLabel: L10n.menuBarAccessibilityStatus(
          DeviceHeaderPresentation.statusText(for: state)
        )
      )
    }

    let status = battery ?? BatteryStatus.empty
    let isFresh = !status.isStale && status.failure == nil
    if isFresh, let percent = status.percent {
      let percentText = L10n.batteryPercent(Int(percent))
      let low = percent <= 20
      return MenuBarPresentation(
        systemImage: "headphones",
        warningSystemImage: low ? "exclamationmark.triangle" : nil,
        percentageText: percentText,
        isLow: low,
        accessibilityLabel: low
          ? L10n.menuBarAccessibilityReadyLow(percentText)
          : L10n.menuBarAccessibilityReadyKnown(percentText)
      )
    }

    if isFresh {
      return MenuBarPresentation(
        systemImage: "headphones",
        warningSystemImage: nil,
        percentageText: nil,
        isLow: false,
        accessibilityLabel: L10n.menuBarAccessibilityReadyUnknown
      )
    }

    return MenuBarPresentation(
      systemImage: "headphones",
      warningSystemImage: nil,
      percentageText: nil,
      isLow: false,
      accessibilityLabel: L10n.menuBarAccessibilityReadyUnavailable
    )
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
    case classicFallback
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

    case .classicFallback(let failure):
      return OnboardingPresentation(
        kind: .classicFallback,
        systemImage: "exclamationmark.triangle",
        title: L10n.connectionOnboardingTitle,
        message: L10n.connectionOnboardingMessage(
          ConnectionSettingsPresentation.describe(failure)),
        guidance: L10n.connectionOnboardingGuidance,
        showsProgress: false,
        showsRetry: true,
        retryEnabled: true,
        showsOpenBluetoothSettings: false
      )
    }
  }
}

// MARK: - Listening Mode (QC-12)

/// Pure presentation for one selectable Quiet/Aware/Immersion row.
struct ListeningModeRowPresentation: Equatable, Sendable {
  let preset: ListeningModePreset
  let index: UInt8
  let id: String
  let title: String
  let description: String
  let systemImage: String
  /// Checkmark is shown only for the confirmed preset row (never the pending
  /// target, and never for cinema/custom/live-modified/unknown modes).
  let isConfirmed: Bool
  /// Spinner is shown on the in-flight target row.
  let isPending: Bool
  let isEnabled: Bool
  let accessibilityLabel: String
  let accessibilityHint: String
  let accessibilityIdentifier: String
  let checkmarkIdentifier: String
  let spinnerIdentifier: String

  var showsCheckmark: Bool { isConfirmed }
  var showsSpinner: Bool { isPending }
}

struct ListeningModeRefreshPresentation: Equatable, Sendable {
  let title: String
  let help: String
  let systemImage: String
  let accessibilityIdentifier: String
  let isEnabled: Bool
  let showsProgress: Bool
}

struct ListeningModeBannerPresentation: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    /// `0xFF` live-modified or unknown/non-preset index.
    case modified
    /// `0xFF` resolved read-only to modified Immersion Still/Motion (QC-14).
    case modifiedImmersion
    /// Cinema (`3`) or a custom slot (`4...10`): neutral note, no highlight.
    case otherPreset
  }

  let kind: Kind
  let text: String
  let systemImage: String
  let accessibilityIdentifier: String
}

enum ListeningModeErrorKind: Equatable, Sendable {
  case switchFailure
  case readFailure
}

struct ListeningModeErrorPresentation: Equatable, Sendable {
  let kind: ListeningModeErrorKind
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

/// Complete Listening Mode section presentation derived from
/// `ListeningModeStatus`, session readiness, and refresh state.
///
/// Truthfulness rules:
/// - Only a fresh confirmed `0/1/2` preset highlights/checks a row.
/// - A pending target shows a spinner and is never shown as confirmed; rows are
///   disabled while switching/refreshing/not ready/unavailable.
/// - `0xFF` and unknown/non-preset indices show the exact "modified" banner
///   with no preset highlighted; Cinema/custom show a neutral current-mode note.
/// - Switch failures keep/restore the previous confirmed row and add an inline
///   error row with Retry (disabled when not retryable/ready) and Cancel.
struct ListeningModePresentation: Equatable, Sendable {
  let title: String
  let rows: [ListeningModeRowPresentation]
  let refresh: ListeningModeRefreshPresentation
  let banner: ListeningModeBannerPresentation?
  let error: ListeningModeErrorPresentation?
  let statusMessage: String?
  let showsLoading: Bool
  let isUnavailable: Bool
  let isSwitching: Bool
  let accessibilityLabel: String

  static func make(
    status: ListeningModeStatus,
    isReady: Bool,
    isRefreshing: Bool,
    immersive: ImmersiveAudioStatus = .empty
  ) -> ListeningModePresentation {
    let freshAvailable = isReady && !status.isStale && status.failure == nil
    let isUnavailable = !isReady || status.isStale || status.failure != nil
    let freshPreset = freshAvailable ? status.freshPreset : nil
    let pendingTarget = status.isSwitching ? status.pendingTarget : nil
    let rowsSelectable = isReady && !isRefreshing && !status.isSwitching && !isUnavailable

    let rows = ListeningModePreset.allCases.map { preset -> ListeningModeRowPresentation in
      let isPending = pendingTarget == preset
      let isConfirmed = freshPreset == preset && !isPending
      let title = title(for: preset)
      let description = description(for: preset)
      let stateText: String
      if isConfirmed {
        stateText = L10n.listeningModeRowStateSelected
      } else if isPending {
        stateText = L10n.listeningModeRowStateSwitching
      } else if isUnavailable {
        stateText = L10n.listeningModeRowStateUnavailable
      } else {
        stateText = L10n.listeningModeRowStateNotSelected
      }
      let id = preset.identifier
      return ListeningModeRowPresentation(
        preset: preset,
        index: preset.index,
        id: id,
        title: title,
        description: description,
        systemImage: systemImage(for: preset),
        isConfirmed: isConfirmed,
        isPending: isPending,
        isEnabled: rowsSelectable,
        accessibilityLabel: L10n.listeningModeRowAccessibility(
          title: title, description: description, state: stateText),
        accessibilityHint: L10n.listeningModeRowHint(title),
        accessibilityIdentifier: "mode.row.\(id)",
        checkmarkIdentifier: "mode.checkmark.\(id)",
        spinnerIdentifier: "mode.spinner.\(id)"
      )
    }

    let refresh = ListeningModeRefreshPresentation(
      title: L10n.listeningModeRefreshButton,
      help: L10n.listeningModeRefreshHelp,
      systemImage: "arrow.clockwise",
      accessibilityIdentifier: "mode.refreshButton",
      isEnabled: isReady && !isRefreshing && !status.isSwitching,
      showsProgress: isRefreshing
    )

    let banner: ListeningModeBannerPresentation? = {
      guard isReady, !isUnavailable, let mode = status.mode else { return nil }
      switch mode {
      case .quiet, .aware, .immersion:
        return nil
      case .liveModified:
        if !immersive.isStale,
          case .modifiedImmersion(let setting) = immersive.effectiveState
        {
          let settingTitle = setting == .motion ? L10n.immersiveMotion : L10n.immersiveStill
          return ListeningModeBannerPresentation(
            kind: .modifiedImmersion,
            text: L10n.immersiveModifiedBanner(settingTitle),
            systemImage: "waveform",
            accessibilityIdentifier: "immersive.modifiedBanner"
          )
        }
        return ListeningModeBannerPresentation(
          kind: .modified,
          text: L10n.listeningModeModifiedBanner,
          systemImage: "exclamationmark.triangle",
          accessibilityIdentifier: "mode.banner"
        )
      case .unknown(_):
        return ListeningModeBannerPresentation(
          kind: .modified,
          text: L10n.listeningModeModifiedBanner,
          systemImage: "exclamationmark.triangle",
          accessibilityIdentifier: "mode.banner"
        )
      case .cinema, .custom(_):
        return ListeningModeBannerPresentation(
          kind: .otherPreset,
          text: L10n.listeningModeOtherPresetBanner(mode.label),
          systemImage: "info.circle",
          accessibilityIdentifier: "mode.banner"
        )
      }
    }()

    let error: ListeningModeErrorPresentation? = {
      if let switchFailure = status.switchFailure {
        let targetTitle = title(for: switchFailure.target)
        return ListeningModeErrorPresentation(
          kind: .switchFailure,
          message: L10n.listeningModeSwitchError,
          detail: L10n.listeningModeErrorDetail(
            target: targetTitle,
            reason: failureDescription(switchFailure.failure)
          ),
          targetTitle: targetTitle,
          retryTitle: L10n.listeningModeRetryButton,
          cancelTitle: L10n.listeningModeCancelButton,
          showsRetry: true,
          isRetryEnabled: isReady && !isRefreshing && !status.isSwitching
            && switchFailure.isRetryable,
          showsCancel: true,
          accessibilityIdentifier: "mode.error",
          retryIdentifier: "mode.retryButton",
          cancelIdentifier: "mode.cancelButton"
        )
      }
      if isReady, let failure = status.failure {
        return ListeningModeErrorPresentation(
          kind: .readFailure,
          message: L10n.listeningModeReadError,
          detail: failureDescription(failure),
          targetTitle: nil,
          retryTitle: L10n.listeningModeRetryButton,
          cancelTitle: L10n.listeningModeCancelButton,
          showsRetry: true,
          isRetryEnabled: isReady && !isRefreshing && !status.isSwitching,
          showsCancel: true,
          accessibilityIdentifier: "mode.error",
          retryIdentifier: "mode.retryButton",
          cancelIdentifier: "mode.cancelButton"
        )
      }
      // An initial "refresh never succeeded" state is presented via the
      // loading/unavailable placeholder; no synthetic error row.
      return nil
    }()

    let statusMessage: String? = {
      if !isReady { return L10n.listeningModeNotConnected }
      if status.failure != nil { return L10n.listeningModeUnavailable }
      if status.isStale || status.mode == nil {
        return isRefreshing ? L10n.listeningModeLoading : L10n.listeningModeUnavailable
      }
      return nil
    }()

    let showsLoading =
      isReady && isRefreshing && (status.isStale || status.mode == nil || status.failure != nil)

    let summary: String
    if let freshPreset {
      summary = L10n.listeningModeRowAccessibility(
        title: title(for: freshPreset),
        description: description(for: freshPreset),
        state: L10n.listeningModeRowStateSelected
      )
    } else if let banner {
      summary = banner.text
    } else if let error {
      summary = error.message
    } else if let statusMessage {
      summary = statusMessage
    } else {
      summary = L10n.listeningModeUnavailable
    }

    return ListeningModePresentation(
      title: L10n.listeningModeTitle,
      rows: rows,
      refresh: refresh,
      banner: banner,
      error: error,
      statusMessage: statusMessage,
      showsLoading: showsLoading,
      isUnavailable: isUnavailable,
      isSwitching: status.isSwitching,
      accessibilityLabel: L10n.listeningModeSectionAccessibility(summary)
    )
  }

  static func title(for preset: ListeningModePreset) -> String {
    switch preset {
    case .quiet: L10n.listeningModeQuietTitle
    case .aware: L10n.listeningModeAwareTitle
    case .immersion: L10n.listeningModeImmersionTitle
    }
  }

  static func description(for preset: ListeningModePreset) -> String {
    switch preset {
    case .quiet: L10n.listeningModeQuietDescription
    case .aware: L10n.listeningModeAwareDescription
    case .immersion: L10n.listeningModeImmersionDescription
    }
  }

  static func systemImage(for preset: ListeningModePreset) -> String {
    switch preset {
    case .quiet: "speaker.slash.fill"
    case .aware: "ear"
    case .immersion: "waveform"
    }
  }

  static func failureDescription(_ failure: ListeningModeFailure) -> String {
    switch failure {
    case .notReady:
      L10n.listeningModeFailureNotReady()
    case .modeSwitchInProgress:
      L10n.listeningModeFailureInProgress()
    case .invalidMode:
      L10n.listeningModeFailureInvalidMode()
    case .timeout:
      L10n.listeningModeFailureTimeout()
    case .cancelled:
      L10n.listeningModeFailureCancelled()
    case .disconnected:
      L10n.listeningModeFailureDisconnected()
    case .malformedResponse:
      L10n.listeningModeFailureMalformedResponse()
    case .deviceError(let detail):
      L10n.listeningModeFailureDeviceError(detail)
    case .unexpectedResponse(let detail):
      L10n.listeningModeFailureUnexpectedResponse(detail)
    case .mismatchedMode(let requested, let actual):
      L10n.listeningModeFailureMismatched(requested: Int(requested), actual: Int(actual))
    case .failed(let detail):
      L10n.listeningModeFailureFailed(detail)
    }
  }
}

// MARK: - Immersive Audio (QC-14)

struct ImmersiveModifiedBannerPresentation: Equatable, Sendable {
  let text: String
  let systemImage: String
  let accessibilityIdentifier: String
}

struct ImmersiveSegmentPresentation: Equatable, Sendable {
  let target: ImmersiveSpatialTarget
  let title: String
  let systemImage: String
  /// Confirmed selection styling only for the last confirmed hardware setting.
  let isConfirmed: Bool
  /// Spinner shown on the in-flight target segment.
  let isPending: Bool
  let isEnabled: Bool
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let pendingIdentifier: String

  var showsPendingSpinner: Bool { isPending }
}

struct ImmersiveErrorPresentation: Equatable, Sendable {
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

/// Pure Immersive Audio control presentation derived from
/// `ImmersiveAudioStatus`, the listening-mode status, and capabilities.
///
/// Visibility/truthfulness rules:
/// - The Still | Motion control is visible only when Immersion is the fresh
///   effective mode: preset Immersion (2), or `0xFF` resolved read-only to
///   modified Immersion. Quiet/Aware/Cinema/custom/unknown and unresolved
///   `0xFF` hide the control (the generic modified banner stays for `0xFF`).
/// - Unverified/disabled write profiles and unknown `.none` products show a
///   disabled control with the localized “Immersive Audio unavailable” copy
///   and never issue a write.
/// - Only the confirmed spatial setting is marked selected; a pending target
///   shows a spinner and disables both segments until confirmation.
/// - A set failure rolls back to the previous confirmed selection and adds an
///   inline Retry/Cancel row; guard/device rejections, unconfirmed
///   echo/read-back/mode changes, and unavailable profiles map to the spec copy.
struct ImmersiveAudioPresentation: Equatable, Sendable {
  let title: String
  let isVisible: Bool
  let isEnabled: Bool
  let isModifiedImmersion: Bool
  let confirmedSetting: SpatialAudioSetting?
  let pendingTarget: ImmersiveSpatialTarget?
  let isSetting: Bool
  let showsLoading: Bool
  let unavailableText: String?
  let modifiedBanner: ImmersiveModifiedBannerPresentation?
  let still: ImmersiveSegmentPresentation
  let motion: ImmersiveSegmentPresentation
  let error: ImmersiveErrorPresentation?
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let unavailableIdentifier: String

  static func make(
    status: ImmersiveAudioStatus,
    listening: ListeningModeStatus,
    capabilities: DeviceCapabilities?,
    isReady: Bool,
    isSwitching: Bool,
    isRefreshing: Bool
  ) -> ImmersiveAudioPresentation {
    let freshMode: ListeningMode? = {
      guard isReady, !listening.isStale, listening.failure == nil else { return nil }
      return listening.mode
    }()

    let path = capabilities?.immersivePath ?? status.path ?? .none
    let writesEnabled = capabilities?.supportsImmersiveWrites ?? status.writesEnabled
    let modeFreshAvailable = freshMode != nil && !isSwitching

    var isVisible = false
    var confirmedSetting: SpatialAudioSetting?
    var isModified = false

    if case .immersion = freshMode {
      isVisible = true
      if !status.isStale, case .presetImmersion(let setting) = status.effectiveState {
        confirmedSetting = setting
      }
    } else if freshMode == .liveModified {
      isModified = true
      if !status.isStale, case .modifiedImmersion(let setting) = status.effectiveState,
        path != .none
      {
        isVisible = true
        confirmedSetting = setting
      }
    }

    if !isVisible {
      return ImmersiveAudioPresentation(
        title: L10n.immersiveTitle,
        isVisible: false,
        isEnabled: false,
        isModifiedImmersion: false,
        confirmedSetting: nil,
        pendingTarget: nil,
        isSetting: false,
        showsLoading: false,
        unavailableText: nil,
        modifiedBanner: nil,
        still: hiddenSegment(.still),
        motion: hiddenSegment(.motion),
        error: nil,
        accessibilityLabel: L10n.immersiveTitle,
        accessibilityIdentifier: "section.immersiveAudio",
        unavailableIdentifier: "immersive.unavailable"
      )
    }

    let profileWritable = path != .none && writesEnabled
    let hasResult = status.isStale == false
    let hasReadFailure = status.failure != nil
    let unavailable: Bool = {
      if !profileWritable { return true }
      if hasReadFailure { return true }
      // Preset Immersion with a resolved read is available; unresolved
      // without a recorded failure while resolution is running is loading.
      return false
    }()
    let unavailableText: String? = {
      guard unavailable else { return nil }
      if !profileWritable || path == .none || hasReadFailure {
        return L10n.immersiveUnavailable
      }
      return nil
    }()

    let isRefreshAffecting = isRefreshing || isSwitching
    let canInteract =
      modeFreshAvailable && profileWritable && !unavailable && hasResult
      && confirmedSetting != nil && status.effectiveState != .presetImmersionUnresolved
      && !status.isSetting && !isRefreshAffecting && isVisible

    let pendingTarget = status.isSetting ? status.pendingTarget : nil

    func segment(_ target: ImmersiveSpatialTarget) -> ImmersiveSegmentPresentation {
      let label = target == .still ? L10n.immersiveStill : L10n.immersiveMotion
      let isConfirmed = confirmedSetting == target.setting
        && !(status.isSetting && pendingTarget == target)
      let isPending = pendingTarget == target
      let stateText: String
      if isPending {
        stateText = L10n.immersiveSegmentSwitching
      } else if isConfirmed {
        stateText = L10n.immersiveSegmentSelected
      } else {
        stateText = L10n.immersiveSegmentNotSelected
      }
      return ImmersiveSegmentPresentation(
        target: target,
        title: label,
        systemImage: target == .still ? "waveform.path" : "waveform.path.ecg",
        isConfirmed: isConfirmed,
        isPending: isPending,
        isEnabled: canInteract && !status.isSetting,
        accessibilityLabel: L10n.immersiveSegmentAccessibility(
          label: label, state: stateText),
        accessibilityIdentifier: "immersive.segment.\(target.identifier)",
        pendingIdentifier: "immersive.pending.\(target.identifier)"
      )
    }

    let still = segment(.still)
    let motion = segment(.motion)

    let modifiedBanner: ImmersiveModifiedBannerPresentation? = {
      guard isModified, let confirmedSetting else { return nil }
      let title = confirmedSetting == .motion ? L10n.immersiveMotion : L10n.immersiveStill
      return ImmersiveModifiedBannerPresentation(
        text: L10n.immersiveModifiedBanner(title),
        systemImage: "waveform",
        accessibilityIdentifier: "immersive.modifiedBanner"
      )
    }()

    let error: ImmersiveErrorPresentation? = {
      guard let setFailure = status.setFailure else { return nil }
      let targetTitle = setFailure.target == .still ? L10n.immersiveStill : L10n.immersiveMotion
      let message = message(for: setFailure.failure)
      let detail = L10n.immersiveErrorDetail(
        target: targetTitle,
        reason: failureDescription(setFailure.failure)
      )
      let retryEnabled =
        isReady && isVisible && profileWritable && !unavailable && !status.isSetting
        && !isSwitching && !isRefreshing && setFailure.isRetryable
      return ImmersiveErrorPresentation(
        message: message,
        detail: detail,
        targetTitle: targetTitle,
        retryTitle: L10n.immersiveRetryButton,
        cancelTitle: L10n.immersiveCancelButton,
        showsRetry: true,
        isRetryEnabled: retryEnabled,
        showsCancel: true,
        accessibilityIdentifier: "immersive.error",
        retryIdentifier: "immersive.retryButton",
        cancelIdentifier: "immersive.cancelButton"
      )
    }()

    let selectedTitle: String? = confirmedSetting.flatMap { setting in
      switch setting {
      case .still: L10n.immersiveStill
      case .motion: L10n.immersiveMotion
      case .off, .unsupported: nil
      }
    }
    let summary: String
    if let error {
      summary = error.message
    } else if let unavailableText {
      summary = unavailableText
    } else if let selectedTitle {
      summary = selectedTitle
    } else {
      summary = L10n.immersiveStill
    }

    return ImmersiveAudioPresentation(
      title: L10n.immersiveTitle,
      isVisible: true,
      isEnabled: canInteract && !status.isSetting,
      isModifiedImmersion: isModified,
      confirmedSetting: confirmedSetting,
      pendingTarget: pendingTarget,
      isSetting: status.isSetting,
      showsLoading: isRefreshAffecting || (status.isStale && !unavailable),
      unavailableText: unavailableText,
      modifiedBanner: modifiedBanner,
      still: still,
      motion: motion,
      error: error,
      accessibilityLabel: L10n.immersiveSectionAccessibility(summary),
      accessibilityIdentifier: "section.immersiveAudio",
      unavailableIdentifier: "immersive.unavailable"
    )
  }

  private static func hiddenSegment(_ target: ImmersiveSpatialTarget)
    -> ImmersiveSegmentPresentation
  {
    let label = target == .still ? L10n.immersiveStill : L10n.immersiveMotion
    return ImmersiveSegmentPresentation(
      target: target,
      title: label,
      systemImage: target == .still ? "waveform.path" : "waveform.path.ecg",
      isConfirmed: false,
      isPending: false,
      isEnabled: false,
      accessibilityLabel: L10n.immersiveSegmentAccessibility(
        label: label, state: L10n.immersiveSegmentNotSelected),
      accessibilityIdentifier: "immersive.segment.\(target.identifier)",
      pendingIdentifier: "immersive.pending.\(target.identifier)"
    )
  }

  static func message(for failure: ImmersiveAudioFailure) -> String {
    switch failure {
    case .notInImmersion, .autoCNCActive, .invalidTarget, .deviceError, .protocolError:
      return L10n.immersiveRejected
    case .unsupportedPath, .writesDisabled, .notReady:
      return L10n.immersiveUnavailable
    case .timeout, .busy, .disconnected, .cancelled, .invalidPayloadLength,
      .unsupportedSpatialValue, .malformedResponse, .echoMismatch, .readBackMismatch,
      .protectedFieldChanged, .modeChangedUnexpectedly, .unexpectedResponse, .failed:
      return L10n.immersiveUnconfirmed
    }
  }

  static func failureDescription(_ failure: ImmersiveAudioFailure) -> String {
    switch failure {
    case .notReady:
      return L10n.immersiveFailureNotReady
    case .disconnected:
      return L10n.immersiveFailureDisconnected
    case .cancelled:
      return L10n.immersiveFailureCancelled
    case .timeout:
      return L10n.immersiveFailureTimeout
    case .busy:
      return L10n.immersiveFailureBusy
    case .unsupportedPath:
      return L10n.immersiveFailureUnsupportedPath
    case .writesDisabled:
      return L10n.immersiveFailureWritesDisabled
    case .notInImmersion:
      return L10n.immersiveFailureNotInImmersion
    case .autoCNCActive(let value):
      return L10n.immersiveFailureAutoCNC(Int(value))
    case .invalidTarget(let value):
      return L10n.immersiveFailureInvalidTarget(Int(value))
    case .invalidPayloadLength(let field, let expected, let actual):
      return L10n.immersiveFailureInvalidPayloadLength(
        field: field, actual: actual, expected: expected)
    case .unsupportedSpatialValue(let value):
      return L10n.immersiveFailureUnsupportedSpatial(Int(value))
    case .malformedResponse:
      return L10n.immersiveFailureMalformedResponse
    case .echoMismatch:
      return L10n.immersiveFailureEchoMismatch
    case .readBackMismatch(let expected, let actual):
      return L10n.immersiveFailureReadBackMismatch(
        expected: expected.label, actual: actual.label)
    case .protectedFieldChanged(let field, let expected, let actual):
      return L10n.immersiveFailureProtectedField(
        field: field, expected: Int(expected), actual: Int(actual))
    case .modeChangedUnexpectedly(let expected, let actual):
      _ = expected
      return L10n.immersiveFailureModeChanged(actual.label)
    case .deviceError(let detail):
      return L10n.immersiveFailureDeviceError(detail)
    case .protocolError(let detail):
      return L10n.immersiveFailureProtocolError(detail)
    case .unexpectedResponse(let detail):
      return L10n.immersiveFailureUnexpectedResponse(detail)
    case .failed(let detail):
      return L10n.immersiveFailureFailed(detail)
    }
  }
}

/// Placeholder for a section delivered by a later issue. QC-16 replaced the
/// final Audio Sources placeholder with the read-only Audio Sources section,
/// so no placeholders remain in the panel. Kept for future milestones and
/// wired to `AppModel.placeholders`.
struct PlaceholderSection: Equatable, Sendable {
  let id: String
  let title: String
  let detail: String
  let systemImage: String

  static func defaults() -> [PlaceholderSection] {
    []
  }
}
