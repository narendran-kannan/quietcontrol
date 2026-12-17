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
}
