import AppKit
import Carbon
import SwiftUI

/// Shared main-actor app object used by both the AppKit status item and the
/// `NSApplicationDelegate` lifecycle hooks. Creating it does not create a
/// `CBCentralManager`; Bluetooth is only touched when the panel opens and the
/// session connects.
@MainActor
enum AppRuntime {
  static let sharedModel: AppModel = AppModel()
  static var appDelegate: AppDelegate?
}

/// AppKit status-item + popover controller hosting the SwiftUI `PanelView`.
///
/// Replaces SwiftUI `MenuBarExtra` so `quietcontrol://status` and the CLI
/// `show` command can programmatically open and focus the panel (SwiftUI's
/// `MenuBarExtra` has no public open API). The menu-bar label is rendered from
/// the same pure `MenuBarPresentation` used before: template headphones glyph,
/// optional low-battery warning glyph, percentage text only when connected +
/// fresh + known, and matching accessibility label/title. Evaluating or
/// updating it never touches CoreBluetooth.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
  private let model: AppModel
  private var statusItem: NSStatusItem?
  private var popover: NSPopover?
  private var hasInstalled = false

  init(model: AppModel) {
    self.model = model
    super.init()
  }

  func install() {
    guard !hasInstalled else { return }
    hasInstalled = true
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    if let button = item.button {
      button.target = self
      button.action = #selector(togglePanel(_:))
      button.sendAction(on: [.leftMouseUp])
      button.setAccessibilityIdentifier("menubar.statusItem")
    }
    statusItem = item
    observeModel()
  }

  var isPanelShown: Bool {
    popover?.isShown == true
  }

  /// Shows/focuses the panel. Called by the status-item click and by
  /// `AppModel`'s panel presenter for `quietcontrol://status` / CLI `show`.
  func showPanel() {
    guard let button = statusItem?.button else { return }
    if let popover, popover.isShown {
      // Already visible (for example a repeated quietcontrol://status URL):
      // keep the panel up without stealing focus from the current app.
      button.highlight(true)
      return
    }
    let pop = popover ?? makePopover()
    NSApp.activate()
    pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    button.highlight(true)
  }

  func closePanel() {
    popover?.performClose(nil)
    statusItem?.button?.highlight(false)
  }

  @objc private func togglePanel(_ sender: Any?) {
    if isPanelShown {
      closePanel()
    } else {
      showPanel()
    }
  }

  private func makePopover() -> NSPopover {
    let pop = NSPopover()
    pop.behavior = .transient
    pop.animates = false
    pop.contentSize = NSSize(width: 340, height: 620)
    pop.contentViewController = NSHostingController(rootView: PanelView(model: model))
    pop.delegate = self
    popover = pop
    return pop
  }

  // MARK: Model-driven menu-bar label

  /// Re-arms observation each time an observed model property changes so the
  /// status item label updates for connection/battery transitions.
  private func observeModel() {
    withObservationTracking {
      updateStatusItem()
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.observeModel()
      }
    }
  }

  private func updateStatusItem() {
    guard let button = statusItem?.button else { return }
    let presentation = model.menuBar
    button.image = Self.statusImage(
      systemImage: presentation.systemImage,
      warningSystemImage: presentation.warningSystemImage
    )
    button.imagePosition = .imageLeading
    button.title = presentation.percentageText ?? ""
    button.toolTip = presentation.accessibilityLabel
    button.setAccessibilityLabel(presentation.accessibilityLabel)
    button.setAccessibilityTitle("QuietControl")
  }

  private static func statusImage(
    systemImage: String,
    warningSystemImage: String?
  ) -> NSImage? {
    let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
    guard
      let base = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration)
    else { return nil }
    base.isTemplate = true
    guard let warningSystemImage,
      let warning = NSImage(systemSymbolName: warningSystemImage, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration)
    else {
      return base
    }
    warning.isTemplate = true
    let spacing: CGFloat = 3
    let baseSize = base.size
    let warningSize = warning.size
    let size = NSSize(
      width: baseSize.width + spacing + warningSize.width,
      height: max(baseSize.height, warningSize.height)
    )
    let combined = NSImage(size: size, flipped: false) { rect in
      base.draw(
        in: NSRect(
          x: 0,
          y: (rect.height - baseSize.height) / 2,
          width: baseSize.width,
          height: baseSize.height
        ))
      warning.draw(
        in: NSRect(
          x: baseSize.width + spacing,
          y: (rect.height - warningSize.height) / 2,
          width: warningSize.width,
          height: warningSize.height
        ))
      return true
    }
    combined.isTemplate = true
    return combined
  }

  // MARK: NSPopoverDelegate

  func popoverWillShow(_ notification: Notification) {
    statusItem?.button?.highlight(true)
    Task { @MainActor [weak self] in
      await self?.model.panelDidAppear()
    }
  }

  func popoverDidClose(_ notification: Notification) {
    statusItem?.button?.highlight(false)
    Task { @MainActor [weak self] in
      await self?.model.panelDidDisappear()
    }
  }
}

