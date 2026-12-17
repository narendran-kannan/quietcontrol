import Foundation
import Testing

@testable import QuietControl

@MainActor
private final class FakeLaunchAtLoginService: LaunchAtLoginServicing {
  var status: LaunchAtLoginServiceStatus
  var registerError: Error?
  var unregisterError: Error?
  var statusAfterRegister: LaunchAtLoginServiceStatus = .enabled
  var statusAfterUnregister: LaunchAtLoginServiceStatus = .notRegistered
  var statusOnRegisterError: LaunchAtLoginServiceStatus?
  var statusOnUnregisterError: LaunchAtLoginServiceStatus?

  private(set) var registerCalls = 0
  private(set) var unregisterCalls = 0
  private(set) var openSystemSettingsCalls = 0
  var beforeRegister: (@MainActor () async -> Void)?
  var beforeUnregister: (@MainActor () async -> Void)?

  init(status: LaunchAtLoginServiceStatus = .notRegistered) {
    self.status = status
  }

  func register() async throws {
    registerCalls += 1
    if let beforeRegister {
      await beforeRegister()
    }
    if let registerError {
      if let statusOnRegisterError {
        status = statusOnRegisterError
      }
      throw registerError
    }
    status = statusAfterRegister
  }

  func unregister() async throws {
    unregisterCalls += 1
    if let beforeUnregister {
      await beforeUnregister()
    }
    if let unregisterError {
      if let statusOnUnregisterError {
        status = statusOnUnregisterError
      }
      throw unregisterError
    }
    status = statusAfterUnregister
  }

  func openSystemSettingsLoginItems() {
    openSystemSettingsCalls += 1
  }
}

@MainActor
private final class AsyncGate {
  private var continuation: CheckedContinuation<Void, Never>?

  func wait() async {
    await withCheckedContinuation { continuation in
      self.continuation = continuation
    }
  }

  func open() {
    continuation?.resume()
    continuation = nil
  }
}

