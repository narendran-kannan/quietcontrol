import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private let audioTestDate = Date(timeIntervalSince1970: 1_700_000_000)

private func audioAddress(_ suffix: UInt8) throws -> DeviceAddress {
  try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
}

@MainActor
private func emitReadyAudio(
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

@MainActor
private func makeAudioModel(
  fake: FakeSession,
  clock: any BmapClock = VirtualClock(),
  batteryDebounce: Duration = .seconds(3600),
  now: @escaping @Sendable () -> Date = { audioTestDate }
) -> AppModel {
  AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    clock: clock,
    batteryDebounce: batteryDebounce,
    now: now
  )
}

private func host(
  _ address: DeviceAddress,
  name: String? = nil,
  connected: Bool = false,
  connectionKnown: Bool = false,
  active: Bool = false,
  thisMac: Bool = false,
  flags: UInt8 = 0,
  metadataState: HostMetadataState = .loading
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

private func snapshot(
  remembered: [RememberedHost],
  activeAddress: DeviceAddress? = nil,
  activeAddresses: [DeviceAddress] = [],
  auxiliaryActive: Bool = false,
  thisMacAddress: DeviceAddress? = nil,
  activeReported: Bool = true,
  lastUpdated: Date = audioTestDate,
  hostListFailure: AudioSourcesFailure? = nil,
  activeSourceFailure: AudioSourcesFailure? = nil,
  localAddressFailure: AudioSourcesFailure? = nil
) -> AudioSourcesSnapshot {
  AudioSourcesSnapshot(
    remembered: remembered,
    activeAddress: activeAddress,
    activeAddresses: activeAddresses,
    auxiliaryActive: auxiliaryActive,
    thisMacAddress: thisMacAddress,
    activeReported: activeReported,
    lastUpdated: lastUpdated,
    hostListFailure: hostListFailure,
    activeSourceFailure: activeSourceFailure,
    localAddressFailure: localAddressFailure
  )
}

private func metadataResult(
  address: DeviceAddress,
  name: String?,
  linked: Bool,
  flags: UInt8? = nil,
  generation: UInt64
) throws -> HostMetadataReadResult {
  let status = flags ?? (linked ? 0x01 : 0x00)
  let nameBytes = name.map { Array($0.utf8) } ?? []
  let info = try HostInfo(payload: address.bytes + [status, 0x00, 0x00] + nameBytes)
  return HostMetadataReadResult(
    address: address,
    info: info,
    rawPayload: info.rawPayload,
    connectionGeneration: generation
  )
}

@MainActor
private func waitForAudioFast(_ model: AppModel, timeout: Duration = .seconds(30)) async throws {
  try await waitUntil("audio fast snapshot", timeout: timeout) {
    model.audioSourcesStatus.snapshot != nil
      && !model.audioSourcesStatus.isStale
      && !model.isRefreshingAudioSources
  }
}

@MainActor
private func waitAsyncAudio(
  _ description: String,
  timeout: Duration = .seconds(30),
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
@Test func fastPassPaintsBeforeMetadataAndMetadataUpdatesMergeInCanonicalOrder() async throws {
  let phone = try audioAddress(0x01)
  let mac = try audioAddress(0x02)
  let tablet = try audioAddress(0x03)
  let fake = FakeSession()
  let model = makeAudioModel(fake: fake)
  try await waitUntil("idle mirrored") { model.state == .idle }
  #expect(model.audioSources.isUnavailable)
  #expect(model.audioSources.rows.isEmpty)

  await fake.setHostMetadataReadsManual(true)
  let initial = snapshot(
    remembered: [
      host(phone, active: true),
      host(mac, thisMac: true),
      host(tablet),
    ],
    activeAddress: phone,
    activeAddresses: [phone, tablet],
    thisMacAddress: mac
  )
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: initial, connectionGeneration: 1)))
  await emitReadyAudio(fake, generation: 1)
  try await waitForAudioFast(model)

  // Fast pass paints all remembered rows before any 4.5 metadata arrives.
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [phone, mac, tablet])
  #expect(model.audioSourcesStatus.lastUpdated == audioTestDate)
  #expect(model.audioSources.rows.map(\.address) == [phone, mac, tablet])
  #expect(model.audioSources.rows.allSatisfy { $0.isMetadataLoading })
  #expect(model.audioSources.rows[0].isActive)
  #expect(model.audioSources.rows[1].isThisMac)
  #expect(model.audioSources.rows[0].displayName == phone.description)
  #expect(model.audioSources.rows[0].badges.map(\.accessibilityIdentifier) == [
    "audioSources.activeBadge",
  ])
  #expect(model.audioSources.rows[1].badges.map(\.accessibilityIdentifier) == [
    "audioSources.remembered",
    "audioSources.thisMac",
  ])
  #expect(model.audioSources.activeSummaryText == "Playing on \(phone.description)")
  #expect(model.audioSources.activeSummaryIdentifier == "audioSources.active")
  #expect(model.audioSources.metadataLoadingText == "Loading device details…")
  #expect(model.audioSources.metadataLoadingIdentifier == "audioSources.metadataLoading")
  #expect(model.audioSources.refresh.accessibilityIdentifier == "audioSources.refreshButton")
  #expect(model.audioSources.accessibilityIdentifier == "section.audioSources")

  // Metadata pass is sequential and starts with the first canonical host.
  try await waitAsyncAudio("first metadata request pending") {
    await fake.pendingHostMetadataCount() == 1
  }
  #expect(await fake.requestedHostMetadataAddresses() == [phone])
  #expect(model.audioSourcesStatus.metadataPassInProgress)
  #expect(model.audioSources.rows[0].metadataIdentifier == "audioSources.metadataLoading.\(phone.description)")
  #expect(model.audioSources.rows[0].metadataText == "Loading name…")

  let phoneResult = try metadataResult(
    address: phone, name: "Synthetic Phone", linked: true, generation: 1)
  #expect(await fake.resolveNextPendingHostMetadata(.success(phoneResult)))
  try await waitUntil("phone metadata merged") {
    model.audioSourcesStatus.snapshot?.remembered.first?.isMetadataLoaded == true
  }
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [phone, mac, tablet])
  #expect(model.audioSources.rows[0].displayName == "Synthetic Phone")
  #expect(model.audioSources.rows[0].isConnected)
  #expect(model.audioSources.rows[0].badges.map(\.accessibilityIdentifier) == [
    "audioSources.activeBadge",
    "audioSources.connected",
  ])
  #expect(model.audioSources.activeSummaryText == "Playing on Synthetic Phone")

  // Next metadata request is the second canonical host (mac).
  try await waitAsyncAudio("second metadata request pending") {
    await fake.pendingHostMetadataCount() == 1
  }
  #expect(await fake.requestedHostMetadataAddresses() == [phone, mac])
  let macResult = try metadataResult(
    address: mac, name: "Synthetic Mac", linked: true, generation: 1)
  #expect(await fake.resolveNextPendingHostMetadata(.success(macResult)))
  try await waitUntil("mac metadata merged") {
    model.audioSourcesStatus.snapshot?.remembered.count { $0.isMetadataLoaded } == 2
  }
  #expect(model.audioSources.rows[1].displayName == "Synthetic Mac")
  #expect(model.audioSources.rows[1].isThisMac)
  #expect(model.audioSources.rows[1].isConnected)

  // Third metadata fails (unsupported): host stays present with failed state.
  try await waitAsyncAudio("third metadata request pending") {
    await fake.pendingHostMetadataCount() == 1
  }
  #expect(await fake.requestedHostMetadataAddresses() == [phone, mac, tablet])
  #expect(await fake.resolveNextPendingHostMetadata(.failure(.unsupported)))
  try await waitUntil("metadata pass finished") {
    !model.audioSourcesStatus.metadataPassInProgress
      && model.audioSourcesStatus.snapshot?.remembered.last?.isMetadataFailed == true
  }
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [phone, mac, tablet])
  #expect(model.audioSources.rows.last?.displayName == tablet.description)
  #expect(model.audioSources.rows.last?.metadataText == "Details unavailable")
  #expect(model.audioSources.rows.last?.metadataIdentifier == "audioSources.metadataFailed.\(tablet.description)")
  #expect(model.audioSources.metadataLoadingText == nil)

  // Read-only: no mode/EQ/immersive write methods were invoked.
  #expect(await fake.count(of: "selectMode") == 0)
  #expect(await fake.count(of: "setEQBand") == 0)
  #expect(await fake.count(of: "applyEQ") == 0)
  #expect(await fake.count(of: "setImmersive") == 0)
  #expect(await fake.count(of: "readHostMetadata") == 3)
  await fake.finish()
}