/// AppKit delegate for status-item setup, URL scheme routing, activation
/// recovery, and clean termination.
///
/// - `applicationWillFinishLaunching` registers the `kInternetEventClass` /
///   `kAEGetURL` Apple Event handler before any launch-by-URL event can arrive,
///   so `open quietcontrol://...` works whether the app is already running or
///   is launched by the URL, including with the panel closed. There is no
///   `.onOpenURL`/`application(_:open:)` second path, avoiding double dispatch.
/// - `applicationDidBecomeActive` gives `AppModel` a chance to refresh Launch
///   at Login state and retry when the user returns from System Settings after
///   changing Bluetooth/permission.
/// - `applicationShouldTerminate` returns `.terminateCancel` for external
///   termination and re-terminates after `HeadphoneSession.shutdown()` when
///   `isQuitting` is still false, avoiding the `.terminateLater` main-actor
///   deadlock fixed in `0604a4b`.
/// - No window or Dock icon is created (`LSUIElement=true` plus accessory
///   activation policy).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var menuBarController: MenuBarController?
  private var registeredURLEventHandler = false

  func applicationWillFinishLaunching(_ notification: Notification) {
    registerURLEventHandler()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    let controller = MenuBarController(model: AppRuntime.sharedModel)
    controller.install()
    menuBarController = controller
    AppRuntime.sharedModel.setPanelPresenter { [weak controller] in
      controller?.showPanel()
    }
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    let model = AppRuntime.sharedModel
    Task { @MainActor in
      await model.appDidBecomeActive()
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    if registeredURLEventHandler {
      NSAppleEventManager.shared().removeEventHandler(
        forEventClass: AEEventClass(kInternetEventClass),
        andEventID: AEEventID(kAEGetURL)
      )
      registeredURLEventHandler = false
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  // MARK: URL scheme handler

  private func registerURLEventHandler() {
    let manager = NSAppleEventManager.shared()
    manager.setEventHandler(
      self,
      andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
      forEventClass: AEEventClass(kInternetEventClass),
      andEventID: AEEventID(kAEGetURL)
    )
    registeredURLEventHandler = true
  }

  @objc private func handleGetURLEvent(
    _ event: NSAppleEventDescriptor,
    withReplyEvent replyEvent: NSAppleEventDescriptor
  ) {
    guard let rawURL = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
      !rawURL.isEmpty
    else {
      QuietControlLog.url.error("Ignoring getURL Apple event without a URL string")
      return
    }
    // The shared parser validates scheme/host/path/query; AppModel logs and
    // ignores unknown/unsupported/malformed URLs without crashing.
    let outcome = AppRuntime.sharedModel.handle(controlURLString: rawURL)
    switch outcome {
    case .handledMode(let mode, let announce):
      QuietControlLog.url.notice(
        "URL mode intent \(mode.rawValue, privacy: .public), announce=\(announce, privacy: .public)")
    case .handledStatus:
      QuietControlLog.url.notice("URL status intent")
    case .handledCycle:
      QuietControlLog.url.notice("URL cycle intent")
    case .ignoredUnsupported, .ignoredUnknown, .ignoredMalformed:
      break  // AppModel logged the reason via QuietControlLog.url.
    }
  }

  // MARK: Termination

  /// Set while an external termination request is awaiting session shutdown.
  private var terminationInProgress = false

  func applicationShouldTerminate(
    _ sender: NSApplication
  ) -> NSApplication.TerminateReply {
    let model = AppRuntime.sharedModel

    // The footer Quit action already awaited `model.shutdown()` and set
    // `isQuitting` before calling `NSApp.terminate`. Let that termination
    // proceed synchronously: returning `.terminateLater` here and replying
    // from a main-actor Task deadlocks because `NSApp.terminate` blocks the
    // main actor in a nested event loop waiting for the reply.
    if model.isQuitting {
      return .terminateNow
    }

    // External termination (Cmd-Q / Apple Event / logout): cancel this pass,
    // shut the session down asynchronously while the main actor is free, then
    // ask to terminate again. The second pass sees `isQuitting == true` and
    // returns `.terminateNow`.
    guard !terminationInProgress else { return .terminateCancel }
    terminationInProgress = true
    Task { @MainActor in
      await model.shutdown()
      terminationInProgress = false
      sender.terminate(nil)
    }
    return .terminateCancel
  }
}

/// Dynamic menu-bar label bound to the observable `AppModel` (QC-11).
///
/// Kept as the SwiftUI reference implementation of the label; the AppKit
/// `MenuBarController` renders the exact same `MenuBarPresentation` (template
/// glyph, optional warning glyph, percentage text and accessibility label)
/// into `NSStatusItem.button` so it can be hosted alongside a programmatically
/// openable popover.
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

/// Menu-bar entry point for QuietControl (QC-10 shell, QC-11 dynamic label,
/// QC-13 URL scheme/panel controller).
///
/// Pure AppKit lifecycle so the status item and popover can be opened
/// programmatically for `quietcontrol://status` / CLI `show`. No Dock icon is
/// shown because `LSUIElement` is set in Info.plist (and the delegate selects
/// accessory activation policy for unbundled runs).
@main
@MainActor
enum QuietControlApp {
  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    AppRuntime.appDelegate = delegate
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
  }
}
