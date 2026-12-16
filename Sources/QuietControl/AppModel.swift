import AppKit
import BmapCore
import BmapLink
import BmapSession
import Foundation
import Observation

/// Narrow session interface consumed by `AppModel`.
///
/// Production code wraps a real `HeadphoneSession`; tests inject a fake without
/// creating CoreBluetooth objects or launching the GUI.
protocol HeadphoneSessionControlling: Sendable {
  var stateUpdates: AsyncStream<SessionState> { get }
  func snapshot() async -> SessionSnapshot
  func activate() async
  func retryNow() async
  func panelDidOpen() async
  func panelDidClose() async
  func deactivate() async
  func shutdown() async
}

/// Thin adapter exposing `HeadphoneSession` through the async protocol above.
///
/// `HeadphoneSession` remains the single owner of lifecycle, reconnect, idle
/// release and shutdown semantics; this wrapper only forwards actor-isolated
/// calls so `AppModel` stays UI-independent and testable.
final class LiveHeadphoneSession: HeadphoneSessionControlling, @unchecked Sendable {
  let session: HeadphoneSession

  init(session: HeadphoneSession) {
    self.session = session
  }

  var stateUpdates: AsyncStream<SessionState> {
    session.stateUpdates
  }

  func snapshot() async -> SessionSnapshot {
    await session.snapshot()
  }

  func activate() async {
    await session.activate()
  }

  func retryNow() async {
    await session.retryNow()
  }

  func panelDidOpen() async {
    await session.panelDidOpen()
  }

  func panelDidClose() async {
    await session.panelDidClose()
  }

  func deactivate() async {
    await session.deactivate()
  }

  func shutdown() async {
    await session.shutdown()
  }
}

/// UI bridge between SwiftUI and `HeadphoneSession` (QC-10 skeleton).
///
/// `AppModel` mirrors the session snapshot/stream on the main actor and maps
/// `SessionState` into onboarding and header presentations. It intentionally
/// contains no battery/mode/EQ operations yet; those arrive with QC-11–QC-17.
@MainActor
@Observable
final class AppModel {
  // MARK: Mirrored session read model

  private(set) var state: SessionState = .idle
  private(set) var deviceInfo: DeviceInfo?
  private(set) var capabilities: DeviceCapabilities?
  private(set) var lastError: SessionError?

  // MARK: App/panel state

  private(set) var panelOpen = false
  private(set) var showingAbout = false
  private(set) var isQuitting = false

  let version: AppVersion
  let about: AboutInfo

  @ObservationIgnored private let session: any HeadphoneSessionControlling
  @ObservationIgnored private let urlOpener: any URLOpening
  @ObservationIgnored private let terminator: @MainActor @Sendable () -> Void
  @ObservationIgnored private var stateTask: Task<Void, Never>?

  // MARK: Derived presentation

  var onboarding: OnboardingPresentation {
    OnboardingPresentation.make(for: state)
  }

  var header: DeviceHeaderPresentation {
    DeviceHeaderPresentation.make(for: state)
  }

  var placeholders: [PlaceholderSection] {
    PlaceholderSection.defaults()
  }

  var canRetry: Bool {
    onboarding.retryEnabled
  }

  var canDisconnect: Bool {
    header.showsDisconnect
  }

  // MARK: Init

  init(
    session: any HeadphoneSessionControlling,
    urlOpener: any URLOpening = SystemURLOpener(),
    version: AppVersion = .current(),
    about: AboutInfo = .current(),
    terminator: @escaping @MainActor @Sendable () -> Void = { NSApp.terminate(nil) }
  ) {
    self.session = session
    self.urlOpener = urlOpener
    self.version = version
    self.about = about
    self.terminator = terminator
    startMirroring()
  }

  /// Production model backed by `HeadphoneSession` + `BmapBLE`. Creating the
  /// model does not create a `CBCentralManager`; the BLE central is created
  /// lazily only when the panel opens and the session connects.
  convenience init() {
    let session = HeadphoneSession(connectionFactory: BLEHeadphoneConnectionFactory())
    self.init(session: LiveHeadphoneSession(session: session))
  }

  // MARK: Session state mirroring

  private func startMirroring() {
    let session = self.session
    stateTask = Task { [weak self] in
      let initial = await session.snapshot()
      if let self {
        self.apply(initial)
      }
      for await state in session.stateUpdates {
        guard let self else { return }
        self.apply(state: state)
        let snapshot = await session.snapshot()
        self.apply(snapshot)
      }
    }
  }

  private func apply(state newState: SessionState) {
    state = newState
    if case .ready(let info) = newState {
      deviceInfo = info
    } else {
      deviceInfo = nil
    }
  }

  private func apply(_ snapshot: SessionSnapshot) {
    state = snapshot.state
    deviceInfo = snapshot.deviceInfo
    capabilities = snapshot.capabilities
    lastError = snapshot.lastError
  }

  // MARK: Lifecycle hooks

  /// Called when the MenuBarExtra panel appears. Keeps the session active and
  /// lets `HeadphoneSession.panelDidOpen()` start connecting or pause the idle
  /// timer; closing the panel later arms the 45 s idle-release policy instead
  /// of immediately tearing the link down.
  func panelDidAppear() async {
    guard !isQuitting else { return }
    panelOpen = true
    await session.panelDidOpen()
  }

  func panelDidDisappear() async {
    panelOpen = false
    await session.panelDidClose()
  }

  /// Retry/connect action from onboarding. Disabled while a connect attempt or
  /// reconnect backoff is already in flight.
  func retry() async {
    guard !isQuitting, canRetry else { return }
    await session.retryNow()
  }

  /// Explicit user disconnect: cancels discovery/connect/backoff and closes the
  /// link without shutting the state stream down.
  func disconnect() async {
    guard !isQuitting else { return }
    await session.deactivate()
  }

  /// App activation hook. Returning from System Settings after toggling
  /// Bluetooth or permission retries Bluetooth-availability states (and other
  /// stopped states while the panel is open). macOS may cache a denied
  /// CoreBluetooth TCC decision; the onboarding copy explains that quitting and
  /// reopening is required in that case.
  func appDidBecomeActive() async {
    guard !isQuitting else { return }
    switch state {
    case .unavailable(.bluetoothOff),
      .unavailable(.bluetoothUnauthorized),
      .unavailable(.bluetoothUnavailable):
      await session.retryNow()
    case .unavailable, .failed:
      if panelOpen {
        await session.retryNow()
      }
    case .idle:
      if panelOpen {
        await session.activate()
      }
    case .connecting, .reconnecting, .ready:
      break
    }
  }

  /// Clean terminal shutdown used by the app delegate's terminate-later path.
  func shutdown() async {
    isQuitting = true
    await session.shutdown()
  }

  /// Quit action: finishes the session (closing link, listener and state stream)
  /// before invoking the injected terminator.
  func quit() async {
    guard !isQuitting else { return }
    isQuitting = true
    await session.shutdown()
    terminator()
  }

  // MARK: About presentation

  func setAboutPresented(_ presented: Bool) {
    showingAbout = presented
  }

  func showAbout() {
    showingAbout = true
  }

  func dismissAbout() {
    showingAbout = false
  }

  // MARK: URL actions

  func openBluetoothSettings() {
    urlOpener.open(QuietControlLinks.bluetoothSettingsURL)
  }

  func openRepository() {
    urlOpener.open(about.repositoryURL)
  }

  func openDocumentation() {
    urlOpener.open(about.documentationURL)
  }

  func openIssues() {
    urlOpener.open(about.issuesURL)
  }
}