@MainActor
@Test func refreshSupersedesMetadataPassCancelsPendingReadsAndAppliesNewFastResult() async throws {
  let phone = try audioAddress(0x01)
  let mac = try audioAddress(0x02)
  let tablet = try audioAddress(0x03)
  let fake = FakeSession()
  let model = makeAudioModel(fake: fake)
  try await waitUntil("idle mirrored") { model.state == .idle }
  await fake.setHostMetadataReadsManual(true)

  let initial = snapshot(
    remembered: [host(phone, active: true), host(mac), host(tablet)],
    activeAddress: phone,
    thisMacAddress: mac
  )
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: initial, connectionGeneration: 1)))
  await emitReadyAudio(fake, generation: 1)
  try await waitForAudioFast(model)
  try await waitAsyncAudio("initial metadata pending") {
    await fake.pendingHostMetadataCount() == 1
  }

  // A new refresh supersedes the old metadata pass and cancels its in-flight
  // 4.5 request.
  await fake.setAudioSourcesFastManual(true)
  let refreshTask = Task { await model.refreshAudioSources() }
  try await waitAsyncAudio("new fast pass pending") {
    await fake.pendingAudioSourcesFastCount() == 1
  }
  try await waitAsyncAudio("old metadata cancelled") {
    await fake.pendingHostMetadataCount() == 0
  }
  #expect(model.audioSourcesStatus.metadataPassInProgress == false)

  let refreshed = snapshot(
    remembered: [host(phone), host(mac, thisMac: true), host(tablet, active: true)],
    activeAddress: tablet,
    activeAddresses: [tablet],
    thisMacAddress: mac,
    lastUpdated: audioTestDate.addingTimeInterval(5)
  )
  #expect(await fake.resolveNextPendingAudioSourcesFast(
    .success(AudioSourcesFastResult(snapshot: refreshed, connectionGeneration: 1))))
  await refreshTask.value
  #expect(!model.isRefreshingAudioSources)
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [phone, mac, tablet])
  #expect(model.audioSourcesStatus.snapshot?.remembered.first(where: { $0.address == tablet })?.isActive == true)
  #expect(model.audioSourcesStatus.snapshot?.remembered.first(where: { $0.address == phone })?.isActive == false)
  #expect(model.audioSourcesStatus.snapshot?.activeAddress == tablet)

  // New metadata pass was restarted in canonical order.
  try await waitAsyncAudio("new metadata pending") {
    await fake.pendingHostMetadataCount() == 1
  }
  #expect(await fake.requestedHostMetadataAddresses().suffix(1) == [phone])
  let refreshedPhoneResult = try metadataResult(
    address: phone, name: "Synthetic Phone", linked: false, generation: 1)
  #expect(await fake.resolveNextPendingHostMetadata(.success(refreshedPhoneResult)))
  try await waitUntil("new metadata merged") {
    model.audioSourcesStatus.snapshot?.remembered.first?.name == "Synthetic Phone"
  }
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [phone, mac, tablet])
  await fake.finish()
}

