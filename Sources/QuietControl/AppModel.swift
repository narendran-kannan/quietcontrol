import AppKit
import BmapCore
import BmapLink
import BmapSession
import Foundation
import Observation
import QuietControlAutomation

/// Narrow session interface consumed by `AppModel`.
///
/// Production code wraps a real `HeadphoneSession`; tests inject a fake without
/// creating CoreBluetooth objects or launching the GUI.
protocol HeadphoneSessionControlling: Sendable {
  var stateUpdates: AsyncStream<SessionState> { get }
  var batteryUpdates: AsyncStream<BatteryPush> { get }
  var modeUpdates: AsyncStream<ModePush> { get }
  func snapshot() async -> SessionSnapshot
  func readBattery() async throws -> BatteryReadResult
  func readMode() async throws -> ModeReadResult
  func selectMode(index: UInt8, announce: Bool) async throws -> ModeSwitchResult
  func readImmersive() async throws -> ImmersiveAudioReadResult
  func resolveImmersiveMode() async throws -> ImmersiveModeResolution
  func setImmersive(_ target: ImmersiveSpatialTarget) async throws -> ImmersiveAudioSetResult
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

  var modeUpdates: AsyncStream<ModePush> {
    session.modeUpdates
  }

  func snapshot() async -> SessionSnapshot {
    await session.snapshot()
  }

  func readBattery() async throws -> BatteryReadResult {
    try await session.readBattery()
  }

  func readMode() async throws -> ModeReadResult {
    try await session.readMode()
  }

  func selectMode(index: UInt8, announce: Bool) async throws -> ModeSwitchResult {
    try await session.selectMode(index: index, announce: announce)
  }

  func readImmersive() async throws -> ImmersiveAudioReadResult {
    try await session.readImmersive()
  }

  func resolveImmersiveMode() async throws -> ImmersiveModeResolution {
    try await session.resolveImmersiveMode()
  }

