import BmapCore
import BmapLink
import BmapSession
import Foundation
import MacAudio
import Testing
import VirtualHeadphone

@testable import QuietControl

private let macAudioTestDate = Date(timeIntervalSince1970: 1_700_000_000)
private let macAudioLocalAddress = try! DeviceAddress(bytes: [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
private let macAudioBoseUID = BoseAudioOutputUID.outputUID(for: macAudioLocalAddress)

private func macAddress(_ suffix: UInt8) throws -> DeviceAddress {
  try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
}

private func macDevice(
  _ id: UInt32,
  name: String,
  uid: String,
  outputChannels: Int = 2,
  inputChannels: Int = 0
) -> AudioDeviceDescriptor {
  AudioDeviceDescriptor(
    id: AudioOutputDeviceID(rawValue: id),
    name: name,
    uid: uid,
    outputChannelCount: outputChannels,
    inputChannelCount: inputChannels
  )
}

private let builtinSpeakers = macDevice(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")
private let boseOutput = macDevice(2, name: "Bose QuietComfort Ultra", uid: macAudioBoseUID)

private func descriptorID(_ raw: UInt32) -> AudioOutputDeviceID {
  AudioOutputDeviceID(rawValue: raw)
}

private final class AutoAdvanceMacAudioTestClock: MacAudioClock, @unchecked Sendable {
  private let lock = NSLock()
  private var nowNanos: UInt64 = 0
  private var sleepsStorage: [Duration] = []

  var sleeps: [Duration] {
    lock.lock()
    defer { lock.unlock() }
    return sleepsStorage
  }

  func now() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  func sleep(for duration: Duration) async throws {
    if Task.isCancelled { throw CancellationError() }
    recordSleep(duration)
    await Task.yield()
    if Task.isCancelled { throw CancellationError() }
  }

  private func recordSleep(_ duration: Duration) {
    let components = duration.components
    let delta =
      UInt64(max(components.seconds, 0)) &* 1_000_000_000
      &+ UInt64(max(components.attoseconds, 0) / 1_000_000_000)
    lock.lock()
    sleepsStorage.append(duration)
    let (sum, overflow) = nowNanos.addingReportingOverflow(delta)
    nowNanos = overflow ? .max : sum
    lock.unlock()
  }
}

private final class SuspendedMacAudioTestClock: MacAudioClock, @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Void, Error>?
  private var sleepStartedContinuation: CheckedContinuation<Void, Never>?
  private var sleepStarted = false
  private var nowNanos: UInt64 = 0

  func now() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  func waitForSleepStarted() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      lock.lock()
      if sleepStarted {
        lock.unlock()
        continuation.resume()
      } else {
        sleepStartedContinuation = continuation
        lock.unlock()
      }
    }
  }

  func sleep(for duration: Duration) async throws {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        let started = register(continuation)
        started?.resume()
      }
    } onCancel: {
      cancelSuspendedSleep()
    }
  }

  private func register(
    _ continuation: CheckedContinuation<Void, Error>
  ) -> CheckedContinuation<Void, Never>? {
    lock.lock()
    self.continuation = continuation
    sleepStarted = true
    let started = sleepStartedContinuation
    sleepStartedContinuation = nil
    lock.unlock()
    return started
  }

  private func cancelSuspendedSleep() {
    lock.lock()
    let continuation = self.continuation
    self.continuation = nil
    lock.unlock()
    continuation?.resume(throwing: CancellationError())
  }
}

@MainActor
private func waitForMacAudioModelMirrored(_ model: AppModel) async throws {
  try await waitUntil("idle mirrored") { model.state == .idle }
  // AppModel starts with `.idle`; let its initial snapshot mirroring task
  // apply once so a later lifecycle apply cannot cancel an in-flight action.
  try await Task.sleep(for: .milliseconds(10))
}

@MainActor
private func waitAsyncMacAudio(
  _ description: String,
  timeout: Duration = .seconds(3),
  condition: @escaping @MainActor () async -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await condition() { return }
    await Task.yield()
  }
  throw QuietControlTestTimeout(message: description)
}