@MainActor
@Test func panelCloseCancelsMetadataAndReconnectStaleFastResultIsIgnored() async throws {
  let phone = try audioAddress(0x01)
  let mac = try audioAddress(0x02)
  let fake = FakeSession()
  let model = makeAudioModel(fake: fake)
  try await waitUntil("idle mirrored") { model.state == .idle }
  await fake.setHostMetadataReadsManual(true)

  let first = snapshot(
    remembered: [host(phone, active: true), host(mac)],
    activeAddress: phone,
    thisMacAddress: mac
  )
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: first, connectionGeneration: 1)))
  await emitReadyAudio(fake, generation: 1)
  try await waitForAudioFast(model)
  try await waitAsyncAudio("metadata pending before close") {
    await fake.pendingHostMetadataCount() == 1
  }

  await model.panelDidAppear()
  await model.panelDidDisappear()
  try await waitAsyncAudio("metadata cancelled on panel close") {
    await fake.pendingHostMetadataCount() == 0
  }
  #expect(model.audioSourcesStatus.metadataPassInProgress == false)
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [phone, mac])

  // Start a refresh on generation 1, then reconnect to generation 2 before it
  // resolves; the stale generation-1 fast result must be ignored.
  await fake.setAudioSourcesFastManual(true)
  let staleTask = Task { await model.refreshAudioSources() }
  try await waitAsyncAudio("generation-1 fast pending") {
    await fake.pendingAudioSourcesFastCount() == 1
  }
  await emitReadyAudio(fake, generation: 2)
  try await waitUntil("generation 2 mirrored") {
    if case .ready = model.state, model.audioSourcesStatus.isStale || model.audioSourcesStatus.isEmpty {
      return true
    }
    return false
  }
  let staleSnapshot = snapshot(
    remembered: [host(phone, active: true)],
    activeAddress: phone,
    lastUpdated: audioTestDate.addingTimeInterval(1)
  )
  #expect(await fake.resolveNextPendingAudioSourcesFast(
    .success(AudioSourcesFastResult(snapshot: staleSnapshot, connectionGeneration: 1))))
  try await waitAsyncAudio("new generation fast pending") {
    await fake.pendingAudioSourcesFastCount() == 1
  }
  let freshSnapshot = snapshot(
    remembered: [host(mac, active: true)],
    activeAddress: mac,
    lastUpdated: audioTestDate.addingTimeInterval(2)
  )
  #expect(await fake.resolveNextPendingAudioSourcesFast(
    .success(AudioSourcesFastResult(snapshot: freshSnapshot, connectionGeneration: 2))))
  await staleTask.value
  try await waitUntil("fresh generation snapshot applied") {
    model.audioSourcesStatus.snapshot?.activeAddress == mac
      && !model.audioSourcesStatus.isStale
  }
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [mac])
  await fake.finish()
}

