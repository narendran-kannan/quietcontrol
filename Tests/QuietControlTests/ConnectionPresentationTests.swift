import BmapSession
import Foundation
import Testing

@testable import QuietControl

private func makeConnectionPresentation(
  enabled: Bool = false,
  transport: TransportKind = .unknown,
  isReady: Bool = false,
  isConnecting: Bool = false,
  isQuitting: Bool = false,
  lastFailure: ClassicFallbackFailure? = nil,
  storeError: String? = nil
) -> ConnectionSettingsPresentation {
  ConnectionSettingsPresentation.make(
    settings: ConnectionSettings(classicFallbackEnabled: enabled),
    transportKind: transport,
    isReady: isReady,
    isConnecting: isConnecting,
    isQuitting: isQuitting,
    lastFallbackFailure: lastFailure,
    storeError: storeError
  )
}

@Test func connectionPresentationDefaultsOffShowsTradeoffsDiagnosticsAndDisabledExplicitAction() {
  let presentation = makeConnectionPresentation()
  #expect(presentation.title == L10n.connectionTitle)
  #expect(presentation.title != "connection.title")
  #expect(!presentation.subtitle.isEmpty)
  #expect(!presentation.toggleTitle.isEmpty)
  #expect(presentation.toggleTitle.contains("Classic fallback"))
  #expect(presentation.isFallbackEnabled == false)
  #expect(presentation.toggleStateText == L10n.connectionToggleOff)
  #expect(presentation.isToggleEnabled)
  #expect(presentation.tradeoffNote.contains("wake the headphones"))
  #expect(presentation.tradeoffNote.contains("Classic audio link"))
  #expect(presentation.tradeoffNote.contains("Bose app"))
  #expect(presentation.persistenceNote.contains("connection.json"))
  #expect(presentation.activeTransportText == L10n.connectionTransportNotActive)
  #expect(presentation.lastFallbackFailureText == L10n.connectionLastFallbackNone)
  #expect(!presentation.hasFallbackFailure)
  #expect(presentation.isConnectViaClassicEnabled == false)
  #expect(presentation.explicitNote.contains("BLE-first"))
  #expect(presentation.storeErrorText == nil)

  // Stable accessibility identifiers for UI automation/VoiceOver.
  #expect(presentation.accessibilityIdentifier == "connection.sheet")
  #expect(presentation.closeIdentifier == "connection.closeButton")
  #expect(presentation.toggleIdentifier == "connection.classicFallbackToggle")
  #expect(presentation.persistenceIdentifier == "connection.persistenceNote")
  #expect(presentation.storeErrorIdentifier == "connection.storeError")
  #expect(presentation.activeTransportIdentifier == "connection.activeTransport")
  #expect(presentation.lastFallbackFailureIdentifier == "connection.lastFallbackFailure")
  #expect(presentation.connectViaClassicIdentifier == "connection.connectViaClassicButton")
}

@Test func connectionPresentationReflectsTransportFallbackEnablementAndExplicitAction() {
  let ble = makeConnectionPresentation(enabled: true, transport: .bluetoothLE, isReady: true)
  #expect(ble.isFallbackEnabled)
  #expect(ble.toggleStateText == L10n.connectionToggleOn)
  #expect(ble.activeTransportText == L10n.connectionTransportBLE)
  #expect(ble.isConnectViaClassicEnabled)

  let rfcomm = makeConnectionPresentation(
    enabled: true, transport: .classicRFCOMM, isReady: true)
  #expect(rfcomm.activeTransportText == L10n.connectionTransportRFCOMM)
  #expect(rfcomm.isConnectViaClassicEnabled)

  let unknownReady = makeConnectionPresentation(enabled: true, transport: .unknown, isReady: true)
  #expect(unknownReady.activeTransportText == L10n.connectionTransportUnknown)

  let connecting = makeConnectionPresentation(
    enabled: true, transport: .bluetoothLE, isReady: false, isConnecting: true)
  #expect(connecting.activeTransportText == L10n.connectionTransportNotActive)
  #expect(connecting.isConnectViaClassicEnabled == false)

  let quitting = makeConnectionPresentation(
    enabled: true, transport: .bluetoothLE, isReady: true, isQuitting: true)
  #expect(quitting.isToggleEnabled == false)
  #expect(quitting.isConnectViaClassicEnabled == false)

  let storeError = makeConnectionPresentation(storeError: "bad file")
  #expect(storeError.storeErrorText == "bad file")
}