@MainActor
private func makeMacAudioModel(
  fake: FakeSession,
  provider: FakeAudioDeviceProvider,
  opener: FakeURLOpener = FakeURLOpener(),
  configuration: MacAudioRecoveryConfiguration = MacAudioRecoveryConfiguration(
    pollInterval: .milliseconds(500), timeout: .zero),
  macClock: any MacAudioClock = AutoAdvanceMacAudioTestClock(),
  batteryDebounce: Duration = .seconds(3600)
) -> AppModel {
  AppModel(
    session: fake,
    urlOpener: opener,
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: VirtualClock(),
    macAudioProvider: provider,
    macAudioConfiguration: configuration,
    macAudioClock: macClock,
    batteryDebounce: batteryDebounce,
    now: { macAudioTestDate }
  )
}

@MainActor
private func emitReadyForMacAudio(
  _ fake: FakeSession,
  productID: UInt16 = 0x4066,
  generation: UInt64 = 1
) async {
  let info = DeviceInfo(productID: productID, variant: 1, firmware: "1.0.0+virtual")
  let capabilities = DeviceCapabilityResolver.resolve(productID: productID, firmware: info.firmware)
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    connectionGeneration: generation
  )
}

private func macHost(
  _ address: DeviceAddress,
  name: String? = nil,
  connected: Bool = false,
  connectionKnown: Bool = false,
  active: Bool = false,
  thisMac: Bool = false,
  flags: UInt8 = 0,
  metadataState: HostMetadataState = .loaded
) -> RememberedHost {
  RememberedHost(
    address: address,
    name: name,
    isConnected: connected,
    isConnectionKnown: connectionKnown,
    isActive: active,
    isThisMac: thisMac,
    flags: flags,
    metadataState: metadataState
  )
}

private func macSourcesSnapshot(
  remembered: [RememberedHost],
  activeAddress: DeviceAddress? = nil,
  activeAddresses: [DeviceAddress] = [],
  auxiliaryActive: Bool = false,
  thisMacAddress: DeviceAddress? = nil,
  activeReported: Bool = true
) -> AudioSourcesSnapshot {
  AudioSourcesSnapshot(
    remembered: remembered,
    activeAddress: activeAddress,
    activeAddresses: activeAddresses,
    auxiliaryActive: auxiliaryActive,
    thisMacAddress: thisMacAddress,
    activeReported: activeReported,
    lastUpdated: macAudioTestDate
  )
}

@MainActor
private func enqueueMacMetadata(_ fake: FakeSession, _ snapshot: AudioSourcesSnapshot) async {
  for host in snapshot.remembered {
    let nameBytes = host.name.map { Array($0.utf8) } ?? []
    let info = try? HostInfo(
      payload: host.address.bytes
        + [host.isConnectionKnown && host.isConnected ? 0x01 : 0x00, 0x00, 0x00] + nameBytes)
    if let info {
      await fake.enqueueHostMetadataOutcome(
        .success(
          HostMetadataReadResult(
            address: host.address,
            info: info,
            rawPayload: info.rawPayload,
            connectionGeneration: 1
          )),
        for: host.address
      )
    }
  }
}

@MainActor
private func prepareMacAudioSourcesModel(
  fake: FakeSession,
  snapshot: AudioSourcesSnapshot,
  generation: UInt64 = 1
) async throws -> (AppModel, FakeAudioDeviceProvider) {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers, boseOutput],
    defaultOutputID: descriptorID(1)
  )
  let model = makeMacAudioModel(fake: fake, provider: provider)
  try await waitForMacAudioModelMirrored(model)
  await enqueueMacMetadata(fake, snapshot)
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: snapshot, connectionGeneration: generation)))
  await emitReadyForMacAudio(fake, generation: generation)
  try await waitUntil("loaded audio snapshot and metadata") {
    model.audioSourcesStatus.snapshot != nil
      && !model.audioSourcesStatus.isStale
      && !model.isRefreshingAudioSources
      && !model.audioSourcesStatus.metadataPassInProgress
  }
  return (model, provider)
}

private func completedSwitchResult(
  target: DeviceAddress,
  snapshot: AudioSourcesSnapshot,
  capability: RoutingCapability = .supported,
  generation: UInt64 = 1
) -> AudioSourceSwitchResult {
  .completed(
    AudioSourceSwitchCompletion(
      target: target,
      outcome: .routed,
      confirmation: .routingCommandAndActiveSourceReadback,
      routingCapability: capability,
      connectionGeneration: generation,
      snapshot: snapshot
    ))
}