@MainActor
@Test func partialFailureTimeoutUnsupportedRecoveryAndDisconnectStates() async throws {
  let phone = try audioAddress(0x01)
  let fake = FakeSession()
  let model = makeAudioModel(fake: fake)
  try await waitUntil("idle mirrored") { model.state == .idle }

  // Partial failure: host list failed, active unsupported, local unsupported;
  // panel still paints status/issues and honest unreported active state.
  let partial = snapshot(
    remembered: [],
    activeReported: false,
    hostListFailure: .timeout,
    activeSourceFailure: .unsupported,
    localAddressFailure: .unsupported
  )
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: partial, connectionGeneration: 1)))
  await emitReadyAudio(fake, generation: 1)
  try await waitForAudioFast(model)
  #expect(!model.audioSources.isUnavailable)
  #expect(model.audioSources.activeSummaryText == "Active stream not reported")
  #expect(model.audioSources.activeSummaryIdentifier == "audioSources.active")
  #expect(model.audioSources.issues.map(\.accessibilityIdentifier) == [
    "audioSources.error.hostList",
    "audioSources.error.activeSource",
  ])
  #expect(model.audioSources.issues.first?.message == "Couldn't load remembered sources.")
  #expect(model.audioSources.refresh.isEnabled)

  // Whole fast-pass timeout marks retained snapshot stale with error copy.
  await fake.enqueueAudioSourcesFastOutcome(.failure(.timeout))
  await model.refreshAudioSources()
  #expect(model.audioSourcesStatus.isStale)
  #expect(model.audioSourcesStatus.failure == .timeout)
  #expect(model.audioSources.statusText == "Couldn't read audio sources. Try again.")
  #expect(model.audioSources.statusIdentifier == "audioSources.error")
  #expect(model.audioSources.refresh.isEnabled)

  // Whole-pass unsupported disables refresh and shows unavailable copy.
  await fake.enqueueAudioSourcesFastOutcome(.failure(.unsupported))
  await model.refreshAudioSources()
  #expect(model.audioSourcesStatus.isUnsupported)
  #expect(model.audioSources.isUnsupported)
  #expect(model.audioSources.statusText == "Audio sources are not supported on this device.")
  #expect(!model.audioSources.refresh.isEnabled)

  // Recover with a fresh snapshot showing no active source.
  let noneSnapshot = snapshot(
    remembered: [host(phone)],
    thisMacAddress: nil,
    activeReported: true
  )
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: noneSnapshot, connectionGeneration: 1)))
  await model.refreshAudioSources()
  try await waitUntil("recovered audio snapshot") {
    !model.audioSourcesStatus.isStale && model.audioSourcesStatus.snapshot?.remembered.count == 1
  }
  #expect(model.audioSources.activeSummaryText == "No active source")
  #expect(model.audioSources.refresh.isEnabled)

  // Disconnect marks retained rows stale and disables refresh while not ready.
  await model.disconnect()
  await fake.emit(state: .idle, connectionGeneration: 0)
  try await waitUntil("disconnected state mirrored") { model.state == .idle }
  #expect(model.audioSourcesStatus.isStale)
  #expect(model.audioSources.rows.count == 1)
  #expect(model.audioSources.statusText == "Audio sources may be out of date.")
  #expect(!model.audioSources.refresh.isEnabled)
  await fake.finish()
}

