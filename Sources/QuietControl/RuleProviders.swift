import AppKit
import Foundation

/// Inert frontmost-app monitor for explicit/test `AppModel` initializers and
/// safe defaults. Never query NSWorkspace or observe notifications.
@MainActor
final class NoopFrontmostAppMonitor: FrontmostAppMonitoring {
  var currentApp: RuleFrontmostApp? { nil }

  func start(onChange: @escaping @Sendable (RuleFrontmostApp?) -> Void) {}

  func stop() {}

  func runningApplications() -> [RunningAppOption] { [] }
}

/// `NSWorkspace`-backed frontmost-app monitor (QuietControl app layer only).
///
/// - Reads `NSWorkspace.shared.frontmostApplication` initially and observes
///   `NSWorkspace.didActivateApplicationNotification` on the main queue.
/// - Ignores activations of QuietControl itself so opening the menu-bar panel
///   does not look like the user left the music app.
/// - Maps only bundle ID and localized application name; never reads or logs
///   bundle paths or file paths.
/// - `runningApplications()` provides regular running apps for the rule
///   editor's optional app picker.
@MainActor
final class NSWorkspaceFrontmostAppMonitor: FrontmostAppMonitoring {
  nonisolated(unsafe) private var observer: NSObjectProtocol?
  private var handler: (@Sendable (RuleFrontmostApp?) -> Void)?
  private var lastKnown: RuleFrontmostApp?
  private let ownBundleID: String?

  init(ownBundleID: String? = Bundle.main.bundleIdentifier) {
    self.ownBundleID = ownBundleID
  }

  deinit {
    if let observer {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
  }

  var currentApp: RuleFrontmostApp? {
    guard let app = NSWorkspace.shared.frontmostApplication else { return lastKnown }
    if isOwnApp(app) { return lastKnown }
    let mapped = Self.map(app)
    if mapped != nil {
      lastKnown = mapped
    }
    return mapped
  }

  func start(onChange: @escaping @Sendable (RuleFrontmostApp?) -> Void) {
    stop()
    handler = onChange
    if let app = NSWorkspace.shared.frontmostApplication, !isOwnApp(app) {
      let mapped = Self.map(app)
      if mapped != nil { lastKnown = mapped }
    }
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      Task { @MainActor [weak self] in
        self?.handleActivation(app)
      }
    }
  }

  func stop() {
    if let observer {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      self.observer = nil
    }
    handler = nil
  }

  private func handleActivation(_ app: NSRunningApplication?) {
    guard let app else {
      emit(currentApp)
      return
    }
    if isOwnApp(app) { return }
    let mapped = Self.map(app)
    if mapped != nil { lastKnown = mapped }
    emit(mapped)
  }

  private func emit(_ app: RuleFrontmostApp?) {
    handler?(app)
  }

  private func isOwnApp(_ app: NSRunningApplication) -> Bool {
    guard let ownBundleID, let bundleID = app.bundleIdentifier else { return false }
    return bundleID == ownBundleID
  }

  private static func map(_ app: NSRunningApplication) -> RuleFrontmostApp? {
    let bundleID = app.bundleIdentifier
    let name = app.localizedName
    guard bundleID != nil || name != nil else { return nil }
    return RuleFrontmostApp(bundleID: bundleID, name: name)
  }

  func runningApplications() -> [RunningAppOption] {
    var seen = Set<String>()
    var options: [RunningAppOption] = []
    for app in NSWorkspace.shared.runningApplications {
      guard app.activationPolicy == .regular,
        let bundleID = app.bundleIdentifier,
        !bundleID.isEmpty,
        bundleID != ownBundleID
      else { continue }
      guard seen.insert(bundleID).inserted else { continue }
      let name = (app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
      options.append(
        RunningAppOption(
          bundleID: bundleID,
          name: name.isEmpty ? bundleID : name
        ))
    }
    return options.sorted { lhs, rhs in
      let lhsName = lhs.name.lowercased()
      let rhsName = rhs.name.lowercased()
      if lhsName != rhsName { return lhsName < rhsName }
      return lhs.bundleID < rhs.bundleID
    }
  }
}

/// Gated Focus context provider.
///
/// macOS Focus status (`INFocusStatusCenter`) requires the user's Focus status
/// authorization and the `NSFocusStatusUsageDescription` Info.plist key; this
/// release intentionally keeps the trigger gated off by default instead of
/// prompting for a new permission or relying on undocumented APIs. No Intents
/// or private APIs are called. The injectable protocol/state allows tests and
/// future releases to enable Focus context without changing the engine.
@MainActor
final class GatedFocusMonitor: FocusContextProviding {
  let isSupported: Bool
  var currentState: FocusRuleState { .unsupported }
  private var handler: (@Sendable (FocusRuleState) -> Void)?

  init(isSupported: Bool = false) {
    self.isSupported = isSupported
  }

  func start(onChange: @escaping @Sendable (FocusRuleState) -> Void) {
    handler = onChange
    onChange(.unsupported)
  }

  func stop() {
    handler = nil
  }
}
