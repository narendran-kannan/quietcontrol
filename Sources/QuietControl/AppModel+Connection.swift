import BmapSession
import Foundation

// MARK: - Connection settings / Classic RFCOMM fallback (QC-24)

extension AppModel {
  var connectionSettingsPresentation: ConnectionSettingsPresentation {
    let isReady: Bool
    if case .ready = state { isReady = true } else { isReady = false }
    let isConnecting: Bool
    switch state {
    case .connecting, .reconnecting:
      isConnecting = true
    default:
      isConnecting = false
    }
    let transportKind: TransportKind
    if isReady {
      transportKind = TransportKind(transport: deviceInfo?.diagnostics.transport)
    } else {
      transportKind = .unknown
    }
    return ConnectionSettingsPresentation.make(
      settings: connectionSettings,
      transportKind: transportKind,
      isReady: isReady,
      isConnecting: isConnecting,
      isQuitting: isQuitting,
      lastFallbackFailure: lastFallbackFailure,
      storeError: connectionStoreError
    )
  }

  func setConnectionSettingsPresented(_ presented: Bool) {
    showingConnectionSettings = presented
  }

  func showConnectionSettings() {
    showingConnectionSettings = true
  }

  func dismissConnectionSettings() {
    showingConnectionSettings = false
  }

  /// Persists the opt-in Classic RFCOMM fallback preference locally and tells
  /// the session to apply it on the next activation/reconnect. Turning it off
  /// never opens RFCOMM and does not tear down an existing link.
  func setClassicFallbackEnabled(_ enabled: Bool) async {
    guard !isQuitting else { return }
    var updated = connectionSettings
    updated.classicFallbackEnabled = enabled
    connectionSettings = updated
    do {
      try connectionSettingsStore.save(updated)
      connectionStoreError = nil
    } catch {
      connectionStoreError = L10n.connectionStoreSaveFailed(String(describing: error))
    }
    await session.setClassicFallbackEnabled(enabled)
  }

  /// Explicit user action from diagnostics. Disabled unless the fallback
  /// setting is enabled; the session then makes a Classic-only attempt.
  func connectViaClassic() async {
    guard !isQuitting, connectionSettings.classicFallbackEnabled else { return }
    await session.connectViaClassic()
  }
}