  func setImmersive(_ target: ImmersiveSpatialTarget) async throws -> ImmersiveAudioSetResult {
    try await session.setImmersive(target)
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
/// header/battery, QC-12 listening modes).
///
/// `AppModel` mirrors the session snapshot/stream on the main actor, refreshes
/// battery and listening mode on panel open/ready/user refresh, consumes
/// validated battery/mode pushes, and maps state + read models into
/// onboarding/header/menu-bar/listening-mode presentations.
///
/// Mode truthfulness: the confirmed mode is updated only by a matching read,
/// a session-confirmed switch result (matching RESULT or fresh GET), or a
/// validated current-generation `31.3` push. Taps never optimistically mark a
/// target confirmed; switch failures restore the previous confirmed mode and
/// show an inline error row.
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
  private(set) var listeningModeStatus: ListeningModeStatus = .empty
  private(set) var isRefreshingMode = false
  private(set) var immersiveAudioStatus: ImmersiveAudioStatus = .empty
  private(set) var isRefreshingImmersive = false

  // MARK: App/panel state

  private(set) var panelOpen = false
  private(set) var showingAbout = false
  private(set) var isQuitting = false

  let version: AppVersion
  let about: AboutInfo
  let launchAtLogin: LaunchAtLoginManager

  @ObservationIgnored private let session: any HeadphoneSessionControlling
  @ObservationIgnored private let urlOpener: any URLOpening
  @ObservationIgnored private let terminator: @MainActor @Sendable () -> Void
  @ObservationIgnored private let logURL: @Sendable (String) -> Void
  @ObservationIgnored private var panelPresenter: (@MainActor @Sendable () -> Void)?
  @ObservationIgnored private var pendingPanelShow = false
  @ObservationIgnored private var pendingURLModeIntent: PendingURLModeIntent?
  @ObservationIgnored private var urlModeTask: Task<Void, Never>?
  @ObservationIgnored private var urlIntentSerial: UInt64 = 0
  @ObservationIgnored private let clock: any BmapClock
  @ObservationIgnored private let batteryDebounce: Duration
  @ObservationIgnored private let now: @Sendable () -> Date
  @ObservationIgnored private var stateTask: Task<Void, Never>?
  @ObservationIgnored private var batteryTask: Task<Void, Never>?
  @ObservationIgnored private var modeUpdatesTask: Task<Void, Never>?
  @ObservationIgnored private var panelRefreshDebounceTask: Task<Void, Never>?
  @ObservationIgnored private var panelRefreshDebounceGeneration: UInt64 = 0
  @ObservationIgnored private var batteryRefreshInFlight = false
  @ObservationIgnored private var batteryRefreshQueued = false
  @ObservationIgnored private var batteryUpdateSerial: UInt64 = 0
  @ObservationIgnored private var modeRefreshInFlight = false
  @ObservationIgnored private var modeRefreshQueued = false
  @ObservationIgnored private var modeUpdateSerial: UInt64 = 0
  @ObservationIgnored private var immersiveUpdateSerial: UInt64 = 0
  @ObservationIgnored private var immersiveEpoch: UInt64 = 0
  @ObservationIgnored private var immersiveResolutionInFlight = 0
  @ObservationIgnored private var activeImmersiveSetToken: UUID?
  @ObservationIgnored private var currentConnectionGeneration: UInt64 = 0
  @ObservationIgnored private var lastReadyGeneration: UInt64?
  @ObservationIgnored private var batteryProductID: UInt16?
  @ObservationIgnored private var modeProductID: UInt16?
  @ObservationIgnored private var immersiveProductID: UInt16?
  @ObservationIgnored private var knownProductID: UInt16?

  private struct PendingURLModeIntent {
    let preset: ListeningModePreset
    let announce: Bool
    let token: UInt64
  }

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

  var listeningMode: ListeningModePresentation {
    ListeningModePresentation.make(
      status: listeningModeStatus,
      isReady: isReady,
      isRefreshing: isRefreshingMode,
      immersive: immersiveAudioStatus
    )
  }

  var immersiveAudio: ImmersiveAudioPresentation {
    ImmersiveAudioPresentation.make(
      status: immersiveAudioStatus,
      listening: listeningModeStatus,
      capabilities: capabilities,
      isReady: isReady,
      isSwitching: listeningModeStatus.isSwitching,
      isRefreshing: isRefreshingMode || isRefreshingImmersive
    )
  }

  private var isReady: Bool {
    if case .ready = state { return true }
    return false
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

  var launchAtLoginPresentation: LaunchAtLoginPresentation {
    launchAtLogin.presentation
  }

  // MARK: Init

  init(
    session: any HeadphoneSessionControlling,
    urlOpener: any URLOpening = SystemURLOpener(),
    version: AppVersion = .current(),
    about: AboutInfo = .current(),
    launchAtLogin: LaunchAtLoginManager? = nil,
    panelPresenter: (@MainActor @Sendable () -> Void)? = nil,
    terminator: @escaping @MainActor @Sendable () -> Void = { NSApp.terminate(nil) },
    clock: any BmapClock = BmapSystemClock(),
    batteryDebounce: Duration = .milliseconds(200),
    now: @escaping @Sendable () -> Date = { Date() },
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.session = session
    self.urlOpener = urlOpener
    self.version = version
    self.about = about
    // Explicit test initializers default to a non-system stub so existing
    // AppModel tests never touch SMAppService or register a login item.
    self.launchAtLogin =
      launchAtLogin ?? LaunchAtLoginManager(service: NoopLaunchAtLoginService())
    self.panelPresenter = panelPresenter
    self.terminator = terminator
    self.logURL = log
    self.clock = clock
    self.batteryDebounce = batteryDebounce
    self.now = now
    startMirroring()
  }

  /// Production model backed by `HeadphoneSession` + `BmapBLE`. Creating the
  /// model does not create a `CBCentralManager`; the BLE central is created
  /// lazily only when the panel opens and the session connects. Launch at
  /// Login only reads `SMAppService.mainApp.status` here; it never registers
  /// or prompts automatically.
  convenience init() {
    let session = HeadphoneSession(connectionFactory: BLEHeadphoneConnectionFactory())
    let launchAtLogin = LaunchAtLoginManager(service: SMAppServiceLaunchAtLoginService())
    self.init(
      session: LiveHeadphoneSession(session: session),
      launchAtLogin: launchAtLogin,
      log: { message in
        QuietControlLog.url.notice("\(message, privacy: .public)")
      }
    )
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
    modeUpdatesTask = Task { [weak self] in
      for await push in session.modeUpdates {
        guard let self else { return }
        self.applyModePush(push)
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
      let previousKnownProductID = knownProductID
      let productChanged =
        (previousKnownProductID != nil && previousKnownProductID != info.productID)
        || (batteryProductID != nil && batteryProductID != info.productID)
        || (modeProductID != nil && modeProductID != info.productID)
        || (immersiveProductID != nil && immersiveProductID != info.productID)
      knownProductID = info.productID
      if !sameReadyConnection || productChanged {
        lastReadyGeneration = snapshot.connectionGeneration
        if productChanged {
          battery = .empty
          self.batteryProductID = nil
          batteryUpdateSerial &+= 1
          listeningModeStatus = listeningModeStatus.cleared()
          modeProductID = nil
          modeUpdateSerial &+= 1
          immersiveAudioStatus = .empty
          immersiveProductID = nil
          immersiveUpdateSerial &+= 1
          immersiveEpoch &+= 1
        }
        if !battery.isEmpty {
          battery = battery.markedStale(failure: .notReady)
        }
        if !listeningModeStatus.isEmpty {
          listeningModeStatus = listeningModeStatus.markedStale(failure: .notReady)
        }
        immersiveAudioStatus = immersiveAudioStatus.updatingCapabilities(
          path: snapshot.capabilities?.immersivePath,
          writesEnabled: snapshot.capabilities?.supportsImmersiveWrites ?? false
        ).markedStale(failure: .notReady)
        immersiveProductID = info.productID
        immersiveUpdateSerial &+= 1
        immersiveEpoch &+= 1
        cancelDebouncedPanelRefresh()
        let expectedGeneration = snapshot.connectionGeneration
        let expectedProductID = info.productID
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshBattery()
        }
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshMode()
        }
      }
      if sameReadyConnection && !productChanged {
        immersiveAudioStatus = immersiveAudioStatus.updatingCapabilities(
          path: snapshot.capabilities?.immersivePath,
          writesEnabled: snapshot.capabilities?.supportsImmersiveWrites ?? false
        )
        if immersiveProductID == nil {
          immersiveProductID = info.productID
        }
      }
      // Apply any URL mode intent queued while connecting/reconnecting once
      // the ready auto-refresh tasks have had a chance to start; pending
      // processing also retries when the refresh finishes.
      urlIntentEligibilityChanged()
    default:
      lastReadyGeneration = nil
      if battery.isStale == false || !battery.isEmpty {
        battery = battery.markedStale(failure: .notReady)
      }
      if listeningModeStatus.isStale == false || !listeningModeStatus.isEmpty {
        listeningModeStatus = listeningModeStatus.markedStale(failure: .notReady)
      }
      if immersiveAudioStatus.isStale == false || !immersiveAudioStatus.isEmpty {
        immersiveAudioStatus = immersiveAudioStatus.markedStale(failure: .notReady)
        immersiveUpdateSerial &+= 1
        immersiveEpoch &+= 1
      }
      // Clear a queued URL intent if a ready connection dropped or the
      // session ended in an unavailable/failed state. A pending intent queued
      // while idle/connecting/reconnecting (launch-by-URL) survives until the
      // first ready state or terminal failure.
      let terminalFailure: Bool
      switch snapshot.state {
      case .failed, .unavailable:
        terminalFailure = true
      default:
        terminalFailure = false
      }
      if wasReady || terminalFailure {
        clearPendingURLModeIntent()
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

  private func applyModePush(_ push: ModePush) {
    guard !isQuitting, case .ready(let info) = state,
      push.connectionGeneration == currentConnectionGeneration
    else { return }
    if let modeProductID, modeProductID != info.productID {
      listeningModeStatus = .empty
      self.modeProductID = nil
      modeUpdateSerial &+= 1
    }
    let timestamp = now()
    if listeningModeStatus.isSwitching {
      if let target = listeningModeStatus.pendingTarget,
        push.mode.rawValue == target.index
      {
        // A matching device push confirms the target while the session call
        // finishes; rows stay disabled (`isSwitching`) until it returns.
        listeningModeStatus = ListeningModeStatus(
          mode: push.mode,
          lastUpdated: timestamp,
          isStale: false,
          failure: nil,
          pendingTarget: nil,
          isSwitching: true,
          switchFailure: nil
        )
        modeProductID = info.productID
        modeUpdateSerial &+= 1
        handleModeChangedAfterPush(push.mode, timestamp: timestamp, switching: true)
      }
      // Mismatched pushes during a pending switch are ignored: they never
      // confirm the target or replace the rollback baseline.
      return
    }
    listeningModeStatus = ListeningModeStatus(
      mode: push.mode,
      lastUpdated: timestamp,
      isStale: false,
      failure: nil,
      pendingTarget: nil,
      isSwitching: false,
      switchFailure: nil
    )
    modeProductID = info.productID
    modeUpdateSerial &+= 1
    handleModeChangedAfterPush(push.mode, timestamp: timestamp, switching: false)
  }

  private func handleModeChangedAfterPush(
    _ mode: ListeningMode,
    timestamp: Date,
    switching: Bool
  ) {
    switch mode {
    case .quiet, .aware, .cinema, .custom(_), .unknown(_):
      clearImmersiveForNonImmersion(timestamp: timestamp)
    case .immersion, .liveModified:
      // Clear any previous confirmed Still/Motion immediately so a stale
      // highlight can never linger while resolution is scheduled/in flight.
      prepareImmersiveForResolution(mode: mode)
      if !switching {
        scheduleImmersiveResolution()
      }
      // When switching, the in-flight mode switch result completion schedules
      // the resolution (success path) without blocking its checkmark.
    }
  }

  private func applyFreshMode(_ mode: ListeningMode) {
    listeningModeStatus = ListeningModeStatus(
      mode: mode,
      lastUpdated: now(),
      isStale: false,
      failure: nil,
      pendingTarget: nil,
      isSwitching: false,
      switchFailure: nil
    )
    if case .ready(let info) = state {
      modeProductID = info.productID
    }
    modeUpdateSerial &+= 1
  }

  // MARK: Immersive Audio state machine (QC-14)

  private func currentImmersivePathAndWrites() -> (ImmersivePath?, Bool) {
    let path = capabilities?.immersivePath ?? immersiveAudioStatus.path
    let writes = capabilities?.supportsImmersiveWrites ?? immersiveAudioStatus.writesEnabled
    return (path, writes)
  }

  /// Clears/hides the Immersive control when the fresh mode is not Immersion.
  /// Never sends a command.
  private func clearImmersiveForNonImmersion(timestamp: Date) {
    let (path, writes) = currentImmersivePathAndWrites()
    immersiveAudioStatus = ImmersiveAudioStatus(
      path: path,
      writesEnabled: writes,
      effectiveState: .none,
      reading: nil,
      lastUpdated: timestamp,
      isStale: false,
      failure: nil,
      pendingTarget: nil,
      isSetting: false,
      setFailure: nil
    )
    if case .ready(let info) = state {
      immersiveProductID = info.productID
    }
    immersiveUpdateSerial &+= 1
    immersiveEpoch &+= 1
  }

  /// Marks the currently-known Immersive setting stale while a read-only
  /// resolution is in flight (prevents stale Still/Motion highlights).
  private func prepareImmersiveForResolution(mode: ListeningMode) {
    let (path, writes) = currentImmersivePathAndWrites()
    immersiveAudioStatus = ImmersiveAudioStatus(
      path: path,
      writesEnabled: writes,
      effectiveState: mode == .immersion ? .presetImmersionUnresolved : .none,
      reading: nil,
      lastUpdated: immersiveAudioStatus.lastUpdated,
      isStale: true,
      failure: nil,
      pendingTarget: nil,
      isSetting: false,
      setFailure: nil
    )
    if case .ready(let info) = state {
      immersiveProductID = info.productID
    }
    immersiveUpdateSerial &+= 1
  }

  private func applyImmersiveResolution(_ resolution: ImmersiveModeResolution) {
    let timestamp = now()
    applyFreshMode(resolution.mode)
    let writes = capabilities?.supportsImmersiveWrites ?? immersiveAudioStatus.writesEnabled
    let effectiveState: ImmersiveEffectiveState
    switch resolution.mode {
    case .immersion:
      if let spatial = resolution.reading?.effectiveSpatial {
        effectiveState = .presetImmersion(spatial)
      } else {
        effectiveState = .presetImmersionUnresolved
      }
    case .liveModified:
      if let spatial = resolution.resolvedModifiedSpatial {
        effectiveState = .modifiedImmersion(spatial)
      } else {
        effectiveState = .none
      }
    default:
      effectiveState = .none
    }
    immersiveAudioStatus = ImmersiveAudioStatus(
      path: resolution.path,
      writesEnabled: writes,
      effectiveState: effectiveState,
      reading: resolution.reading,
      lastUpdated: timestamp,
      isStale: false,
      failure: resolution.readFailure,
      pendingTarget: nil,
      isSetting: false,
      setFailure: nil
    )
    if case .ready(let info) = state {
      immersiveProductID = info.productID
    }
    immersiveUpdateSerial &+= 1
  }

  /// Read-only resolution assistant. Uses a fresh `31.3` + Immersive read via
  /// the session; never writes. The caller must have prepared the status and
  /// captured the expected serials.
  private func resolveImmersiveState(
    expectedGeneration: UInt64,
    expectedProductID: UInt16,
    expectedModeSerial: UInt64,
    expectedImmersiveSerial: UInt64
  ) async {
    do {
      let resolution = try await session.resolveImmersiveMode()
      guard !isQuitting, case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration,
        resolution.connectionGeneration == expectedGeneration,
        modeUpdateSerial == expectedModeSerial,
        immersiveUpdateSerial == expectedImmersiveSerial,
        !listeningModeStatus.isSwitching,
        activeImmersiveSetToken == nil,
        immersiveAudioStatus.isSetting == false
      else { return }
      applyImmersiveResolution(resolution)
    } catch {
      guard !isQuitting, case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration,
        modeUpdateSerial == expectedModeSerial,
        immersiveUpdateSerial == expectedImmersiveSerial,
        !listeningModeStatus.isSwitching,
        activeImmersiveSetToken == nil,
        immersiveAudioStatus.isSetting == false
      else { return }
      let (path, writes) = currentImmersivePathAndWrites()
      immersiveAudioStatus = ImmersiveAudioStatus(
        path: path,
        writesEnabled: writes,
        effectiveState: .none,
        reading: nil,
        lastUpdated: immersiveAudioStatus.lastUpdated,
        isStale: true,
        failure: ImmersiveAudioFailure.map(error),
        pendingTarget: nil,
        isSetting: false,
        setFailure: nil
      )
      immersiveUpdateSerial &+= 1
    }
  }

  /// Prepares, performs, and applies one read-only resolution while keeping
  /// `isRefreshingImmersive` accurate. Can be awaited (mode refresh) or called
  /// from a background task (push/switch triggers).
  private func runImmersiveResolution(
    expectedGeneration: UInt64,
    expectedProductID: UInt16
  ) async {
    guard !isQuitting, case .ready(let current) = state,
      current.productID == expectedProductID,
      currentConnectionGeneration == expectedGeneration,
      !listeningModeStatus.isSwitching,
      activeImmersiveSetToken == nil,
      !immersiveAudioStatus.isSetting,
      !listeningModeStatus.isStale,
      listeningModeStatus.failure == nil,
      let mode = listeningModeStatus.mode,
      mode == .immersion || mode == .liveModified
    else { return }
    prepareImmersiveForResolution(mode: mode)
    let modeSerial = modeUpdateSerial
    let immersiveSerial = immersiveUpdateSerial
    immersiveResolutionInFlight += 1
    isRefreshingImmersive = true
    defer {
      immersiveResolutionInFlight = max(0, immersiveResolutionInFlight - 1)
      isRefreshingImmersive = immersiveResolutionInFlight > 0
    }
    await resolveImmersiveState(
      expectedGeneration: expectedGeneration,
      expectedProductID: expectedProductID,
      expectedModeSerial: modeSerial,
      expectedImmersiveSerial: immersiveSerial
    )
  }

  private func scheduleImmersiveResolution() {
    guard !isQuitting, case .ready(let info) = state,
      !listeningModeStatus.isSwitching,
      activeImmersiveSetToken == nil,
      !immersiveAudioStatus.isSetting,
      let mode = listeningModeStatus.mode,
      mode == .immersion || mode == .liveModified
    else { return }
    prepareImmersiveForResolution(mode: mode)
    let generation = currentConnectionGeneration
    let productID = info.productID
    Task { [weak self] in
      await self?.runImmersiveResolution(
        expectedGeneration: generation,
        expectedProductID: productID
      )
    }
  }

  /// Guarded Still/Motion action. Refuses silently (no session call) when not
  /// ready, not in effective Immersion, writes are gated off, a mode switch/
  /// refresh is running, or another set is already in flight. The confirmed
  /// setting changes only after the session confirms echo + read-back + mode.
  func setImmersive(_ target: ImmersiveSpatialTarget) async {
    guard !isQuitting, case .ready(let info) = state,
      let capabilities, capabilities.immersivePath != .none,
      capabilities.supportsImmersiveWrites,
      !isRefreshingMode, !modeRefreshInFlight, !isRefreshingImmersive,
      !listeningModeStatus.isSwitching,
      activeImmersiveSetToken == nil,
      !immersiveAudioStatus.isSetting,
      !immersiveAudioStatus.isStale,
      listeningModeStatus.failure == nil,
      immersiveAudioStatus.failure == nil,
      !listeningModeStatus.isStale,
      let mode = listeningModeStatus.mode
    else { return }

    let effectiveImmersion: Bool
    switch (mode, immersiveAudioStatus.effectiveState) {
    case (.immersion, .presetImmersion), (.liveModified, .modifiedImmersion):
      effectiveImmersion = true
    default:
      effectiveImmersion = false
    }
    guard effectiveImmersion else { return }

    let token = UUID()
    activeImmersiveSetToken = token
    let rollback = immersiveAudioStatus
    let expectedGeneration = currentConnectionGeneration
    let expectedProductID = info.productID
    let startEpoch = immersiveEpoch
    defer {
      if activeImmersiveSetToken == token {
        activeImmersiveSetToken = nil
      }
      urlIntentEligibilityChanged()
    }

    immersiveAudioStatus = ImmersiveAudioStatus(
      path: rollback.path,
      writesEnabled: rollback.writesEnabled,
      effectiveState: rollback.effectiveState,
      reading: rollback.reading,
      lastUpdated: rollback.lastUpdated,
      isStale: rollback.isStale,
      failure: rollback.failure,
      pendingTarget: target,
      isSetting: true,
      setFailure: nil
    )
    immersiveUpdateSerial &+= 1

    do {
      let result = try await session.setImmersive(target)
      guard activeImmersiveSetToken == token, !isQuitting,
        case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration,
        result.connectionGeneration == expectedGeneration,
        immersiveEpoch == startEpoch,
        listeningModeStatus.isSwitching == false
      else { return }
      guard result.target == target,
        result.confirmedSpatial == target.setting,
        result.modeAfter == .immersion || result.modeAfter == .liveModified
      else {
        applyImmersiveSetFailure(
          target: target,
          failure: .malformedResponse,
          rollback: rollback
        )
        return
      }
      if let modeProductID, modeProductID != current.productID {
        listeningModeStatus = .empty
        self.modeProductID = nil
      }
      applyFreshMode(result.modeAfter)
      modeProductID = current.productID
      let effective: ImmersiveEffectiveState =
        result.modeAfter == .liveModified
        ? .modifiedImmersion(target.setting)
        : .presetImmersion(target.setting)
      let (path, writes) = currentImmersivePathAndWrites()
      immersiveAudioStatus = ImmersiveAudioStatus(
        path: path ?? result.path,
        writesEnabled: writes,
        effectiveState: effective,
        reading: result.readingAfter,
        lastUpdated: now(),
        isStale: false,
        failure: nil,
        pendingTarget: nil,
        isSetting: false,
        setFailure: nil
      )
      immersiveProductID = current.productID
      immersiveUpdateSerial &+= 1
    } catch {
      guard activeImmersiveSetToken == token, !isQuitting,
        case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration,
        immersiveEpoch == startEpoch
      else { return }
      applyImmersiveSetFailure(
        target: target,
        failure: ImmersiveAudioFailure.map(error),
        rollback: rollback
      )
    }
  }

  private func applyImmersiveSetFailure(
    target: ImmersiveSpatialTarget,
    failure: ImmersiveAudioFailure,
    rollback: ImmersiveAudioStatus
  ) {
    let (path, writes) = currentImmersivePathAndWrites()
    immersiveAudioStatus = ImmersiveAudioStatus(
      path: path ?? rollback.path,
      writesEnabled: writes,
      effectiveState: rollback.effectiveState,
      reading: rollback.reading,
      lastUpdated: rollback.lastUpdated,
      isStale: rollback.isStale,
      failure: rollback.failure,
      pendingTarget: nil,
      isSetting: false,
      setFailure: ImmersiveAudioSetFailure(target: target, failure: failure)
    )
    immersiveUpdateSerial &+= 1
  }

  /// Re-attempts the last failed Immersive target when retryable and ready.
  func retryImmersiveSet() async {
    guard !isQuitting, case .ready = state,
      let failure = immersiveAudioStatus.setFailure,
      failure.isRetryable,
      !immersiveAudioStatus.isSetting,
      activeImmersiveSetToken == nil,
      !listeningModeStatus.isSwitching,
      !isRefreshingMode, !modeRefreshInFlight, !isRefreshingImmersive
    else { return }
    await setImmersive(failure.target)
  }

  /// Dismisses the inline Immersive Audio error row, keeping the confirmed
  /// selection and any other state intact.
  func dismissImmersiveError() {
    guard immersiveAudioStatus.setFailure != nil else { return }
    let current = immersiveAudioStatus
    immersiveAudioStatus = ImmersiveAudioStatus(
      path: current.path,
      writesEnabled: current.writesEnabled,
      effectiveState: current.effectiveState,
      reading: current.reading,
      lastUpdated: current.lastUpdated,
      isStale: current.isStale,
      failure: current.failure,
      pendingTarget: current.pendingTarget,
      isSetting: current.isSetting,
      setFailure: nil
    )
    immersiveUpdateSerial &+= 1
  }

  func cancelImmersiveError() {
    dismissImmersiveError()
  }

  // MARK: Battery refresh

  /// User-visible refresh action (header button). Coalesces overlapping calls:
  /// at most one read is in flight and at most one follow-up is queued.
  func refreshBattery() async {
    guard !isQuitting else { return }
    cancelDebouncedPanelRefresh()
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

  // MARK: Listening mode refresh / actions (QC-12)

  /// Explicit refresh of the current listening mode (section Refresh or read
  /// Retry). Coalesces overlapping calls like battery refresh: at most one read
  /// is in flight plus one queued follow-up. Does not run concurrently with a
  /// pending mode switch: if a switch is in progress the refresh is skipped
  /// (the UI disables both controls while switching; the switch result itself
  /// confirms the mode).
  func refreshMode() async {
    guard !isQuitting, case .ready = state else { return }
    guard !listeningModeStatus.isSwitching, activeImmersiveSetToken == nil,
      !immersiveAudioStatus.isSetting
    else { return }
    if modeRefreshInFlight {
      modeRefreshQueued = true
      return
    }

    modeRefreshInFlight = true
    isRefreshingMode = true
    defer {
      modeRefreshInFlight = false
      isRefreshingMode = false
      // A URL mode intent may have arrived while the auto-refresh was in
      // flight; apply it now through the normal confirmed path.
      urlIntentEligibilityChanged()
    }

    while true {
      modeRefreshQueued = false
      guard !isQuitting, case .ready(let info) = state,
        !listeningModeStatus.isSwitching,
        activeImmersiveSetToken == nil,
        !immersiveAudioStatus.isSetting
      else { break }
      let expectedGeneration = currentConnectionGeneration
      let startSerial = modeUpdateSerial
      do {
        let result = try await session.readMode()
        guard !isQuitting, case .ready(let current) = state,
          current.productID == info.productID,
          currentConnectionGeneration == expectedGeneration,
          result.connectionGeneration == expectedGeneration,
          modeUpdateSerial == startSerial,
          !listeningModeStatus.isSwitching,
          activeImmersiveSetToken == nil,
          !immersiveAudioStatus.isSetting
        else {
          if modeRefreshQueued { continue }
          break
        }
        if let modeProductID, modeProductID != current.productID {
          listeningModeStatus = .empty
          self.modeProductID = nil
        }
        applyFreshMode(result.mode)
        modeProductID = current.productID
        switch result.mode {
        case .immersion, .liveModified:
          // Resolve read-only Immersive state within the same refresh so the
          // panel never shows stale Still/Motion highlights. Resolution uses
          // its own single serialized withLink (fresh 31.3 + Immersive GET).
          await runImmersiveResolution(
            expectedGeneration: expectedGeneration,
            expectedProductID: info.productID
          )
        default:
          clearImmersiveForNonImmersion(timestamp: now())
        }
      } catch {
        guard !isQuitting, case .ready(let current) = state,
          current.productID == info.productID,
          currentConnectionGeneration == expectedGeneration,
          !listeningModeStatus.isSwitching,
          activeImmersiveSetToken == nil,
          !immersiveAudioStatus.isSetting
        else {
          if modeRefreshQueued { continue }
          break
        }
        if modeUpdateSerial == startSerial {
          listeningModeStatus = listeningModeStatus.markedStale(
            failure: ListeningModeFailure.map(error)
          )
          immersiveAudioStatus = immersiveAudioStatus.markedStale(failure: nil)
          immersiveUpdateSerial &+= 1
          immersiveEpoch &+= 1
        }
      }
      if !modeRefreshQueued { break }
    }
  }

  /// Selects one of the three listening-mode presets. Taps while a switch is
  /// in flight, while the session is not ready, or while a refresh is running
  /// are ignored (no overlapping START). The target is shown as pending until
  /// the session confirms it with a matching RESULT / fresh GET / matching
  /// push; failures restore the previous confirmed mode and set an inline
  /// error row. `announce` is false for UI taps and true only when a validated
  /// `quietcontrol://mode/...?announce=1` URL asks for it.
  func selectListeningMode(_ preset: ListeningModePreset, announce: Bool = false) async {
    await attemptListeningModeSelection(preset, announce: announce)
  }

  /// Core selection path with an execution result so the URL-intent queue can
  /// distinguish "not attempted yet" (busy/refreshing/not ready: keep pending)
  /// from "attempted" (including a healthy no-op or a reported switch error).
  @discardableResult
  private func attemptListeningModeSelection(
    _ preset: ListeningModePreset,
    announce: Bool
  ) async -> Bool {
    guard !isQuitting, case .ready(let info) = state else { return false }
    guard !listeningModeStatus.isSwitching, !isRefreshingMode, !modeRefreshInFlight else {
      return false
    }
    guard activeImmersiveSetToken == nil, !immersiveAudioStatus.isSetting,
      !isRefreshingImmersive
    else {
      return false
    }
    defer { urlIntentEligibilityChanged() }
    // Re-selecting the already confirmed, healthy preset is a no-op (no START).
    if listeningModeStatus.freshPreset == preset,
      listeningModeStatus.switchFailure == nil,
      listeningModeStatus.failure == nil,
      !listeningModeStatus.isStale
    {
      return true
    }

    let rollback = listeningModeStatus
    let expectedGeneration = currentConnectionGeneration
    let expectedProductID = info.productID
    listeningModeStatus = ListeningModeStatus(
      mode: rollback.mode,
      lastUpdated: rollback.lastUpdated,
      isStale: rollback.isStale,
      failure: rollback.failure,
      pendingTarget: preset,
      isSwitching: true,
      switchFailure: nil
    )

    let failureStatus: (ListeningModeFailure) -> ListeningModeStatus = { failure in
      ListeningModeStatus(
        mode: rollback.mode,
        lastUpdated: rollback.lastUpdated,
        isStale: rollback.isStale,
        failure: rollback.failure,
        pendingTarget: nil,
        isSwitching: false,
        switchFailure: ListeningModeSwitchFailure(target: preset, failure: failure)
      )
    }

    do {
      let result = try await session.selectMode(index: preset.index, announce: announce)
      guard !isQuitting, case .ready(let current) = state else { return true }
      guard current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration
      else {
        // State/device transition already reset pending UI; ignore stale result.
        return true
      }
      guard result.connectionGeneration == expectedGeneration else {
        // Late result from an old link: restore baseline without confirming.
        listeningModeStatus = ListeningModeStatus(
          mode: rollback.mode,
          lastUpdated: rollback.lastUpdated,
          isStale: rollback.isStale,
          failure: rollback.failure,
          pendingTarget: nil,
          isSwitching: false,
          switchFailure: rollback.switchFailure
        )
        return true
      }
      guard result.requestedIndex == preset.index,
        result.mode.rawValue == preset.index
      else {
        listeningModeStatus = failureStatus(
          .mismatchedMode(requested: preset.index, actual: result.mode.rawValue)
        )
        modeUpdateSerial &+= 1
        return true
      }
      if let modeProductID, modeProductID != current.productID {
        listeningModeStatus = .empty
        self.modeProductID = nil
      }
      applyFreshMode(result.mode)
      modeProductID = current.productID
      switch result.mode {
      case .immersion, .liveModified:
        // A mode switch to Immersion triggers a read-only Immersive
        // resolution after confirmation without blocking the mode checkmark.
        scheduleImmersiveResolution()
      default:
        clearImmersiveForNonImmersion(timestamp: now())
      }
      return true
    } catch {
      guard !isQuitting, case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration
      else {
        // Disconnect/reconnect/shutdown already marked the mode stale/unavailable.
        return true
      }
      listeningModeStatus = failureStatus(ListeningModeFailure.map(error))
      modeUpdateSerial &+= 1
      return true
    }
  }

  /// Convenience index-based entry point: only `0/1/2` are accepted; other
  /// indices are ignored before any session command is sent.
  func selectListeningMode(index: UInt8, announce: Bool = false) async {
    guard let preset = ListeningModePreset(index: index) else { return }
    await selectListeningMode(preset, announce: announce)
  }

  /// Retries the last failed switch target if the session is still ready and
  /// the failure is retryable. When there is no switch failure (for example a
  /// read failure) this refreshes the mode instead.
  func retryListeningMode() async {
    if listeningModeStatus.switchFailure != nil {
      await retryModeSwitch()
    } else {
      await refreshMode()
    }
  }

  /// Re-attempts the last failed mode-switch target with a fresh START.
  func retryModeSwitch() async {
    guard !isQuitting, case .ready = state,
      let failure = listeningModeStatus.switchFailure,
      failure.isRetryable,
      !listeningModeStatus.isSwitching,
      !isRefreshingMode,
      !modeRefreshInFlight
    else { return }
    await selectListeningMode(failure.target)
  }

  /// Dismisses the inline mode error row while keeping the confirmed row (and
  /// any stale/unavailable state) intact.
  func dismissModeError() {
    guard listeningModeStatus.switchFailure != nil || listeningModeStatus.failure != nil else {
      return
    }
    listeningModeStatus = ListeningModeStatus(
      mode: listeningModeStatus.mode,
      lastUpdated: listeningModeStatus.lastUpdated,
      isStale: listeningModeStatus.isStale,
      failure: nil,
      pendingTarget: listeningModeStatus.pendingTarget,
      isSwitching: listeningModeStatus.isSwitching,
      switchFailure: nil
    )
  }

  /// Alias for `dismissModeError()` matching the Cancel action name.
  func cancelModeError() {
    dismissModeError()
  }

  /// Shared panel-open debounce for battery + listening-mode refreshes. One
  /// timer covers both so rapid open/close toggling does not multiply sleepers
  /// or requests; closing the panel cancels both pending refreshes.
  private func scheduleDebouncedPanelRefresh() {
    cancelDebouncedPanelRefresh()
    guard !isQuitting, panelOpen, case .ready = state else { return }
    panelRefreshDebounceGeneration &+= 1
    let generation = panelRefreshDebounceGeneration
    let clock = self.clock
    let delay = batteryDebounce
    panelRefreshDebounceTask = Task { [weak self] in
      do {
        try await clock.sleep(for: delay)
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      await self?.debouncedPanelRefreshFired(generation: generation)
    }
  }

  private func cancelDebouncedPanelRefresh() {
    panelRefreshDebounceGeneration &+= 1
    panelRefreshDebounceTask?.cancel()
    panelRefreshDebounceTask = nil
  }

  private func debouncedPanelRefreshFired(generation: UInt64) async {
    guard generation == panelRefreshDebounceGeneration else { return }
    panelRefreshDebounceTask = nil
    guard !isQuitting, panelOpen, case .ready = state else { return }
    // Battery first keeps the existing header behavior/tests intact; mode
    // refresh runs immediately after and skips itself if a switch is pending.
    await refreshBattery()
    await refreshMode()
  }

  // MARK: Lifecycle hooks

  /// Called when the panel appears. Keeps the session active and lets
  /// `HeadphoneSession.panelDidOpen()` start connecting or pause the idle
  /// timer; if already ready, schedules a short debounced battery + mode
  /// refresh so rapid open/close toggling does not spam requests. Closing the
  /// panel cancels the pending debounced refresh. Also refreshes Launch at
  /// Login state (read-only status lookup) so the footer is current.
  func panelDidAppear() async {
    guard !isQuitting else { return }
    panelOpen = true
    launchAtLogin.refresh()
    await session.panelDidOpen()
    guard !isQuitting else { return }
    if case .ready = state {
      scheduleDebouncedPanelRefresh()
    }
  }

  func panelDidDisappear() async {
    panelOpen = false
    cancelDebouncedPanelRefresh()
    await session.panelDidClose()
  }

  /// Connect action for the idle/no-device state.
  func connect() async {
    guard !isQuitting else { return }
    cancelDebouncedPanelRefresh()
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
    cancelDebouncedPanelRefresh()
    clearPendingURLModeIntent()
    await session.deactivate()
    battery = battery.markedStale(failure: .notReady)
    listeningModeStatus = listeningModeStatus.markedStale(failure: .notReady)
    immersiveAudioStatus = immersiveAudioStatus.markedStale(failure: .notReady)
    immersiveUpdateSerial &+= 1
    immersiveEpoch &+= 1
  }

  /// Explicit user disconnect: cancels discovery/connect/backoff and closes the
  /// link without shutting the state stream down.
  func disconnect() async {
    guard !isQuitting else { return }
    cancelDebouncedPanelRefresh()
    clearPendingURLModeIntent()
    await session.deactivate()
    battery = battery.markedStale(failure: .notReady)
    listeningModeStatus = listeningModeStatus.markedStale(failure: .notReady)
    immersiveAudioStatus = immersiveAudioStatus.markedStale(failure: .notReady)
    immersiveUpdateSerial &+= 1
    immersiveEpoch &+= 1
  }

  /// App activation hook. Returning from System Settings after toggling
  /// Bluetooth or permission retries Bluetooth-availability states (and other
  /// stopped states while the panel is open). macOS may cache a denied
  /// CoreBluetooth TCC decision; the onboarding copy explains that quitting and
  /// reopening is required in that case.
  func appDidBecomeActive() async {
    guard !isQuitting else { return }
    launchAtLogin.appDidBecomeActive()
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
    cancelDebouncedPanelRefresh()
    clearPendingURLModeIntent()
    immersiveEpoch &+= 1
    await session.shutdown()
  }

  /// Quit action: finishes the session (closing link, listener and state stream)
  /// before invoking the injected terminator.
  func quit() async {
    guard !isQuitting else { return }
    isQuitting = true
    cancelDebouncedPanelRefresh()
    clearPendingURLModeIntent()
    immersiveEpoch &+= 1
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

  func openAcknowledgements() {
    urlOpener.open(about.acknowledgementsURL)
  }

  // MARK: Panel presentation

  /// Installs the production panel presenter (status item controller). If a
  /// `quietcontrol://status` URL arrived before the controller existed, the
  /// pending show request is flushed immediately.
  func setPanelPresenter(_ presenter: @escaping @MainActor @Sendable () -> Void) {
    panelPresenter = presenter
    if pendingPanelShow {
      pendingPanelShow = false
      presenter()
    }
  }

  private func requestPanelShow() {
    if let panelPresenter {
      panelPresenter()
    } else {
      pendingPanelShow = true
    }
  }

  // MARK: URL scheme routing (QC-13)

  /// Routes a validated/parsed `quietcontrol://` URL. Never crashes or guesses:
  /// unknown, unsupported, and malformed URLs are logged and ignored.
  @discardableResult
  func handle(url: URL) -> ControlURLHandlingOutcome {
    route(ControlURLParser.parse(url))
  }

  @discardableResult
  func handle(controlURL: URL) -> ControlURLHandlingOutcome {
    handle(url: controlURL)
  }

  @discardableResult
  func handle(controlURLString: String) -> ControlURLHandlingOutcome {
    route(ControlURLParser.parse(string: controlURLString))
  }

  private func route(_ parsed: ControlURLParseResult) -> ControlURLHandlingOutcome {
    switch parsed {
    case .mode(let mode, let announce):
      guard !isQuitting else {
        logURL("Ignoring URL mode intent while quitting")
        return .ignoredUnknown(reason: "app is quitting")
      }
      let preset: ListeningModePreset
      switch mode {
      case .quiet: preset = .quiet
      case .aware: preset = .aware
      case .immersion: preset = .immersion
      }
      enqueueURLModeIntent(preset: preset, announce: announce, mode: mode)
      return .handledMode(mode, announce: announce)

    case .status:
      guard !isQuitting else {
        logURL("Ignoring URL status intent while quitting")
        return .ignoredUnknown(reason: "app is quitting")
      }
      requestPanelShow()
      Task { [weak self] in
        await self?.refreshAfterStatusURL()
      }
      return .handledStatus

    case .unsupported(let namespace):
      logURL("Ignoring unsupported URL intent '\(namespace)'")
      return .ignoredUnsupported(namespace: namespace)

    case .unknown(let reason):
      logURL("Ignoring unknown URL: \(reason)")
      return .ignoredUnknown(reason: reason)

    case .malformed(let reason):
      logURL("Ignoring malformed URL: \(reason)")
      return .ignoredMalformed(reason: reason)
    }
  }

  private func enqueueURLModeIntent(
    preset: ListeningModePreset,
    announce: Bool,
    mode: AutomationMode
  ) {
    // Latest URL intent wins: replacing the token invalidates any in-flight
    // pending task from an older intent.
    urlIntentSerial &+= 1
    pendingURLModeIntent = PendingURLModeIntent(
      preset: preset,
      announce: announce,
      token: urlIntentSerial
    )
    logURL("Queued URL mode intent: \(mode.rawValue), announce=\(announce)")
    if case .ready = state {
      urlIntentEligibilityChanged()
    } else {
      // Launch-by-URL / panel closed: activate the session (idle/unavailable/
      // failed starts connecting; connecting/reconnecting records activity)
      // and apply the pending intent once ready.
      Task { [weak self] in
        guard let self, !self.isQuitting else { return }
        await self.session.activate()
      }
    }
  }

  private func clearPendingURLModeIntent() {
    pendingURLModeIntent = nil
    urlIntentSerial &+= 1
  }

  /// Schedules the pending URL mode intent as soon as the normal selection
  /// path is idle and the session is ready. Called after ready transitions,
  /// refresh completion, switch completion, and new URL intents.
  private func urlIntentEligibilityChanged() {
    guard !isQuitting, pendingURLModeIntent != nil, urlModeTask == nil,
      case .ready = state,
      !listeningModeStatus.isSwitching, !isRefreshingMode, !modeRefreshInFlight,
      activeImmersiveSetToken == nil, !immersiveAudioStatus.isSetting,
      !isRefreshingImmersive
    else { return }
    schedulePendingURLModeIntent()
  }

  private func schedulePendingURLModeIntent() {
    guard !isQuitting, pendingURLModeIntent != nil, urlModeTask == nil,
      case .ready = state,
      !listeningModeStatus.isSwitching, !isRefreshingMode, !modeRefreshInFlight,
      activeImmersiveSetToken == nil, !immersiveAudioStatus.isSetting,
      !isRefreshingImmersive
    else { return }
    urlModeTask = Task { [weak self] in
      await self?.runPendingURLModeIntent()
    }
  }

  private func runPendingURLModeIntent() async {
    defer {
      urlModeTask = nil
      urlIntentEligibilityChanged()
    }
    guard !isQuitting, let intent = pendingURLModeIntent, case .ready = state,
      !listeningModeStatus.isSwitching, !isRefreshingMode, !modeRefreshInFlight,
      activeImmersiveSetToken == nil, !immersiveAudioStatus.isSetting,
      !isRefreshingImmersive
    else { return }
    let executed = await attemptListeningModeSelection(intent.preset, announce: intent.announce)
    if executed, pendingURLModeIntent?.token == intent.token {
      pendingURLModeIntent = nil
    }
  }

  private func refreshAfterStatusURL() async {
    guard !isQuitting, case .ready = state else { return }
    await refreshBattery()
    guard !isQuitting, case .ready = state else { return }
    await refreshMode()
  }
}

/// Outcome of routing a `quietcontrol://` URL through `AppModel`.
enum ControlURLHandlingOutcome: Equatable, Sendable {
  case handledMode(AutomationMode, announce: Bool)
  case handledStatus
  case ignoredUnsupported(namespace: String)
  case ignoredUnknown(reason: String)
  case ignoredMalformed(reason: String)

  var isHandled: Bool {
    switch self {
    case .handledMode, .handledStatus:
      return true
    case .ignoredUnsupported, .ignoredUnknown, .ignoredMalformed:
      return false
    }
  }
}