// MARK: - Refresh/use/missing

@MainActor
@Test func refreshMacAudioListsOutputsAndUseThisMacSwitchesOnlyAfterAction() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers, boseOutput], defaultOutputID: descriptorID(1))
  let fake = FakeSession()
  let model = makeMacAudioModel(fake: fake, provider: provider)
  try await waitForMacAudioModelMirrored(model)
  #expect(model.macAudioStatus.isEmpty)
  #expect(model.audioSources.macAudio == nil)
  #expect(provider.enumerationCount == 0)

  await model.refreshMacAudio()
  #expect(provider.setCalls.isEmpty)
  let snapshot = try #require(model.macAudioStatus.snapshot)
  #expect(snapshot.defaultOutputName == "MacBook Pro Speakers")
  #expect(snapshot.boseMatch?.deviceName == "Bose QuietComfort Ultra")
  #expect(model.macAudioStatus.isUsingThisMac == false)
  #expect(provider.listenerCount == 1)
  let presentation = try #require(model.audioSources.macAudio)
  #expect(presentation.defaultOutputText == "Mac audio: MacBook Pro Speakers")
  #expect(presentation.hasBoseCandidate)
  #expect(presentation.stateText == "Bose output found: Bose QuietComfort Ultra")
  #expect(presentation.matchConfidenceText == "Matched by name")
  #expect(presentation.useThisMacAction?.title == "Use This Mac")
  #expect(presentation.useThisMacAction?.isEnabled == true)
  #expect(presentation.useThisMacAction?.accessibilityIdentifier == "macAudio.useThisMacButton")
  #expect(presentation.isUsingThisMac == false)
  #expect(provider.setCalls.isEmpty)

  await model.useThisMac()
  #expect(provider.setCalls == [descriptorID(2)])
  #expect(model.macAudioStatus.isUsingThisMac)
  let using = try #require(model.audioSources.macAudio)
  #expect(using.defaultOutputText == "Mac audio: Bose QuietComfort Ultra")
  #expect(using.stateText == "Using This Mac")
  #expect(using.stateIdentifier == "macAudio.usingThisMac")
  #expect(using.useThisMacAction == nil)
  #expect(using.accessibilityIdentifier == "macAudio.row")
  #expect(using.defaultOutputIdentifier == "macAudio.defaultOutput")
  await model.shutdown()
  #expect(provider.listenerCount == 0)
  await fake.finish()
}

@MainActor
@Test func missingBoseOutputShowsUnavailableOpensSettingsAndRetries() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  let opener = FakeURLOpener()
  let fake = FakeSession()
  let model = makeMacAudioModel(fake: fake, provider: provider, opener: opener)
  try await waitForMacAudioModelMirrored(model)

  await model.refreshMacAudio()
  let missing = try #require(model.audioSources.macAudio)
  #expect(missing.defaultOutputText == "Mac audio: MacBook Pro Speakers")
  #expect(missing.isMissing)
  #expect(missing.stateText == "Mac audio unavailable")
  #expect(missing.stateIdentifier == "macAudio.unavailable")
  #expect(missing.guidanceText?.contains("Bluetooth Settings") == true)
  #expect(missing.openBluetoothSettingsAction?.accessibilityIdentifier
    == "macAudio.openBluetoothSettingsButton")
  #expect(missing.retryAction?.accessibilityIdentifier == "macAudio.retryButton")
  #expect(missing.retryAction?.isEnabled == true)
  #expect(missing.useThisMacAction == nil)
  #expect(provider.setCalls.isEmpty)

  model.openBluetoothSettings()
  #expect(opener.openedURLs == [QuietControlLinks.bluetoothSettingsURL])
  #expect(opener.openedURLs.first?.absoluteString
    == "x-apple.systempreferences:com.apple.BluetoothSettings")

  // Retry with the Bose output still missing performs a bounded check (zero
  // wait in test config) and never switches to the built-in output.
  await model.retryMacAudio()
  #expect(provider.setCalls.isEmpty)
  #expect(model.macAudioStatus.isUsingThisMac == false)
  #expect(model.audioSources.macAudio?.isMissing == true)

  provider.setDevices([builtinSpeakers, boseOutput])
  await model.retryMacAudio()
  #expect(provider.setCalls == [descriptorID(2)])
  #expect(model.macAudioStatus.isUsingThisMac)
  #expect(model.audioSources.macAudio?.isMissing == false)
  await model.shutdown()
  await fake.finish()
}