private func testError(_ description: String) -> NSError {
  NSError(domain: "test.launchAtLogin", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
}

// MARK: - State mapping / presentation

@MainActor
@Test func launchAtLoginInitialStateMappingNeverRegistersOrPretendsOn() {
  let cases: [(LaunchAtLoginServiceStatus, Bool, String, Bool)] = [
    (.enabled, true, L10n.launchAtLoginStateOn, false),
    (.notRegistered, false, L10n.launchAtLoginStateOff, false),
    (.requiresApproval, false, L10n.launchAtLoginStateRequiresApproval, true),
    // `.notFound` is the normal pre-registration baseline for a packaged app
    // on macOS 26+: show off, keep the toggle usable, and offer settings.
    (.notFound, false, L10n.launchAtLoginStateOff, true),
    (.unknown, false, L10n.launchAtLoginStateUnknown, false),
  ]

  for (status, expectedOn, expectedDetail, expectedSettingsButton) in cases {
    let service = FakeLaunchAtLoginService(status: status)
    let manager = LaunchAtLoginManager(service: service)
    #expect(service.registerCalls == 0)
    #expect(service.unregisterCalls == 0)
    #expect(manager.isOn == expectedOn)
    #expect(manager.status == status)

    let presentation = manager.presentation
    #expect(presentation.isOn == expectedOn, "isOn for \(status)")
    #expect(presentation.isBusy == false)
    #expect(presentation.detailText == expectedDetail)
    #expect(presentation.errorText == nil)
    #expect(presentation.showsOpenLoginItemsButton == expectedSettingsButton)
    #expect(presentation.helpText == L10n.footerLaunchAtLoginHelp)
    #expect(presentation.accessibilityLabel.contains(expectedDetail))

    if status == .enabled {
      #expect(presentation.isToggleEnabled)
      #expect(presentation.detailText == "On")
    } else if status == .notRegistered || status == .notFound {
      #expect(presentation.isToggleEnabled)
      #expect(presentation.detailText == "Off")
    } else if status == .requiresApproval {
      #expect(presentation.isToggleEnabled)
      #expect(presentation.detailText == "Approval needed in System Settings")
    } else {
      #expect(presentation.isToggleEnabled == false)
    }
  }
  #expect(L10n.launchAtLoginStateRequiresApproval == "Approval needed in System Settings")
  #expect(L10n.launchAtLoginOpenSettingsButton == "Open Login Items Settings")
  #expect(!L10n.footerLaunchAtLoginHelp.contains("Coming soon"))
}

// MARK: - Enable / disable transitions

@MainActor
@Test func launchAtLoginEnableAndDisableUpdateFromServiceStatus() async {
  let service = FakeLaunchAtLoginService(status: .notRegistered)
  let manager = LaunchAtLoginManager(service: service)

  await manager.setEnabled(true)
  #expect(service.registerCalls == 1)
  #expect(service.unregisterCalls == 0)
  #expect(manager.status == .enabled)
  #expect(manager.isOn)
  #expect(manager.errorMessage == nil)
  #expect(manager.presentation.isOn)
  #expect(manager.presentation.detailText == "On")

  await manager.toggle()
  #expect(service.unregisterCalls == 1)
  #expect(manager.status == .notRegistered)
  #expect(!manager.isOn)
  #expect(manager.errorMessage == nil)
  #expect(manager.presentation.detailText == "Off")

  await manager.toggle()
  #expect(service.registerCalls == 2)
  #expect(manager.isOn)
}

@MainActor
@Test func launchAtLoginRegisterSuccessRequiringApprovalDoesNotPretendOn() async {
  let service = FakeLaunchAtLoginService(status: .notRegistered)
  service.statusAfterRegister = .requiresApproval
  let manager = LaunchAtLoginManager(service: service)

  await manager.setEnabled(true)
  #expect(manager.status == .requiresApproval)
  #expect(manager.isOn == false)
  #expect(manager.presentation.isOn == false)
  #expect(manager.presentation.detailText == "Approval needed in System Settings")
  #expect(manager.presentation.showsOpenLoginItemsButton)
  #expect(manager.errorMessage == nil)
}

@MainActor
@Test func launchAtLoginRegisterFailureMapsErrorAndPreservesActualStatus() async {
  let service = FakeLaunchAtLoginService(status: .notRegistered)
  service.registerError = testError("Operation not permitted")
  service.statusOnRegisterError = .requiresApproval
  let manager = LaunchAtLoginManager(service: service)

  await manager.setEnabled(true)
  #expect(service.registerCalls == 1)
  #expect(manager.status == .requiresApproval)
  #expect(manager.isOn == false)
  let errorMessage = manager.errorMessage ?? ""
  #expect(errorMessage.contains("Operation not permitted"))
  #expect(errorMessage.contains("enable Launch at Login"))
  #expect(manager.presentation.errorText == errorMessage)
  #expect(manager.presentation.isOn == false)
  #expect(manager.presentation.showsOpenLoginItemsButton)
}

@MainActor
@Test func launchAtLoginUnregisterFailureMapsErrorAndPreservesEnabledStatus() async {
  let service = FakeLaunchAtLoginService(status: .enabled)
  service.unregisterError = testError("Login item is busy")
  let manager = LaunchAtLoginManager(service: service)

  await manager.setEnabled(false)
  #expect(service.unregisterCalls == 1)
  #expect(manager.status == .enabled)
  #expect(manager.isOn)
  let errorMessage = manager.errorMessage ?? ""
  #expect(errorMessage.contains("Login item is busy"))
  #expect(errorMessage.contains("turn off Launch at Login"))
  #expect(manager.presentation.errorText == errorMessage)
  #expect(manager.presentation.isOn)
  #expect(manager.presentation.showsOpenLoginItemsButton)
}

@MainActor
@Test func launchAtLoginRefreshAndActivationPickUpExternalChanges() async {
  let service = FakeLaunchAtLoginService(status: .notRegistered)
  let manager = LaunchAtLoginManager(service: service)
  service.registerError = testError("Needs approval")
  await manager.setEnabled(true)
  #expect(manager.errorMessage != nil)

  // User approves the item in System Settings; returning to the app refreshes
  // the actual state and clears the stale error because status changed.
  service.status = .enabled
  manager.appDidBecomeActive()
  #expect(manager.status == .enabled)
  #expect(manager.isOn)
  #expect(manager.errorMessage == nil)
  #expect(manager.presentation.detailText == "On")

  service.status = .requiresApproval
  manager.refresh()
  #expect(manager.status == .requiresApproval)
  #expect(manager.isOn == false)
  #expect(manager.presentation.showsOpenLoginItemsButton)
}

@MainActor
@Test func launchAtLoginOpenLoginItemsSettingsInvokesService() {
  let service = FakeLaunchAtLoginService(status: .requiresApproval)
  let manager = LaunchAtLoginManager(service: service)
  manager.openLoginItemsSettings()
  #expect(service.openSystemSettingsCalls == 1)
}

@MainActor
@Test func launchAtLoginIsBusyDuringOperationAndIgnoresOverlappingToggles() async throws {
  let gate = AsyncGate()
  let service = FakeLaunchAtLoginService(status: .notRegistered)
  service.beforeRegister = { await gate.wait() }
  let manager = LaunchAtLoginManager(service: service)

  let enableTask = Task { await manager.setEnabled(true) }
  try await waitUntil("manager busy while registering") { manager.isBusy }
  #expect(manager.presentation.isBusy)
  #expect(manager.presentation.isToggleEnabled == false)
  #expect(manager.presentation.detailText == L10n.launchAtLoginBusy)

  // Overlapping toggle is ignored while busy: no second register/unregister.
  await manager.setEnabled(false)
  await manager.toggle()
  #expect(service.registerCalls == 1)
  #expect(service.unregisterCalls == 0)

  gate.open()
  await enableTask.value
  #expect(manager.isBusy == false)
  #expect(manager.status == .enabled)
  #expect(manager.presentation.isToggleEnabled)
  #expect(manager.presentation.detailText == "On")
}

@MainActor
@Test func launchAtLoginNotFoundBaselineAllowsRegisterAndHandlesFailure() async {
  let service = FakeLaunchAtLoginService(status: .notFound)
  let manager = LaunchAtLoginManager(service: service)
  #expect(manager.presentation.isToggleEnabled)
  #expect(manager.presentation.detailText == "Off")
  #expect(manager.presentation.showsOpenLoginItemsButton)

  await manager.setEnabled(true)
  #expect(service.registerCalls == 1)
  #expect(manager.status == .enabled)
  #expect(manager.isOn)
  #expect(manager.errorMessage == nil)

  let failing = FakeLaunchAtLoginService(status: .notFound)
  failing.registerError = testError("Operation not permitted")
  failing.statusOnRegisterError = .notFound
  let failingManager = LaunchAtLoginManager(service: failing)
  await failingManager.setEnabled(true)
  #expect(failing.registerCalls == 1)
  #expect(failingManager.status == .notFound)
  #expect(failingManager.isOn == false)
  #expect(failingManager.errorMessage?.contains("Operation not permitted") == true)
  #expect(failingManager.presentation.showsOpenLoginItemsButton)
}

@MainActor
@Test func launchAtLoginUnknownStateIgnoresEnableRequests() async {
  let service = FakeLaunchAtLoginService(status: .unknown)
  let manager = LaunchAtLoginManager(service: service)
  await manager.setEnabled(true)
  await manager.toggle()
  #expect(service.registerCalls == 0)
  #expect(service.unregisterCalls == 0)
  #expect(manager.status == .unknown)
  #expect(manager.presentation.isToggleEnabled == false)
}

// MARK: - AppModel wiring

@MainActor
@Test func appModelExposesLaunchAtLoginPresentationAndRefreshesOnActivation() async throws {
  let launchService = FakeLaunchAtLoginService(status: .notRegistered)
  let manager = LaunchAtLoginManager(service: launchService)
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    launchAtLogin: manager,
    terminator: {}
  )

  #expect(model.launchAtLoginPresentation.detailText == "Off")
  #expect(model.launchAtLoginPresentation.isOn == false)

  await model.launchAtLogin.setEnabled(true)
  #expect(launchService.registerCalls == 1)
  #expect(model.launchAtLoginPresentation.isOn)
  #expect(model.launchAtLoginPresentation.detailText == "On")

  // Returning from System Settings (app activation) refreshes actual status.
  launchService.status = .requiresApproval
  await model.appDidBecomeActive()
  #expect(model.launchAtLoginPresentation.isOn == false)
  #expect(model.launchAtLoginPresentation.detailText == "Approval needed in System Settings")
  #expect(model.launchAtLoginPresentation.showsOpenLoginItemsButton)

  // Opening the panel also refreshes read-only status.
  launchService.status = .enabled
  await model.panelDidAppear()
  #expect(model.launchAtLoginPresentation.detailText == "On")
  await model.panelDidDisappear()
  await fake.finish()
}

@MainActor
@Test func defaultTestSafeModelUsesNoopLaunchAtLoginService() async {
  let fake = FakeSession()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {}
  )
  #expect(model.launchAtLogin.status == .notRegistered)
  #expect(model.launchAtLoginPresentation.detailText == "Off")
  #expect(model.launchAtLoginPresentation.isToggleEnabled)
  await fake.finish()
}
