import AppKit
import SwiftUI

/// Shared main-actor app object used by both the SwiftUI scene and the
/// `NSApplicationDelegate` lifecycle hooks. Creating it does not create a
/// `CBCentralManager`; Bluetooth is only touched when the panel opens and the
/// session connects.
@MainActor
enum AppRuntime {
  static let sharedModel: AppModel = AppModel()
}

/// AppKit delegate for activation recovery and clean termination.
///
/// - `applicationDidBecomeActive` gives `AppModel` a chance to retry when the
///   user returns from System Settings after changing Bluetooth/permission.
/// - `applicationShouldTerminate` uses `.terminateLater` to await
///   `HeadphoneSession.shutdown()` so the link, listener, and state stream are
///   finished before the process exits.
/// - No window or Dock icon is created (`LSUIElement=true` plus accessory
///   activation policy), so relaunching reveals the menu-bar item.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    let model = AppRuntime.sharedModel
    Task { @MainActor in
      await model.appDidBecomeActive()
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationShouldTerminate(
    _ sender: NSApplication
  ) -> NSApplication.TerminateReply {
    let model = AppRuntime.sharedModel
    Task { @MainActor in
      await model.shutdown()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}

/// Dynamic menu-bar label bound to the observable `AppModel` (QC-11).
///
/// Shows the template headphones glyph and, only when connected with a known
/// fresh battery reading, the battery percentage. Low battery (<= 20 %) adds a
/// template warning glyph because template menu-bar images cannot be tinted
/// red reliably. Unknown/stale/not-ready readings hide the percentage.
struct MenuBarLabelView: View {
  let model: AppModel

  var body: some View {
    let presentation = MenuBarPresentation.make(for: model.state, battery: model.battery)
    HStack(spacing: 4) {
      Image(systemName: presentation.systemImage)
      if let warning = presentation.warningSystemImage {
        Image(systemName: warning)
      }
      if let percentage = presentation.percentageText {
        Text(percentage)
          .monospacedDigit()
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
  }
}

/// Menu-bar entry point for QuietControl (QC-10 shell, QC-11 dynamic label).
///
/// Uses SwiftUI `MenuBarExtra` with `.window` style and a template label bound
/// to `AppRuntime.sharedModel`. No Dock icon is shown because `LSUIElement` is
/// set in Info.plist (and the delegate also selects accessory activation
/// policy for unbundled runs). Evaluating the label never creates a
/// `CBCentralManager`.
@main
@MainActor
struct QuietControlApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

  var body: some Scene {
    MenuBarExtra {
      PanelView(model: AppRuntime.sharedModel)
    } label: {
      MenuBarLabelView(model: AppRuntime.sharedModel)
    }
    .menuBarExtraStyle(.window)
  }
}