// MARK: - Recovery polling/timeout/cancel

@MainActor
@Test func useThisMacPollsUntilFoundThenSwitchesAndShowsSuccess() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  provider.setDeviceSequences([[builtinSpeakers], [builtinSpeakers], [builtinSpeakers, boseOutput]])
  let clock = AutoAdvanceMacAudioTestClock()
  let fake = FakeSession()
  let model = makeMacAudioModel(
    fake: fake,
    provider: provider,
    configuration: MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(500), timeout: .seconds(5)),
    macClock: clock
  )
  try await waitForMacAudioModelMirrored(model)

  await model.useThisMac()
  #expect(provider.setCalls == [descriptorID(2)])
  #expect(clock.sleeps == [.milliseconds(500), .milliseconds(500)])
  #expect(model.macAudioStatus.isRecovering == false)
  #expect(model.macAudioStatus.isUsingThisMac)
  guard case .switched(_, let match) = model.macAudioStatus.recoveryResult else {
    Issue.record("Expected switched result, got \(String(describing: model.macAudioStatus.recoveryResult))")
    return
  }
  // No local address was known in this test, so the explicit action used the
  // deterministic low-confidence name match.
  #expect(match.kind == .nameHeuristic)
  #expect(match.confidence == .low)
  #expect(model.audioSources.macAudio?.defaultOutputText == "Mac audio: Bose QuietComfort Ultra")
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func useThisMacTimeoutShowsMissingStateWithNoWrites() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  let clock = AutoAdvanceMacAudioTestClock()
  let fake = FakeSession()
  let model = makeMacAudioModel(
    fake: fake,
    provider: provider,
    configuration: MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(250), timeout: .seconds(1)),
    macClock: clock
  )
  try await waitForMacAudioModelMirrored(model)

  await model.useThisMac()
  #expect(provider.setCalls.isEmpty)
  #expect(clock.sleeps.count == 4)
  #expect(model.macAudioStatus.isRecovering == false)
  #expect(model.macAudioStatus.isUsingThisMac == false)
  guard case .missingOutput = model.macAudioStatus.recoveryResult else {
    Issue.record("Expected missingOutput result")
    return
  }
  let presentation = try #require(model.audioSources.macAudio)
  #expect(presentation.isMissing)
  #expect(presentation.stateText == "Mac audio unavailable")
  #expect(presentation.defaultOutputDeviceName == "MacBook Pro Speakers")
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func recoveryShowsPollingStateAndCancelStopsWithoutWrites() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  let clock = SuspendedMacAudioTestClock()
  let fake = FakeSession()
  let model = makeMacAudioModel(
    fake: fake,
    provider: provider,
    configuration: MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(500), timeout: .seconds(8)),
    macClock: clock
  )
  try await waitForMacAudioModelMirrored(model)

  let task = Task { await model.useThisMac() }
  await clock.waitForSleepStarted()
  try await waitUntil("recovering state") { model.macAudioStatus.isRecovering }
  let polling = try #require(model.audioSources.macAudio)
  #expect(polling.recoveryStatusText == "Looking for Mac audio…")
  #expect(polling.recoveryStatusIdentifier == "macAudio.recoveryStatus")
  #expect(polling.showsProgress)
  #expect(polling.stopAction?.title == "Stop")
  #expect(polling.stopAction?.accessibilityIdentifier == "macAudio.stopButton")
  #expect(polling.refreshAction.isEnabled == false)
  #expect(polling.retryAction == nil)
  let enumerationsBeforeCancel = provider.enumerationCount

  await model.cancelMacAudioRecovery()
  await task.value
  #expect(model.macAudioStatus.isRecovering == false)
  guard case .cancelled = model.macAudioStatus.recoveryResult else {
    Issue.record("Expected cancelled result")
    return
  }
  #expect(provider.setCalls.isEmpty)
  #expect(provider.enumerationCount == enumerationsBeforeCancel)
  let cancelled = try #require(model.audioSources.macAudio)
  #expect(cancelled.recoveryStatusText == "Stopped looking for Mac audio.")
  #expect(cancelled.showsProgress == false)
  await model.shutdown()
  await fake.finish()
}

