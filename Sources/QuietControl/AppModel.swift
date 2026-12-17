import AppKit
import BmapCore
import BmapLink
import BmapSession
import Foundation
import MacAudio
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
  var audioSourceSwitchEvents: AsyncStream<AudioSourceSwitchEvent> { get }
  var pairingEvents: AsyncStream<PairingEvent> { get }
  func snapshot() async -> SessionSnapshot
  func readBattery() async throws -> BatteryReadResult
  func readChargingState() async throws -> ChargingReadResult
  func readMode() async throws -> ModeReadResult
  func selectMode(index: UInt8, announce: Bool) async throws -> ModeSwitchResult
  func readImmersive() async throws -> ImmersiveAudioReadResult
  func resolveImmersiveMode() async throws -> ImmersiveModeResolution
  func setImmersive(_ target: ImmersiveSpatialTarget) async throws -> ImmersiveAudioSetResult
  func readEQ() async throws -> EQReadResult
  func setEQBand(_ band: EQBand, value: Int) async throws -> EQBandWriteResult
  func applyEQ(_ targets: [EQBand: Int]) async throws -> EQApplyResult
  func readNowPlaying() async throws -> NowPlayingReadResult
  func readAudioSourcesFast() async throws -> AudioSourcesFastResult
  func readHostMetadata(address: DeviceAddress) async throws -> HostMetadataReadResult
  func switchAudioSource(
    to target: DeviceAddress,
    consent: AudioSourceSwitchConsent?,
    knownSnapshot: AudioSourcesSnapshot?
  ) async throws -> AudioSourceSwitchResult
  func cancelAudioSourceSwitch() async -> Bool
  func startPairing() async throws -> PairingOperationResult
  func cancelPairing() async throws -> PairingOperationResult
  func refreshPairingState() async throws -> PairingReadResult
  func dismissPairingFailure() async -> PairingStatus
  func activate() async
  func retryNow() async
  func panelDidOpen() async
  func panelDidClose() async
  func deactivate() async
  func shutdown() async
  func setClassicFallbackEnabled(_ enabled: Bool) async
  func connectViaClassic() async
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

  var audioSourceSwitchEvents: AsyncStream<AudioSourceSwitchEvent> {
    session.audioSourceSwitchEvents
  }

  var pairingEvents: AsyncStream<PairingEvent> {
    session.pairingEvents
  }

  func snapshot() async -> SessionSnapshot {
    await session.snapshot()
  }

  func readBattery() async throws -> BatteryReadResult {
    try await session.readBattery()
  }

  func readChargingState() async throws -> ChargingReadResult {
    try await session.readChargingState()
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

  func readEQ() async throws -> EQReadResult {
    try await session.readEQ()
  }

  func setEQBand(_ band: EQBand, value: Int) async throws -> EQBandWriteResult {
    try await session.setEQBand(band, value: value)
  }

  func applyEQ(_ targets: [EQBand: Int]) async throws -> EQApplyResult {
    try await session.applyEQ(targets)
  }

  func readNowPlaying() async throws -> NowPlayingReadResult {
    try await session.readNowPlaying()
  }

  func readAudioSourcesFast() async throws -> AudioSourcesFastResult {
    try await session.readAudioSourcesFast()
  }

  func readHostMetadata(address: DeviceAddress) async throws -> HostMetadataReadResult {
    try await session.readHostMetadata(address: address)
  }

  func switchAudioSource(
    to target: DeviceAddress,
    consent: AudioSourceSwitchConsent?,
    knownSnapshot: AudioSourcesSnapshot?
  ) async throws -> AudioSourceSwitchResult {
    try await session.switchAudioSource(
      to: target, consent: consent, knownSnapshot: knownSnapshot)
  }

  func cancelAudioSourceSwitch() async -> Bool {
    await session.cancelAudioSourceSwitch()
  }

  func startPairing() async throws -> PairingOperationResult {
    try await session.startPairing()
  }

  func cancelPairing() async throws -> PairingOperationResult {
    try await session.cancelPairing()
  }

  func refreshPairingState() async throws -> PairingReadResult {
    try await session.refreshPairingState()
  }

  func dismissPairingFailure() async -> PairingStatus {
    await session.dismissPairingFailure()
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

  func setClassicFallbackEnabled(_ enabled: Bool) async {
    await session.setClassicFallbackEnabled(enabled)
  }

  func connectViaClassic() async {
    await session.connectViaClassic()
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
  private(set) var hasMirroredInitialSnapshot = false
  private(set) var deviceInfo: DeviceInfo?
  private(set) var capabilities: DeviceCapabilities?
  private(set) var lastError: SessionError?
  private(set) var lastFallbackFailure: ClassicFallbackFailure?
  private(set) var battery: BatteryStatus = .empty
  private(set) var isRefreshingBattery = false
  private(set) var listeningModeStatus: ListeningModeStatus = .empty
  private(set) var isRefreshingMode = false
  private(set) var immersiveAudioStatus: ImmersiveAudioStatus = .empty
  private(set) var isRefreshingImmersive = false
  private(set) var eqStatus: EQStatus = .empty
  private(set) var isRefreshingEQ = false
  private(set) var audioSourcesStatus: AudioSourcesStatus = .empty
  private(set) var audioSourceSwitchStatus: AudioSourceSwitchStatus = .empty
  private(set) var pairingStatus: PairingStatus = .initial
  private(set) var macAudioStatus: MacAudioStatus = .empty
  private(set) var isRefreshingAudioSources = false
  private(set) var eqDraftValues: [EQBand: Int] = [:]
  private(set) var customEQPresets: [CustomEQPreset] = []
  private(set) var customPresetError: CustomEQPresetValidationError?
  private(set) var customPresetStoreError: String?
  private(set) var isSavePresetSheetPresented = false
  private(set) var savePresetNameDraft = ""
  private(set) var savePresetError: CustomEQPresetValidationError?

  // MARK: Rules (QC-21)

  private(set) var rules: [ContextRule] = []
  private(set) var ruleStatuses: [UUID: RuleExecutionStatus] = [:]
  private(set) var ruleActivity: [RuleActivityEntry] = []
  private(set) var ruleStoreError: String?
  private(set) var showingRules = false
  private(set) var ruleEditorDraft: RuleEditorDraft?
  private(set) var ruleEditorError: RuleValidationError?
  private(set) var runningApps: [RunningAppOption] = []

  // MARK: Connection settings (QC-24)

  var connectionSettings: ConnectionSettings = .default
  var connectionStoreError: String?
  var showingConnectionSettings = false

  // MARK: App/panel state

  private(set) var panelOpen = false
  private(set) var showingAbout = false
  private(set) var isQuitting = false

  // MARK: Global hotkeys (QC-22)

  var hotkeyConfiguration: HotkeyConfiguration = .defaults
  var hotkeyRegistrationStatuses: [HotkeyAction: HotkeyRegistrationStatus] = [:]
  var hotkeyStoreError: String?
  var hotkeyActionError: String?
  var showingHotkeys = false
  var recordingHotkeyAction: HotkeyAction?

  let version: AppVersion
  let about: AboutInfo
  let launchAtLogin: LaunchAtLoginManager

  @ObservationIgnored let session: any HeadphoneSessionControlling
  @ObservationIgnored private let customPresetStore: any CustomEQPresetStoring
  @ObservationIgnored let connectionSettingsStore: any ConnectionSettingsStoring
  @ObservationIgnored private let ruleStore: any RuleStoring
  @ObservationIgnored let ruleEngine: RuleEngine
  @ObservationIgnored let smartEQ: SmartEQController
  @ObservationIgnored private let urlOpener: any URLOpening
  @ObservationIgnored private let terminator: @MainActor @Sendable () -> Void
  @ObservationIgnored let logURL: @Sendable (String) -> Void
  @ObservationIgnored private var panelPresenter: (@MainActor @Sendable () -> Void)?
  @ObservationIgnored private var pendingPanelShow = false
  @ObservationIgnored private var pendingURLModeIntent: PendingURLModeIntent?
  @ObservationIgnored private var urlModeTask: Task<Void, Never>?
  @ObservationIgnored private var urlIntentSerial: UInt64 = 0
  @ObservationIgnored let hotkeyStore: any HotkeyConfigurationStoring
  @ObservationIgnored let hotkeyManager: HotkeyManager
  @ObservationIgnored private let widgetSnapshotStore: any WidgetSnapshotStoring
  @ObservationIgnored private let widgetReloader: any WidgetReloading
  @ObservationIgnored let automationReadyTimeout: Duration
  @ObservationIgnored private var lastWidgetSnapshotContent: WidgetSnapshotContent?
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
  @ObservationIgnored private var chargingRefreshInFlight = false
  @ObservationIgnored private var chargingRefreshQueued = false
  @ObservationIgnored private var chargingUpdateSerial: UInt64 = 0
  @ObservationIgnored private var chargingProductID: UInt16?
  @ObservationIgnored private var modeRefreshInFlight = false
  @ObservationIgnored private var modeRefreshQueued = false
  @ObservationIgnored private var modeUpdateSerial: UInt64 = 0
  @ObservationIgnored private var immersiveUpdateSerial: UInt64 = 0
  @ObservationIgnored private var immersiveEpoch: UInt64 = 0
  @ObservationIgnored private var immersiveResolutionInFlight = 0
  @ObservationIgnored private var activeImmersiveSetToken: UUID?
  @ObservationIgnored private var eqRefreshInFlight = false
  @ObservationIgnored private var eqRefreshQueued = false
  @ObservationIgnored private var eqUpdateSerial: UInt64 = 0
  @ObservationIgnored private var eqEpoch: UInt64 = 0
  @ObservationIgnored private var activeEQOperationToken: UUID?
  @ObservationIgnored private var audioSourcesRefreshInFlight = false
  @ObservationIgnored private var audioSourcesRefreshQueued = false
  @ObservationIgnored private var audioSourcesUpdateSerial: UInt64 = 0
  @ObservationIgnored private var audioSourcesEpoch: UInt64 = 0
  @ObservationIgnored private var audioSourcesProductID: UInt16?
  @ObservationIgnored private var audioSourcesMetadataTask: Task<Void, Never>?
  @ObservationIgnored private var audioSourceSwitchTask: Task<Void, Never>?
  @ObservationIgnored private var audioSourceSwitchToken: UUID?
  @ObservationIgnored private var audioSourceSwitchEventsTask: Task<Void, Never>?
  @ObservationIgnored private var pairingEventsTask: Task<Void, Never>?
  @ObservationIgnored private var pairingOperationTask: Task<PairingOperationResult, Error>?
  @ObservationIgnored private var pairingRefreshTask: Task<PairingReadResult, Error>?
  @ObservationIgnored private var pairingOperationToken: UUID?
  @ObservationIgnored private var pairingSourceRefreshPending = false
  @ObservationIgnored private let macAudioMonitor: MacAudioMonitor
  @ObservationIgnored private let macAudioRecoveryController: MacAudioRecoveryController
  @ObservationIgnored private var macAudioLocalAddress: DeviceAddress?
  @ObservationIgnored private var macAudioUpdateSerial: UInt64 = 0
  @ObservationIgnored private var macAudioRecoveryTask: Task<Void, Never>?
  @ObservationIgnored private var macAudioRecoveryToken: UUID?
  @ObservationIgnored private var macAudioObserving = false
  @ObservationIgnored private var currentConnectionGeneration: UInt64 = 0
  @ObservationIgnored private var lastReadyGeneration: UInt64?
  @ObservationIgnored private var batteryProductID: UInt16?
  @ObservationIgnored private var modeProductID: UInt16?
  @ObservationIgnored private var immersiveProductID: UInt16?
  @ObservationIgnored private var eqProductID: UInt16?
  @ObservationIgnored private var knownProductID: UInt16?
  @ObservationIgnored private var lastSmartEQRulesControlled = false

  private struct PendingURLModeIntent {
    let preset: ListeningModePreset
    let announce: Bool
    let token: UInt64
  }

  private struct WidgetSnapshotContent: Equatable {
    let deviceName: String?
    let batteryPercent: Int?
    let connected: Bool
    let mode: WidgetSnapshotMode

    init(deviceName: String?, batteryPercent: Int?, connected: Bool, mode: WidgetSnapshotMode) {
      self.deviceName = deviceName
      self.batteryPercent = batteryPercent
      self.connected = connected
      self.mode = mode
    }

    init(snapshot: WidgetSnapshot) {
      self.init(
        deviceName: snapshot.deviceName,
        batteryPercent: snapshot.batteryPercent,
        connected: snapshot.connected,
        mode: snapshot.mode
      )
    }
  }

  // MARK: Derived presentation

  var onboarding: OnboardingPresentation {
    OnboardingPresentation.make(for: state)
  }

  var header: DeviceHeaderPresentation {
    DeviceHeaderPresentation.make(
      for: state,
      battery: battery,
      capabilities: capabilities,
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

  var sound: SoundPresentation {
    SoundPresentation.make(
      status: eqStatus,
      customPresets: customEQPresets,
      isReady: isReady,
      isRefreshing: isRefreshingEQ
    )
  }

  var audioSources: AudioSourcesPresentation {
    AudioSourcesPresentation.make(
      status: audioSourcesStatus,
      isReady: isReady,
      isRefreshing: isRefreshingAudioSources,
      switchStatus: audioSourceSwitchStatus,
      pairingStatus: pairingStatus,
      macAudioStatus: macAudioStatus
    )
  }

  var macAudio: MacAudioPresentation? {
    audioSources.macAudio
  }

  /// Alias for `sound` matching the EQ naming used by `EQStatus`.
  var eq: SoundPresentation { sound }

  var savePresetErrorMessage: String? {
    savePresetError.map(SoundPresentation.presetErrorMessage)
  }

  /// Local-draft slider position for a band while the user is dragging or
  /// while a committed write is pending. Numeric displays use confirmed
  /// values from `sound.bands`; this only drives the slider thumb.
  func eqSliderValue(for band: EQBand) -> Int {
    if let draft = eqDraftValues[band] {
      return draft
    }
    if let current = eqStatus.profile?[band]?.current {
      return Int(current)
    }
    return 0
  }

  func setEQDraft(_ band: EQBand, value: Int) {
    guard !isQuitting, case .ready = state, !eqStatus.isUnsupported,
      !eqStatus.isStale, eqStatus.failure == nil, !eqStatus.isApplying,
      let level = eqStatus.profile?[band]
    else { return }
    let lower = Int(level.min)
    let upper = Int(level.max)
    eqDraftValues[band] = min(max(value, lower), upper)
  }

  /// Commits the current local draft for `band` on slider release. Restores
  /// the draft to confirmed hardware values if the input is invalid/no-op or
  /// after the verified write completes/fails.
  func commitEQDraft(_ band: EQBand) async {
    guard let draft = eqDraftValues[band] else { return }
    let confirmed = eqStatus.profile?[band].map { Int($0.current) }
    if draft == confirmed {
      eqDraftValues[band] = nil
      return
    }
    await setEQBand(band, value: draft)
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
    customPresetStore: any CustomEQPresetStoring = InMemoryCustomEQPresetStore(),
    panelPresenter: (@MainActor @Sendable () -> Void)? = nil,
    terminator: @escaping @MainActor @Sendable () -> Void = { NSApp.terminate(nil) },
    clock: any BmapClock = BmapSystemClock(),
    macAudioProvider: any AudioDeviceProviding = NoopAudioDeviceProvider(),
    macAudioConfiguration: MacAudioRecoveryConfiguration = MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(500), timeout: .zero),
    macAudioClock: (any MacAudioClock)? = nil,
    batteryDebounce: Duration = .milliseconds(200),
    now: @escaping @Sendable () -> Date = { Date() },
    log: @escaping @Sendable (String) -> Void = { _ in },
    ruleStore: any RuleStoring = InMemoryRuleStore(),
    microphoneProvider: any MicrophoneActivityProviding = NoopMicrophoneActivityProvider(),
    frontmostAppMonitor: any FrontmostAppMonitoring = NoopFrontmostAppMonitor(),
    focusProvider: any FocusContextProviding = GatedFocusMonitor(),
    microphoneConfiguration: MicrophoneActivityConfiguration = .default,
    hotkeyStore: any HotkeyConfigurationStoring = InMemoryHotkeyConfigurationStore(),
    hotkeyRegistrar: any HotkeyRegistering = NoopHotkeyRegistrar(),
    widgetSnapshotStore: any WidgetSnapshotStoring = NoopWidgetSnapshotStore(),
    widgetReloader: any WidgetReloading = NoopWidgetReloader(),
    automationReadyTimeout: Duration = .seconds(8),
    smartEQStore: any SmartEQStoring = InMemorySmartEQStore(),
    smartEQDebounce: Duration = .milliseconds(1500),
    smartEQPollInterval: Duration = .seconds(8),
    connectionSettingsStore: any ConnectionSettingsStoring = InMemoryConnectionSettingsStore()
  ) {
    self.session = session
    self.customPresetStore = customPresetStore
    self.connectionSettingsStore = connectionSettingsStore
    self.ruleStore = ruleStore
    let loadedConnectionSettings = connectionSettingsStore.load()
    self.connectionSettings = loadedConnectionSettings.settings
    self.connectionStoreError = loadedConnectionSettings.error
    if let error = loadedConnectionSettings.error {
      log("Connection settings error: \(error)")
    }
    self.hotkeyStore = hotkeyStore
    let loadedHotkeys = hotkeyStore.load()
    self.hotkeyConfiguration = loadedHotkeys.configuration
    self.hotkeyStoreError = loadedHotkeys.error
    if let error = loadedHotkeys.error {
      log("Hotkey configuration error: \(error)")
    }
    let hotkeyManager = HotkeyManager(registrar: hotkeyRegistrar, log: log)
    self.hotkeyManager = hotkeyManager
    self.widgetSnapshotStore = widgetSnapshotStore
    self.widgetReloader = widgetReloader
    self.automationReadyTimeout = automationReadyTimeout
    let ruleEngine = RuleEngine(
      clock: clock,
      microphoneClock: macAudioClock ?? BmapMacAudioClock(clock: clock),
      microphoneProvider: microphoneProvider,
      microphoneConfiguration: microphoneConfiguration,
      frontmostMonitor: frontmostAppMonitor,
      focusProvider: focusProvider,
      now: now
    )
    self.ruleEngine = ruleEngine
    self.urlOpener = urlOpener
    self.version = version
    self.about = about
    // Explicit test initializers default to a non-system stub so existing
    // AppModel tests never touch SMAppService or register a login item, and to
    // an in-memory custom preset store so tests never touch disk.
    self.launchAtLogin =
      launchAtLogin ?? LaunchAtLoginManager(service: NoopLaunchAtLoginService())
    self.panelPresenter = panelPresenter
    self.terminator = terminator
    self.logURL = log
    self.clock = clock
    self.batteryDebounce = batteryDebounce
    self.now = now
    self.smartEQ = SmartEQController(
      store: smartEQStore,
      clock: clock,
      debounce: smartEQDebounce,
      pollInterval: smartEQPollInterval,
      now: now
    )
    if let existingSnapshot = widgetSnapshotStore.load() {
      self.lastWidgetSnapshotContent = WidgetSnapshotContent(snapshot: existingSnapshot)
    } else {
      self.lastWidgetSnapshotContent = WidgetSnapshotContent(
        deviceName: nil, batteryPercent: nil, connected: false, mode: .unavailable)
    }
    // Explicit initializers also default to a no-op CoreAudio provider and a
    // zero-wait recovery window so tests never enumerate/change real macOS
    // audio outputs or leave background polling tasks running. Production
    // `AppModel()` injects `CoreAudioDeviceProvider` and the 8 s default.
    let macAudioMonitor = MacAudioMonitor(provider: macAudioProvider, now: now)
    self.macAudioMonitor = macAudioMonitor
    self.macAudioRecoveryController = MacAudioRecoveryController(
      monitor: macAudioMonitor,
      clock: macAudioClock ?? BmapMacAudioClock(clock: clock),
      configuration: macAudioConfiguration
    )
    let loadedPresets = customPresetStore.load()
    self.customEQPresets = loadedPresets.presets
    self.customPresetStoreError = loadedPresets.error
    if let error = loadedPresets.error {
      log(error)
    }
    let loadedRules = ruleStore.load()
    self.rules = loadedRules.rules
    self.ruleStoreError = loadedRules.error
    if let error = loadedRules.error {
      log(error)
    }
    smartEQ.attach(delegate: self)
    startMirroring()
    ruleEngine.delegate = self
    ruleEngine.onChange = { [weak self] statuses, activity in
      guard let self else { return }
      self.ruleStatuses = statuses
      self.ruleActivity = activity
      self.handleSmartEQRulesControlTransition()
    }
    ruleEngine.updateRules(rules)
    ruleEngine.start()
    syncRuleContext()
    hotkeyManager.onTrigger = { [weak self] action in
      Task { @MainActor [weak self] in
        await self?.handleHotkeyAction(action)
      }
    }
    hotkeyRegistrationStatuses = hotkeyManager.apply(hotkeyConfiguration).statuses
    if loadedConnectionSettings.settings.classicFallbackEnabled {
      Task { [session] in
        await session.setClassicFallbackEnabled(true)
      }
    }
  }

  /// Production model backed by `HeadphoneSession` + `BmapBLE` (primary) and
  /// optional `BmapRFCOMM` Classic fallback (QC-24). Creating the model does
  /// not create a `CBCentralManager` or touch IOBluetooth; both adapters are
  /// inert until an explicit connect attempt under the selection policy.
  /// Launch at Login only reads `SMAppService.mainApp.status` here; it never
  /// registers or prompts automatically.
  convenience init() {
    let connectionStore = FileConnectionSettingsStore.defaultStore()
    let loadedConnection = connectionStore.load()
    let session = HeadphoneSession(
      connectionFactory: BLEHeadphoneConnectionFactory(),
      classicConnectionFactory: RFCOMMHeadphoneConnectionFactory(),
      classicFallbackEnabled: loadedConnection.settings.classicFallbackEnabled
    )
    let launchAtLogin = LaunchAtLoginManager(service: SMAppServiceLaunchAtLoginService())
    self.init(
      session: LiveHeadphoneSession(session: session),
      launchAtLogin: launchAtLogin,
      customPresetStore: FileCustomEQPresetStore.defaultStore(),
      macAudioProvider: CoreAudioDeviceProvider(),
      macAudioConfiguration: MacAudioRecoveryConfiguration(),
      log: { message in
        QuietControlLog.url.notice("\(message, privacy: .public)")
      },
      ruleStore: FileRuleStore.defaultStore(),
      microphoneProvider: CoreAudioMicrophoneActivityProvider(),
      frontmostAppMonitor: NSWorkspaceFrontmostAppMonitor(),
      focusProvider: GatedFocusMonitor(),
      hotkeyStore: FileHotkeyConfigurationStore.defaultStore(),
      hotkeyRegistrar: CarbonHotkeyRegistrar(),
      widgetSnapshotStore: FileWidgetSnapshotStore.defaultStore(),
      widgetReloader: WidgetKitWidgetReloader(),
      automationReadyTimeout: .seconds(8),
      smartEQStore: FileSmartEQStore.defaultStore(),
      connectionSettingsStore: connectionStore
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
    audioSourceSwitchEventsTask = Task { [weak self] in
      for await event in session.audioSourceSwitchEvents {
        guard let self else { return }
        self.applyAudioSourceSwitchEvent(event)
      }
    }
    pairingEventsTask = Task { [weak self] in
      for await event in session.pairingEvents {
        guard let self else { return }
        self.applyPairingEvent(event)
      }
    }
  }

  private func apply(_ snapshot: SessionSnapshot) {
    let previousState = state
    state = snapshot.state
    deviceInfo = snapshot.deviceInfo
    capabilities = snapshot.capabilities
    lastError = snapshot.lastError
    lastFallbackFailure = snapshot.lastFallbackFailure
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
        || (eqProductID != nil && eqProductID != info.productID)
        || (audioSourcesProductID != nil && audioSourcesProductID != info.productID)
      knownProductID = info.productID
      if !sameReadyConnection || productChanged {
        lastReadyGeneration = snapshot.connectionGeneration
        cancelAudioSourceSwitchWork()
        audioSourceSwitchStatus = AudioSourceSwitchStatus(
          routingCapability: snapshot.audioSourceRoutingCapability
        )
        cancelPairingWork()
        cancelMacAudioRecoveryWork()
        if productChanged {
          battery = .empty
          self.batteryProductID = nil
          batteryUpdateSerial &+= 1
          chargingProductID = nil
          chargingUpdateSerial &+= 1
          listeningModeStatus = listeningModeStatus.cleared()
          modeProductID = nil
          modeUpdateSerial &+= 1
          immersiveAudioStatus = .empty
          immersiveProductID = nil
          immersiveUpdateSerial &+= 1
          immersiveEpoch &+= 1
          eqStatus = eqStatus.cleared()
          eqDraftValues.removeAll()
          eqProductID = nil
          eqUpdateSerial &+= 1
          eqEpoch &+= 1
          smartEQ.productDidChange()
          cancelAudioSourcesMetadataPass()
          audioSourcesStatus = .empty
          audioSourcesProductID = nil
          audioSourcesUpdateSerial &+= 1
          audioSourcesEpoch &+= 1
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
        if !eqStatus.isEmpty {
          eqStatus = eqStatus.markedStale(failure: .notReady)
        }
        eqUpdateSerial &+= 1
        eqEpoch &+= 1
        cancelAudioSourcesMetadataPass()
        if !audioSourcesStatus.isEmpty {
          audioSourcesStatus = audioSourcesStatus.markedStale(failure: .notReady)
        }
        audioSourcesProductID = info.productID
        audioSourcesUpdateSerial &+= 1
        audioSourcesEpoch &+= 1
        cancelDebouncedPanelRefresh()
        let expectedGeneration = snapshot.connectionGeneration
        let expectedProductID = info.productID
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshBattery()
          guard !self.isQuitting, case .ready(let afterBattery) = self.state,
            afterBattery.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshCharging()
        }
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshMode()
        }
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshEQ()
        }
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          await self.refreshAudioSources()
        }
        Task { [weak self] in
          guard let self, !self.isQuitting, case .ready(let current) = self.state,
            current.productID == expectedProductID,
            self.currentConnectionGeneration == expectedGeneration
          else { return }
          self.smartEQ.sessionDidBecomeReady(generation: expectedGeneration)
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
        audioSourceSwitchStatus = audioSourceSwitchStatus.updatingRoutingCapability(
          snapshot.audioSourceRoutingCapability)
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
      // Never present a previous connection's cable state as fresh after a
      // disconnect/reconnect; the charging read re-runs on the next ready link.
      if battery.charging != .unknown {
        battery = battery.withCharging(.unknown)
      }
      chargingUpdateSerial &+= 1
      if listeningModeStatus.isStale == false || !listeningModeStatus.isEmpty {
        listeningModeStatus = listeningModeStatus.markedStale(failure: .notReady)
      }
      if immersiveAudioStatus.isStale == false || !immersiveAudioStatus.isEmpty {
        immersiveAudioStatus = immersiveAudioStatus.markedStale(failure: .notReady)
        immersiveUpdateSerial &+= 1
        immersiveEpoch &+= 1
      }
      if eqStatus.isStale == false || !eqStatus.isEmpty {
        eqStatus = eqStatus.markedStale(failure: .notReady)
        eqDraftValues.removeAll()
        eqUpdateSerial &+= 1
        eqEpoch &+= 1
      }
      cancelAudioSourcesMetadataPass()
      if audioSourcesStatus.isStale == false || !audioSourcesStatus.isEmpty {
        audioSourcesStatus = audioSourcesStatus.markedStale(failure: .notReady)
        audioSourcesUpdateSerial &+= 1
        audioSourcesEpoch &+= 1
      }
      cancelAudioSourceSwitchWork()
      audioSourceSwitchStatus = AudioSourceSwitchStatus(routingCapability: .unknown)
      cancelPairingWork()
      cancelMacAudioRecoveryWork()
      smartEQ.sessionDidLoseReady()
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
    pairingStatus = resolvedPairingStatus(from: snapshot)
    syncRuleContext()
    publishWidgetSnapshot()
    hasMirroredInitialSnapshot = true
  }

  /// Resolves the pairing status to mirror from a session snapshot. Never
  /// leaves a pairing/starting/canceling stage active while the session is not
  /// ready, and synthesizes a conservative profile-based status when a test
  /// double / legacy snapshot does not carry a matching pairing generation.
  private func resolvedPairingStatus(from snapshot: SessionSnapshot) -> PairingStatus {
    let candidate = snapshot.pairingStatus
    if case .ready = snapshot.state {
      if candidate.connectionGeneration == snapshot.connectionGeneration {
        return candidate
      }
      let supported = snapshot.capabilities?.pairingSupported ?? false
      return PairingStatus(
        stage: supported ? .idle : .unsupported,
        confirmedPhase: nil,
        lastUpdated: now(),
        lastConfirmedAt: nil,
        pairingStartedAt: nil,
        failure: nil,
        failedOperation: nil,
        connectionGeneration: snapshot.connectionGeneration,
        capability: supported ? .supported : .unsupported
      )
    }
    if candidate.stage.isActive || candidate.stage == .pairing {
      return PairingStatus(
        stage: .failed(.disconnected),
        confirmedPhase: nil,
        lastUpdated: now(),
        lastConfirmedAt: nil,
        pairingStartedAt: nil,
        failure: .disconnected,
        failedOperation: nil,
        connectionGeneration: candidate.connectionGeneration,
        capability: candidate.capability
      )
    }
    if candidate.stage.isFailed || candidate.stage == .unsupported {
      return candidate
    }
    if pairingStatus.stage.isActive || pairingStatus.confirmedPhase == .pairing {
      return PairingStatus(
        stage: .failed(.disconnected),
        confirmedPhase: nil,
        lastUpdated: now(),
        lastConfirmedAt: nil,
        pairingStartedAt: nil,
        failure: .disconnected,
        failedOperation: nil,
        connectionGeneration: pairingStatus.connectionGeneration,
        capability: pairingStatus.capability
      )
    }
    return candidate
  }

  private func applyBatteryPush(_ push: BatteryPush) {
    guard !isQuitting, case .ready(let info) = state,
      push.connectionGeneration == currentConnectionGeneration
    else { return }
    if let batteryProductID, batteryProductID != info.productID {
      battery = .empty
      self.batteryProductID = nil
      chargingProductID = nil
      chargingUpdateSerial &+= 1
    }
    applyFreshBattery(records: push.records)
    // Refresh the `2.5` cable state after a battery push (coalesced, read-only).
    Task { [weak self] in
      guard let self, !self.isQuitting else { return }
      await self.refreshCharging()
    }
  }

  private func applyFreshBattery(records: [BatteryRecord]) {
    battery = BatteryStatus(
      records: records,
      lastUpdated: now(),
      isStale: false,
      failure: nil,
      charging: battery.charging
    )
    if case .ready(let info) = state {
      batteryProductID = info.productID
    }
    batteryUpdateSerial &+= 1
    publishWidgetSnapshot()
  }

  private func applyChargingResult(_ result: ChargingReadResult, productID: UInt16) {
    battery = battery.withCharging(result.charging)
    chargingProductID = productID
    chargingUpdateSerial &+= 1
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
        publishWidgetSnapshot()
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
    publishWidgetSnapshot()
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
    publishWidgetSnapshot()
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
  func setImmersive(_ target: ImmersiveSpatialTarget, recordManualOverride: Bool = true) async {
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

    if recordManualOverride {
      ruleEngine.handleManualOverride(.immersive)
    }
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

  // MARK: Manual 3-band EQ state machine (QC-15)

  /// Reads a fresh `1.7` EQ profile through the session. Coalesces overlapping
  /// calls to one in-flight read plus at most one follow-up and skips while a
  /// write is applying. Only fresh current-generation results matching the
  /// product ID/serial are applied; unsupported (error 4/5) becomes a typed
  /// unavailable state with no writes, and other failures keep the last
  /// confirmed profile marked stale.
  func refreshEQ() async {
    guard !isQuitting, case .ready = state else { return }
    guard !eqStatus.isApplying, activeEQOperationToken == nil else { return }
    if eqRefreshInFlight {
      eqRefreshQueued = true
      return
    }

    eqRefreshInFlight = true
    isRefreshingEQ = true
    defer {
      eqRefreshInFlight = false
      isRefreshingEQ = false
      syncRuleContext()
    }

    while true {
      eqRefreshQueued = false
      guard !isQuitting, case .ready(let info) = state,
        !eqStatus.isApplying, activeEQOperationToken == nil
      else { break }
      let expectedGeneration = currentConnectionGeneration
      let startSerial = eqUpdateSerial
      do {
        let result = try await session.readEQ()
        guard !isQuitting, case .ready(let current) = state,
          current.productID == info.productID,
          currentConnectionGeneration == expectedGeneration,
          result.connectionGeneration == expectedGeneration,
          eqUpdateSerial == startSerial,
          !eqStatus.isApplying,
          activeEQOperationToken == nil
        else {
          if eqRefreshQueued { continue }
          break
        }
        if let eqProductID, eqProductID != current.productID {
          eqStatus = .empty
          self.eqProductID = nil
        }
        eqStatus = EQStatus(
          profile: result.profile,
          lastUpdated: now(),
          isStale: false,
          isUnsupported: false,
          failure: nil,
          pendingTargets: [:],
          pendingOperation: nil,
          isApplying: false,
          setFailure: nil
        )
        eqDraftValues.removeAll()
        eqProductID = current.productID
        eqUpdateSerial &+= 1
      } catch {
        guard !isQuitting, case .ready(let current) = state,
          current.productID == info.productID,
          currentConnectionGeneration == expectedGeneration,
          !eqStatus.isApplying,
          activeEQOperationToken == nil
        else {
          if eqRefreshQueued { continue }
          break
        }
        let failure = EQFailure.map(error)
        if eqUpdateSerial == startSerial {
          if failure.isUnsupported {
            eqStatus = .unsupported()
            eqProductID = current.productID
          } else {
            eqStatus = eqStatus.markedStale(failure: failure)
          }
          eqDraftValues.removeAll()
          eqUpdateSerial &+= 1
        }
      }
      if !eqRefreshQueued { break }
    }
  }

  // MARK: Audio Sources read model (QC-16)

  /// Refreshes the read-only Audio Sources fast pass (`4.4` + `5.1` + cached
  /// `4.9`) then starts the sequential metadata pass (`4.5` per remembered
  /// host). A new refresh supersedes/cancels any metadata pass still running;
  /// stale generation/product/epoch results are discarded. No writes are
  /// issued and real names/addresses are never logged.
  func refreshAudioSources() async {
    guard !isQuitting, case .ready = state else { return }
    if audioSourcesRefreshInFlight {
      audioSourcesRefreshQueued = true
      return
    }

    audioSourcesRefreshInFlight = true
    isRefreshingAudioSources = true
    defer {
      audioSourcesRefreshInFlight = false
      isRefreshingAudioSources = false
    }

    while true {
      audioSourcesRefreshQueued = false
      guard !isQuitting, case .ready(let info) = state else { break }
      let expectedGeneration = currentConnectionGeneration
      let expectedProductID = info.productID
      let startSerial = audioSourcesUpdateSerial

      // Supersede any prior metadata pass before starting a fresh fast pass.
      cancelAudioSourcesMetadataPass()
      audioSourcesEpoch &+= 1
      let epoch = audioSourcesEpoch

      do {
        let result = try await session.readAudioSourcesFast()
        guard !isQuitting, case .ready(let current) = state,
          current.productID == expectedProductID,
          currentConnectionGeneration == expectedGeneration,
          result.connectionGeneration == expectedGeneration,
          audioSourcesUpdateSerial == startSerial,
          audioSourcesEpoch == epoch
        else {
          if audioSourcesRefreshQueued { continue }
          break
        }
        if let audioSourcesProductID, audioSourcesProductID != current.productID {
          cancelAudioSourcesMetadataPass()
          audioSourcesStatus = .empty
          self.audioSourcesProductID = nil
        }
        audioSourcesStatus = AudioSourcesStatus(
          snapshot: result.snapshot,
          lastUpdated: now(),
          isStale: false,
          failure: nil,
          metadataPassInProgress: !result.snapshot.remembered.isEmpty
        )
        audioSourcesProductID = current.productID
        audioSourcesUpdateSerial &+= 1
        let localAddressChanged = cacheMacAudioLocalAddress(from: result.snapshot)
        startAudioSourcesMetadataPass(
          addresses: result.snapshot.remembered.map(\.address),
          generation: expectedGeneration,
          productID: current.productID,
          epoch: epoch
        )
        if localAddressChanged, panelOpen {
          await refreshMacAudio()
        }
      } catch {
        guard !isQuitting, case .ready(let current) = state,
          current.productID == expectedProductID,
          currentConnectionGeneration == expectedGeneration,
          audioSourcesEpoch == epoch,
          audioSourcesUpdateSerial == startSerial
        else {
          if audioSourcesRefreshQueued { continue }
          break
        }
        let failure = AudioSourcesFailure.map(error)
        if failure == .cancelled {
          if audioSourcesRefreshQueued { continue }
          break
        }
        if failure.isUnsupported {
          audioSourcesStatus = AudioSourcesStatus(
            snapshot: nil,
            lastUpdated: nil,
            isStale: false,
            failure: .unsupported,
            metadataPassInProgress: false
          )
        } else {
          audioSourcesStatus = audioSourcesStatus.markedStale(failure: failure)
        }
        audioSourcesProductID = current.productID
        audioSourcesUpdateSerial &+= 1
      }
      if !audioSourcesRefreshQueued { break }
    }
  }

  private func cancelAudioSourcesMetadataPass() {
    audioSourcesMetadataTask?.cancel()
    audioSourcesMetadataTask = nil
    audioSourcesEpoch &+= 1
    if audioSourcesStatus.metadataPassInProgress {
      audioSourcesStatus = audioSourcesStatus.withMetadataPassInProgress(false)
    }
  }

  private func startAudioSourcesMetadataPass(
    addresses: [DeviceAddress],
    generation: UInt64,
    productID: UInt16,
    epoch: UInt64
  ) {
    audioSourcesMetadataTask?.cancel()
    audioSourcesMetadataTask = nil
    guard !addresses.isEmpty else {
      if audioSourcesEpoch == epoch {
        audioSourcesStatus = audioSourcesStatus.withMetadataPassInProgress(false)
      }
      return
    }
    audioSourcesStatus = audioSourcesStatus.withMetadataPassInProgress(true)
    audioSourcesMetadataTask = Task { [weak self] in
      guard let self else { return }
      for address in addresses {
        if Task.isCancelled { return }
        guard self.isAudioSourcesCurrent(generation: generation, productID: productID, epoch: epoch)
        else { return }
        do {
          let result = try await self.session.readHostMetadata(address: address)
          if Task.isCancelled { return }
          guard self.isAudioSourcesCurrent(
            generation: generation, productID: productID, epoch: epoch),
            result.connectionGeneration == generation
          else { return }
          self.applyHostMetadataResult(result, epoch: epoch)
        } catch {
          if Task.isCancelled { return }
          let failure = AudioSourcesFailure.map(error)
          if failure == .cancelled { return }
          guard self.isAudioSourcesCurrent(
            generation: generation, productID: productID, epoch: epoch)
          else { return }
          self.applyHostMetadataFailure(address: address, failure: failure, epoch: epoch)
        }
      }
      if self.isAudioSourcesCurrent(generation: generation, productID: productID, epoch: epoch) {
        self.audioSourcesStatus = self.audioSourcesStatus.withMetadataPassInProgress(false)
        self.audioSourcesMetadataTask = nil
      }
    }
  }

  private func isAudioSourcesCurrent(
    generation: UInt64,
    productID: UInt16,
    epoch: UInt64
  ) -> Bool {
    guard !isQuitting, case .ready(let current) = state,
      current.productID == productID,
      currentConnectionGeneration == generation,
      audioSourcesEpoch == epoch,
      !audioSourcesStatus.isStale
    else { return false }
    return true
  }

  private func applyHostMetadataResult(_ result: HostMetadataReadResult, epoch: UInt64) {
    guard audioSourcesEpoch == epoch, let snapshot = audioSourcesStatus.snapshot else { return }
    let updated = snapshot.updatingHostMetadata(address: result.address, info: result.info)
    audioSourcesStatus = audioSourcesStatus.withSnapshot(updated)
  }

  private func applyHostMetadataFailure(
    address: DeviceAddress,
    failure: AudioSourcesFailure,
    epoch: UInt64
  ) {
    guard audioSourcesEpoch == epoch, let snapshot = audioSourcesStatus.snapshot else { return }
    let updated = snapshot.markingHostMetadataFailed(address: address, failure: failure)
    audioSourcesStatus = audioSourcesStatus.withSnapshot(updated)
  }

  // MARK: Audio Sources switching (QC-17)

  /// Applies progress events from the session's switch event stream. Terminal
  /// events are handled by the awaited session call so prompts/success/errors
  /// are processed exactly once with generation/product guards.
  private func applyAudioSourceSwitchEvent(_ event: AudioSourceSwitchEvent) {
    guard !isQuitting, case .ready = state,
      event.connectionGeneration == currentConnectionGeneration,
      audioSourceSwitchStatus.isSwitching,
      audioSourceSwitchStatus.pendingTarget == event.target
    else { return }
    guard case .progress(let progress) = event.kind else { return }
    let current = audioSourceSwitchStatus
    audioSourceSwitchStatus = AudioSourceSwitchStatus(
      pendingTarget: current.pendingTarget,
      progress: progress,
      isSwitching: true,
      prompt: nil,
      failure: nil,
      notice: nil,
      routingCapability: current.routingCapability
    )
  }

  /// Switches playback/connection to a remembered host. The snapshot is never
  /// optimistically updated: active state changes only after the session
  /// confirms `5.1`, then a read-only reconciliation pass refreshes the rows.
  func switchAudioSource(to address: DeviceAddress) async {
    await performAudioSourceSwitch(target: address, consent: nil)
  }

  private func performAudioSourceSwitch(
    target: DeviceAddress,
    consent: AudioSourceSwitchConsent?
  ) async {
    guard !isQuitting, case .ready(let info) = state else { return }
    guard audioSourceSwitchToken == nil, !audioSourceSwitchStatus.isSwitching else { return }
    let token = UUID()
    audioSourceSwitchToken = token
    let generation = currentConnectionGeneration
    let productID = info.productID
    let knownSnapshot = audioSourcesStatus.snapshot
    let capability = audioSourceSwitchStatus.routingCapability
    audioSourceSwitchStatus = AudioSourceSwitchStatus(
      pendingTarget: target,
      progress: .preparing,
      isSwitching: true,
      prompt: nil,
      failure: nil,
      notice: nil,
      routingCapability: capability
    )
    let session = self.session
    let task = Task { [weak self] in
      do {
        let result = try await session.switchAudioSource(
          to: target, consent: consent, knownSnapshot: knownSnapshot)
        guard let self else { return }
        await self.handleAudioSourceSwitchResult(
          result,
          target: target,
          token: token,
          generation: generation,
          productID: productID
        )
      } catch {
        guard let self else { return }
        await self.handleAudioSourceSwitchFailure(
          error,
          target: target,
          token: token,
          generation: generation,
          productID: productID
        )
      }
    }
    audioSourceSwitchTask = task
    await task.value
  }

  private func handleAudioSourceSwitchResult(
    _ result: AudioSourceSwitchResult,
    target: DeviceAddress,
    token: UUID,
    generation: UInt64,
    productID: UInt16
  ) async {
    defer { finishAudioSourceSwitchOperation(token: token) }
    guard token == audioSourceSwitchToken else { return }
    guard !isQuitting, case .ready(let current) = state,
      current.productID == productID,
      currentConnectionGeneration == generation
    else { return }

    switch result {
    case .completed(let completion):
      guard completion.connectionGeneration == generation, completion.target == target else {
        return
      }
      // Truthful active highlight: completion already required 5.1/4.5
      // confirmation from the session; apply that reconciled snapshot and then
      // run a fresh read-only reconciliation pass.
      audioSourcesStatus = AudioSourcesStatus(
        snapshot: completion.snapshot,
        lastUpdated: now(),
        isStale: false,
        failure: nil,
        metadataPassInProgress: completion.snapshot.remembered.contains(where: \.isMetadataLoading)
      )
      audioSourceSwitchStatus = AudioSourceSwitchStatus(
        routingCapability: completion.routingCapability)
      _ = cacheMacAudioLocalAddress(from: completion.snapshot)
      await refreshAudioSources()
      let localAddress = completion.snapshot.thisMacAddress ?? macAudioLocalAddress
      if localAddress == target {
        // Only an explicit successful switch whose target is This Mac
        // (matched by 4.9 thisMacAddress, cached for this launch) triggers the
        // bounded automatic recovery check. Never on launch/connect/other-host
        // switches; it runs in the background so switch completion is not
        // held up by the macOS device polling window.
        _ = startMacAudioRecovery(trigger: .automaticSourceSwitch)
      } else {
        await refreshMacAudio()
      }
    case .requiresConsent(let prompt, let capability, let resultGeneration):
      guard resultGeneration == generation else { return }
      audioSourceSwitchStatus = AudioSourceSwitchStatus(
        prompt: prompt,
        routingCapability: capability
      )
    case .unsupported(_, let unsupportedTarget, let capability, let resultGeneration):
      guard resultGeneration == generation else { return }
      audioSourceSwitchStatus = AudioSourceSwitchStatus(
        failure: AudioSourceSwitchFailureInfo(
          target: unsupportedTarget, failure: .routingUnsupported),
        routingCapability: capability
      )
      await refreshAudioSources()
    }
  }

  private func handleAudioSourceSwitchFailure(
    _ error: Error,
    target: DeviceAddress,
    token: UUID,
    generation: UInt64,
    productID: UInt16
  ) async {
    defer { finishAudioSourceSwitchOperation(token: token) }
    guard token == audioSourceSwitchToken else { return }
    guard !isQuitting, case .ready(let current) = state,
      current.productID == productID,
      currentConnectionGeneration == generation
    else { return }
    let failure = AudioSourceSwitchFailure.map(error)
    let snapshot = await session.snapshot()
    guard token == audioSourceSwitchToken, !isQuitting, case .ready(let latest) = state,
      latest.productID == productID,
      currentConnectionGeneration == generation
    else { return }
    let capability = snapshot.audioSourceRoutingCapability
    if failure == .cancelled {
      audioSourceSwitchStatus = AudioSourceSwitchStatus(
        notice: .stoppedWaiting(target: target),
        routingCapability: capability
      )
    } else {
      audioSourceSwitchStatus = AudioSourceSwitchStatus(
        failure: AudioSourceSwitchFailureInfo(target: target, failure: failure),
        routingCapability: capability
      )
    }
    await refreshAudioSources()
  }

  private func finishAudioSourceSwitchOperation(token: UUID) {
    guard audioSourceSwitchToken == token else { return }
    audioSourceSwitchToken = nil
    audioSourceSwitchTask = nil
  }

  /// Confirms the currently shown explicit consent prompt (two-host warning or
  /// disconnect fallback). Only this action sends the matching consent to the
  /// session; cancelling the prompt sends no traffic.
  func confirmAudioSourceSwitchPrompt() async {
    guard !isQuitting, case .ready = state, audioSourceSwitchToken == nil,
      !audioSourceSwitchStatus.isSwitching,
      let prompt = audioSourceSwitchStatus.prompt
    else { return }
    let target: DeviceAddress
    let consent: AudioSourceSwitchConsent
    switch prompt {
    case .twoHostsWarning(let promptTarget, _):
      target = promptTarget
      consent = .connectWithTwoHosts
    case .disconnectFallback(let host, let promptTarget):
      target = promptTarget
      consent = .disconnectHost(host)
    }
    await performAudioSourceSwitch(target: target, consent: consent)
  }

  /// Declines/cancels a consent prompt without sending any `4.1`/`4.2`/`4.12`.
  func cancelAudioSourceSwitchPrompt() {
    guard !audioSourceSwitchStatus.isSwitching,
      audioSourceSwitchStatus.prompt != nil
    else { return }
    let capability = audioSourceSwitchStatus.routingCapability
    audioSourceSwitchStatus = AudioSourceSwitchStatus(routingCapability: capability)
  }

  /// Cancels the in-flight switch operation and stops polling. An already-sent
  /// command cannot be undone and may still complete on the headphones; the
  /// snapshot is reconciled from a read-only pass afterwards.
  func stopWaitingForAudioSourceSwitch() async {
    guard audioSourceSwitchStatus.isSwitching, let task = audioSourceSwitchTask else {
      return
    }
    _ = await session.cancelAudioSourceSwitch()
    task.cancel()
    await task.value
  }

  /// Retries the last failed switch target (fresh consent if fallback/two-host
  /// warning is still required). Only retryable failures while ready.
  func retryAudioSourceSwitch() async {
    guard !isQuitting, case .ready = state, audioSourceSwitchToken == nil,
      !audioSourceSwitchStatus.isSwitching,
      let failure = audioSourceSwitchStatus.failure,
      failure.isRetryable
    else { return }
    await performAudioSourceSwitch(target: failure.target, consent: nil)
  }

  func dismissAudioSourceSwitchError() {
    guard !audioSourceSwitchStatus.isSwitching,
      audioSourceSwitchStatus.failure != nil
    else { return }
    let capability = audioSourceSwitchStatus.routingCapability
    audioSourceSwitchStatus = AudioSourceSwitchStatus(routingCapability: capability)
  }

  func cancelAudioSourceSwitchError() {
    dismissAudioSourceSwitchError()
  }

  /// Cancels any in-flight switch task/token when the connection, generation,
  /// product, or app lifecycle changes. Callers reset `audioSourceSwitchStatus`
  /// to the new connection's state.
  private func cancelAudioSourceSwitchWork() {
    guard audioSourceSwitchToken != nil || audioSourceSwitchTask != nil else { return }
    audioSourceSwitchTask?.cancel()
    audioSourceSwitchTask = nil
    audioSourceSwitchToken = nil
    let session = self.session
    Task {
      _ = await session.cancelAudioSourceSwitch()
    }
  }

  // MARK: Pairing (QC-18)

  /// Applies live pairing events from the session. Terminal results are also
  /// applied by the awaited operation so results/stages stay generation-safe.
  private func applyPairingEvent(_ event: PairingEvent) {
    guard !isQuitting, case .ready = state,
      event.connectionGeneration == currentConnectionGeneration
    else { return }
    switch event.kind {
    case .statusChanged(let status):
      guard status.connectionGeneration == currentConnectionGeneration else { return }
      pairingStatus = status
    case .phaseChanged:
      break
    case .confirmed, .failed, .cancelled:
      break
    case .sourcesMayHaveChanged:
      if pairingOperationToken != nil {
        pairingSourceRefreshPending = true
      } else {
        schedulePairingSourceRefresh()
      }
    }
  }

  private func schedulePairingSourceRefresh() {
    guard !isQuitting, case .ready = state else { return }
    Task { [weak self] in
      guard let self, !self.isQuitting, case .ready = self.state else { return }
      await self.refreshAudioSources()
      guard !self.isQuitting else { return }
      await self.refreshMacAudio()
    }
  }

  /// Refreshes the read-only Audio Sources snapshot after a confirmed pairing
  /// transition / new-source hook without touching any in-flight switch state.
  private func triggerPairingSourceRefresh(force: Bool) async {
    let pending = pairingSourceRefreshPending
    pairingSourceRefreshPending = false
    guard force || pending else { return }
    guard !isQuitting, case .ready = state else { return }
    await refreshAudioSources()
    guard !isQuitting else { return }
    await refreshMacAudio()
  }

  /// Starts pairing mode (`4.8` START `[0x01]`). Double starts while an
  /// operation is in flight or pairing is already active are ignored without
  /// sending another command.
  func startPairing() async {
    await performPairingStart(allowFromFailure: false)
  }

  private func performPairingStart(allowFromFailure: Bool) async {
    guard !isQuitting, case .ready(let info) = state else { return }
    guard pairingOperationToken == nil else { return }
    if allowFromFailure {
      guard case .failed = pairingStatus.stage else { return }
    } else {
      guard pairingStatus.stage == .idle else { return }
    }
    guard !pairingStatus.isUnsupported else { return }
    let token = UUID()
    pairingOperationToken = token
    let generation = currentConnectionGeneration
    let productID = info.productID
    let timestamp = now()
    pairingStatus = PairingStatus(
      stage: .starting,
      confirmedPhase: pairingStatus.confirmedPhase,
      lastUpdated: timestamp,
      lastConfirmedAt: pairingStatus.lastConfirmedAt,
      pairingStartedAt: pairingStatus.pairingStartedAt,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: pairingStatus.capability == .unknown ? .supported : pairingStatus.capability
    )
    let session = self.session
    let task = Task { try await session.startPairing() }
    pairingOperationTask = task
    do {
      let result = try await task.value
      guard token == pairingOperationToken else { return }
      finishPairingOperation(token: token)
      guard !isQuitting, case .ready(let current) = state,
        current.productID == productID,
        currentConnectionGeneration == generation,
        result.connectionGeneration == generation
      else { return }
      pairingStatus = result.status
      await triggerPairingSourceRefresh(force: result.outcome == .pairingStarted)
    } catch {
      await handlePairingFailure(
        error, operation: .start, token: token, generation: generation, productID: productID)
    }
  }

  /// Cancels pairing mode (`4.8` START `[0x00]`). Only enabled for a confirmed
  /// active pairing stage; cancel while idle/unsupported is ignored (and the
  /// session also treats it as a zero-write no-op).
  func cancelPairing() async {
    await performPairingCancel(allowFromFailure: false)
  }

  private func performPairingCancel(allowFromFailure: Bool) async {
    guard !isQuitting, case .ready(let info) = state else { return }
    guard pairingOperationToken == nil else { return }
    if allowFromFailure {
      guard case .failed = pairingStatus.stage else { return }
    } else {
      guard pairingStatus.stage == .pairing else { return }
    }
    guard !pairingStatus.isUnsupported else { return }
    let token = UUID()
    pairingOperationToken = token
    let generation = currentConnectionGeneration
    let productID = info.productID
    let timestamp = now()
    pairingStatus = PairingStatus(
      stage: .canceling,
      confirmedPhase: pairingStatus.confirmedPhase,
      lastUpdated: timestamp,
      lastConfirmedAt: pairingStatus.lastConfirmedAt,
      pairingStartedAt: pairingStatus.pairingStartedAt,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: pairingStatus.capability
    )
    let session = self.session
    let task = Task { try await session.cancelPairing() }
    pairingOperationTask = task
    do {
      let result = try await task.value
      guard token == pairingOperationToken else { return }
      finishPairingOperation(token: token)
      guard !isQuitting, case .ready(let current) = state,
        current.productID == productID,
        currentConnectionGeneration == generation,
        result.connectionGeneration == generation
      else { return }
      pairingStatus = result.status
      await triggerPairingSourceRefresh(force: result.outcome == .pairingStopped)
    } catch {
      await handlePairingFailure(
        error, operation: .cancel, token: token, generation: generation, productID: productID)
    }
  }

  /// Read-only `4.8` GET pairing state refresh. Uses the session's generation
  /// guards and triggers a source snapshot refresh only when the confirmed
  /// pairing phase actually changes.
  func refreshPairingState() async {
    guard !isQuitting, case .ready(let info) = state else { return }
    guard pairingOperationToken == nil, !pairingStatus.isBusy else { return }
    guard !pairingStatus.isUnsupported else { return }
    let token = UUID()
    pairingOperationToken = token
    let generation = currentConnectionGeneration
    let productID = info.productID
    let previousPhase = pairingStatus.confirmedPhase
    let session = self.session
    let task = Task { try await session.refreshPairingState() }
    pairingRefreshTask = task
    do {
      let result = try await task.value
      guard token == pairingOperationToken else { return }
      finishPairingOperation(token: token)
      guard !isQuitting, case .ready(let current) = state,
        current.productID == productID,
        currentConnectionGeneration == generation,
        result.connectionGeneration == generation
      else { return }
      pairingStatus = result.status
      await triggerPairingSourceRefresh(force: previousPhase != result.phase)
    } catch {
      await handlePairingFailure(
        error, operation: .refresh, token: token, generation: generation, productID: productID)
    }
  }

  /// Retries the failed pairing operation (start, cancel, or refresh) only for
  /// retryable failures while ready.
  func retryPairing() async {
    guard !isQuitting, case .ready = state, pairingOperationToken == nil else { return }
    guard case .failed(let failure) = pairingStatus.stage, failure.isRetryable else { return }
    switch pairingStatus.failedOperation ?? .start {
    case .start:
      await performPairingStart(allowFromFailure: true)
    case .cancel:
      await performPairingCancel(allowFromFailure: true)
    case .refresh:
      await refreshPairingState()
    }
  }

  /// Dismisses the inline pairing error/notice without sending any traffic.
  /// Confirmed pairing truth is preserved: if the headphones still reported
  /// pairing, the active waiting card returns; otherwise the section returns to
  /// idle with Pair New Device available.
  func dismissPairingError() {
    guard pairingOperationToken == nil, pairingStatus.stage.isFailed else { return }
    let current = pairingStatus
    let restoredStage: PairingStage = current.confirmedPhase == .pairing ? .pairing : .idle
    pairingStatus = PairingStatus(
      stage: restoredStage,
      confirmedPhase: current.confirmedPhase,
      lastUpdated: now(),
      lastConfirmedAt: current.lastConfirmedAt,
      pairingStartedAt: restoredStage == .pairing ? current.pairingStartedAt : nil,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: current.connectionGeneration,
      capability: current.capability
    )
    let session = self.session
    Task { [weak self] in
      let sessionStatus = await session.dismissPairingFailure()
      guard let self, !self.isQuitting, self.pairingOperationToken == nil else { return }
      if case .ready = self.state,
        sessionStatus.connectionGeneration == self.currentConnectionGeneration
      {
        self.pairingStatus = sessionStatus
      }
    }
  }

  private func handlePairingFailure(
    _ error: Error,
    operation: PairingOperation,
    token: UUID,
    generation: UInt64,
    productID: UInt16
  ) async {
    let failure = PairingFailure.map(error, operation: operation)
    let snapshot = await session.snapshot()
    guard token == pairingOperationToken else { return }
    finishPairingOperation(token: token)
    guard !isQuitting, case .ready(let current) = state,
      current.productID == productID,
      currentConnectionGeneration == generation
    else { return }
    let candidate = snapshot.pairingStatus
    if candidate.connectionGeneration == generation
      || candidate.stage.isFailed || candidate.stage == .unsupported
    {
      pairingStatus = resolvedPairingStatus(from: snapshot)
      return
    }
    if failure == .cancelled {
      let confirmed = pairingStatus.confirmedPhase
      let restoredStage: PairingStage = confirmed == .pairing ? .pairing : .idle
      pairingStatus = PairingStatus(
        stage: restoredStage,
        confirmedPhase: confirmed,
        lastUpdated: now(),
        lastConfirmedAt: pairingStatus.lastConfirmedAt,
        pairingStartedAt: restoredStage == .pairing ? pairingStatus.pairingStartedAt : nil,
        failure: nil,
        failedOperation: nil,
        connectionGeneration: generation,
        capability: pairingStatus.capability
      )
      return
    }
    let unsupported = failure.isUnsupported
    let confirmed = failure == .disconnected ? nil : pairingStatus.confirmedPhase
    pairingStatus = PairingStatus(
      stage: unsupported ? .unsupported : .failed(failure),
      confirmedPhase: confirmed,
      lastUpdated: now(),
      lastConfirmedAt: failure == .disconnected ? nil : pairingStatus.lastConfirmedAt,
      pairingStartedAt: confirmed == .pairing ? pairingStatus.pairingStartedAt : nil,
      failure: unsupported ? nil : failure,
      failedOperation: unsupported || failure == .disconnected ? nil : operation,
      connectionGeneration: generation,
      capability: unsupported ? .unsupported : pairingStatus.capability
    )
  }

  private func finishPairingOperation(token: UUID) {
    guard pairingOperationToken == token else { return }
    pairingOperationToken = nil
    pairingOperationTask = nil
    pairingRefreshTask = nil
  }

  /// Cancels any in-flight pairing task/token on disconnect/product
  /// change/shutdown/quit. An already-sent `4.8` START is not undone by a
  /// cancel command here; the session marks pairing unavailable on teardown
  /// and reconnect resets the state machine truthfully.
  private func cancelPairingWork() {
    pairingOperationTask?.cancel()
    pairingOperationTask = nil
    pairingRefreshTask?.cancel()
    pairingRefreshTask = nil
    pairingOperationToken = nil
    pairingSourceRefreshPending = false
  }

  /// Sets one band through the verified session path. Out-of-range/invalid
  /// inputs, unavailable/stale/unconfirmed state, and overlapping taps are
  /// rejected before any session write. While pending, the confirmed profile
  /// stays unchanged and the intended value is shown only as pending intent.
  func setEQBand(_ band: EQBand, value: Int) async {
    guard !isQuitting, case .ready = state else {
      eqDraftValues[band] = nil
      return
    }
    guard !isRefreshingEQ, !eqRefreshInFlight, !eqStatus.isApplying,
      activeEQOperationToken == nil
    else {
      eqDraftValues[band] = nil
      return
    }
    guard !eqStatus.isUnsupported, !eqStatus.isStale, eqStatus.failure == nil,
      let profile = eqStatus.profile, let level = profile[band]
    else {
      eqDraftValues[band] = nil
      return
    }
    guard BmapValidation.validEQRange.contains(value) else {
      eqDraftValues[band] = nil
      return
    }
    guard value >= Int(level.min), value <= Int(level.max) else {
      eqDraftValues[band] = nil
      return
    }
    if Int(level.current) == value {
      eqDraftValues[band] = nil
      return
    }
    await performEQOperation(.band(band, value), targets: [band: value])
  }

  /// Applies a built-in or custom preset through the verified multi-band
  /// session path. Preset values are clamped to the fresh device-reported
  /// min/max (and protocol −10…+10) before diffing/applying. The active preset
  /// highlight changes only after the confirmed profile matches.
  func setEQPreset(_ preset: EQPreset) async {
    guard !isQuitting, case .ready = state else { return }
    guard !isRefreshingEQ, !eqRefreshInFlight, !eqStatus.isApplying,
      activeEQOperationToken == nil
    else { return }
    guard !eqStatus.isUnsupported, !eqStatus.isStale, eqStatus.failure == nil,
      let profile = eqStatus.profile
    else { return }
    let targets = EQPresetLogic.clampedTargets(values: preset.values, profile: profile)
    await performEQOperation(.preset(preset), targets: targets)
  }

  /// Applies the Flat preset through the verified multi-band path.
  func resetFlat() async {
    guard !isQuitting, case .ready = state else { return }
    guard !isRefreshingEQ, !eqRefreshInFlight, !eqStatus.isApplying,
      activeEQOperationToken == nil
    else { return }
    guard !eqStatus.isUnsupported, !eqStatus.isStale, eqStatus.failure == nil,
      let profile = eqStatus.profile
    else { return }
    let targets = EQPresetLogic.clampedTargets(
      values: BuiltInEQPreset.flat.values, profile: profile)
    await performEQOperation(.resetFlat, targets: targets)
  }

  // MARK: Smart EQ confirmed EQ bridge (QC-23)

  /// Applies a Smart EQ preset through the same verified EQ/multi-band path as
  /// manual presets, without marking a rules-manual override or Smart EQ manual
  /// pause. Returns a typed outcome so the controller can show errors/retry
  /// without looping or bypassing confirmation.
  func smartEQApplyPreset(_ preset: EQPreset) async -> SmartEQApplyOutcome {
    guard !isQuitting, case .ready = state else { return .skippedNotReady }
    guard !eqStatus.isUnsupported else { return .unsupported }
    if isRefreshingEQ || eqRefreshInFlight || eqStatus.isApplying
      || activeEQOperationToken != nil
    {
      return .busy
    }
    guard !eqStatus.isStale, eqStatus.failure == nil, let profile = eqStatus.profile else {
      return .skippedNotReady
    }
    let targets = EQPresetLogic.clampedTargets(values: preset.values, profile: profile)
    if targetsSatisfied(targets, by: profile) {
      return .alreadySatisfied
    }
    await performEQOperation(.smartEQ(preset), targets: targets, marksManualOverride: false)
    if let failure = eqStatus.setFailure?.failure {
      return failure.isUnsupported ? .unsupported : .failed(failure)
    }
    guard !isQuitting, case .ready = state else { return .skippedNotReady }
    if let updated = eqStatus.profile, targetsSatisfied(targets, by: updated),
      !eqStatus.isApplying
    {
      return .applied
    }
    if eqStatus.isUnsupported { return .unsupported }
    return .failed(.failed("Smart EQ preset was not confirmed"))
  }

  func smartEQIsEQSupported() -> Bool {
    guard !isQuitting, case .ready = state else { return false }
    return !eqStatus.isUnsupported
  }

  func smartEQReadNowPlaying() async throws -> NowPlayingReadResult {
    try await session.readNowPlaying()
  }

  func smartEQIsDeviceReady() -> Bool {
    !isQuitting && isReady
  }

  func smartEQIsEQControlledByRules() -> Bool {
    ruleEngine.isEQControlledByRules
  }

  func smartEQConfirmedEQProfile() -> EQProfile? {
    guard !isQuitting, isReady, !eqStatus.isStale, eqStatus.failure == nil,
      !eqStatus.isUnsupported
    else { return nil }
    return eqStatus.profile
  }

  func smartEQCustomPresets() -> [CustomEQPreset] {
    customEQPresets
  }

  func smartEQAppBundleID() -> String? {
    nil
  }

  func smartEQIsEQStateUsable() -> Bool {
    guard !isQuitting, case .ready = state else { return false }
    guard !isRefreshingEQ, !eqRefreshInFlight, !eqStatus.isApplying,
      activeEQOperationToken == nil
    else { return false }
    guard !eqStatus.isUnsupported, !eqStatus.isStale, eqStatus.failure == nil,
      eqStatus.profile != nil
    else { return false }
    return true
  }

  private func handleSmartEQRulesControlTransition() {
    let controlled = ruleEngine.isEQControlledByRules
    guard controlled != lastSmartEQRulesControlled else { return }
    lastSmartEQRulesControlled = controlled
    guard smartEQ.configuration.enabled else { return }
    if controlled {
      smartEQ.rulesControlBegan()
    } else {
      smartEQ.rulesControlEnded()
    }
  }

  private func performEQOperation(
    _ operation: EQAdjustment,
    targets: [EQBand: Int],
    marksManualOverride: Bool = true
  ) async {
    guard !isQuitting, case .ready(let info) = state else { return }
    guard !isRefreshingEQ, !eqRefreshInFlight, !eqStatus.isApplying,
      activeEQOperationToken == nil, !eqStatus.isUnsupported, !eqStatus.isStale,
      eqStatus.failure == nil, eqStatus.profile != nil
    else { return }

    if marksManualOverride {
      ruleEngine.handleManualOverride(.eq)
      smartEQ.noteManualEQChange()
    }
    let token = UUID()
    activeEQOperationToken = token
    let expectedGeneration = currentConnectionGeneration
    let expectedProductID = info.productID
    let startEpoch = eqEpoch
    let rollback = eqStatus
    defer {
      if activeEQOperationToken == token {
        activeEQOperationToken = nil
      }
      eqDraftValues.removeAll()
    }

    eqStatus = EQStatus(
      profile: rollback.profile,
      lastUpdated: rollback.lastUpdated,
      isStale: rollback.isStale,
      isUnsupported: rollback.isUnsupported,
      failure: rollback.failure,
      pendingTargets: targets,
      pendingOperation: operation,
      isApplying: true,
      setFailure: nil
    )
    eqUpdateSerial &+= 1

    do {
      let confirmedProfile: EQProfile
      switch operation {
      case .band(let band, let value):
        let result = try await session.setEQBand(band, value: value)
        guard activeEQOperationToken == token, !isQuitting,
          case .ready(let current) = state,
          current.productID == expectedProductID,
          currentConnectionGeneration == expectedGeneration,
          result.connectionGeneration == expectedGeneration,
          eqEpoch == startEpoch
        else { return }
        guard result.band == band, result.requestedValue == value,
          let level = result.profileAfter[band]
        else {
          await finishEQFailure(
            operation: operation,
            failure: .malformedResponse,
            rollback: rollback,
            expectedGeneration: expectedGeneration,
            expectedProductID: expectedProductID,
            startEpoch: startEpoch,
            token: token
          )
          return
        }
        guard Int(level.current) == value else {
          await finishEQFailure(
            operation: operation,
            failure: .readBackMismatch(
              band: band, expected: value, actual: Int(level.current)),
            rollback: rollback,
            expectedGeneration: expectedGeneration,
            expectedProductID: expectedProductID,
            startEpoch: startEpoch,
            token: token
          )
          return
        }
        confirmedProfile = result.profileAfter
      case .preset, .resetFlat, .ruleRestore, .smartEQ:
        let result = try await session.applyEQ(targets)
        guard activeEQOperationToken == token, !isQuitting,
          case .ready(let current) = state,
          current.productID == expectedProductID,
          currentConnectionGeneration == expectedGeneration,
          result.connectionGeneration == expectedGeneration,
          eqEpoch == startEpoch
        else { return }
        for band in EQBand.allCases {
          guard let target = targets[band] else { continue }
          guard let level = result.profileAfter[band], Int(level.current) == target else {
            let actual = result.profileAfter[band].map { Int($0.current) } ?? 0
            await finishEQFailure(
              operation: operation,
              failure: .readBackMismatch(band: band, expected: target, actual: actual),
              rollback: rollback,
              expectedGeneration: expectedGeneration,
              expectedProductID: expectedProductID,
              startEpoch: startEpoch,
              token: token
            )
            return
          }
        }
        confirmedProfile = result.profileAfter
      }

      eqStatus = EQStatus(
        profile: confirmedProfile,
        lastUpdated: now(),
        isStale: false,
        isUnsupported: false,
        failure: nil,
        pendingTargets: [:],
        pendingOperation: nil,
        isApplying: false,
        setFailure: nil
      )
      eqProductID = expectedProductID
      eqUpdateSerial &+= 1
    } catch {
      guard activeEQOperationToken == token, !isQuitting,
        case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration,
        eqEpoch == startEpoch
      else { return }
      await finishEQFailure(
        operation: operation,
        failure: EQFailure.map(error),
        rollback: rollback,
        expectedGeneration: expectedGeneration,
        expectedProductID: expectedProductID,
        startEpoch: startEpoch,
        token: token
      )
    }
  }

  /// Handles a failed EQ write: unsupported errors become the disabled
  /// unavailable state; otherwise does a read-only `1.7` reconciliation read
  /// so the confirmed profile reflects actual hardware truth when possible (or
  /// keeps the last confirmed values if that read fails), clears pending, and
  /// shows a Retry/Cancel error row. Never sends a fallback write.
  private func finishEQFailure(
    operation: EQAdjustment,
    failure: EQFailure,
    rollback: EQStatus,
    expectedGeneration: UInt64,
    expectedProductID: UInt16,
    startEpoch: UInt64,
    token: UUID
  ) async {
    if failure.isUnsupported {
      eqStatus = .unsupported()
      eqDraftValues.removeAll()
      eqProductID = expectedProductID
      eqUpdateSerial &+= 1
      return
    }

    var reconciledProfile: EQProfile?
    do {
      let read = try await session.readEQ()
      guard activeEQOperationToken == token, !isQuitting,
        case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration,
        read.connectionGeneration == expectedGeneration,
        eqEpoch == startEpoch
      else { return }
      reconciledProfile = read.profile
    } catch {
      guard activeEQOperationToken == token, !isQuitting,
        case .ready(let current) = state,
        current.productID == expectedProductID,
        currentConnectionGeneration == expectedGeneration,
        eqEpoch == startEpoch
      else { return }
      if EQFailure.map(error).isUnsupported {
        eqStatus = .unsupported()
        eqProductID = expectedProductID
        eqUpdateSerial &+= 1
        return
      }
    }

    eqStatus = EQStatus(
      profile: reconciledProfile ?? rollback.profile,
      lastUpdated: reconciledProfile != nil ? now() : rollback.lastUpdated,
      isStale: rollback.isStale,
      isUnsupported: false,
      failure: nil,
      pendingTargets: [:],
      pendingOperation: nil,
      isApplying: false,
      setFailure: EQSetFailure(operation: operation, failure: failure)
    )
    eqProductID = expectedProductID
    eqUpdateSerial &+= 1
  }

  /// Retries the last failed EQ write when retryable and ready; otherwise
  /// refreshes the read state (or is a no-op when already satisfied).
  func retryEQ() async {
    if let failure = eqStatus.setFailure {
      guard !isQuitting, case .ready = state, failure.isRetryable,
        !eqStatus.isApplying, activeEQOperationToken == nil, !isRefreshingEQ,
        !eqRefreshInFlight, !eqStatus.isStale, !eqStatus.isUnsupported,
        eqStatus.failure == nil, let profile = eqStatus.profile
      else { return }
      switch failure.operation {
      case .band(let band, let value):
        if let level = profile[band], Int(level.current) == value {
          dismissEQError()
          return
        }
        await setEQBand(band, value: value)
      case .preset(let preset):
        let targets = EQPresetLogic.clampedTargets(values: preset.values, profile: profile)
        if targetsSatisfied(targets, by: profile) {
          dismissEQError()
          return
        }
        await setEQPreset(preset)
      case .smartEQ(let preset):
        let targets = EQPresetLogic.clampedTargets(values: preset.values, profile: profile)
        if targetsSatisfied(targets, by: profile) {
          dismissEQError()
          return
        }
        await performEQOperation(.smartEQ(preset), targets: targets, marksManualOverride: false)
      case .resetFlat:
        let targets = EQPresetLogic.clampedTargets(
          values: BuiltInEQPreset.flat.values, profile: profile)
        if targetsSatisfied(targets, by: profile) {
          dismissEQError()
          return
        }
        await resetFlat()
      case .ruleRestore(let values):
        let targets = EQPresetLogic.clampedTargets(values: values, profile: profile)
        if targetsSatisfied(targets, by: profile) {
          dismissEQError()
          return
        }
        ruleEngine.handleManualOverride(.eq)
        await performEQOperation(.ruleRestore(values), targets: targets, marksManualOverride: false)
      }
    } else {
      await refreshEQ()
    }
  }

  private func targetsSatisfied(_ targets: [EQBand: Int], by profile: EQProfile) -> Bool {
    for band in EQBand.allCases {
      guard let target = targets[band] else { continue }
      guard let level = profile[band], Int(level.current) == target else { return false }
    }
    return true
  }

  /// Dismisses the inline EQ error row (write or read failure) while keeping
  /// the last confirmed profile/freshness fields intact.
  func dismissEQError() {
    let current = eqStatus
    guard current.setFailure != nil || current.failure != nil else { return }
    eqStatus = EQStatus(
      profile: current.profile,
      lastUpdated: current.lastUpdated,
      isStale: current.isStale,
      isUnsupported: current.isUnsupported,
      failure: nil,
      pendingTargets: current.pendingTargets,
      pendingOperation: current.pendingOperation,
      isApplying: current.isApplying,
      setFailure: nil
    )
    eqUpdateSerial &+= 1
  }

  func cancelEQError() {
    dismissEQError()
  }

  // MARK: Custom EQ presets (local persistence)

  /// Saves the last confirmed hardware values as a named custom preset. Not
  /// allowed without a fresh confirmed profile; pending/unconfirmed targets
  /// are never used. Duplicate names (case-insensitive, including built-in
  /// preset names) and invalid/empty names are rejected. Stores locally only.
  @discardableResult
  func saveCustomPreset(name: String) -> CustomEQPresetSaveOutcome {
    guard !isQuitting, case .ready = state, !eqStatus.isUnsupported,
      !eqStatus.isStale, eqStatus.failure == nil, let profile = eqStatus.profile
    else {
      customPresetError = .unavailable
      return .unavailable
    }
    do {
      let values = EQBand.allCases.map { band in Int(profile[band]?.current ?? 0) }
      let preset = try CustomEQPreset(name: name, values: values)
      if isDuplicateCustomPresetName(preset.name) {
        throw CustomEQPresetValidationError.duplicateName
      }
      let updated = customEQPresets + [preset]
      do {
        try customPresetStore.save(updated)
      } catch {
        throw CustomEQPresetValidationError.storageFailed(String(describing: error))
      }
      customEQPresets = updated
      customPresetError = nil
      customPresetStoreError = nil
      return .saved(preset)
    } catch let error as CustomEQPresetValidationError {
      customPresetError = error
      return .invalid(error)
    } catch {
      let validationError = CustomEQPresetValidationError.storageFailed(
        String(describing: error))
      customPresetError = validationError
      return .invalid(validationError)
    }
  }

  /// Deletes a custom preset by id and persists the updated list. Storage
  /// failures restore the in-memory list so UI/store stay consistent.
  @discardableResult
  func deleteCustomPreset(id: UUID) -> Bool {
    guard let index = customEQPresets.firstIndex(where: { $0.id == id }) else {
      return false
    }
    var updated = customEQPresets
    updated.remove(at: index)
    do {
      try customPresetStore.save(updated)
    } catch {
      customPresetError = .storageFailed(String(describing: error))
      return false
    }
    customEQPresets = updated
    customPresetError = nil
    return true
  }

  func clearCustomPresetError() {
    customPresetError = nil
  }

  // MARK: Save-preset sheet state

  func presentSavePresetSheet() {
    guard !isQuitting, case .ready = state, !eqStatus.isUnsupported,
      !eqStatus.isStale, eqStatus.failure == nil, eqStatus.profile != nil
    else { return }
    savePresetNameDraft = ""
    savePresetError = nil
    isSavePresetSheetPresented = true
  }

  func dismissSavePresetSheet() {
    isSavePresetSheetPresented = false
    savePresetNameDraft = ""
    savePresetError = nil
  }

  func setSavePresetSheetPresented(_ presented: Bool) {
    if presented {
      presentSavePresetSheet()
    } else {
      dismissSavePresetSheet()
    }
  }

  func setSavePresetNameDraft(_ name: String) {
    savePresetNameDraft = name
    savePresetError = nil
  }

  func confirmSavePreset() {
    switch saveCustomPreset(name: savePresetNameDraft) {
    case .saved:
      dismissSavePresetSheet()
    case .invalid(let error):
      savePresetError = error
    case .unavailable:
      savePresetError = .unavailable
    }
  }

  private func isDuplicateCustomPresetName(_ name: String) -> Bool {
    let key = CustomEQPreset.nameKey(name)
    if BuiltInEQPreset.reservedNameKeys().contains(key) {
      return true
    }
    return customEQPresets.contains { CustomEQPreset.nameKey($0.name) == key }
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

  /// Refreshes both the `2.2` battery reading and the `2.5` charging/cable
  /// state (header Refresh action, ready/reconnect, panel open, URL status).
  func refreshBatteryAndCharging() async {
    await refreshBattery()
    guard !isQuitting, case .ready = state else { return }
    await refreshCharging()
  }

  /// Reads the read-only `2.5` charging/cable state and applies it to the
  /// existing battery status without discarding the `2.2` reading. Overlapping
  /// calls coalesce to one in-flight read plus at most one follow-up; unsupported
  /// or failed reads simply clear the indicator (never mark battery stale) and
  /// stale generation/product/serial results are ignored.
  func refreshCharging() async {
    guard !isQuitting, case .ready = state else { return }
    if chargingRefreshInFlight {
      chargingRefreshQueued = true
      return
    }

    chargingRefreshInFlight = true
    defer {
      chargingRefreshInFlight = false
    }

    while true {
      chargingRefreshQueued = false
      guard !isQuitting, case .ready(let info) = state else { break }
      let expectedGeneration = currentConnectionGeneration
      let startSerial = chargingUpdateSerial
      do {
        let result = try await session.readChargingState()
        guard !isQuitting, case .ready(let current) = state,
          current.productID == info.productID,
          currentConnectionGeneration == expectedGeneration,
          result.connectionGeneration == expectedGeneration,
          chargingUpdateSerial == startSerial
        else {
          if chargingRefreshQueued { continue }
          break
        }
        if let chargingProductID, chargingProductID != current.productID {
          battery = battery.withCharging(.unknown)
          self.chargingProductID = nil
        }
        applyChargingResult(result, productID: current.productID)
      } catch {
        guard !isQuitting, case .ready(let current) = state,
          current.productID == info.productID,
          currentConnectionGeneration == expectedGeneration
        else {
          if chargingRefreshQueued { continue }
          break
        }
        if chargingUpdateSerial == startSerial {
          // A failed charging read omits the indicator; it never invalidates
          // the `2.2` battery reading or drops the ready session.
          battery = battery.withCharging(.unknown)
          chargingProductID = current.productID
          chargingUpdateSerial &+= 1
        }
      }
      if !chargingRefreshQueued { break }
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
      syncRuleContext()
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
          publishWidgetSnapshot()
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
    await attemptListeningModeSelection(
      preset, announce: announce, recordManualOverride: true, resolveImmersive: false)
  }

  /// Core selection path with an execution result so the URL-intent queue can
  /// distinguish "not attempted yet" (busy/refreshing/not ready: keep pending)
  /// from "attempted" (including a healthy no-op or a reported switch error).
  @discardableResult
  private func attemptListeningModeSelection(
    _ preset: ListeningModePreset,
    announce: Bool,
    recordManualOverride: Bool = true,
    resolveImmersive: Bool = false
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

    if recordManualOverride {
      ruleEngine.handleManualOverride(.mode)
      ruleEngine.handleManualOverride(.immersive)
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
        if resolveImmersive {
          await runImmersiveResolution(
            expectedGeneration: expectedGeneration,
            expectedProductID: current.productID
          )
        } else {
          // A mode switch to Immersion triggers a read-only Immersive
          // resolution after confirmation without blocking the mode checkmark.
          scheduleImmersiveResolution()
        }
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

  /// Shared panel-open debounce for battery + listening-mode + EQ refreshes.
  /// One timer covers all three so rapid open/close toggling does not multiply
  /// sleepers or requests; closing the panel cancels the pending refresh.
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
    // Battery first keeps the existing header behavior/tests intact; charging
    // follows the battery read (read-only 2.5), then mode and EQ refresh (each
    // skips itself if a switch/write is pending).
    await refreshBattery()
    guard !isQuitting, case .ready = state else { return }
    await refreshCharging()
    await refreshMode()
    await refreshEQ()
    await refreshAudioSources()
    guard !isQuitting else { return }
    await refreshMacAudio()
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
    smartEQ.panelDidOpen()
    await refreshMacAudio()
  }

  /// Closing the panel cancels the background metadata pass but deliberately
  /// does NOT silently cancel a user-confirmed source switch or active pairing
  /// mode/operation: long connects, confirmations, and pairing waiting can
  /// continue while the panel is closed and the current stage is shown when it
  /// reopens. Quitting/disconnecting/product changes do cancel in-flight work.
  func panelDidDisappear() async {
    panelOpen = false
    cancelDebouncedPanelRefresh()
    cancelAudioSourcesMetadataPass()
    smartEQ.panelDidClose()
    // Stop CoreAudio change observation while closed; a bounded Mac audio
    // recovery check may continue and is shown when the panel reopens.
    stopObservingMacAudio()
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
    cancelPairingWork()
    await session.deactivate()
    battery = battery.markedStale(failure: .notReady).withCharging(.unknown)
    chargingUpdateSerial &+= 1
    listeningModeStatus = listeningModeStatus.markedStale(failure: .notReady)
    immersiveAudioStatus = immersiveAudioStatus.markedStale(failure: .notReady)
    immersiveUpdateSerial &+= 1
    immersiveEpoch &+= 1
    eqStatus = eqStatus.markedStale(failure: .notReady)
    eqDraftValues.removeAll()
    eqUpdateSerial &+= 1
    eqEpoch &+= 1
    cancelAudioSourceSwitchWork()
    audioSourceSwitchStatus = AudioSourceSwitchStatus()
    pairingStatus = .initial
    cancelMacAudioRecoveryWork()
    cancelAudioSourcesMetadataPass()
    audioSourcesStatus = audioSourcesStatus.markedStale(failure: .notReady)
    audioSourcesUpdateSerial &+= 1
    audioSourcesEpoch &+= 1
    smartEQ.sessionDidLoseReady()
    syncRuleContext()
    ruleEngine.handle(.headphonesConnectedChanged(false))
    ruleEngine.handle(.deviceReadyChanged(false))
    ruleEngine.handle(.boseAudioOutputChanged(false))
  }

  /// Explicit user disconnect: cancels discovery/connect/backoff and closes the
  /// link without shutting the state stream down.
  func disconnect() async {
    guard !isQuitting else { return }
    cancelDebouncedPanelRefresh()
    clearPendingURLModeIntent()
    cancelPairingWork()
    await session.deactivate()
    battery = battery.markedStale(failure: .notReady).withCharging(.unknown)
    chargingUpdateSerial &+= 1
    listeningModeStatus = listeningModeStatus.markedStale(failure: .notReady)
    immersiveAudioStatus = immersiveAudioStatus.markedStale(failure: .notReady)
    immersiveUpdateSerial &+= 1
    immersiveEpoch &+= 1
    eqStatus = eqStatus.markedStale(failure: .notReady)
    eqDraftValues.removeAll()
    eqUpdateSerial &+= 1
    eqEpoch &+= 1
    cancelAudioSourceSwitchWork()
    audioSourceSwitchStatus = AudioSourceSwitchStatus()
    pairingStatus = .initial
    cancelMacAudioRecoveryWork()
    cancelAudioSourcesMetadataPass()
    audioSourcesStatus = audioSourcesStatus.markedStale(failure: .notReady)
    audioSourcesUpdateSerial &+= 1
    audioSourcesEpoch &+= 1
    smartEQ.sessionDidLoseReady()
    syncRuleContext()
    ruleEngine.handle(.headphonesConnectedChanged(false))
    ruleEngine.handle(.deviceReadyChanged(false))
    ruleEngine.handle(.boseAudioOutputChanged(false))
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
    if panelOpen, !isQuitting {
      await refreshMacAudio()
    }
  }

  /// Clean terminal shutdown used by the app delegate's terminate-later path.
  func shutdown() async {
    isQuitting = true
    cancelDebouncedPanelRefresh()
    clearPendingURLModeIntent()
    cancelAudioSourceSwitchWork()
    audioSourceSwitchStatus = AudioSourceSwitchStatus()
    cancelPairingWork()
    pairingStatus = .initial
    cancelMacAudioRecoveryWork()
    stopObservingMacAudio()
    cancelAudioSourcesMetadataPass()
    audioSourcesUpdateSerial &+= 1
    audioSourcesEpoch &+= 1
    chargingUpdateSerial &+= 1
    immersiveEpoch &+= 1
    eqUpdateSerial &+= 1
    eqEpoch &+= 1
    smartEQ.shutdown()
    hotkeyManager.unregisterAll()
    ruleEngine.stop()
    await session.shutdown()
  }

  /// Quit action: finishes the session (closing link, listener and state stream)
  /// before invoking the injected terminator.
  func quit() async {
    guard !isQuitting else { return }
    isQuitting = true
    cancelDebouncedPanelRefresh()
    clearPendingURLModeIntent()
    cancelAudioSourceSwitchWork()
    audioSourceSwitchStatus = AudioSourceSwitchStatus()
    cancelPairingWork()
    pairingStatus = .initial
    cancelMacAudioRecoveryWork()
    stopObservingMacAudio()
    cancelAudioSourcesMetadataPass()
    audioSourcesUpdateSerial &+= 1
    audioSourcesEpoch &+= 1
    chargingUpdateSerial &+= 1
    immersiveEpoch &+= 1
    eqUpdateSerial &+= 1
    eqEpoch &+= 1
    smartEQ.shutdown()
    hotkeyManager.unregisterAll()
    ruleEngine.stop()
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

  // MARK: Automation / widget hooks (QC-22)

  func automationActivateSession() async {
    await session.activate()
  }

  func automationRequestPanelShow() {
    requestPanelShow()
  }

  func makeAutomationController() -> AutomationController {
    AutomationController(backend: self, readyTimeout: automationReadyTimeout, clock: clock)
  }

  private func currentWidgetSnapshotContent() -> WidgetSnapshotContent {
    let connected: Bool
    var deviceName: String?
    if case .ready(let info) = state {
      connected = true
      let modelName = info.model.description
      let advertised = DeviceNameFormatter.normalized(info.diagnostics.advertisedName)
      let fullName = advertised ?? modelName
      deviceName = DeviceNameFormatter.format(fullName, fallback: modelName)
    } else {
      connected = false
    }
    let percent: Int? =
      connected && !battery.isStale && battery.failure == nil
      ? battery.percent.map(Int.init) : nil
    let mode: WidgetSnapshotMode
    if connected, !listeningModeStatus.isStale, listeningModeStatus.failure == nil,
      let current = listeningModeStatus.mode
    {
      mode = WidgetSnapshotMode(rawValue: current.rawValue)
    } else {
      mode = .unavailable
    }
    return WidgetSnapshotContent(
      deviceName: deviceName,
      batteryPercent: percent,
      connected: connected,
      mode: mode
    )
  }

  private func publishWidgetSnapshot() {
    let content = currentWidgetSnapshotContent()
    guard content != lastWidgetSnapshotContent else { return }
    lastWidgetSnapshotContent = content
    let snapshot = WidgetSnapshot(
      deviceName: content.deviceName,
      batteryPercent: content.batteryPercent,
      connected: content.connected,
      mode: content.mode,
      timestamp: now()
    )
    do {
      try widgetSnapshotStore.save(snapshot)
      widgetReloader.reloadWidget()
    } catch {
      logURL("Widget snapshot write failed: \(error)")
    }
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

    case .cycle:
      guard !isQuitting else {
        logURL("Ignoring URL cycle intent while quitting")
        return .ignoredUnknown(reason: "app is quitting")
      }
      logURL("Queued URL cycle intent")
      Task { [weak self] in
        guard let self else { return }
        let controller = self.makeAutomationController()
        do {
          let result = try await controller.cycleListeningMode()
          self.logURL(result.message)
        } catch {
          self.logURL("URL cycle failed: \(error.localizedDescription)")
        }
      }
      return .handledCycle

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
    guard !isQuitting else { return }
    if case .ready = state {
      await refreshBattery()
      guard !isQuitting, case .ready = state else { return }
      await refreshCharging()
      guard !isQuitting, case .ready = state else { return }
      await refreshMode()
      guard !isQuitting, case .ready = state else { return }
      await refreshEQ()
      guard !isQuitting, case .ready = state else { return }
      await refreshAudioSources()
    }
    guard !isQuitting else { return }
    await refreshMacAudio()
  }

  // MARK: Mac audio (QC-19)

  private func currentMacAudioLocalAddress() -> DeviceAddress? {
    macAudioLocalAddress ?? audioSourcesStatus.snapshot?.thisMacAddress
  }

  @discardableResult
  private func cacheMacAudioLocalAddress(from snapshot: AudioSourcesSnapshot) -> Bool {
    guard let address = snapshot.thisMacAddress else { return false }
    let changed = macAudioLocalAddress != address
    macAudioLocalAddress = address
    return changed
  }

  /// Read-only CoreAudio output enumeration + Bose matching using the cached
  /// local Bluetooth address when known. Does not change the macOS default
  /// output and is safe to call from panel open/refresh, after source/pairing
  /// updates, and from the explicit Refresh/Retry actions. Preserves any
  /// in-flight recovery state and ignores stale results.
  func refreshMacAudio() async {
    guard !isQuitting, !macAudioStatus.isRecovering else { return }
    startObservingMacAudioIfNeeded()
    macAudioStatus.isRefreshing = true
    macAudioUpdateSerial &+= 1
    let serial = macAudioUpdateSerial
    let localAddress = currentMacAudioLocalAddress()
    let monitor = macAudioMonitor
    do {
      let snapshot = try monitor.currentSnapshot(localAddress: localAddress)
      guard !isQuitting, macAudioUpdateSerial == serial else { return }
      macAudioStatus.snapshot = snapshot
      macAudioStatus.lastUpdated = now()
      macAudioStatus.isRefreshing = false
      macAudioStatus.failure = nil
      syncRuleContext()
    } catch {
      guard !isQuitting, macAudioUpdateSerial == serial else { return }
      macAudioStatus.isRefreshing = false
      macAudioStatus.failure = MacAudioFailure.map(error)
      ruleEngine.handle(.boseAudioOutputChanged(false))
    }
  }

  /// Explicit "Use This Mac": bounded polling for a matched Bose output,
  /// default-output switch + read-back verification. Allows the deterministic
  /// preferred candidate even when it was matched by the low-confidence name
  /// heuristic because the user explicitly chose this device and sees its name.
  func useThisMac() async {
    await performMacAudioRecovery(trigger: .explicitUserAction)
  }

  /// Retry action after missing/error state: same explicit bounded recovery.
  func retryMacAudio() async {
    await performMacAudioRecovery(trigger: .explicitUserAction)
  }

  /// Automatic post-source-switch recovery: high-confidence exact UID matches
  /// only; a name-only candidate returns requiresConfirmation with zero writes.
  func recoverMacAudio() async {
    await performMacAudioRecovery(trigger: .automaticSourceSwitch)
  }

  private func performMacAudioRecovery(trigger: MacAudioRecoveryTrigger) async {
    guard !isQuitting, macAudioRecoveryToken == nil else { return }
    guard let task = startMacAudioRecovery(trigger: trigger) else { return }
    await task.value
  }

  @discardableResult
  private func startMacAudioRecovery(
    trigger: MacAudioRecoveryTrigger
  ) -> Task<Void, Never>? {
    guard !isQuitting, macAudioRecoveryToken == nil else { return nil }
    let token = UUID()
    macAudioRecoveryToken = token
    macAudioUpdateSerial &+= 1
    let localAddress = currentMacAudioLocalAddress()
    macAudioStatus.isRecovering = true
    macAudioStatus.isRefreshing = false
    macAudioStatus.recoveryTrigger = trigger
    macAudioStatus.recoveryResult = nil
    macAudioStatus.failure = nil
    startObservingMacAudioIfNeeded()
    let controller = macAudioRecoveryController
    let task = Task { [weak self] in
      let result = await controller.recover(localAddress: localAddress, trigger: trigger)
      guard let self else { return }
      await self.finishMacAudioRecovery(result, token: token)
    }
    macAudioRecoveryTask = task
    return task
  }

  private func finishMacAudioRecovery(
    _ result: MacAudioRecoveryResult,
    token: UUID
  ) async {
    guard macAudioRecoveryToken == token else { return }
    macAudioRecoveryToken = nil
    macAudioRecoveryTask = nil
    guard !isQuitting else { return }
    macAudioUpdateSerial &+= 1
    macAudioStatus.isRecovering = false
    macAudioStatus.isRefreshing = false
    macAudioStatus.recoveryTrigger = nil
    macAudioStatus.recoveryResult = result
    switch result {
    case .alreadyUsingBose(let snapshot, _),
      .switched(let snapshot, _),
      .missingOutput(let snapshot),
      .requiresConfirmation(let snapshot, _):
      macAudioStatus.snapshot = snapshot
      macAudioStatus.lastUpdated = now()
      macAudioStatus.failure = nil
    case .cancelled:
      break
    case .failed(let failure):
      macAudioStatus.failure = failure
    }
    syncRuleContext()
  }

  /// Cancels the active bounded recovery polling task. The controller checks
  /// Task cancellation before every enumeration/set/sleep so no further
  /// default-output writes occur after cancellation.
  func cancelMacAudioRecovery() async {
    guard let task = macAudioRecoveryTask else { return }
    task.cancel()
    await task.value
  }

  /// Lifecycle cleanup for disconnect/reconnect/product change/shutdown/quit.
  /// Invalidates the active recovery token so a cancelled result is dropped.
  private func cancelMacAudioRecoveryWork() {
    let hadWork =
      macAudioRecoveryTask != nil || macAudioRecoveryToken != nil
      || macAudioStatus.isRecovering
    macAudioRecoveryTask?.cancel()
    macAudioRecoveryTask = nil
    macAudioRecoveryToken = nil
    guard hadWork else { return }
    macAudioStatus.isRecovering = false
    macAudioStatus.recoveryTrigger = nil
    macAudioStatus.recoveryResult = nil
  }

  private func startObservingMacAudioIfNeeded() {
    guard !macAudioObserving else { return }
    macAudioObserving = true
    macAudioMonitor.startObserving { [weak self] in
      Task { @MainActor [weak self] in
        guard let self else { return }
        await self.handleMacAudioDevicesChanged()
      }
    }
  }

  private func stopObservingMacAudio() {
    guard macAudioObserving else { return }
    macAudioObserving = false
    macAudioMonitor.stopObserving()
  }

  private func handleMacAudioDevicesChanged() async {
    guard !isQuitting, panelOpen, !macAudioStatus.isRecovering,
      !macAudioStatus.isRefreshing
    else { return }
    await refreshMacAudio()
  }
}

// MARK: - Rules integration (QC-21)

extension AppModel {
  private func syncRuleContext() {
    let connected: Bool
    if !isQuitting, case .ready = state { connected = true } else { connected = false }
    ruleEngine.handle(.headphonesConnectedChanged(connected))
    let boseOutput =
      connected && macAudioStatus.failure == nil && macAudioStatus.snapshot?.isUsingBoseOutput == true
    ruleEngine.handle(.boseAudioOutputChanged(boseOutput))
    ruleEngine.handle(.deviceReadyChanged(isRuleDeviceReady))
  }

  private var isRuleDeviceReady: Bool {
    guard !isQuitting, case .ready = state else { return false }
    guard !isRefreshingMode, !modeRefreshInFlight, !listeningModeStatus.isStale,
      listeningModeStatus.mode != nil
    else { return false }
    guard !isRefreshingEQ, !eqRefreshInFlight else { return false }
    return true
  }

  // MARK: Rules sheet / store actions

  func setRulesPresented(_ presented: Bool) {
    showingRules = presented
    if !presented {
      cancelRuleEditor()
    }
  }

  func showRules() {
    showingRules = true
  }

  func dismissRules() {
    showingRules = false
    cancelRuleEditor()
  }

  @discardableResult
  private func persistRules(_ updated: [ContextRule]) -> Bool {
    let normalized = RulePriority.normalize(updated)
    do {
      try ruleStore.save(normalized)
    } catch {
      ruleStoreError = String(describing: error)
      return false
    }
    ruleStoreError = nil
    rules = normalized
    ruleEngine.updateRules(normalized)
    return true
  }

  func setRuleEnabled(id: UUID, enabled: Bool) {
    guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
    var updated = rules
    updated[index].enabled = enabled
    persistRules(updated)
  }

  func toggleRuleEnabled(id: UUID) {
    guard let rule = rules.first(where: { $0.id == id }) else { return }
    setRuleEnabled(id: id, enabled: !rule.enabled)
  }

  func moveRuleUp(id: UUID) {
    guard let index = rules.firstIndex(where: { $0.id == id }), index > 0 else { return }
    var updated = rules
    updated.swapAt(index, index - 1)
    for position in updated.indices {
      updated[position].priority = position + 1
    }
    persistRules(updated)
  }

  func moveRuleDown(id: UUID) {
    guard let index = rules.firstIndex(where: { $0.id == id }), index + 1 < rules.count else {
      return
    }
    var updated = rules
    updated.swapAt(index, index + 1)
    for position in updated.indices {
      updated[position].priority = position + 1
    }
    persistRules(updated)
  }

  func deleteRule(id: UUID) {
    let updated = rules.filter { $0.id != id }
    guard updated.count != rules.count else { return }
    persistRules(updated)
    if ruleEditorDraft?.editingRuleID == id {
      cancelRuleEditor()
    }
  }

  @discardableResult
  func addRuleFromTemplate(_ template: RuleTemplate) -> ContextRule? {
    let rule = template.makeRule(priority: rules.count + 1)
    var updated = rules
    updated.append(rule)
    guard persistRules(updated) else { return nil }
    return rules.first(where: { $0.id == rule.id })
  }

  func clearRuleActivity() {
    ruleEngine.clearActivity()
  }

  // MARK: Rule editor draft

  func presentRulesEditor(ruleID: UUID?) {
    if let ruleID, let rule = rules.first(where: { $0.id == ruleID }) {
      ruleEditorDraft = RuleEditorDraft(rule: rule)
    } else if ruleID == nil {
      ruleEditorDraft = RuleEditorDraft()
    } else {
      return
    }
    ruleEditorError = nil
    refreshRunningAppsForRules()
  }

  func presentNewRuleEditor() {
    presentRulesEditor(ruleID: nil)
  }

  func cancelRuleEditor() {
    ruleEditorDraft = nil
    ruleEditorError = nil
  }

  private func refreshRunningAppsForRules() {
    runningApps = ruleEngine.runningApplications()
  }

  private func updateRuleEditorDraft(_ mutate: (inout RuleEditorDraft) -> Void) {
    guard var draft = ruleEditorDraft else { return }
    mutate(&draft)
    ruleEditorDraft = draft
    ruleEditorError = nil
  }

  func setRuleEditorName(_ name: String) {
    updateRuleEditorDraft { $0.name = name }
  }

  func setRuleEditorEnabled(_ enabled: Bool) {
    updateRuleEditorDraft { $0.enabled = enabled }
  }

  func setRuleEditorTriggerKind(_ kind: RuleTriggerKind) {
    updateRuleEditorDraft { $0.triggerKind = kind }
  }

  func setRuleEditorAppBundleID(_ bundleID: String) {
    updateRuleEditorDraft { $0.appBundleID = bundleID }
  }

  func setRuleEditorAppName(_ name: String) {
    updateRuleEditorDraft { $0.appName = name }
  }

  func setRuleEditorRunningApp(_ app: RunningAppOption) {
    updateRuleEditorDraft {
      $0.appBundleID = app.bundleID
      $0.appName = app.name
    }
  }

  func setRuleEditorListeningMode(_ mode: RuleListeningMode?) {
    updateRuleEditorDraft {
      $0.listeningMode = mode
      if mode != .immersion {
        $0.immersive = nil
      }
    }
  }

  func setRuleEditorImmersive(_ target: RuleImmersiveTarget?) {
    updateRuleEditorDraft { $0.immersive = target }
  }

  func setRuleEditorEQPreset(_ preset: RuleEQPreset?) {
    updateRuleEditorDraft { $0.eqPreset = preset }
  }

  func setRuleEditorRestoreOnEnd(_ restore: Bool) {
    updateRuleEditorDraft { $0.restoreOnEnd = restore }
  }

  private func makeRuleFromEditorDraft() -> ContextRule? {
    guard let draft = ruleEditorDraft else { return nil }
    let existing = draft.editingRuleID.flatMap { id in
      rules.first(where: { $0.id == id })
    }
    let id = draft.editingRuleID ?? UUID()
    let priority = existing?.priority ?? (rules.count + 1)
    return draft.makeRule(id: id, priority: priority)
  }

  /// Saves the editor draft through validation + local persistence. Storage
  /// failures keep the editor open and surface `ruleStoreError`.
  func saveRuleEditor() {
    guard let rule = makeRuleFromEditorDraft() else { return }
    if let error = rule.validationError(
      customPresetIDs: Set(customEQPresets.map(\.id)))
    {
      ruleEditorError = error
      return
    }
    var updated = rules
    if let index = updated.firstIndex(where: { $0.id == rule.id }) {
      updated[index] = rule
    } else {
      updated.append(rule)
    }
    guard persistRules(updated) else { return }
    ruleEditorDraft = nil
    ruleEditorError = nil
  }

  /// Safe dry-run from the editor: logs the planned rule/actions against the
  /// current context without saving the draft or sending headphone commands.
  func testRuleEditor() {
    guard let rule = makeRuleFromEditorDraft() else { return }
    if let error = rule.validationError(
      customPresetIDs: Set(customEQPresets.map(\.id)))
    {
      ruleEditorError = error
      return
    }
    ruleEditorError = nil
    _ = ruleEngine.dryRun(rule: rule)
  }

  /// Safe dry-run for a saved rule row's Test button.
  func testRule(id: UUID) {
    guard let rule = rules.first(where: { $0.id == id }) else { return }
    _ = ruleEngine.dryRun(rule: rule)
  }

  /// Simulate a context event through the engine's normal event path (tests
  /// and future automation hooks). Real providers use the same path.
  func simulateRuleContext(_ event: RuleContextEvent) {
    ruleEngine.handle(event)
  }
}

extension AppModel: RuleActionExecuting {
  func ruleDeviceSnapshot() -> RuleDeviceSnapshot {
    let mode = listeningModeStatus.freshPreset.map(RuleListeningMode.init(preset:))
    let immersive: RuleImmersiveTarget?
    switch immersiveAudioStatus.effectiveState {
    case .presetImmersion(let setting), .modifiedImmersion(let setting):
      immersive = RuleImmersiveTarget(setting: setting)
    default:
      immersive = nil
    }
    let eqBands: [Int]?
    if !eqStatus.isStale, eqStatus.failure == nil, !eqStatus.isUnsupported,
      !eqStatus.isApplying, let profile = eqStatus.profile
    {
      eqBands = EQBand.allCases.map { band in Int(profile[band]?.current ?? 0) }
    } else {
      eqBands = nil
    }
    return RuleDeviceSnapshot(
      isReady: isRuleDeviceReady,
      mode: mode,
      immersive: immersive,
      eqBands: eqBands
    )
  }

  func ruleApplyMode(_ mode: RuleListeningMode) async -> RuleFieldOutcome {
    guard !isQuitting, case .ready = state else { return .skippedNotReady }
    guard isRuleDeviceReady else { return .skippedNotReady }
    guard let preset = mode.listeningModePreset else { return .failed(.invalidRule) }
    if listeningModeStatus.freshPreset == preset,
      !listeningModeStatus.isStale,
      listeningModeStatus.failure == nil,
      listeningModeStatus.switchFailure == nil
    {
      return .skippedAlreadySatisfied
    }
    let busy =
      listeningModeStatus.isSwitching || isRefreshingMode || modeRefreshInFlight
      || activeImmersiveSetToken != nil || immersiveAudioStatus.isSetting || isRefreshingImmersive
    if busy { return .failed(.busy) }
    let executed = await attemptListeningModeSelection(
      preset,
      announce: false,
      recordManualOverride: false,
      resolveImmersive: true
    )
    guard executed else { return .failed(.busy) }
    if listeningModeStatus.freshPreset == preset,
      !listeningModeStatus.isStale,
      listeningModeStatus.switchFailure == nil
    {
      return .applied
    }
    if let failure = listeningModeStatus.switchFailure?.failure {
      return .failed(Self.ruleFailure(for: failure))
    }
    if !isRuleDeviceReady { return .skippedNotReady }
    return .failed(.rejected)
  }

  func ruleApplyImmersive(_ target: RuleImmersiveTarget) async -> RuleFieldOutcome {
    guard !isQuitting, case .ready = state else { return .skippedNotReady }
    guard let spatial = target.immersiveTarget else { return .failed(.invalidRule) }
    if currentRuleImmersiveTarget() == target, !immersiveAudioStatus.isStale,
      !immersiveAudioStatus.isSetting
    {
      return .skippedAlreadySatisfied
    }
    guard let capabilities, capabilities.immersivePath != .none,
      capabilities.supportsImmersiveWrites
    else {
      return .failed(.unsupported)
    }
    let mode = listeningModeStatus.mode
    if (mode == .immersion || mode == .liveModified),
      (immersiveAudioStatus.isStale || isRefreshingImmersive),
      !isRefreshingMode, !modeRefreshInFlight, !listeningModeStatus.isSwitching,
      activeImmersiveSetToken == nil, !immersiveAudioStatus.isSetting
    {
      await refreshMode()
    }
    guard !isQuitting, case .ready = state else { return .skippedNotReady }
    guard isRuleDeviceReady else { return .skippedNotReady }
    guard isRuleEffectiveImmersion else { return .failed(.notInImmersion) }
    let busy =
      isRefreshingMode || modeRefreshInFlight || isRefreshingImmersive
      || listeningModeStatus.isSwitching || activeImmersiveSetToken != nil
      || immersiveAudioStatus.isSetting
    if busy { return .failed(.busy) }
    if immersiveAudioStatus.isStale || listeningModeStatus.isStale
      || listeningModeStatus.failure != nil || immersiveAudioStatus.failure != nil
    {
      return .failed(.notReady)
    }
    await setImmersive(spatial, recordManualOverride: false)
    if currentRuleImmersiveTarget() == target, !immersiveAudioStatus.isStale,
      !immersiveAudioStatus.isSetting, immersiveAudioStatus.setFailure == nil
    {
      return .applied
    }
    if let failure = immersiveAudioStatus.setFailure?.failure {
      return .failed(Self.ruleFailure(for: failure))
    }
    return .failed(.rejected)
  }

  func ruleApplyEQ(_ target: RuleEQTarget) async -> RuleFieldOutcome {
    guard !isQuitting, case .ready = state else { return .skippedNotReady }
    guard isRuleDeviceReady else { return .skippedNotReady }
    if eqStatus.isUnsupported { return .failed(.unsupported) }

    let preset: EQPreset?
    let rawValues: [Int]
    switch target {
    case .preset(let rulePreset):
      switch rulePreset {
      case .builtIn(let raw):
        guard let builtIn = BuiltInEQPreset(rawValue: raw) else {
          return .failed(.unknownPreset)
        }
        preset = .builtIn(builtIn)
        rawValues = builtIn.values
      case .custom(let id):
        guard let custom = customEQPresets.first(where: { $0.id == id }) else {
          return .failed(.unknownPreset)
        }
        preset = .custom(custom)
        rawValues = custom.values
      case .unknown:
        return .failed(.unknownPreset)
      }
    case .bands(let values):
      guard values.count == 3,
        values.allSatisfy({ BmapValidation.validEQRange.contains($0) })
      else {
        return .failed(.invalidRule)
      }
      preset = nil
      rawValues = values
    }

    let busy =
      isRefreshingEQ || eqRefreshInFlight || eqStatus.isApplying
      || activeEQOperationToken != nil
    if busy { return .failed(.busy) }
    guard !eqStatus.isStale, eqStatus.failure == nil, let profile = eqStatus.profile else {
      return .failed(.notReady)
    }
    let targets = EQPresetLogic.clampedTargets(values: rawValues, profile: profile)
    if targetsSatisfied(targets, by: profile) {
      return .skippedAlreadySatisfied
    }
    let operation: EQAdjustment
    if let preset {
      operation = .preset(preset)
    } else {
      operation = .ruleRestore(rawValues)
    }
    await performEQOperation(operation, targets: targets, marksManualOverride: false)
    if let failure = eqStatus.setFailure?.failure {
      return .failed(Self.ruleFailure(for: failure))
    }
    if let updated = eqStatus.profile, targetsSatisfied(targets, by: updated),
      !eqStatus.isApplying
    {
      return .applied
    }
    return .failed(.failed)
  }

  private func currentRuleImmersiveTarget() -> RuleImmersiveTarget? {
    switch immersiveAudioStatus.effectiveState {
    case .presetImmersion(let setting), .modifiedImmersion(let setting):
      return RuleImmersiveTarget(setting: setting)
    default:
      return nil
    }
  }

  private var isRuleEffectiveImmersion: Bool {
    switch (listeningModeStatus.mode, immersiveAudioStatus.effectiveState) {
    case (.immersion?, .presetImmersion), (.liveModified?, .modifiedImmersion):
      return true
    default:
      return false
    }
  }

  private static func ruleFailure(for failure: ListeningModeFailure) -> RuleFailureReason {
    switch failure {
    case .notReady: .notReady
    case .modeSwitchInProgress: .busy
    case .invalidMode: .invalidRule
    case .timeout: .timeout
    case .cancelled: .failed
    case .disconnected: .disconnected
    case .deviceError, .mismatchedMode: .rejected
    case .malformedResponse, .unexpectedResponse, .failed: .failed
    }
  }

  private static func ruleFailure(for failure: ImmersiveAudioFailure) -> RuleFailureReason {
    switch failure {
    case .notReady: .notReady
    case .busy: .busy
    case .unsupportedPath, .writesDisabled: .unsupported
    case .notInImmersion: .notInImmersion
    case .timeout: .timeout
    case .disconnected: .disconnected
    case .autoCNCActive, .invalidTarget, .invalidPayloadLength, .unsupportedSpatialValue,
      .malformedResponse, .echoMismatch, .readBackMismatch, .protectedFieldChanged,
      .modeChangedUnexpectedly, .deviceError, .protocolError, .unexpectedResponse:
      .rejected
    case .cancelled, .failed: .failed
    }
  }

  private static func ruleFailure(for failure: EQFailure) -> RuleFailureReason {
    switch failure {
    case .partialApply(_, _, let inner):
      ruleFailure(for: inner)
    case .notReady: .notReady
    case .busy: .busy
    case .unsupported: .unsupported
    case .timeout: .timeout
    case .disconnected: .disconnected
    case .cancelled: .failed
    case .outOfRange, .invalidValue, .invalidBand, .deviceError, .protocolError,
      .malformedResponse, .echoMismatch, .readBackMismatch, .siblingBandChanged,
      .unexpectedResponse, .failed:
      .rejected
    }
  }
}

/// Outcome of routing a `quietcontrol://` URL through `AppModel`.
enum ControlURLHandlingOutcome: Equatable, Sendable {
  case handledMode(AutomationMode, announce: Bool)
  case handledStatus
  case handledCycle
  case ignoredUnsupported(namespace: String)
  case ignoredUnknown(reason: String)
  case ignoredMalformed(reason: String)

  var isHandled: Bool {
    switch self {
    case .handledMode, .handledStatus, .handledCycle:
      return true
    case .ignoredUnsupported, .ignoredUnknown, .ignoredMalformed:
      return false
    }
  }
}
