import BmapCore
import BmapSession
import Foundation

// MARK: - App Intents / hotkey backend

extension AppModel: AutomationBackend {
  var automationConnection: AutomationConnectionStatus {
    if isQuitting { return .quitting }
    switch state {
    case .ready: return .ready
    case .connecting, .reconnecting: return .connecting
    case .idle, .unavailable, .failed: return .notConnected
    }
  }

  var automationDeviceName: String? {
    guard case .ready(let info) = state else { return nil }
    let modelName = info.model.description
    let advertised = DeviceNameFormatter.normalized(info.diagnostics.advertisedName)
    let fullName = advertised ?? modelName
    return DeviceNameFormatter.format(fullName, fallback: modelName)
  }

  var automationConfirmedMode: ListeningMode? {
    listeningModeStatus.mode
  }

  var automationModeIsFresh: Bool {
    guard !isQuitting, case .ready = state else { return false }
    return !listeningModeStatus.isStale && listeningModeStatus.failure == nil
      && listeningModeStatus.switchFailure == nil && listeningModeStatus.mode != nil
  }

  var automationModeSwitchFailure: String? {
    listeningModeStatus.switchFailure?.failure.description
      ?? listeningModeStatus.failure?.description
  }

  func automationRefreshMode() async {
    await refreshMode()
  }

  func automationSwitchMode(_ preset: ListeningModePreset) async {
    await selectListeningMode(preset, announce: false)
  }

  var automationImmersiveAvailability: AutomationImmersiveAvailability {
    guard !isQuitting, case .ready = state, let capabilities else {
      return .notInImmersion
    }
    guard capabilities.immersivePath != .none else { return .unsupportedPath }
    guard capabilities.supportsImmersiveWrites else { return .writesDisabled }
    guard !listeningModeStatus.isStale, listeningModeStatus.failure == nil,
      let mode = listeningModeStatus.mode,
      mode == .immersion || mode == .liveModified,
      !immersiveAudioStatus.isStale, immersiveAudioStatus.failure == nil,
      !immersiveAudioStatus.isSetting,
      let spatial = immersiveAudioStatus.confirmedSpatial
    else {
      return .notInImmersion
    }
    return .available(active: ImmersiveSpatialTarget(setting: spatial))
  }

  var automationImmersiveSetFailure: String? {
    immersiveAudioStatus.setFailure?.failure.description
      ?? immersiveAudioStatus.failure?.description
  }

  func automationSetImmersive(_ target: ImmersiveSpatialTarget) async {
    await setImmersive(target)
  }

  var automationCustomEQPresets: [CustomEQPreset] { customEQPresets }

  var automationEQStatus: EQStatus { eqStatus }

  var automationEQSetFailure: String? {
    eqStatus.setFailure?.failure.description ?? eqStatus.failure?.description
  }

  func automationApplyEQPreset(_ preset: EQPreset) async {
    await setEQPreset(preset)
  }

  var automationBatterySnapshot: AutomationBatterySnapshot {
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
    let percentage: Int? =
      connected && !battery.isStale && battery.failure == nil
      ? battery.percent.map(Int.init) : nil
    let reason = battery.failure?.description
    return AutomationBatterySnapshot(
      deviceName: deviceName,
      isConnected: connected,
      percentage: percentage,
      unavailableReason: reason
    )
  }

  func automationRefreshBattery() async {
    await refreshBattery()
  }

  var automationRules: [ContextRule] { rules }

  var automationRuleStoreError: String? { ruleStoreError }

  func automationSetRuleEnabled(id: UUID, enabled: Bool) -> Bool {
    guard rules.contains(where: { $0.id == id }) else { return false }
    setRuleEnabled(id: id, enabled: enabled)
    return ruleStoreError == nil && rules.first(where: { $0.id == id })?.enabled == enabled
  }

  func automationRunRule(id: UUID) async -> AutomationRuleRunOutcome {
    switch await ruleEngine.runRuleNow(id: id) {
    case .applied:
      return .applied
    case .skippedAlreadySatisfied:
      return .skippedAlreadySatisfied
    case .failed(let detail):
      return .failed(detail)
    }
  }

  func automationShowPanel() async {
    automationRequestPanelShow()
  }
}

// MARK: - Hotkeys UI state / persistence / actions

extension AppModel {
  var hotkeysPresentation: HotkeysPresentation {
    HotkeysPresentation.make(
      configuration: hotkeyConfiguration,
      statuses: hotkeyRegistrationStatuses,
      recordingAction: recordingHotkeyAction,
      storeError: hotkeyStoreError,
      actionError: hotkeyActionError
    )
  }

