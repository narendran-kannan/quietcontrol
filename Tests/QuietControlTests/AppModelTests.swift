import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

@MainActor
@Test func retryInvokesSessionAndIsDisabledDuringActiveAttempts() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: {}
  )

  #expect(model.canRetry)
  await model.retry()
  #expect(await fake.count(of: "retryNow") == 1)

  await fake.emit(state: .connecting)
  try await waitUntil("model mirrors connecting") { model.state == .connecting }
  #expect(model.canRetry == false)
  await model.retry()
  #expect(await fake.count(of: "retryNow") == 1)

  await fake.emit(state: .reconnecting(attempt: 2))
  try await waitUntil("model mirrors reconnecting") {
    model.state == .reconnecting(attempt: 2)
  }
  #expect(model.canRetry == false)
  await model.retry()
  #expect(await fake.count(of: "retryNow") == 1)

  await fake.emit(state: .unavailable(.bluetoothOff))
  try await waitUntil("model mirrors unavailable") {
    model.state == .unavailable(.bluetoothOff)
  }
  #expect(model.canRetry)
  await model.retry()
  #expect(await fake.count(of: "retryNow") == 2)

  await fake.emit(state: .failed(.connectionFailed("boom")))
  try await waitUntil("model mirrors failed") {
    model.state == .failed(.connectionFailed("boom"))
  }
  #expect(model.canRetry)
  await model.retry()
  #expect(await fake.count(of: "retryNow") == 3)
  await fake.finish()
}

@MainActor
@Test func openBluetoothSettingsUsesExpectedURLScheme() async throws {
  let opener = FakeURLOpener()
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: opener,
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: {}
  )

  model.openBluetoothSettings()
  #expect(
    opener.openedURLs.map(\.absoluteString)
      == ["x-apple.systempreferences:com.apple.BluetoothSettings"]
  )

  model.openRepository()
  model.openDocumentation()
  model.openIssues()
  #expect(
    opener.openedURLs.dropFirst().map(\.absoluteString)
      == [
        "https://github.com/narendran-kannan/quietcontrol",
        "https://github.com/narendran-kannan/quietcontrol/tree/main/docs",
        "https://github.com/narendran-kannan/quietcontrol/issues",
      ]
  )
  await fake.finish()
}

@MainActor
@Test func panelLifecycleCallsPanelDidOpenAndPanelDidCloseHooks() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: {}
  )

  #expect(model.panelOpen == false)
  await model.panelDidAppear()
  #expect(model.panelOpen)
  #expect(await fake.recordedCalls() == ["panelDidOpen"])

  await model.panelDidDisappear()
  #expect(model.panelOpen == false)
  #expect(await fake.recordedCalls() == ["panelDidOpen", "panelDidClose"])
  // Closing the panel only notifies the session; the 45 s idle-release policy
  // belongs to HeadphoneSession, not an immediate teardown call from the UI.
  #expect(await fake.count(of: "deactivate") == 0)
  #expect(await fake.count(of: "shutdown") == 0)
  await fake.finish()
}

@MainActor
@Test func appActivationRetriesBluetoothStatesAndPanelOpenFailures() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: {}
  )

  // Launch activation while idle and panel closed is a no-op.
  await model.appDidBecomeActive()
  #expect(await fake.count(of: "retryNow") == 0)
  #expect(await fake.count(of: "activate") == 0)

  // Returning from Settings with Bluetooth off/unauthorized retries eagerly.
  await fake.emit(state: .unavailable(.bluetoothUnauthorized))
  try await waitUntil("model mirrors unauthorized") {
    model.state == .unavailable(.bluetoothUnauthorized)
  }
  await model.appDidBecomeActive()
  #expect(await fake.count(of: "retryNow") == 1)

  await fake.emit(state: .unavailable(.bluetoothOff))
  try await waitUntil("model mirrors bluetooth off") {
    model.state == .unavailable(.bluetoothOff)
  }
  await model.appDidBecomeActive()
  #expect(await fake.count(of: "retryNow") == 2)

  // Other stopped states only retry while the panel is open.
  await fake.emit(state: .unavailable(.headphonesNotFound))
  try await waitUntil("model mirrors not found") {
    model.state == .unavailable(.headphonesNotFound)
  }
  await model.appDidBecomeActive()
  #expect(await fake.count(of: "retryNow") == 2)

  await model.panelDidAppear()
  await model.appDidBecomeActive()
  #expect(await fake.count(of: "retryNow") == 3)

  // Connecting/ready do not trigger an extra activation.
  await fake.emit(state: .connecting)
  try await waitUntil("model mirrors connecting") { model.state == .connecting }
  await model.appDidBecomeActive()
  #expect(await fake.count(of: "retryNow") == 3)
  await fake.finish()
}