@Test func connectionPresentationDescribesTypedClassicFailuresWithClearCopy() {
  let busy = ConnectionSettingsPresentation.describe(.channelBusy)
  #expect(busy.contains("Classic channel busy"))
  #expect(busy.contains("Quit the Bose app"))
  #expect(busy.contains("Bluetooth LE"))

  let refused = ConnectionSettingsPresentation.describe(.connectionRefused("refused"))
  #expect(refused.contains("refused"))
  #expect(refused.contains("Classic connection refused"))

  let notPaired = ConnectionSettingsPresentation.describe(.notPaired)
  #expect(notPaired.contains("not paired"))
  #expect(notPaired.contains("System Settings"))

  let unavailable = ConnectionSettingsPresentation.describe(.channelUnavailable("no channel"))
  #expect(unavailable.contains("no channel"))

  let timeout = ConnectionSettingsPresentation.describe(.timeout("open"))
  #expect(timeout.contains("open"))
  #expect(timeout.contains("timed out"))

  let unavailableBT = ConnectionSettingsPresentation.describe(.unavailable("powered off"))
  #expect(unavailableBT.contains("powered off"))

  let withFailure = makeConnectionPresentation(
    enabled: true, transport: .classicRFCOMM, isReady: true, lastFailure: .channelBusy)
  #expect(withFailure.hasFallbackFailure)
  #expect(withFailure.lastFallbackFailureText == busy)

  let presentation = makeConnectionPresentation(
    enabled: true, lastFailure: .notPaired, storeError: "corrupt")
  #expect(presentation.lastFallbackFailureText.contains("not paired"))
  #expect(presentation.storeErrorText == "corrupt")
}

@Test func classicFallbackFailureMapsIntoOnboardingAndHeaderCopy() {
  let busyState = SessionState.failed(.classicFallback(.channelBusy))
  let onboarding = OnboardingPresentation.make(for: busyState)
  #expect(onboarding.kind == .classicFallback)
  #expect(onboarding.title == L10n.connectionOnboardingTitle)
  #expect(onboarding.message.contains("Classic channel busy"))
  #expect(onboarding.guidance?.contains("Quit the Bose app") == true)
  #expect(onboarding.showsRetry)
  #expect(onboarding.retryEnabled)
  #expect(onboarding.showsOpenBluetoothSettings == false)

  let status = DeviceHeaderPresentation.statusText(for: busyState)
  #expect(status.contains("Classic fallback failed"))
  #expect(status.contains("Classic channel busy"))

  let notPaired = OnboardingPresentation.make(for: .failed(.classicFallback(.notPaired)))
  #expect(notPaired.kind == .classicFallback)
  #expect(notPaired.message.contains("not paired"))
}

@Test func connectionSettingsModelRoundTripsAndRejectsUnsupportedSchemaVersion() throws {
  let enabled = ConnectionSettings(classicFallbackEnabled: true)
  let data = try JSONEncoder().encode(enabled)
  let decoded = try JSONDecoder().decode(ConnectionSettings.self, from: data)
  #expect(decoded == enabled)

  let unsupported = Data(#"{"schemaVersion":2,"classicFallbackEnabled":true}"#.utf8)
  #expect(throws: (any Error).self) {
    _ = try JSONDecoder().decode(ConnectionSettings.self, from: unsupported)
  }
}