// MARK: - Source-switch integration

@MainActor
@Test func successfulSwitchToThisMacTriggersAutomaticRecoveryButOtherHostsDoNot() async throws {
  let phone = try macAddress(0x01)
  let mac = macAudioLocalAddress
  let phoneSnapshot = macSourcesSnapshot(
    remembered: [
      macHost(phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
              flags: 0x01),
      macHost(mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
              flags: 0x01),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let (model, provider) = try await prepareMacAudioSourcesModel(fake: fake, snapshot: phoneSnapshot)
  #expect(provider.setCalls.isEmpty)

  // Switching to another host refreshes Mac audio but never triggers
  // automatic recovery or changes the default output.
  await fake.setAudioSourceSwitchesManual(true)
  let otherTask = Task { await model.switchAudioSource(to: phone) }
  try await waitAsyncMacAudio("other switch pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  let otherSnapshot = macSourcesSnapshot(
    remembered: phoneSnapshot.remembered,
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  await enqueueMacMetadata(fake, otherSnapshot)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .result(completedSwitchResult(target: phone, snapshot: otherSnapshot))))
  await otherTask.value
  #expect(provider.setCalls.isEmpty)
  #expect(model.macAudioStatus.snapshot != nil)
  #expect(model.macAudioStatus.isUsingThisMac == false)
  #expect(model.macAudioStatus.recoveryResult == nil)

  // Switching to This Mac triggers the automatic recovery check, which
  // switches the observed Bose output with clear feedback.
  let toMacTask = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncMacAudio("mac switch pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  let macSnapshot = macSourcesSnapshot(
    remembered: [
      macHost(phone, name: "Synthetic Phone", connected: true, connectionKnown: true, flags: 0x01),
      macHost(mac, name: "Synthetic Mac", connected: true, connectionKnown: true, active: true,
              thisMac: true, flags: 0x01),
    ],
    activeAddress: mac,
    activeAddresses: [mac],
    thisMacAddress: mac
  )
  await enqueueMacMetadata(fake, macSnapshot)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .result(completedSwitchResult(target: mac, snapshot: macSnapshot))))
  await toMacTask.value
  try await waitUntil("automatic mac recovery completed") {
    !model.macAudioStatus.isRecovering
      && model.macAudioStatus.isUsingThisMac
      && provider.setCalls == [descriptorID(2)]
  }
  #expect(model.audioSourceSwitchStatus.isSwitching == false)
  guard case .switched = model.macAudioStatus.recoveryResult else {
    Issue.record("Expected automatic recovery switched result")
    return
  }
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func failedDeclinedAndUnsupportedSwitchesNeverTriggerAutoRecovery() async throws {
  let phone = try macAddress(0x01)
  let mac = macAudioLocalAddress
  let baseSnapshot = macSourcesSnapshot(
    remembered: [
      macHost(phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
              flags: 0x01),
      macHost(mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
              flags: 0x01),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let (model, provider) = try await prepareMacAudioSourcesModel(fake: fake, snapshot: baseSnapshot)
  await fake.setAudioSourceSwitchesManual(true)

  // Failed switch.
  let failedTask = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncMacAudio("failed switch pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  await enqueueMacMetadata(fake, baseSnapshot)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(.failure(.routeTimeout)))
  await failedTask.value
  #expect(provider.setCalls.isEmpty)
  #expect(model.macAudioStatus.recoveryResult == nil)

  // Declined consent prompt.
  let prompt = AudioSourceSwitchPrompt.twoHostsWarning(target: mac, linkedHosts: [phone, mac])
  let promptTask = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncMacAudio("prompt switch pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .result(.requiresConsent(prompt: prompt, routingCapability: .unknown, connectionGeneration: 1))))
  await promptTask.value
  #expect(model.audioSourceSwitchStatus.prompt != nil)
  model.cancelAudioSourceSwitchPrompt()
  #expect(model.audioSourceSwitchStatus.prompt == nil)
  #expect(provider.setCalls.isEmpty)

  // Unsupported routing firmware result.
  let unsupportedTask = Task { await model.switchAudioSource(to: mac) }
  try await waitAsyncMacAudio("unsupported switch pending") {
    await fake.pendingAudioSourceSwitchCount() == 1
  }
  await enqueueMacMetadata(fake, baseSnapshot)
  #expect(await fake.resolveNextPendingAudioSourceSwitch(
    .result(
      .unsupported(
        reason: .firmwareCannotRoute,
        target: mac,
        routingCapability: .unsupported,
        connectionGeneration: 1
      ))))
  await unsupportedTask.value
  #expect(provider.setCalls.isEmpty)
  #expect(model.macAudioStatus.recoveryResult == nil)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func launchReadyAndPanelOpenDoNotAutoSwitchMacAudio() async throws {
  let mac = macAudioLocalAddress
  let snapshot = macSourcesSnapshot(
    remembered: [
      macHost(mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
              flags: 0x01)
    ],
    thisMacAddress: mac
  )
  let fake = FakeSession()
  let (model, provider) = try await prepareMacAudioSourcesModel(fake: fake, snapshot: snapshot)
  await model.panelDidAppear()
  #expect(provider.setCalls.isEmpty)
  #expect(model.macAudioStatus.snapshot != nil)
  #expect(model.macAudioStatus.isUsingThisMac == false)
  #expect(model.macAudioStatus.recoveryResult == nil)
  await model.panelDidDisappear()
  await model.shutdown()
  await fake.finish()
}

// MARK: - Name fallback/errors/lifecycle

@MainActor
@Test func unknownLocalAddressNameFallbackRequiresExplicitConfirmationAndNeverGuessesRenamed() async throws {
  let named = macDevice(2, name: "Bose QuietComfort Ultra", uid: "AA-BB-CC-DD-EE-FF:output")
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers, named], defaultOutputID: descriptorID(1))
  let fake = FakeSession()
  let model = makeMacAudioModel(fake: fake, provider: provider)
  try await waitForMacAudioModelMirrored(model)

  await model.refreshMacAudio()
  let candidate = try #require(model.audioSources.macAudio)
  #expect(candidate.hasBoseCandidate)
  #expect(candidate.matchConfidenceText == "Matched by name")
  #expect(model.macAudioStatus.snapshot?.boseMatch?.confidence == .low)

  // Automatic recovery refuses to switch silently on a name-only match.
  await model.recoverMacAudio()
  #expect(provider.setCalls.isEmpty)
  guard case .requiresConfirmation(_, let match) = model.macAudioStatus.recoveryResult else {
    Issue.record("Expected requiresConfirmation")
    return
  }
  #expect(match.kind == .nameHeuristic)
  let confirmation = try #require(model.audioSources.macAudio)
  #expect(confirmation.recoveryStatusText?.contains("Choose Use This Mac") == true)
  #expect(confirmation.useThisMacAction?.isEnabled == true)
  #expect(model.macAudioStatus.isUsingThisMac == false)

  // Explicit user action switches the preferred named candidate.
  await model.useThisMac()
  #expect(provider.setCalls == [descriptorID(2)])
  #expect(model.macAudioStatus.isUsingThisMac)

  // Renamed device with unknown local address -> no candidate, no switch.
  await model.shutdown()
  let renamedProvider = FakeAudioDeviceProvider(
    devices: [
      builtinSpeakers,
      macDevice(3, name: "Living Room Speaker", uid: "AA-BB-CC-DD-EE-FF:output"),
    ],
    defaultOutputID: descriptorID(1)
  )
  let renamedFake = FakeSession()
  let renamedModel = makeMacAudioModel(fake: renamedFake, provider: renamedProvider)
  try await waitForMacAudioModelMirrored(renamedModel)
  await renamedModel.refreshMacAudio()
  #expect(renamedModel.audioSources.macAudio?.isMissing == true)
  await renamedModel.useThisMac()
  #expect(renamedProvider.setCalls.isEmpty)
  await renamedModel.shutdown()
  await fake.finish()
  await renamedFake.finish()
}