@MainActor
@Test func disconnectDeactivatesAndQuitShutsDownBeforeTerminating() async throws {
  let fake = FakeSession()
  let terminator = TerminatorRecorder()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: { terminator.terminate() }
  )

  await model.disconnect()
  #expect(await fake.recordedCalls() == ["deactivate"])
  #expect(terminator.count == 0)

  await model.quit()
  #expect(await fake.recordedCalls() == ["deactivate", "shutdown"])
  #expect(terminator.count == 1)

  // A second quit request is idempotent.
  await model.quit()
  #expect(await fake.count(of: "shutdown") == 1)
  #expect(terminator.count == 1)
}

@MainActor
@Test func appDelegateShutdownPathShutsDownSessionWithoutTerminating() async throws {
  let fake = FakeSession()
  let terminator = TerminatorRecorder()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: { terminator.terminate() }
  )

  await model.shutdown()
  #expect(await fake.recordedCalls() == ["shutdown"])
  #expect(terminator.count == 0)
}

@MainActor
@Test func sessionStateStreamAndSnapshotAreMirroredIntoAppModel() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: {}
  )
  try await waitUntil("initial idle snapshot mirrored") { model.state == .idle }

  await fake.emit(state: .connecting)
  try await waitUntil("connecting mirrored") { model.state == .connecting }
  #expect(model.deviceInfo == nil)
  #expect(model.onboarding.kind == .connecting)
  #expect(model.header.showsProgress)

  let info = DeviceInfo(
    productID: 0x4082,
    variant: 1,
    firmware: "2.0.1",
    diagnostics: LinkDiagnostics(advertisedName: "Office Headphones")
  )
  let capabilities = DeviceCapabilityResolver.resolve(
    productID: 0x4082, firmware: "2.0.1")
  await fake.emit(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    lastError: nil
  )
  try await waitUntil("ready mirrored") {
    if case .ready = model.state { return model.deviceInfo == info }
    return false
  }
  #expect(model.capabilities == capabilities)
  #expect(model.lastError == nil)
  #expect(model.onboarding.kind == .ready)
  #expect(model.header.title == "Office Headphones")
  #expect(model.header.showsDisconnect)
  #expect(model.canDisconnect)

  await fake.emit(
    state: .failed(.connectionFailed("link dropped")),
    deviceInfo: nil,
    capabilities: nil,
    lastError: .connectionFailed("link dropped")
  )
  try await waitUntil("failure mirrored") {
    model.state == .failed(.connectionFailed("link dropped"))
  }
  #expect(model.deviceInfo == nil)
  #expect(model.capabilities == nil)
  #expect(model.lastError == .connectionFailed("link dropped"))
  #expect(model.onboarding.kind == .connectionFailed)
  #expect(model.onboarding.message.contains("link dropped"))
  await fake.finish()
}

@MainActor
@Test func aboutPresentationStateAndFakeSessionFinish() async throws {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: {}
  )
  #expect(model.showingAbout == false)
  model.showAbout()
  #expect(model.showingAbout)
  model.dismissAbout()
  #expect(model.showingAbout == false)
  model.setAboutPresented(true)
  #expect(model.showingAbout)
  model.setAboutPresented(false)
  #expect(model.showingAbout == false)
  #expect(model.placeholders.count == 1)
  #expect(model.placeholders.map(\.id) == ["audioSources"])
  await fake.finish()
}

@MainActor
@Test func liveSessionWithVirtualHeadphoneConnectsOnPanelOpenAndShutsDownOnQuit() async throws {
  let clock = VirtualClock()
  let factory = VirtualHeadphoneConnectionFactory(clock: clock)
  let configuration = SessionConfiguration(
    probeTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600)
  )
  let session = HeadphoneSession(
    connectionFactory: factory,
    clock: clock,
    configuration: configuration,
    logger: NoopSessionLogger()
  )
  let terminator = TerminatorRecorder()
  let opener = FakeURLOpener()
  let model = AppModel(
    session: LiveHeadphoneSession(session: session),
    urlOpener: opener,
    version: AppVersion.fallback,
    about: AboutInfo.current(),
    terminator: { terminator.terminate() }
  )

  // Launching the model does not connect.
  #expect(factory.callCount == 0)
  #expect(model.state == .idle)

  await model.panelDidAppear()
  try await waitUntil("real session reaches ready through AppModel", timeout: .seconds(3)) {
    if case .ready = model.state { return true }
    return false
  }
  #expect(factory.callCount == 1)
  guard case .ready(let info) = model.state else {
    Issue.record("expected ready state, got \(model.state)")
    return
  }
  #expect(info.productID == 0x4066)
  #expect(info.firmware.contains("virtual"))
  #expect(info.diagnostics.advertisedName == "QuietComfort Ultra Demo")
  #expect(model.deviceInfo == info)
  #expect(model.capabilities?.immersivePath == .spatialAudio5_15)
  #expect(model.onboarding.kind == .ready)
  #expect(model.header.title == "QuietComfort Ultra Demo")

  await model.panelDidDisappear()
  await model.quit()
  #expect(terminator.count == 1)
  #expect(await session.state == .idle)
  #expect(terminator.count == 1)
}
