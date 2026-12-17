import BmapSession
import Foundation

/// Pure presentation for the Connection settings/diagnostics sheet (QC-24).
/// Explains the Classic RFCOMM trade-offs, exposes the opt-in toggle (off by
/// default), shows the active transport/last fallback failure, and offers an
/// explicit "Connect via Classic" action only while fallback is enabled.
struct ConnectionSettingsPresentation: Equatable, Sendable {
  let title: String
  let subtitle: String
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let closeTitle: String
  let closeHelp: String
  let closeIdentifier: String

  let toggleTitle: String
  let toggleHelp: String
  let toggleIdentifier: String
  let toggleStateText: String
  let isFallbackEnabled: Bool
  let isToggleEnabled: Bool

  let tradeoffNote: String
  let persistenceNote: String
  let persistenceIdentifier: String
  let storeErrorText: String?
  let storeErrorIdentifier: String

  let diagnosticsTitle: String
  let activeTransportLabel: String
  let activeTransportText: String
  let activeTransportIdentifier: String
  let lastFallbackFailureLabel: String
  let lastFallbackFailureText: String
  let lastFallbackFailureIdentifier: String
  let hasFallbackFailure: Bool

  let explicitNote: String
  let connectViaClassicTitle: String
  let connectViaClassicHelp: String
  let connectViaClassicIdentifier: String
  let isConnectViaClassicEnabled: Bool

  static func make(
    settings: ConnectionSettings,
    transportKind: TransportKind,
    isReady: Bool,
    isConnecting: Bool,
    isQuitting: Bool,
    lastFallbackFailure: ClassicFallbackFailure?,
    storeError: String?
  ) -> ConnectionSettingsPresentation {
    let fallbackEnabled = settings.classicFallbackEnabled
    let transportText: String
    if !isReady {
      transportText = L10n.connectionTransportNotActive
    } else {
      switch transportKind {
      case .bluetoothLE:
        transportText = L10n.connectionTransportBLE
      case .classicRFCOMM:
        transportText = L10n.connectionTransportRFCOMM
      case .unknown:
        transportText = L10n.connectionTransportUnknown
      }
    }
    return ConnectionSettingsPresentation(
      title: L10n.connectionTitle,
      subtitle: L10n.connectionSubtitle,
      accessibilityLabel: L10n.connectionAccessibilityLabel,
      accessibilityIdentifier: "connection.sheet",
      closeTitle: L10n.connectionCloseButton,
      closeHelp: L10n.connectionCloseHelp,
      closeIdentifier: "connection.closeButton",
      toggleTitle: L10n.connectionToggleTitle,
      toggleHelp: L10n.connectionToggleHelp,
      toggleIdentifier: "connection.classicFallbackToggle",
      toggleStateText: fallbackEnabled
        ? L10n.connectionToggleOn : L10n.connectionToggleOff,
      isFallbackEnabled: fallbackEnabled,
      isToggleEnabled: !isQuitting,
      tradeoffNote: L10n.connectionTradeoffNote,
      persistenceNote: L10n.connectionPersistenceNote,
      persistenceIdentifier: "connection.persistenceNote",
      storeErrorText: storeError,
      storeErrorIdentifier: "connection.storeError",
      diagnosticsTitle: L10n.connectionDiagnosticsTitle,
      activeTransportLabel: L10n.connectionActiveTransportLabel,
      activeTransportText: transportText,
      activeTransportIdentifier: "connection.activeTransport",
      lastFallbackFailureLabel: L10n.connectionLastFallbackLabel,
      lastFallbackFailureText: lastFallbackFailure.map(describe)
        ?? L10n.connectionLastFallbackNone,
      lastFallbackFailureIdentifier: "connection.lastFallbackFailure",
      hasFallbackFailure: lastFallbackFailure != nil,
      explicitNote: L10n.connectionExplicitNote,
      connectViaClassicTitle: L10n.connectionConnectViaClassicButton,
      connectViaClassicHelp: L10n.connectionConnectViaClassicHelp,
      connectViaClassicIdentifier: "connection.connectViaClassicButton",
      isConnectViaClassicEnabled: fallbackEnabled && !isQuitting && !isConnecting
    )
  }

  /// Localized user-facing copy for a typed Classic RFCOMM failure.
  static func describe(_ failure: ClassicFallbackFailure) -> String {
    switch failure {
    case .channelBusy:
      L10n.connectionFailureChannelBusy
    case .connectionRefused(let detail):
      L10n.connectionFailureRefused(detail)
    case .notPaired:
      L10n.connectionFailureNotPaired
    case .channelUnavailable(let detail):
      L10n.connectionFailureChannelUnavailable(detail)
    case .timeout(let operation):
      L10n.connectionFailureTimeout(operation)
    case .unavailable(let detail):
      L10n.connectionFailureUnavailable(detail)
    }
  }
}