@MainActor
@Test func providerErrorsAndReadBackMismatchAreSurfacedWithoutFalseActiveState() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers, boseOutput], defaultOutputID: descriptorID(1))
  let fake = FakeSession()
  let model = makeMacAudioModel(fake: fake, provider: provider)
  try await waitForMacAudioModelMirrored(model)

  provider.setEnumerationError(.enumerationFailed(code: 9))
  await model.refreshMacAudio()
  #expect(model.macAudioStatus.failure == .enumerationFailed(code: 9))
  let enumError = try #require(model.audioSources.macAudio)
  #expect(enumError.errorText == "Couldn't read Mac audio outputs. Try again.")
  #expect(enumError.errorIdentifier == "macAudio.error")
  #expect(enumError.retryAction != nil)
  #expect(enumError.openBluetoothSettingsAction != nil)
  #expect(enumError.isUsingThisMac == false)

  provider.setEnumerationError(nil)
  await model.refreshMacAudio()
  #expect(model.macAudioStatus.failure == nil)
  #expect(model.macAudioStatus.snapshot != nil)

  provider.setSetError(.defaultOutputSwitchFailed(code: -10851))
  await model.useThisMac()
  #expect(model.macAudioStatus.failure == .defaultOutputSwitchFailed(code: -10851))
  #expect(model.macAudioStatus.isUsingThisMac == false)
  #expect(model.audioSources.macAudio?.errorText == "Couldn't change the Mac audio output. Try again.")
  #expect(provider.setCalls == [descriptorID(2)])

  provider.setSetError(nil)
  provider.setUpdatesDefaultOnSet(false)
  await model.useThisMac()
  guard let failure = model.macAudioStatus.failure else {
    Issue.record("Expected readBackMismatch failure")
    return
  }
  guard case .readBackMismatch(let expected, let actual) = failure else {
    Issue.record("Expected readBackMismatch failure, got \(failure)")
    return
  }
  #expect(expected == "Bose QuietComfort Ultra")
  #expect(actual == "MacBook Pro Speakers")
  #expect(model.macAudioStatus.isUsingThisMac == false)
  #expect(model.audioSources.macAudio?.isUsingThisMac == false)
  #expect(provider.setCalls == [descriptorID(2), descriptorID(2)])
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func panelCloseKeepsRecoveryWhileDisconnectAndShutdownCancelIt() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  let clock = SuspendedMacAudioTestClock()
  let fake = FakeSession()
  let model = makeMacAudioModel(
    fake: fake,
    provider: provider,
    configuration: MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(500), timeout: .seconds(8)),
    macClock: clock
  )
  try await waitForMacAudioModelMirrored(model)
  await model.panelDidAppear()
  #expect(provider.listenerCount == 1)
  #expect(model.macAudioStatus.snapshot != nil)

  let task = Task { await model.useThisMac() }
  await clock.waitForSleepStarted()
  try await waitUntil("recovering") { model.macAudioStatus.isRecovering }
  await model.panelDidDisappear()
  #expect(provider.listenerCount == 0)
  #expect(model.macAudioStatus.isRecovering)
  #expect(provider.setCalls.isEmpty)

  await model.disconnect()
  #expect(model.macAudioStatus.isRecovering == false)
  #expect(model.macAudioStatus.recoveryResult == nil)
  await model.cancelMacAudioRecovery()
  await task.value
  #expect(provider.setCalls.isEmpty)
  #expect(model.macAudioStatus.snapshot != nil)

  // Shutdown cancels a fresh suspended recovery and stops observation.
  await model.panelDidAppear()
  let secondClock = SuspendedMacAudioTestClock()
  let secondProvider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  let secondFake = FakeSession()
  let secondModel = makeMacAudioModel(
    fake: secondFake,
    provider: secondProvider,
    configuration: MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(500), timeout: .seconds(8)),
    macClock: secondClock
  )
  try await waitForMacAudioModelMirrored(secondModel)
  await secondModel.panelDidAppear()
  let secondTask = Task { await secondModel.useThisMac() }
  await secondClock.waitForSleepStarted()
  try await waitUntil("second recovering") { secondModel.macAudioStatus.isRecovering }
  await secondModel.shutdown()
  await secondTask.value
  #expect(secondModel.macAudioStatus.isRecovering == false)
  #expect(secondProvider.listenerCount == 0)
  #expect(secondProvider.setCalls.isEmpty)
  await model.shutdown()
  await fake.finish()
  await secondFake.finish()
}

