import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

// MARK: - Scripted connection factory

private final class ScriptedConnectionFactory: HeadphoneConnectionFactory, @unchecked Sendable {
  enum Outcome {
    case success(TransportConnection)
    case failure(Error)
  }

  private let lock = NSLock()
  private var outcomes: [Outcome]
  private var callsStorage = 0
  private var timeoutsStorage: [Duration] = []

  init(outcomes: [Outcome] = []) {
    self.outcomes = outcomes
  }

  func enqueueSuccess(
    _ transport: any BmapTransport,
    diagnostics: LinkDiagnostics = LinkDiagnostics()
  ) {
    lock.lock()
    outcomes.append(.success(TransportConnection(transport: transport, diagnostics: diagnostics)))
    lock.unlock()
  }

  func enqueueFailure(_ error: Error) {
    lock.lock()
    outcomes.append(.failure(error))
    lock.unlock()
  }

  var callCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return callsStorage
  }

  var timeouts: [Duration] {
    lock.lock()
    defer { lock.unlock() }
    return timeoutsStorage
  }

  func connect(timeout: Duration) async throws -> TransportConnection {
    let outcome: Outcome = lock.withLock {
      callsStorage += 1
      timeoutsStorage.append(timeout)
      if outcomes.isEmpty {
        return .failure(HeadphoneConnectionError.connectionFailed("no scripted outcome"))
      }
      return outcomes.removeFirst()
    }
    switch outcome {
    case .success(let connection):
      return connection
    case .failure(let error):
      throw error
    }
  }
}

private let appRFCOMMDiagnostics = LinkDiagnostics(
  transport: "rfcomm",
  characteristicRole: "rfcomm-channel-2",
  discoveryPath: "pairedSPP/fallback-2",
  advertisedName: "QuietComfort Ultra Classic"
)

@MainActor
private func makeLiveFallbackModel(
  clock: VirtualClock,
  primary: ScriptedConnectionFactory,
  classic: ScriptedConnectionFactory,
  store: any ConnectionSettingsStoring,
  fallbackEnabled: Bool
) -> (model: AppModel, session: HeadphoneSession) {
  let session = HeadphoneSession(
    connectionFactory: primary,
    classicConnectionFactory: classic,
    classicFallbackEnabled: fallbackEnabled,
    clock: clock,
    configuration: SessionConfiguration(
      connectTimeout: .seconds(2),
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(1),
      modeReadTimeout: .seconds(1),
      modeSwitchTimeout: .seconds(1),
      modeConfirmReadTimeout: .seconds(1),
      drainWindow: .zero,
      idleTimeout: .seconds(3600)
    ),
    logger: NoopSessionLogger()
  )
  let model = AppModel(
    session: LiveHeadphoneSession(session: session),
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: .milliseconds(0),
    connectionSettingsStore: store
  )
  return (model, session)
}

private func makeVirtualClassicOutcome(clock: VirtualClock) -> ScriptedConnectionFactory.Outcome {
  .success(
    TransportConnection(
      transport: VirtualHeadphone(clock: clock, state: .qcUltraGen1),
      diagnostics: appRFCOMMDiagnostics
    )
  )
}

// MARK: - File / in-memory settings store

@Test func connectionSettingsStoreDefaultsOffPersistsAndRecoversFromCorruption() throws {
  let tempDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-connection-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: tempDirectory) }
  try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
  let url = tempDirectory.appendingPathComponent("connection.json")
  let store = FileConnectionSettingsStore(fileURL: url)

  // Missing file → default off, no error.
  let missing = store.load()
  #expect(missing.settings == .default)
  #expect(missing.settings.classicFallbackEnabled == false)
  #expect(missing.error == nil)

  // Save/load round-trip persists enabled.
  try store.save(ConnectionSettings(classicFallbackEnabled: true))
  let saved = store.load()
  #expect(saved.settings.classicFallbackEnabled == true)
  #expect(saved.error == nil)
  let savedText = try String(contentsOf: url, encoding: .utf8)
  #expect(savedText.contains("classicFallbackEnabled"))

  // Corrupt JSON recovers to default off with an error.
  try Data("not-json".utf8).write(to: url)
  let corrupt = store.load()
  #expect(corrupt.settings == .default)
  #expect(corrupt.error != nil)

  // Unsupported schema version recovers to default off with an error.
  try Data(#"{"schemaVersion":99,"classicFallbackEnabled":true}"#.utf8).write(to: url)
  let unsupported = store.load()
  #expect(unsupported.settings == .default)
  #expect(unsupported.error != nil)

  // Empty file recovers to default off with an error.
  try Data().write(to: url)
  let empty = store.load()
  #expect(empty.settings == .default)
  #expect(empty.error != nil)

  // In-memory store default used by explicit AppModel initializers.
  let memory = InMemoryConnectionSettingsStore()
  #expect(memory.load().settings.classicFallbackEnabled == false)
  try memory.save(ConnectionSettings(classicFallbackEnabled: true))
  #expect(memory.load().settings.classicFallbackEnabled == true)
}

