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
  var batteryUpdates: AsyncStream<BatteryPush> { get }
  func snapshot() async -> SessionSnapshot
  func readBattery() async throws -> BatteryReadResult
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

  var batteryUpdates: AsyncStream<BatteryPush> {
    session.batteryUpdates
  }

  func snapshot() async -> SessionSnapshot {
    await session.snapshot()
  }

  func readBattery() async throws -> BatteryReadResult {
    try await session.readBattery()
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

/// UI bridge between SwiftUI and `HeadphoneSession` (QC-10 shell, QC-11
/// header/battery).
///
/// `AppModel` mirrors the session snapshot/stream on the main actor, refreshes
/// battery on panel open/ready/user refresh, consumes validated battery pushes,
/// and maps state + battery into onboarding/header/menu-bar presentations.
@MainActor
@Observable
final class AppModel {
  // MARK: Mirrored session read model

  private(set) var state: SessionState = .idle
  private(set) var deviceInfo: DeviceInfo?
  private(set) var capabilities: DeviceCapabilities?
  private(set) var lastError: SessionError?
  private(set) var battery: BatteryStatus = .empty
  private(set) var isRefreshingBattery = false

  // MARK: App/panel state

  private(set) var panelOpen = false
  private(set) var showingAbout = false
  private(set) var isQuitting = false

  let version: AppVersion
  let about: AboutInfo

  @ObservationIgnored private let session: any HeadphoneSessionControlling
  @ObservationIgnored private let urlOpener: any URLOpening
  @ObservationIgnored private let terminator: @MainActor @Sendable () -> Void
  @ObservationIgnored private let clock: any BmapClock
  @ObservationIgnored private let batteryDebounce: Duration
  @ObservationIgnored private let now: @Sendable () -> Date
  @ObservationIgnored private var stateTask: Task<Void, Never>?
  @ObservationIgnored private var batteryTask: Task<Void, Never>?
  @ObservationIgnored private var batteryDebounceTask: Task<Void, Never>?
  @ObservationIgnored private var batteryDebounceGeneration: UInt64 = 0
  @ObservationIgnored private var batteryRefreshInFlight = false
  @ObservationIgnored private var batteryRefreshQueued = false
  @ObservationIgnored private var batteryUpdateSerial: UInt64 = 0
  @ObservationIgnored private var currentConnectionGeneration: UInt64 = 0
  @ObservationIgnored private var lastReadyGeneration: UInt64?
  @ObservationIgnored private var batteryProductID: UInt16?

  // MARK: Derived presentation

  var onboarding: OnboardingPresentation {
    OnboardingPresentation.make(for: state)
  }

  var header: DeviceHeaderPresentation {
    DeviceHeaderPresentation.make(
      for: state,
      battery: battery,
      isRefreshingBattery: isRefreshingBattery
    )
  }

  var menuBar: MenuBarPresentation {
    MenuBarPresentation.make(for: state, battery: battery)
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
    terminator: @escaping @MainActor @Sendable () -> Void = { NSApp.terminate(nil) },
    clock: any BmapClock = BmapSystemClock(),
    batteryDebounce: Duration = .milliseconds(200),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.session = session
    self.urlOpener = urlOpener
    self.version = version
    self.about = about
    self.terminator = terminator
    self.clock = clock
    self.batteryDebounce = batteryDebounce
    self.now = now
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
      guard let self else { return }
      self.apply(initial)
      for await _ in session.stateUpdates {
        let snapshot = await session.snapshot()
        self.apply(snapshot)
      }
    }
    batteryTask = Task { [weak self] in
      for await push in session.batteryUpdates {
        guard let self else { return }
        self.applyBatteryPush(push)
      }
    }
  }

  private func apply(_ snapshot: SessionSnapshot) {
    let previousState = state
    state = snapshot.state
    deviceInfo = snapshot.deviceInfo
    capabilities = snapshot.capabilities
    lastError = snapshot.lastError
    currentConnectionGeneration = snapshot.connectionGeneration

    let wasReady: Bool
    if case .ready = previousState { wasReady = true } else { wasReady = false }

    switch snapshot.state {
    case .ready(let info):
      let sameReadyConnection =
        wasReady && lastReadyGeneration == snapshot.connectionGeneration
      let productChanged = batteryProductID != nil && batteryProductID != info.productID
      if !sameReadyConnection || productChanged {
        lastReadyGeneration = snapshot.connectionGeneration
        if productChanged {
          battery = .empty
          self.batteryProductID = nil
          batteryUpdateSerial &+= 1
        }
        if !battery.isEmpty {
          battery = battery.markedStale(failure: .notReady)
        }
        cancelDebouncedBatteryRefresh()
        let expectedGeneration = snapshot.connectionGeneration
        let expectedProductID = info.productID
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshBattery()
        }
      }
    default:
      lastReadyGeneration = nil
      if battery.isStale == false || !battery.isEmpty {
        battery = battery.markedStale(failure: .notReady)
      }
    }
  }

  private func applyBatteryPush(_ push: BatteryPush) {
    guard !isQuitting, case .ready(let info) = state,
      push.connectionGeneration == currentConnectionGeneration
    else { return }
    if let batteryProductID, batteryProductID != info.productID {
      battery = .empty
      self.batteryProductID = nil
    }
    applyFreshBattery(records: push.records)
  }

  private func applyFreshBattery(records: [BatteryRecord]) {
    battery = BatteryStatus(
      records: records,
      lastUpdated: now(),
      isStale: false,
      failure: nil
    )
    if case .ready(let info) = state {
      batteryProductID = info.productID
    }
    batteryUpdateSerial &+= 1
  }

  // MARK: Battery refresh

  /// User-visible refresh action (header button). Coalesces overlapping calls:
  /// at most one read is in flight and at most one follow-up is queued.
  func refreshBattery() async {
    guard !isQuitting else { return }
    cancelDebouncedBatteryRefresh()
    guard case .ready = state else { return }
    if batteryRefreshInFlight {
      batteryRefreshQueued = true
      return
    }

    batteryRefreshInFlight = true
    isRefreshingBattery = true
    defer {
      batteryRefreshInFlight = false
      isRefreshingBattery = false
    }

    while true {
      batteryRefreshQueued = false
      guard !isQuitting, case .ready(let info) = state else { break }
      let expectedGeneration = currentConnectionGeneration
      let startSerial = batteryUpdateSerial
      do {
        let result = try await session.readBattery()
        guard !isQuitting, case .ready(let current) = state,
          current.productID == info.productID,
          currentConnectionGeneration == expectedGeneration,
          result.connectionGeneration == expectedGeneration,
          batteryUpdateSerial == startSerial
        else {
          if batteryRefreshQueued { continue }
          break
        }
        if let batteryProductID, batteryProductID != current.productID {
          battery = .empty
          self.batteryProductID = nil
        }
        applyFreshBattery(records: result.records)
      } catch {
        guard !isQuitting, case .ready = state,
          currentConnectionGeneration == expectedGeneration
        else {
          if batteryRefreshQueued { continue }
          break
        }
        if batteryUpdateSerial == startSerial {
          battery = battery.markedStale(failure: BatteryFailure.map(error))
        }
      }
      if !batteryRefreshQueued { break }
    }
  }

  private func scheduleDebouncedBatteryRefresh() {
    cancelDebouncedBatteryRefresh()
    guard !isQuitting, panelOpen, case .ready = state else { return }
    batteryDebounceGeneration &+= 1
    let generation = batteryDebounceGeneration
    let clock = self.clock
    let delay = batteryDebounce
    batteryDebounceTask = Task { [weak self] in
      do {
        try await clock.sleep(for: delay)
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      await self?.debouncedPanelRefreshFired(generation: generation)
    }
  }

  private func cancelDebouncedBatteryRefresh() {
    batteryDebounceGeneration &+= 1
    batteryDebounceTask?.cancel()
    batteryDebounceTask = nil
  }

  private func debouncedPanelRefreshFired(generation: UInt64) async {
    guard generation == batteryDebounceGeneration else { return }
    batteryDebounceTask = nil
    guard !isQuitting, panelOpen, case .ready = state else { return }
    await refreshBattery()
  }

  // MARK: Lifecycle hooks

  /// Called when the MenuBarExtra panel appears. Keeps the session active and
  /// lets `HeadphoneSession.panelDidOpen()` start connecting or pause the idle
  /// timer; if already ready, schedules a short debounced battery refresh so
  /// rapid open/close toggling does not spam requests. Closing the panel
  /// cancels the pending debounced refresh.
  func panelDidAppear() async {
    guard !isQuitting else { return }
    panelOpen = true
    await session.panelDidOpen()
    guard !isQuitting else { return }
    if case .ready = state {
      scheduleDebouncedBatteryRefresh()
    }
  }

  func panelDidDisappear() async {
    panelOpen = false
    cancelDebouncedBatteryRefresh()
    await session.panelDidClose()
  }

  /// Connect action for the idle/no-device state.
  func connect() async {
    guard !isQuitting else { return }
    cancelDebouncedBatteryRefresh()
    await session.activate()
  }

  /// Retry/connect action. Disabled while a connect attempt or reconnect
  /// backoff is already in flight.
  func retry() async {
    guard !isQuitting, canRetry else { return }
    await session.retryNow()
  }

  /// Cancel action while connecting/reconnecting: stops discovery/backoff and
  /// closes any in-flight link without shutting the state stream down.
  func cancelConnection() async {
    guard !isQuitting else { return }
    cancelDebouncedBatteryRefresh()
    await session.deactivate()
    battery = battery.markedStale(failure: .notReady)
  }

  /// Explicit user disconnect: cancels discovery/connect/backoff and closes the
  /// link without shutting the state stream down.
  func disconnect() async {
    guard !isQuitting else { return }
    cancelDebouncedBatteryRefresh()
    await session.deactivate()
    battery = battery.markedStale(failure: .notReady)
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
    cancelDebouncedBatteryRefresh()
    await session.shutdown()
  }

  /// Quit action: finishes the session (closing link, listener and state stream)
  /// before invoking the injected terminator.
  func quit() async {
    guard !isQuitting else { return }
    isQuitting = true
    cancelDebouncedBatteryRefresh()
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