  func setHotkeysPresented(_ presented: Bool) {
    showingHotkeys = presented
    if !presented {
      recordingHotkeyAction = nil
    }
  }

  func showHotkeys() {
    showingHotkeys = true
  }

  func dismissHotkeys() {
    showingHotkeys = false
    recordingHotkeyAction = nil
  }

  func beginHotkeyRecording(_ action: HotkeyAction) {
    guard !isQuitting else { return }
    recordingHotkeyAction = action
    hotkeyActionError = nil
  }

  func cancelHotkeyRecording() {
    recordingHotkeyAction = nil
  }

  func setHotkeysEnabled(_ enabled: Bool) {
    guard !isQuitting else { return }
    var updated = hotkeyConfiguration
    updated.isEnabled = enabled
    applyHotkeyConfiguration(updated)
  }

  func resetHotkeyDefaults() {
    guard !isQuitting else { return }
    var updated = HotkeyConfiguration.defaults
    updated.isEnabled = hotkeyConfiguration.isEnabled
    recordingHotkeyAction = nil
    applyHotkeyConfiguration(updated)
  }

  func setHotkey(_ action: HotkeyAction, shortcut: HotkeyShortcut) {
    guard !isQuitting else { return }
    if let conflict = hotkeyConfiguration.conflict(for: shortcut, excluding: action) {
      hotkeyActionError = L10n.hotkeysConflict(
        shortcut: shortcut.displayString,
        action: HotkeysPresentation.title(for: conflict))
      recordingHotkeyAction = nil
      return
    }
    var updated = hotkeyConfiguration
    updated.setShortcut(shortcut, for: action)
    recordingHotkeyAction = nil
    applyHotkeyConfiguration(updated)
  }

  func clearHotkey(_ action: HotkeyAction) {
    guard !isQuitting else { return }
    var updated = hotkeyConfiguration
    updated.setShortcut(nil, for: action)
    recordingHotkeyAction = nil
    hotkeyActionError = nil
    applyHotkeyConfiguration(updated)
  }

  /// Called by the Hotkeys sheet key monitor with a normalized key code and
  /// modifier set. Validates into a `HotkeyShortcut`; invalid combinations
  /// surface an error instead of being silently ignored.
  func captureHotkey(keyCode: UInt32, modifiers: HotkeyModifiers) {
    guard let action = recordingHotkeyAction else { return }
    if let error = HotkeyShortcut.validationError(keyCode: keyCode, modifiers: modifiers) {
      hotkeyActionError = error.errorDescription
      recordingHotkeyAction = nil
      return
    }
    guard let shortcut = HotkeyShortcut(keyCode: keyCode, modifiers: modifiers) else {
      hotkeyActionError = L10n.hotkeysErrorInvalidKey
      recordingHotkeyAction = nil
      return
    }
    setHotkey(action, shortcut: shortcut)
  }

  private func applyHotkeyConfiguration(_ updated: HotkeyConfiguration) {
    hotkeyConfiguration = updated
    hotkeyActionError = nil
    do {
      try hotkeyStore.save(updated)
      hotkeyStoreError = nil
    } catch {
      hotkeyStoreError = L10n.hotkeysStoreSaveFailed(String(describing: error))
    }
    let report = hotkeyManager.apply(updated)
    hotkeyRegistrationStatuses = report.statuses
    for (action, error) in report.failures {
      logURL("Hotkey \(action.rawValue) unavailable: \(error)")
    }
  }

  /// Invoked by the Carbon registrar callback through `HotkeyManager`; every
  /// action goes through the same validated/confirmed automation path used by
  /// App Intents and URLs.
  func handleHotkeyAction(_ action: HotkeyAction) async {
    guard !isQuitting else { return }
    let controller = makeAutomationController()
    do {
      let result: AutomationActionResult
      switch action {
      case .quiet:
        result = try await controller.setListeningMode(.quiet)
      case .aware:
        result = try await controller.setListeningMode(.aware)
      case .immersion:
        result = try await controller.setListeningMode(.immersion)
      case .cycle:
        result = try await controller.cycleListeningMode()
      }
      logURL("Hotkey \(action.rawValue): \(result.message)")
    } catch {
      logURL("Hotkey \(action.rawValue) failed: \(error.localizedDescription)")
    }
  }
}
