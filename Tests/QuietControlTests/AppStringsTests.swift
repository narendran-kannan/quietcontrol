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
    "battery.component.right",
    "battery.component.left",
    "battery.component.case",
    "battery.component.combined",
    "battery.component.otherFormat",
    "battery.component.accessibilityKnownFormat",
    "battery.component.accessibilityKnownLowFormat",
    "battery.component.accessibilityUnknownFormat",
    "battery.component.helpKnownFormat",
    "battery.component.helpKnownRemainingFormat",
    "battery.charging.cableConnected",
    "battery.charging.onBattery",
    "battery.charging.accessibilityCableConnected",
    "battery.charging.accessibilityOnBattery",
    "battery.charging.helpCableConnected",
    "battery.charging.helpOnBattery",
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
    "listeningMode.refreshButton",
    "listeningMode.refreshHelp",
    "listeningMode.quiet.title",
    "listeningMode.quiet.description",
    "listeningMode.aware.title",
    "listeningMode.aware.description",
    "listeningMode.immersion.title",
    "listeningMode.immersion.description",
    "listeningMode.modifiedBanner",
    "listeningMode.otherPresetBannerFormat",
    "listeningMode.loading",
    "listeningMode.unavailable",
    "listeningMode.notConnected",
    "listeningMode.switchError",
    "listeningMode.readError",
    "listeningMode.retryButton",
    "listeningMode.retryHelp",
    "listeningMode.cancelButton",
    "listeningMode.cancelHelp",
    "listeningMode.failure.notReady",
    "listeningMode.failure.inProgress",
    "listeningMode.failure.invalidMode",
    "listeningMode.failure.timeout",
    "listeningMode.failure.cancelled",
    "listeningMode.failure.disconnected",
    "listeningMode.failure.malformedResponse",
    "listeningMode.failure.deviceErrorFormat",
    "listeningMode.failure.unexpectedResponseFormat",
    "listeningMode.failure.mismatchedFormat",
    "listeningMode.failure.failedFormat",
    "listeningMode.rowAccessibilityFormat",
    "listeningMode.rowHintFormat",
    "listeningMode.rowStateSelected",
    "listeningMode.rowStateSwitching",
    "listeningMode.rowStateUnavailable",
    "listeningMode.rowStateNotSelected",
    "listeningMode.switchingSpinnerFormat",
    "listeningMode.confirmedCheckmarkFormat",
    "listeningMode.sectionAccessibilityFormat",
    "listeningMode.errorDetailFormat",
    "immersiveAudio.title",
    "immersiveAudio.still",
    "immersiveAudio.motion",
    "immersiveAudio.unavailable",
    "immersiveAudio.rejected",
    "immersiveAudio.unconfirmed",
    "immersiveAudio.modifiedBannerFormat",
    "immersiveAudio.errorDetailFormat",
    "immersiveAudio.retryButton",
    "immersiveAudio.retryHelp",
    "immersiveAudio.cancelButton",
    "immersiveAudio.cancelHelp",
    "immersiveAudio.segmentAccessibilityFormat",
    "immersiveAudio.pendingAccessibilityFormat",
    "immersiveAudio.segmentSelected",
    "immersiveAudio.segmentNotSelected",
    "immersiveAudio.segmentSwitching",
    "immersiveAudio.sectionAccessibilityFormat",
    "immersiveAudio.failure.notReady",
    "immersiveAudio.failure.disconnected",
    "immersiveAudio.failure.cancelled",
    "immersiveAudio.failure.timeout",
    "immersiveAudio.failure.busy",
    "immersiveAudio.failure.unsupportedPath",
    "immersiveAudio.failure.writesDisabled",
    "immersiveAudio.failure.notInImmersion",
    "immersiveAudio.failure.autoCNCActiveFormat",
    "immersiveAudio.failure.invalidTargetFormat",
    "immersiveAudio.failure.invalidPayloadLengthFormat",
    "immersiveAudio.failure.unsupportedSpatialValueFormat",
    "immersiveAudio.failure.malformedResponse",
    "immersiveAudio.failure.echoMismatch",
    "immersiveAudio.failure.readBackMismatchFormat",
    "immersiveAudio.failure.protectedFieldChangedFormat",
    "immersiveAudio.failure.modeChangedUnexpectedlyFormat",
    "immersiveAudio.failure.deviceErrorFormat",
    "immersiveAudio.failure.protocolErrorFormat",
    "immersiveAudio.failure.unexpectedResponseFormat",
    "immersiveAudio.failure.failedFormat",
    "section.sound.title",
    "eq.band.bass",
    "eq.band.mid",
    "eq.band.treble",
    "eq.value.zero",
    "eq.value.positiveFormat",
    "eq.value.negativeFormat",
    "eq.value.unknown",
    "eq.preset.flat",
    "eq.preset.bassPlus",
    "eq.preset.vocal",
    "eq.preset.podcast",
    "eq.preset.bright",
    "eq.refreshButton",
    "eq.refreshHelp",
    "eq.resetFlatButton",
    "eq.resetFlatHelp",
    "eq.savePresetButton",
    "eq.savePresetHelp",
    "eq.loading",
    "eq.applying",
    "eq.unavailable",
    "eq.notConnected",
    "eq.readError",
    "eq.unconfirmed",
    "eq.rejected",
    "eq.retryButton",
    "eq.retryHelp",
    "eq.cancelButton",
    "eq.cancelHelp",
    "eq.pendingFormat",
    "eq.bandAccessibilityFormat",
    "eq.bandPendingAccessibilityFormat",
    "eq.bandHintFormat",
    "eq.errorDetailFormat",
    "eq.sectionAccessibilityFormat",
    "eq.presetSelected",
    "eq.presetNotSelected",
    "eq.presetAccessibilityFormat",
    "eq.presetDeleteHelpFormat",
    "eq.presetNameEmpty",
    "eq.presetNameTooLong",
    "eq.presetInvalidValues",
    "eq.presetNameDuplicate",
    "eq.presetSaveFailed",
    "eq.savePresetSheetTitle",
    "eq.presetNameLabel",
    "eq.presetNamePlaceholder",
    "eq.savePresetConfirm",
    "eq.cancelPreset",
    "eq.failure.notReady",
    "eq.failure.disconnected",
    "eq.failure.cancelled",
    "eq.failure.timeout",
    "eq.failure.busy",
    "eq.failure.unsupported",
    "eq.failure.invalidValueFormat",
    "eq.failure.invalidBandFormat",
    "eq.failure.outOfRangeFormat",
    "eq.failure.malformedResponse",
    "eq.failure.deviceErrorFormat",
    "eq.failure.protocolErrorFormat",
    "eq.failure.unexpectedResponseFormat",
    "eq.failure.echoMismatch",
    "eq.failure.readBackMismatchFormat",
    "eq.failure.siblingChangedFormat",
    "eq.failure.partialApplyFormat",
    "eq.failure.failedFormat",
    "section.macAudio.title",
    "macAudio.accessibility.label",
    "macAudio.defaultOutputFormat",
    "macAudio.defaultOutput.none",
    "macAudio.usingThisMac",
    "macAudio.candidateFormat",
    "macAudio.match.uid",
    "macAudio.match.name",
    "macAudio.useThisMacButton",
    "macAudio.useThisMacHelpFormat",
    "macAudio.refreshButton",
    "macAudio.refreshHelp",
    "macAudio.unavailable",
    "macAudio.guidance.missing",
    "macAudio.openBluetoothSettingsButton",
    "macAudio.openBluetoothSettingsHelp",
    "macAudio.retryButton",
    "macAudio.retryHelp",
    "macAudio.stopButton",
    "macAudio.stopHelp",
    "macAudio.lookingForOutput",
    "macAudio.checking",
    "macAudio.stoppedLooking",
    "macAudio.confirmByNameFormat",
    "macAudio.note.otherSource",
    "macAudio.note.unreported",
    "macAudio.error.enumeration",
    "macAudio.error.defaultOutputRead",
    "macAudio.error.switch",
    "macAudio.error.deviceNotFound",
    "macAudio.error.notOutput",
    "macAudio.error.missing",
    "macAudio.error.cancelled",
    "macAudio.error.busy",
    "macAudio.error.generic",
    "section.audioSources.title",
    "audioSources.refreshButton",
    "audioSources.refreshHelp",
    "audioSources.status.unavailable",
    "audioSources.status.loading",
    "audioSources.status.unsupported",
    "audioSources.status.stale",
    "audioSources.status.failed",
    "audioSources.status.updatedFormat",
    "audioSources.status.metadataLoading",
    "audioSources.active.playingFormat",
    "audioSources.active.auxiliary",
    "audioSources.active.none",
    "audioSources.active.notReported",
    "audioSources.hostList.unsupported",
    "audioSources.hostList.failed",
    "audioSources.activeSource.unsupported",
    "audioSources.activeSource.failed",
    "audioSources.localAddress.failed",
    "audioSources.empty",
    "audioSources.badge.active",
    "audioSources.badge.connected",
    "audioSources.badge.remembered",
    "audioSources.badge.thisMac",
    "audioSources.metadata.loading",
    "audioSources.metadata.failed",
    "audioSources.metadata.unsupported",
    "audioSources.unnamed",
    "audioSources.accessibility.label",
    "audioSources.row.accessibilityFormat",
    "audioSources.sectionAccessibilityFormat",
    "audioSources.duplicateNameFormat",
    "audioSources.switch.action.switch",
    "audioSources.switch.action.connect",
    "audioSources.switch.action.switching",
    "audioSources.switch.action.connecting",
    "audioSources.switch.help.switchFormat",
    "audioSources.switch.help.connectFormat",
    "audioSources.switch.help.unknownStateFormat",
    "audioSources.switch.disabled.busy",
    "audioSources.switch.disabled.unsupported",
    "audioSources.switch.disabled.notReady",
    "audioSources.switch.disabled.stale",
    "audioSources.switch.disabled.active",
    "audioSources.switch.disabled.loading",
    "audioSources.switch.progress.preparing",
    "audioSources.switch.progress.routingFormat",
    "audioSources.switch.progress.connectingFormat",
    "audioSources.switch.progress.disconnectingFormat",
    "audioSources.switch.progress.confirming",
    "audioSources.switch.guidance.waitingForLinkFormat",
    "audioSources.switch.guidance.waitingForActiveFormat",
    "audioSources.switch.stopWaitingButton",
    "audioSources.switch.stopWaitingHelp",
    "audioSources.switch.cancelButton",
    "audioSources.switch.cancelHelp",
    "audioSources.switch.retryButton",
    "audioSources.switch.retryHelp",
    "audioSources.switch.error.couldNotConfirm",
    "audioSources.switch.error.unconfirmed",
    "audioSources.switch.error.routingUnsupported",
    "audioSources.switch.error.routingUnsupportedDetailFormat",
    "audioSources.switch.error.connectTimeout",
    "audioSources.switch.error.routeTimeout",
    "audioSources.switch.error.disconnectTimeout",
    "audioSources.switch.error.hostList",
    "audioSources.switch.error.activeSource",
    "audioSources.switch.error.targetNotRemembered",
    "audioSources.switch.error.connectionStateUnknown",
    "audioSources.switch.error.unsupported",
    "audioSources.switch.error.busy",
    "audioSources.switch.error.notReady",
    "audioSources.switch.error.disconnected",
    "audioSources.switch.error.timeout",
    "audioSources.switch.error.detailTargetFormat",
    "audioSources.switch.prompt.twoHosts.messageFormat",
    "audioSources.switch.prompt.twoHosts.detail",
    "audioSources.switch.prompt.disconnect.messageFormat",
    "audioSources.switch.prompt.disconnect.detailFormat",
    "audioSources.switch.prompt.confirmConnectButton",
    "audioSources.switch.prompt.confirmDisconnectButton",
    "audioSources.switch.prompt.cancelButton",
    "audioSources.switch.notice.stoppedWaiting",
    "audioSources.routing.unsupportedNote",
    "pairing.pairNewDeviceButton",
    "pairing.pairNewDeviceHelp",
    "pairing.disabled.notReady",
    "pairing.disabled.unsupported",
    "pairing.disabled.alreadyPairing",
    "pairing.disabled.busy",
    "pairing.disabled.failed",
    "pairing.cancelButton",
    "pairing.cancelHelp",
    "pairing.cancelDisabled.starting",
    "pairing.cancelDisabled.stopping",
    "pairing.status.starting",
    "pairing.status.pairing",
    "pairing.status.canceling",
    "pairing.instructions",
    "pairing.detail.starting",
    "pairing.detail.pairing",
    "pairing.detail.canceling",
    "pairing.unsupported",
    "pairing.error.unconfirmedStart",
    "pairing.error.unconfirmedStartDetail",
    "pairing.error.unconfirmedCancel",
    "pairing.error.unconfirmedCancelStillPairing",
    "pairing.error.unconfirmedCancelDetail",
    "pairing.error.rejected",
    "pairing.error.rejectedDetail",
    "pairing.error.timeoutStart",
    "pairing.error.timeoutStartDetail",
    "pairing.error.timeoutCancel",
    "pairing.error.timeoutCancelDetail",
    "pairing.error.timeoutOther",
    "pairing.error.timeoutOtherDetail",
    "pairing.error.disconnected",
    "pairing.error.disconnectedDetail",
    "pairing.error.notReady",
    "pairing.error.busy",
    "pairing.error.malformed",
    "pairing.error.malformedDetail",
    "pairing.error.unexpected",
    "pairing.error.unexpectedDetail",
    "pairing.error.generic",
    "pairing.error.genericDetail",
    "pairing.retryButton",
    "pairing.retryHelp",
    "pairing.dismissButton",
    "pairing.dismissHelp",
    "footer.launchAtLogin",
    "footer.launchAtLoginHelp",
    "launchAtLogin.state.on",
    "launchAtLogin.state.off",
    "launchAtLogin.state.requiresApproval",
    "launchAtLogin.state.unavailable",
    "launchAtLogin.state.unknown",
    "launchAtLogin.busy",
    "launchAtLogin.openSettingsButton",
    "launchAtLogin.openSettingsHelp",
    "launchAtLogin.openSettingsAccessibilityLabel",
    "launchAtLogin.errorEnableFormat",
    "launchAtLogin.errorDisableFormat",
    "launchAtLogin.accessibilityFormat",
    "footer.about",
    "footer.quit",
    "footer.repository",
    "about.title",
    "about.disclaimer",
    "about.license",
    "about.repository",
    "about.documentation",
    "about.acknowledgements",
    "about.close",
    "footer.connectionButton",
    "footer.connectionButtonHelp",
    "footer.connectionButtonAccessibilityLabel",
    "connection.title",
    "connection.subtitle",
    "connection.accessibilityLabel",
    "connection.closeButton",
    "connection.closeHelp",
    "connection.toggle.title",
    "connection.toggle.help",
    "connection.toggle.on",
    "connection.toggle.off",
    "connection.tradeoff",
    "connection.persistence",
    "connection.diagnostics.title",
    "connection.activeTransport.label",
    "connection.activeTransport.ble",
    "connection.activeTransport.rfcomm",
    "connection.activeTransport.unknown",
    "connection.activeTransport.notActive",
    "connection.lastFallback.label",
    "connection.lastFallback.none",
    "connection.explicitNote",
    "connection.connectViaClassicButton",
    "connection.connectViaClassicHelp",
    "connection.storeCorruptFormat",
    "connection.storeSaveFailedFormat",
    "connection.failure.channelBusy",
    "connection.failure.refusedFormat",
    "connection.failure.notPaired",
    "connection.failure.channelUnavailableFormat",
    "connection.failure.timeoutFormat",
    "connection.failure.unavailableFormat",
    "connection.onboarding.title",
    "connection.onboarding.messageFormat",
    "connection.onboarding.guidance",
    "header.status.classicFallbackFormat",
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
  #expect(L10n.batteryComponentRight == "Right")
  #expect(L10n.batteryComponentLeft == "Left")
  #expect(L10n.batteryComponentCase == "Case")
  #expect(L10n.batteryComponentCombined == "Combined")
  #expect(L10n.batteryComponentOther(7) == "Component 7")
  #expect(L10n.batteryComponentKnown(label: "Right", value: "80%") == "Right battery 80%")
  #expect(
    L10n.batteryComponentKnownLow(label: "Right", value: "15%")
      == "Right battery 15%, low battery")
  #expect(L10n.batteryComponentUnknown(label: "Case") == "Case battery level unknown")
  #expect(L10n.batteryComponentHelpKnown(label: "Left", value: "75%") == "Left battery 75%")
  #expect(
    L10n.batteryComponentHelpKnownRemaining(
      label: "Right", value: "80%", remaining: "2 hr remaining")
      == "Right battery 80%, 2 hr remaining")
  #expect(L10n.batteryChargingCableConnected == "Cable connected")
  #expect(L10n.batteryChargingOnBattery == "On battery")
  #expect(L10n.batteryChargingCableAccessibility == "Charging cable connected")
  #expect(L10n.batteryChargingOnBatteryAccessibility == "Running on battery")
  #expect(L10n.batteryChargingCableHelp.contains("charging rate not reported"))
  #expect(L10n.batteryChargingOnBatteryHelp.contains("Running on battery"))
  #expect(L10n.menuBarAccessibilityReadyLow("15%").contains("15%"))
  #expect(L10n.menuBarAccessibilityReadyLow("15%").lowercased().contains("low battery"))

  // QC-12 Listening Mode copy: exact spec strings.
  #expect(L10n.listeningModeTitle == "Listening Mode")
  #expect(L10n.listeningModeQuietTitle == "Quiet")
  #expect(L10n.listeningModeQuietDescription == "Full noise cancellation")
  #expect(L10n.listeningModeAwareTitle == "Aware")
  #expect(L10n.listeningModeAwareDescription == "Hear your surroundings")
  #expect(L10n.listeningModeImmersionTitle == "Immersion")
  #expect(L10n.listeningModeImmersionDescription == "Wider, more spacious sound")
  #expect(L10n.listeningModeModifiedBanner == "Current mode was changed on the headphones")
  #expect(L10n.listeningModeSwitchError == "Couldn't confirm the mode switch. Try again.")
  #expect(L10n.listeningModeReadError == "Couldn't read the listening mode. Try again.")
  #expect(L10n.listeningModeRetryButton == "Retry")
  #expect(L10n.listeningModeCancelButton == "Cancel")
  #expect(L10n.listeningModeOtherPresetBanner("Cinema").contains("Cinema"))
  #expect(L10n.listeningModeFailureMismatched(requested: 1, actual: 0).contains("0"))
  #expect(L10n.listeningModeFailureDeviceError("Busy").contains("Busy"))

  // QC-14 Immersive Audio copy.
  #expect(L10n.immersiveTitle == "Immersive Audio")
  #expect(L10n.immersiveStill == "Still")
  #expect(L10n.immersiveMotion == "Motion")
  #expect(L10n.immersiveUnavailable == "Immersive Audio unavailable")
  #expect(L10n.immersiveRejected == "Change rejected. Try again.")
  #expect(L10n.immersiveUnconfirmed == "Couldn't confirm immersive audio")
  #expect(L10n.immersiveModifiedBanner("Still") == "Modified — Immersive (Still)")
  #expect(L10n.immersiveModifiedBanner("Motion") == "Modified — Immersive (Motion)")
  #expect(L10n.immersiveRetryButton == "Retry")
  #expect(L10n.immersiveCancelButton == "Cancel")
  #expect(L10n.immersiveFailureAutoCNC(1).contains("Auto-CNC"))
  #expect(L10n.immersiveFailureInvalidPayloadLength(field: "tuple", actual: 3, expected: 5)
    .contains("3"))

  // QC-15 Sound / manual EQ copy.
  #expect(L10n.soundTitle == "Sound")
  #expect(L10n.eqBandBass == "Bass")
  #expect(L10n.eqBandMid == "Mid")
  #expect(L10n.eqBandTreble == "Treble")
  #expect(L10n.eqValueZero == "0")
  #expect(L10n.eqValuePositive(4) == "+4")
  #expect(L10n.eqValueNegative(2) == "−2")
  #expect(L10n.eqValueUnknown == "—")
  #expect(L10n.eqPresetFlat == "Flat")
  #expect(L10n.eqPresetBassPlus == "Bass+")
  #expect(L10n.eqPresetVocal == "Vocal")
  #expect(L10n.eqPresetPodcast == "Podcast")
  #expect(L10n.eqPresetBright == "Bright")
  #expect(L10n.eqUnavailable == "Equalizer unavailable")
  #expect(L10n.eqUnconfirmed == "Couldn't confirm the EQ change. Try again.")
  #expect(L10n.eqRejected == "EQ change rejected. Try again.")
  #expect(L10n.eqRetryButton == "Retry")
  #expect(L10n.eqCancelButton == "Cancel")
  #expect(L10n.eqPending("+4").contains("+4"))
  #expect(L10n.eqErrorDetail(target: "Bass +4", reason: "timed out").contains("Bass +4"))

  // QC-16 Audio Sources read-only copy.
  #expect(L10n.sectionAudioSourcesTitle == "Audio Sources")
  #expect(L10n.audioSourcesRefreshButton == "Refresh")
  #expect(L10n.audioSourcesUnavailable == "Connect to your headphones to view audio sources.")
  #expect(L10n.audioSourcesLoading == "Loading audio sources…")
  #expect(L10n.audioSourcesUnsupported == "Audio sources are not supported on this device.")
  #expect(L10n.audioSourcesStale == "Audio sources may be out of date.")
  #expect(L10n.audioSourcesFailed == "Couldn't read audio sources. Try again.")
  #expect(L10n.audioSourcesActiveNone == "No active source")
  #expect(L10n.audioSourcesActiveNotReported == "Active stream not reported")
  #expect(L10n.audioSourcesActiveAuxiliary == "Playing on auxiliary input")
  #expect(L10n.audioSourcesActivePlaying("Phone").contains("Phone"))
  #expect(L10n.audioSourcesUpdated("12:00").contains("12:00"))
  #expect(L10n.audioSourcesBadgeActive == "Playing")
  #expect(L10n.audioSourcesBadgeConnected == "Connected")
  #expect(L10n.audioSourcesBadgeRemembered == "Remembered")
  #expect(L10n.audioSourcesBadgeThisMac == "This Mac")
  #expect(L10n.audioSourcesMetadataLoading == "Loading name…")
  #expect(L10n.audioSourcesMetadataFailed == "Name unavailable")
  #expect(L10n.audioSourcesEmpty == "No remembered sources")
  #expect(L10n.audioSourcesRowAccessibility(name: "Phone", state: "Playing").contains("Phone"))

  // QC-17 Audio Sources switching copy.
  #expect(L10n.audioSourcesDuplicateName("Phone", 2) == "Phone (2)")
  #expect(L10n.audioSourcesSwitchActionSwitch == "Switch")
  #expect(L10n.audioSourcesSwitchActionConnect == "Connect")
  #expect(L10n.audioSourcesSwitchActionSwitching == "Switching…")
  #expect(L10n.audioSourcesSwitchActionConnecting == "Connecting…")
  #expect(L10n.audioSourcesSwitchDisabledActive == "Already playing on this source.")
  #expect(L10n.audioSourcesSwitchDisabledBusy == "Another source switch is in progress.")
  #expect(L10n.audioSourcesSwitchDisabledStale == "Refresh audio sources before switching.")
  #expect(L10n.audioSourcesSwitchDisabledLoading == "Waiting for device details.")
  #expect(L10n.audioSourcesSwitchProgressPreparing == "Checking audio sources…")
  #expect(L10n.audioSourcesSwitchProgressRouting("Mac").contains("Mac"))
  #expect(L10n.audioSourcesSwitchProgressConnecting("Mac").contains("Mac"))
  #expect(L10n.audioSourcesSwitchProgressDisconnecting("Phone").contains("Phone"))
  #expect(L10n.audioSourcesSwitchProgressConfirming == "Confirming the active source…")
  #expect(L10n.audioSourcesSwitchGuidanceWaitingForLink("Mac")
    == "Still waiting for Mac. Bose may finish connecting in the background.")
  #expect(L10n.audioSourcesSwitchGuidanceWaitingForActive("Mac")
    == "Still waiting for Mac to become the active source.")
  #expect(L10n.audioSourcesSwitchStopWaitingButton == "Stop Waiting")
  #expect(L10n.audioSourcesSwitchCancelButton == "Cancel")
  #expect(L10n.audioSourcesSwitchRetryButton == "Retry")
  #expect(L10n.audioSourcesSwitchErrorCouldNotConfirm
    == "Couldn't confirm the source switch. Try again.")
  #expect(L10n.audioSourcesSwitchErrorUnconfirmed
    == "Streaming may have changed, but Bose did not confirm the active source.")
  #expect(L10n.audioSourcesSwitchErrorRoutingUnsupported
    == "Source switching is not supported by this firmware.")
  #expect(L10n.audioSourcesSwitchRoutingUnsupportedDetail("Mac").contains("Mac"))
  #expect(L10n.audioSourcesSwitchPromptTwoHosts("Tablet")
    == "Two devices are already connected. Connecting Tablet may replace one of them.")
  #expect(L10n.audioSourcesSwitchPromptDisconnect(host: "Phone", target: "Mac")
    == "Disconnect Phone and switch to Mac?")
  #expect(L10n.audioSourcesSwitchPromptDisconnectDetail("Phone").contains("Phone"))
  #expect(L10n.audioSourcesSwitchPromptConfirmConnectButton == "Connect Anyway")
  #expect(L10n.audioSourcesSwitchPromptConfirmDisconnectButton == "Disconnect and Switch")
  #expect(L10n.audioSourcesSwitchNoticeStoppedWaiting.contains("Stopped waiting"))
  #expect(L10n.audioSourcesRoutingUnsupportedNote.contains("can't move playback directly"))


  // QC-18 Pairing copy.
  #expect(L10n.pairingPairNewDeviceButton == "Pair New Device")
  #expect(L10n.pairingDisabledNotReady == "Connect to the headphones to pair a new device.")
  #expect(L10n.pairingDisabledUnsupported == "Pairing mode is not supported on this device.")
  #expect(L10n.pairingDisabledAlreadyPairing == "Pairing mode is already active.")
  #expect(L10n.pairingDisabledBusy == "A pairing request is already in progress.")
  #expect(L10n.pairingCancelButton == "Cancel Pairing")
  #expect(L10n.pairingStatusStarting == "Starting…")
  #expect(L10n.pairingStatusPairing == "Waiting for New Device")
  #expect(L10n.pairingStatusCanceling == "Stopping…")
  #expect(L10n.pairingInstructions.contains("Bluetooth settings"))
  #expect(L10n.pairingDetailPairing.contains("new device"))
  #expect(L10n.pairingUnsupported.contains("not supported"))
  #expect(L10n.pairingErrorUnconfirmedStart == "Couldn't confirm pairing mode started")
  #expect(L10n.pairingErrorUnconfirmedCancel == "Couldn't confirm pairing mode stopped")
  #expect(L10n.pairingErrorRejected == "Pairing request was rejected")
  #expect(L10n.pairingErrorTimeoutStart == "Pairing request timed out")
  #expect(L10n.pairingErrorTimeoutCancel == "Cancel pairing timed out")
  #expect(L10n.pairingErrorDisconnected == "Headphones disconnected")
  #expect(L10n.pairingRetryButton == "Retry")
  #expect(L10n.pairingDismissButton == "Dismiss")

  // QC-13 Launch at Login / acknowledgements copy.
  #expect(L10n.footerLaunchAtLogin == "Launch at Login")
  #expect(!L10n.footerLaunchAtLoginHelp.isEmpty)
  #expect(!L10n.footerLaunchAtLoginHelp.contains("Coming soon"))
  #expect(L10n.launchAtLoginStateOn == "On")
  #expect(L10n.launchAtLoginStateOff == "Off")
  #expect(L10n.launchAtLoginStateRequiresApproval == "Approval needed in System Settings")
  #expect(L10n.launchAtLoginStateUnavailable == "Unavailable")
  #expect(L10n.launchAtLoginOpenSettingsButton == "Open Login Items Settings")
  #expect(L10n.launchAtLoginErrorEnable("denied").contains("denied"))
  #expect(L10n.launchAtLoginErrorDisable("busy").contains("busy"))
  #expect(L10n.launchAtLoginAccessibility("On").contains("On"))
  #expect(L10n.aboutAcknowledgements == "Acknowledgements")
  #expect(L10n.aboutAcknowledgements.contains("Acknowledgements"))

  // QC-24 Connection settings / Classic RFCOMM fallback copy.
  #expect(L10n.footerConnectionButton == "Connection")
  #expect(L10n.footerConnectionButtonHelp.contains("Classic fallback"))
  #expect(L10n.footerConnectionButtonAccessibilityLabel.contains("Connection"))
  #expect(L10n.connectionTitle == "Connection")
  #expect(L10n.connectionSubtitle.contains("Bluetooth Low Energy first"))
  #expect(L10n.connectionToggleTitle == "Allow Classic fallback (RFCOMM)")
  #expect(L10n.connectionToggleHelp.contains("Off by default"))
  #expect(L10n.connectionToggleOn == "On")
  #expect(L10n.connectionToggleOff == "Off")
  #expect(L10n.connectionTradeoffNote.contains("wake the headphones"))
  #expect(L10n.connectionTradeoffNote.contains("Bose app"))
  #expect(L10n.connectionPersistenceNote.contains("connection.json"))
  #expect(L10n.connectionTransportBLE.contains("Bluetooth LE"))
  #expect(L10n.connectionTransportRFCOMM.contains("RFCOMM"))
  #expect(L10n.connectionTransportNotActive.contains("No active connection"))
  #expect(L10n.connectionLastFallbackNone == "None")
  #expect(L10n.connectionConnectViaClassicButton == "Connect via Classic")
  #expect(L10n.connectionFailureChannelBusy.contains("Quit the Bose app"))
  #expect(L10n.connectionFailureChannelBusy.contains("Bluetooth LE"))
  #expect(L10n.connectionFailureNotPaired.contains("not paired"))
  #expect(L10n.connectionFailureRefused("x").contains("x"))
  #expect(L10n.connectionFailureChannelUnavailable("x").contains("x"))
  #expect(L10n.connectionFailureTimeout("open").contains("open"))
  #expect(L10n.connectionFailureUnavailable("x").contains("x"))
  #expect(L10n.connectionStoreCorrupt("bad").contains("bad"))
  #expect(L10n.connectionStoreSaveFailed("bad").contains("bad"))
  #expect(L10n.connectionOnboardingTitle.contains("Classic Bluetooth"))
  #expect(L10n.connectionOnboardingMessage("busy").contains("busy"))
  #expect(L10n.connectionOnboardingGuidance.contains("Quit the Bose app"))
  #expect(L10n.headerClassicFallbackStatus("busy").contains("busy"))
}