@MainActor
@Test func metadataFailureKeepsHostAndProductChangeClearsRetainedSources() async throws {
  let phone = try audioAddress(0x01)
  let tablet = try audioAddress(0x03)
  let fake = FakeSession()
  let model = makeAudioModel(fake: fake)
  try await waitUntil("idle mirrored") { model.state == .idle }

  let first = snapshot(
    remembered: [host(phone, active: true), host(tablet)],
    activeAddress: phone,
    thisMacAddress: nil
  )
  await fake.enqueueAudioSourcesFastOutcome(
    .success(AudioSourcesFastResult(snapshot: first, connectionGeneration: 1)))
  await fake.enqueueHostMetadataOutcome(
    .failure(.timeout), for: phone)
  await fake.enqueueHostMetadataOutcome(
    .success(try metadataResult(address: tablet, name: "Synthetic Tablet", linked: true, generation: 1)),
    for: tablet)
  await emitReadyAudio(fake, generation: 1)
  try await waitForAudioFast(model)
  try await waitUntil("metadata pass completes with one failure") {
    !model.audioSourcesStatus.metadataPassInProgress
      && model.audioSourcesStatus.snapshot?.remembered.allSatisfy { !$0.isMetadataLoading } == true
  }
  #expect(model.audioSourcesStatus.snapshot?.remembered.map(\.address) == [phone, tablet])
  #expect(model.audioSourcesStatus.snapshot?.remembered.first?.isMetadataFailed == true)
  #expect(model.audioSourcesStatus.snapshot?.remembered.first?.metadataFailure == .timeout)
  #expect(model.audioSourcesStatus.snapshot?.remembered.last?.isMetadataLoaded == true)
  #expect(model.audioSourcesStatus.snapshot?.remembered.last?.name == "Synthetic Tablet")

  // Product change clears retained sources even before the new fast pass lands.
  await fake.setAudioSourcesFastManual(true)
  await emitReadyAudio(fake, productID: 0x4082, generation: 2)
  try await waitAsyncAudio("new product fast pending") {
    await fake.pendingAudioSourcesFastCount() == 1
  }
  #expect(model.audioSourcesStatus.snapshot == nil)
  #expect(!model.audioSourcesStatus.isUnsupported)
  #expect(model.audioSourcesStatus.failure == nil)

  let empty = snapshot(remembered: [], activeReported: true, lastUpdated: audioTestDate)
  #expect(await fake.resolveNextPendingAudioSourcesFast(
    .success(AudioSourcesFastResult(snapshot: empty, connectionGeneration: 2))))
  try await waitUntil("new product snapshot applied") {
    model.audioSourcesStatus.snapshot != nil && !model.isRefreshingAudioSources
  }
  #expect(model.audioSourcesStatus.snapshot?.remembered.isEmpty == true)
  #expect(model.audioSources.emptyText == "No remembered sources")
  #expect(model.audioSources.emptyIdentifier == "audioSources.empty")
  await fake.finish()
}