@MainActor
@Test func productChangeAndReconnectCancelInFlightRecoveryWithoutWrites() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  let clock = SuspendedMacAudioTestClock()
  let fake = FakeSession()
  let model = makeMacAudioModel(
    fake: fake,
    provider: provider,
    configuration: MacAudioRecoveryConfiguration(
      pollInterval: .milliseconds(500), timeout: .seconds(8)),
    macClock: clock
  )
  try await waitForMacAudioModelMirrored(model)
  await emitReadyForMacAudio(fake, productID: 0x4066, generation: 1)
  try await waitUntil("ready and audio refresh started") {
    if case .ready = model.state {
      return !model.isRefreshingAudioSources && !model.audioSourcesStatus.metadataPassInProgress
    }
    return false
  }
  try await Task.sleep(for: .milliseconds(10))

  let task = Task { await model.useThisMac() }
  await clock.waitForSleepStarted()
  try await waitUntil("recovering") { model.macAudioStatus.isRecovering }

  // Product change / new ready generation cancels the old recovery.
  await emitReadyForMacAudio(fake, productID: 0x4082, generation: 2)
  try await waitUntil("recovery cancelled by product change") {
    !model.macAudioStatus.isRecovering
  }
  await task.value
  #expect(provider.setCalls.isEmpty)
  #expect(model.macAudioStatus.recoveryResult == nil)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func panelOpenRefreshObservesCoreAudioChangesAndStopsOnClose() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers], defaultOutputID: descriptorID(1))
  let fake = FakeSession()
  let model = makeMacAudioModel(fake: fake, provider: provider)
  try await waitForMacAudioModelMirrored(model)

  // No CoreAudio calls at launch before the panel uses it.
  #expect(provider.enumerationCount == 0)
  #expect(provider.listenerCount == 0)
  await model.panelDidAppear()
  #expect(provider.listenerCount == 1)
  #expect(model.macAudioStatus.snapshot?.defaultOutputName == "MacBook Pro Speakers")
  #expect(model.audioSources.macAudio?.isMissing == true)

  provider.setDevices([builtinSpeakers, boseOutput])
  provider.setDefaultOutputID(descriptorID(2))
  provider.emitChange()
  try await waitUntil("change callback refreshed snapshot") {
    model.macAudioStatus.snapshot?.isUsingBoseOutput == true
  }
  #expect(model.audioSources.macAudio?.stateText == "Using This Mac")

  await model.panelDidDisappear()
  #expect(provider.listenerCount == 0)
  let countAfterClose = provider.enumerationCount
  provider.setDefaultOutputID(descriptorID(1))
  provider.emitChange()
  await Task.yield()
  #expect(provider.enumerationCount == countAfterClose)
  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func pairingSourceRefreshAlsoRefreshesReadOnlyMacAudio() async throws {
  let provider = FakeAudioDeviceProvider(
    devices: [builtinSpeakers, boseOutput], defaultOutputID: descriptorID(1))
  let fake = FakeSession()
  let model = makeMacAudioModel(fake: fake, provider: provider)
  try await waitForMacAudioModelMirrored(model)
  await emitReadyForMacAudio(fake)
  try await waitUntil("ready audio refresh settled") {
    if case .ready = model.state {
      return !model.isRefreshingAudioSources && !model.audioSourcesStatus.metadataPassInProgress
    }
    return false
  }
  try await Task.sleep(for: .milliseconds(10))
  #expect(model.macAudioStatus.snapshot == nil)

  await model.startPairing()
  #expect(model.macAudioStatus.snapshot != nil)
  #expect(model.macAudioStatus.snapshot?.defaultOutputName == "MacBook Pro Speakers")
  #expect(provider.setCalls.isEmpty)
  await model.shutdown()
  await fake.finish()
}
