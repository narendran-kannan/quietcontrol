import Foundation
import Testing

@testable import QuietControl

@Test func localizedStringsCatalogExistsAndContainsNonEmptyCopy() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()  // QuietControlTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root
  let catalogURL = repositoryRoot
    .appending(path: "Sources/QuietControl/Resources/en.lproj/Localizable.strings")

  let contents = try String(contentsOf: catalogURL, encoding: .utf8)
  let entries = contents.split(separator: "\n").compactMap { line -> (String, String)? in
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("\""), let equals = trimmed.range(of: "\" = \"") else {
      return nil
    }
    let keyStart = trimmed.index(after: trimmed.startIndex)
    let key = String(trimmed[keyStart..<equals.lowerBound])
    let valueStart = equals.upperBound
    guard let endQuote = trimmed.range(of: "\";", options: .backwards) else { return nil }
    // Accept values with trailing comment after the semicolon if any.
    let value = String(trimmed[valueStart..<endQuote.lowerBound])
    return (key, value)
  }

  #expect(entries.count >= 75)
  let dictionary = Dictionary(uniqueKeysWithValues: entries)
  for (key, value) in entries {
    #expect(!key.isEmpty)
    #expect(!value.isEmpty, "empty copy for \(key)")
  }

  let requiredKeys = [
    "app.name",
    "panel.accessibilityLabel",
    "header.fallbackTitle",
    "header.disconnectButton",
    "header.status.idle",
    "header.status.connecting",
    "header.status.reconnectingFormat",
    "header.status.headphonesNotFound",
    "header.status.bluetoothUnavailable",
    "header.status.timedOutFormat",
    "header.status.failedConnectionFormat",
    "header.status.failedProbeFormat",
    "header.status.failedProtocolFormat",
    "header.status.failedUnexpectedFormat",
    "header.refreshButton",
    "header.refreshHelp",
    "header.connectButton",
    "header.connectHelp",
    "header.retryButton",
    "header.retryHelp",
    "header.cancelButton",
    "header.cancelHelp",
    "header.openBluetoothSettingsHelp",
    "battery.unknown",
    "battery.percentFormat",
    "battery.unavailable",
    "battery.unavailableWithReasonFormat",
    "battery.levelUnknown",
    "battery.low",
    "battery.helpKnownFormat",
    "battery.lastKnownFormat",
    "battery.lastKnownAtFormat",
    "battery.noRecentReading",
    "battery.updatedFormat",
    "battery.remainingMinutesFormat",
    "battery.remainingHoursFormat",
    "battery.remainingHoursMinutesFormat",
    "battery.accessibilityKnownFormat",
    "battery.accessibilityKnownLowFormat",
    "battery.accessibilityUnknown",
    "battery.accessibilityUpdatedFormat",
    "battery.accessibilityUnavailable",
    "battery.failure.notReady",
    "battery.failure.timeout",
    "battery.failure.cancelled",
    "battery.failure.disconnected",
    "battery.failure.malformedResponse",
    "battery.failure.protocolErrorFormat",
    "battery.failure.failedFormat",
    "menubar.accessibilityStatusFormat",
    "menubar.accessibilityReadyKnownFormat",
    "menubar.accessibilityReadyLowFormat",
    "menubar.accessibilityReadyUnknown",
    "menubar.accessibilityReadyUnavailable",
    "onboarding.idle.title",
    "onboarding.connecting.title",
    "onboarding.reconnecting.messageFormat",
    "onboarding.bluetoothOff.title",
    "onboarding.bluetoothUnauthorized.title",
    "onboarding.bluetoothUnsupported.title",
    "onboarding.bluetoothUnavailable.title",
    "onboarding.notFound.title",
    "onboarding.timeout.title",
    "onboarding.failed.connection.title",
    "onboarding.failed.probe.title",
    "onboarding.failed.protocol.title",
    "onboarding.failed.unexpected.title",
    "onboarding.ready.title",
    "onboarding.retryButton",
    "onboarding.openBluetoothSettingsButton",
    "section.listeningMode.title",
    "section.sound.title",
    "section.audioSources.title",
    "footer.launchAtLogin",
    "footer.about",
    "footer.quit",
    "footer.repository",
    "about.title",
    "about.disclaimer",
    "about.license",
    "about.repository",
    "about.documentation",
    "about.close",
  ]
  for key in requiredKeys {
    #expect(dictionary[key] != nil, "missing key \(key)")
  }
}

@Test func l10nResolvesStringsFromTheSwiftPMResourceBundle() {
  #expect(L10n.appName == "QuietControl")
  #expect(L10n.onboardingRetryButton == "Retry")
  #expect(L10n.onboardingOpenBluetoothSettingsButton == "Open Bluetooth Settings")
  #expect(L10n.onboardingReconnectingMessage(attempt: 4).contains("4"))
  #expect(L10n.onboardingReadyMessage(deviceName: "QC Ultra").contains("QC Ultra"))
  #expect(L10n.aboutDisclaimer.contains("Not affiliated with Bose Corporation"))
  #expect(L10n.aboutVersion("1.2.3", "9").contains("1.2.3"))
  #expect(L10n.headerStatusReady == "Connected")
  #expect(L10n.headerStatusConnecting == "Connecting…")
  #expect(L10n.headerReconnectingStatus(attempt: 2).contains("2"))
  #expect(L10n.headerStatusHeadphonesNotFound == "Headphones not found")
  #expect(L10n.headerStatusBluetoothUnavailable == "Bluetooth unavailable")
  #expect(L10n.headerRefreshButton == "Refresh")
  #expect(L10n.headerConnectButton == "Connect")
  #expect(L10n.headerCancelButton == "Cancel")
  #expect(L10n.batteryUnknown == "—")
  #expect(L10n.batteryPercent(80) == "80%")
  #expect(L10n.batteryUnavailable == "Battery unavailable")
  #expect(L10n.menuBarAccessibilityReadyLow("15%").contains("15%"))
  #expect(L10n.menuBarAccessibilityReadyLow("15%").lowercased().contains("low battery"))
}