// MARK: - AppModel fallback behaviour with real HeadphoneSession + fake factories

@MainActor
@Test func fallbackDisabledNeverAttemptsRFCOMMInAppModel() async throws {
  let clock = VirtualClock()
  let primary = ScriptedConnectionFactory(outcomes: [
    .failure(HeadphoneConnectionError.bluetoothOff)
  ])
  let classic = ScriptedConnectionFactory()
  let store = InMemoryConnectionSettingsStore()
  let harness = makeLiveFallbackModel(
    clock: clock,
    primary: primary,
    classic: classic,
    store: store,
    fallbackEnabled: false
  )

  await harness.model.panelDidAppear()
  try await waitUntil("unavailable bluetooth off") {
    harness.model.state == .unavailable(.bluetoothOff)
  }
  #expect(primary.callCount == 1)
  #expect(classic.callCount == 0)
  #expect(harness.model.lastFallbackFailure == nil)
  #expect(harness.model.connectionSettingsPresentation.isFallbackEnabled == false)
  #expect(harness.model.connectionSettingsPresentation.isConnectViaClassicEnabled == false)

  await harness.model.connectViaClassic()
  #expect(classic.callCount == 0)
  await harness.model.quit()
}

@MainActor
@Test func fallbackEnabledConnectsOverRFCOMMOnBLEFailureReadsBatteryModeAndSwitchesMode()
  async throws
{
  let clock = VirtualClock()
  let primary = ScriptedConnectionFactory(outcomes: [
    .failure(HeadphoneConnectionError.headphonesNotFound)
  ])
  let classic = ScriptedConnectionFactory(outcomes: [makeVirtualClassicOutcome(clock: clock)])
  let store = InMemoryConnectionSettingsStore(
    initial: ConnectionSettings(classicFallbackEnabled: true))
  let harness = makeLiveFallbackModel(
    clock: clock,
    primary: primary,
    classic: classic,
    store: store,
    fallbackEnabled: true
  )

  await harness.model.panelDidAppear()
  try await waitUntil("ready with battery over RFCOMM", timeout: .seconds(30)) {
    if case .ready = harness.model.state {
      return harness.model.battery.percent == 80 && !harness.model.battery.isStale
    }
    return false
  }
  #expect(primary.callCount == 1)
  #expect(classic.callCount == 1)
  #expect(harness.model.deviceInfo?.diagnostics.transport == "rfcomm")
  #expect(harness.model.connectionSettingsPresentation.activeTransportText.contains("RFCOMM"))
  #expect(harness.model.connectionSettingsPresentation.lastFallbackFailureText == "None")

  try await waitUntil("mode read fresh") {
    harness.model.listeningModeStatus.freshPreset == .quiet
      && !harness.model.listeningModeStatus.isStale
  }
  await harness.model.selectListeningMode(.aware)
  try await waitUntil("mode switched to aware") {
    harness.model.listeningModeStatus.freshPreset == .aware
  }
  #expect(harness.model.listeningModeStatus.switchFailure == nil)
  await harness.model.quit()
}

@MainActor
@Test func fallbackBusyFailureSurfacesTypedClearCopyAndDoesNotLoop() async throws {
  let clock = VirtualClock()
  let primary = ScriptedConnectionFactory(outcomes: [
    .failure(HeadphoneConnectionError.headphonesNotFound)
  ])
  let classic = ScriptedConnectionFactory(outcomes: [
    .failure(HeadphoneConnectionError.classicChannelBusy)
  ])
  let store = InMemoryConnectionSettingsStore(
    initial: ConnectionSettings(classicFallbackEnabled: true))
  let harness = makeLiveFallbackModel(
    clock: clock,
    primary: primary,
    classic: classic,
    store: store,
    fallbackEnabled: true
  )

  await harness.model.panelDidAppear()
  try await waitUntil("failed classic busy") {
    harness.model.state == .failed(.classicFallback(.channelBusy))
  }
  #expect(primary.callCount == 1)
  #expect(classic.callCount == 1)
  #expect(harness.model.lastFallbackFailure == .channelBusy)
  #expect(harness.model.lastError == .classicFallbackFailed(.channelBusy))
  #expect(harness.model.onboarding.kind == .classicFallback)
  #expect(harness.model.onboarding.message.contains("Classic channel busy"))
  #expect(harness.model.onboarding.guidance?.contains("Quit the Bose app") == true)
  #expect(harness.model.header.status.contains("Classic channel busy"))
  let presentation = harness.model.connectionSettingsPresentation
  #expect(presentation.hasFallbackFailure)
  #expect(presentation.lastFallbackFailureText.contains("Classic channel busy"))
  #expect(presentation.lastFallbackFailureText.contains("Bluetooth LE"))

  // Terminal failed state: no automatic reconnect loop.
  clock.advance(by: .seconds(120))
  await Task.yield()
  #expect(primary.callCount == 1)
  #expect(classic.callCount == 1)
  await harness.model.quit()
}

