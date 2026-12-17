import Foundation
import Observation
import ServiceManagement

/// Transport-neutral mirror of `SMAppService.Status`. Keeping our own enum
/// lets tests and presentation code stay independent of ServiceManagement.
enum LaunchAtLoginServiceStatus: Equatable, Sendable {
  case enabled
  case notRegistered
  case requiresApproval
  case notFound
  case unknown
}

/// Narrow injectable boundary around `SMAppService.mainApp`.
///
/// Production code uses `SMAppServiceLaunchAtLoginService`; unit tests inject a
/// fake and never touch the real login-item registry.
@MainActor
protocol LaunchAtLoginServicing: AnyObject {
  var status: LaunchAtLoginServiceStatus { get }
  func register() async throws
  func unregister() async throws
  func openSystemSettingsLoginItems()
}

/// Production adapter. Reads `SMAppService.mainApp.status` only; it never
/// registers, unregisters, or prompts during initialization.
@MainActor
final class SMAppServiceLaunchAtLoginService: LaunchAtLoginServicing {
  init() {}

  var status: LaunchAtLoginServiceStatus {
    Self.map(SMAppService.mainApp.status)
  }

  func register() async throws {
    try SMAppService.mainApp.register()
  }

  func unregister() async throws {
    try await SMAppService.mainApp.unregister()
  }

  func openSystemSettingsLoginItems() {
    SMAppService.openSystemSettingsLoginItems()
  }

  /// Maps every documented `SMAppService.Status` plus unknown future values
  /// into a typed state; no case is ever interpreted as "on" by default.
  static func map(_ status: SMAppService.Status) -> LaunchAtLoginServiceStatus {
    switch status {
    case .enabled:
      return .enabled
    case .notRegistered:
      return .notRegistered
    case .requiresApproval:
      return .requiresApproval
    case .notFound:
      return .notFound
    @unknown default:
      return .unknown
    }
  }
}

/// Test-safe, non-system service used by `AppModel`'s injectable initializer
/// when no manager is supplied. It always reports `.notRegistered` and never
/// touches ServiceManagement or prompts the user.
@MainActor
final class NoopLaunchAtLoginService: LaunchAtLoginServicing {
  var status: LaunchAtLoginServiceStatus { .notRegistered }

  func register() async throws {}
  func unregister() async throws {}
  func openSystemSettingsLoginItems() {}
}

/// Pure footer presentation derived from launch-at-login state.
///
/// Truthfulness: `isOn` is true only for `.enabled`. `.requiresApproval` is
/// shown as needing approval with the settings button, never as on.
struct LaunchAtLoginPresentation: Equatable, Sendable {
  let isOn: Bool
  let isBusy: Bool
  let isToggleEnabled: Bool
  let detailText: String
  let errorText: String?
  let showsOpenLoginItemsButton: Bool
  let openSettingsButtonTitle: String
  let openSettingsHelp: String
  let openSettingsAccessibilityLabel: String
  let helpText: String
  let accessibilityLabel: String

  static func make(
    status: LaunchAtLoginServiceStatus,
    isBusy: Bool,
    errorMessage: String?
  ) -> LaunchAtLoginPresentation {
    let statusDetail: String
    switch status {
    case .enabled:
      statusDetail = L10n.launchAtLoginStateOn
    case .notRegistered:
      statusDetail = L10n.launchAtLoginStateOff
    case .requiresApproval:
      statusDetail = L10n.launchAtLoginStateRequiresApproval
    case .notFound:
      // On macOS 26+ a packaged app that has never registered reads
      // `.notFound` as the normal pre-registration baseline (Apple DTS);
      // treat it as off/not-registered and let register() decide, instead of
      // disabling the toggle with a misleading "Unavailable" state.
      statusDetail = L10n.launchAtLoginStateOff
    case .unknown:
      statusDetail = L10n.launchAtLoginStateUnknown
    }

    let detailText = isBusy ? L10n.launchAtLoginBusy : statusDetail
    let isUnavailable = status == .unknown
    let trimmedError = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
    let errorText = (trimmedError?.isEmpty == false) ? trimmedError : nil
    let showsOpenSettings =
      status == .requiresApproval || status == .notFound || errorText != nil

    var accessibility = L10n.launchAtLoginAccessibility(detailText)
    if let errorText {
      accessibility += ". \(errorText)"
    }

    return LaunchAtLoginPresentation(
      isOn: status == .enabled,
      isBusy: isBusy,
      isToggleEnabled: !isBusy && !isUnavailable,
      detailText: detailText,
      errorText: errorText,
      showsOpenLoginItemsButton: showsOpenSettings,
      openSettingsButtonTitle: L10n.launchAtLoginOpenSettingsButton,
      openSettingsHelp: L10n.launchAtLoginOpenSettingsHelp,
      openSettingsAccessibilityLabel: L10n.launchAtLoginOpenSettingsAccessibilityLabel,
      helpText: L10n.footerLaunchAtLoginHelp,
      accessibilityLabel: accessibility
    )
  }
}

/// Observable Launch at Login controller (QC-13).
///
/// - Creating it only reads the current status; it never registers or prompts.
/// - `setEnabled` guards against overlapping operations (`isBusy`), clears the
///   prior error, maps register/unregister failures to user-facing copy, and
///   always refreshes the real service status afterwards (never faking "on").
/// - `refresh()` re-reads the service status (called on app activation so
///   returning from System Settings updates the footer).
@MainActor
@Observable
final class LaunchAtLoginManager {
  private(set) var status: LaunchAtLoginServiceStatus
  private(set) var isBusy = false
  private(set) var errorMessage: String?

  @ObservationIgnored private let service: any LaunchAtLoginServicing

  init(service: any LaunchAtLoginServicing) {
    self.service = service
    self.status = service.status
  }

  var isOn: Bool { status == .enabled }

  var isAvailable: Bool { status != .unknown }

  var presentation: LaunchAtLoginPresentation {
    LaunchAtLoginPresentation.make(
      status: status,
      isBusy: isBusy,
      errorMessage: errorMessage
    )
  }

  /// Re-reads the actual service status. Clears a stale error when the state
  /// changed underneath us (e.g. the user approved the item in System Settings).
  func refresh() {
    let previous = status
    let current = service.status
    status = current
    if current != previous {
      errorMessage = nil
    }
  }

  /// Enables or disables Launch at Login, mapping failures and always ending
  /// with the service's actual reported status.
  func setEnabled(_ enabled: Bool) async {
    guard !isBusy, isAvailable else { return }
    isBusy = true
    errorMessage = nil
    defer { isBusy = false }

    do {
      if enabled {
        try await service.register()
      } else {
        try await service.unregister()
      }
    } catch {
      let detail = Self.errorDetail(error)
      errorMessage =
        enabled
        ? L10n.launchAtLoginErrorEnable(detail)
        : L10n.launchAtLoginErrorDisable(detail)
    }
    status = service.status
  }

  /// Toggles relative to the actual `.enabled` state. `.requiresApproval` is
  /// not treated as enabled.
  func toggle() async {
    await setEnabled(!isOn)
  }

  func openLoginItemsSettings() {
    service.openSystemSettingsLoginItems()
  }

  /// App-activation hook: returning from System Settings refreshes the state.
  func appDidBecomeActive() {
    guard !isBusy else { return }
    refresh()
  }

  private static func errorDetail(_ error: Error) -> String {
    let description = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    if !description.isEmpty {
      return description
    }
    return String(describing: error)
  }
}