@MainActor
@Test func explicitClassicPreferenceAttemptsRFCOMMOnlyInAppModel() async throws {
  let clock = VirtualClock()
  let primary = ScriptedConnectionFactory()
  let classic = ScriptedConnectionFactory(outcomes: [makeVirtualClassicOutcome(clock: clock)])
  let store = InMemoryConnectionSettingsStore(
    initial: ConnectionSettings(classicFallbackEnabled: true))
  let harness = makeLiveFallbackModel(
    clock: clock,
    primary: primary,
    classic: classic,
    store: store,
    fallbackEnabled: true
  )

  await harness.model.connectViaClassic()
  try await waitUntil("ready over explicit Classic", timeout: .seconds(30)) {
    if case .ready = harness.model.state { return true }
    return false
  }
  #expect(primary.callCount == 0)
  #expect(classic.callCount == 1)
  #expect(harness.model.deviceInfo?.diagnostics.transport == "rfcomm")
  await harness.model.quit()
}

@MainActor
@Test func fallbackSettingPersistsTogglesAndCorruptStoreRecoversInAppModel() async throws {
  let fake = FakeSession()
  let store = InMemoryConnectionSettingsStore()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    connectionSettingsStore: store
  )
  // Default off; no RFCOMM attempts; explicit Classic disabled.
  #expect(model.connectionSettings.classicFallbackEnabled == false)
  #expect(model.connectionSettingsPresentation.isFallbackEnabled == false)
  #expect(model.connectionSettingsPresentation.isConnectViaClassicEnabled == false)
  #expect(selectFallbackCalls(in: await fake.recordedCalls()).isEmpty)
  await model.connectViaClassic()
  #expect(await fake.count(of: "connectViaClassic") == 0)

  // Toggle on: persists + propagates to session; sheet presentation updates.
  await model.setClassicFallbackEnabled(true)
  #expect(model.connectionSettings.classicFallbackEnabled == true)
  #expect(store.load().settings.classicFallbackEnabled == true)
  #expect(model.connectionSettingsPresentation.isFallbackEnabled == true)
  #expect(model.connectionSettingsPresentation.isConnectViaClassicEnabled == true)
  #expect(await fake.count(of: "setClassicFallbackEnabled:true") == 1)

  // Explicit button forwards when enabled.
  await model.connectViaClassic()
  #expect(await fake.count(of: "connectViaClassic") == 1)

  // Toggle off: persists + disables explicit button + stores off.
  await model.setClassicFallbackEnabled(false)
  #expect(model.connectionSettings.classicFallbackEnabled == false)
  #expect(store.load().settings.classicFallbackEnabled == false)
  #expect(model.connectionSettingsPresentation.isConnectViaClassicEnabled == false)
  #expect(await fake.count(of: "setClassicFallbackEnabled:false") == 1)

  model.showConnectionSettings()
  #expect(model.showingConnectionSettings)
  model.setConnectionSettingsPresented(false)
  #expect(!model.showingConnectionSettings)
  await model.shutdown()
  await fake.finish()

  // Corrupt file store: defaults to off with visible store error.
  let tempDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-connection-model-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: tempDirectory) }
  try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
  let url = tempDirectory.appendingPathComponent("connection.json")
  try Data("corrupt".utf8).write(to: url)
  let corruptStore = FileConnectionSettingsStore(fileURL: url)
  let fake2 = FakeSession()
  let corruptModel = AppModel(
    session: fake2,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    connectionSettingsStore: corruptStore
  )
  #expect(corruptModel.connectionSettings.classicFallbackEnabled == false)
  #expect(corruptModel.connectionStoreError != nil)
  #expect(corruptModel.connectionSettingsPresentation.storeErrorText != nil)
  await corruptModel.shutdown()
  await fake2.finish()
}

private func selectFallbackCalls(in calls: [String]) -> [String] {
  calls.filter { $0.hasPrefix("setClassicFallbackEnabled") || $0 == "connectViaClassic" }
}

@MainActor
@Test func appModelMirrorsRFCOMMDiagnosticsAndLastFallbackFailureFromSnapshot() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    connectionSettingsStore: InMemoryConnectionSettingsStore(
      initial: ConnectionSettings(classicFallbackEnabled: true))
  )
  let info = DeviceInfo(
    productID: 0x4066,
    variant: 0,
    firmware: "1.0.0",
    diagnostics: appRFCOMMDiagnostics
  )
  await fake.emit(state: .ready(info), deviceInfo: info)
  try await waitUntil("ready snapshot mirrored") {
    model.deviceInfo == info
  }
  #expect(model.connectionSettingsPresentation.activeTransportText.contains("RFCOMM"))

  await fake.emit(
    state: .failed(.classicFallback(.channelBusy)),
    lastError: .classicFallbackFailed(.channelBusy),
    lastFallbackFailure: .channelBusy
  )
  try await waitUntil("classic failure mirrored") {
    model.lastFallbackFailure == .channelBusy
  }
  #expect(model.connectionSettingsPresentation.lastFallbackFailureText.contains("Classic channel busy"))
  #expect(model.connectionSettingsPresentation.activeTransportText == L10n.connectionTransportNotActive)
  await model.shutdown()
  await fake.finish()
}
