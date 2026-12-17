import BmapCore
import BmapSession
import Foundation
import MacAudio
import Testing

@testable import QuietControl

private let macPresentationDate = Date(timeIntervalSince1970: 1_700_000_000)
private let macPresentationLocal = try! DeviceAddress(bytes: [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
private let macPresentationOther = try! DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, 0x01])

private func presentationDevice(
  _ id: UInt32,
  name: String,
  uid: String,
  outputChannels: Int = 2
) -> AudioDeviceDescriptor {
  AudioDeviceDescriptor(
    id: AudioOutputDeviceID(rawValue: id),
    name: name,
    uid: uid,
    outputChannelCount: outputChannels
  )
}

private let macPresentationBuiltin = presentationDevice(
  1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")
private let macPresentationBose = presentationDevice(
  2, name: "Bose QuietComfort Ultra", uid: BoseAudioOutputUID.outputUID(for: macPresentationLocal))

private func macSnapshot(
  devices: [AudioDeviceDescriptor],
  defaultID: UInt32?,
  localAddress: DeviceAddress? = macPresentationLocal
) -> MacAudioOutputSnapshot {
  MacAudioOutputMatcher.makeSnapshot(
    devices: devices,
    defaultOutputID: defaultID.map { AudioOutputDeviceID(rawValue: $0) },
    localAddress: localAddress,
    timestamp: macPresentationDate
  )
}

private func macStatus(
  snapshot: MacAudioOutputSnapshot? = nil,
  isRefreshing: Bool = false,
  isRecovering: Bool = false,
  recoveryResult: MacAudioRecoveryResult? = nil,
  failure: MacAudioFailure? = nil
) -> MacAudioStatus {
  MacAudioStatus(
    snapshot: snapshot,
    lastUpdated: snapshot == nil ? nil : macPresentationDate,
    isRefreshing: isRefreshing,
    isRecovering: isRecovering,
    recoveryTrigger: isRecovering ? .explicitUserAction : nil,
    recoveryResult: recoveryResult,
    failure: failure
  )
}

private func sourceSnapshot(
  activeAddress: DeviceAddress? = nil,
  thisMacAddress: DeviceAddress? = macPresentationLocal,
  activeReported: Bool = true,
  auxiliaryActive: Bool = false
) -> AudioSourcesSnapshot {
  AudioSourcesSnapshot(
    remembered: [],
    activeAddress: activeAddress,
    activeAddresses: activeAddress.map { [$0] } ?? [],
    auxiliaryActive: auxiliaryActive,
    thisMacAddress: thisMacAddress,
    activeReported: activeReported,
    lastUpdated: macPresentationDate
  )
}

@Test func defaultOutputBoseReadyAndUsingThisMacStatesExposeCopyAndIdentifiers() throws {
  let readySnapshot = macSnapshot(
    devices: [macPresentationBuiltin, macPresentationBose], defaultID: 1)
  let ready = try #require(
    MacAudioPresentation.make(
      status: macStatus(snapshot: readySnapshot), sourcesSnapshot: nil))
  #expect(ready.title == "Mac audio")
  #expect(ready.accessibilityIdentifier == "macAudio.row")
  #expect(ready.defaultOutputText == "Mac audio: MacBook Pro Speakers")
  #expect(ready.defaultOutputIdentifier == "macAudio.defaultOutput")
  #expect(ready.defaultOutputDeviceName == "MacBook Pro Speakers")
  #expect(ready.stateText == "Bose output found: Bose QuietComfort Ultra")
  #expect(ready.stateIdentifier == "macAudio.candidate")
  #expect(ready.matchConfidenceText == "Matched by device ID")
  #expect(ready.matchConfidenceIdentifier == "macAudio.matchConfidence")
  #expect(ready.hasBoseCandidate)
  #expect(!ready.isUsingThisMac)
  #expect(!ready.isMissing)
  #expect(ready.useThisMacAction?.title == "Use This Mac")
  #expect(ready.useThisMacAction?.isEnabled == true)
  #expect(ready.useThisMacAction?.accessibilityIdentifier == "macAudio.useThisMacButton")
  #expect(ready.useThisMacAction?.help.contains("Bose QuietComfort Ultra") == true)
  #expect(ready.refreshAction.title == "Refresh")
  #expect(ready.refreshAction.isEnabled)
  #expect(ready.refreshAction.accessibilityIdentifier == "macAudio.refreshButton")
  #expect(ready.openBluetoothSettingsAction == nil)
  #expect(ready.retryAction == nil)
  #expect(ready.stopAction == nil)
  #expect(ready.noteText == L10n.macAudioNoteUnreported)
  #expect(ready.noteIdentifier == "macAudio.note")
  #expect(ready.accessibilityLabel == "Mac audio")
  #expect(ready.accessibilityValue.contains("Mac audio: MacBook Pro Speakers"))

  let usingSnapshot = macSnapshot(
    devices: [macPresentationBuiltin, macPresentationBose], defaultID: 2)
  let using = try #require(
    MacAudioPresentation.make(
      status: macStatus(snapshot: usingSnapshot), sourcesSnapshot: nil))
  #expect(using.defaultOutputText == "Mac audio: Bose QuietComfort Ultra")
  #expect(using.stateText == "Using This Mac")
  #expect(using.stateIdentifier == "macAudio.usingThisMac")
  #expect(using.isUsingThisMac)
  #expect(using.useThisMacAction == nil)
  #expect(using.matchConfidenceText == "Matched by device ID")
  #expect(using.errorText == nil)

  let nameOnlySnapshot = macSnapshot(
    devices: [macPresentationBuiltin, macPresentationBose],
    defaultID: 1,
    localAddress: nil
  )
  let nameOnly = try #require(
    MacAudioPresentation.make(
      status: macStatus(snapshot: nameOnlySnapshot), sourcesSnapshot: nil))
  #expect(nameOnly.matchConfidenceText == "Matched by name")
  #expect(nameOnly.matchConfidenceIdentifier == "macAudio.matchConfidence")
  #expect(nameOnly.useThisMacAction?.isEnabled == true)
}

@Test func missingAndErrorStatesShowUnavailableGuidanceSettingsAndRetry() throws {
  let missingSnapshot = macSnapshot(devices: [macPresentationBuiltin], defaultID: 1)
  let missing = try #require(
    MacAudioPresentation.make(
      status: macStatus(snapshot: missingSnapshot), sourcesSnapshot: nil))
  #expect(missing.defaultOutputText == "Mac audio: MacBook Pro Speakers")
  #expect(missing.stateText == "Mac audio unavailable")
  #expect(missing.stateIdentifier == "macAudio.unavailable")
  #expect(missing.isMissing)
  #expect(missing.guidanceText?.contains("Bluetooth Settings") == true)
  #expect(missing.guidanceIdentifier == "macAudio.guidance")
  #expect(missing.openBluetoothSettingsAction?.title == "Open Bluetooth Settings")
  #expect(missing.openBluetoothSettingsAction?.isEnabled == true)
  #expect(missing.openBluetoothSettingsAction?.accessibilityIdentifier
    == "macAudio.openBluetoothSettingsButton")
  #expect(missing.retryAction?.title == "Retry")
  #expect(missing.retryAction?.isEnabled == true)
  #expect(missing.retryAction?.accessibilityIdentifier == "macAudio.retryButton")
  #expect(missing.useThisMacAction == nil)

  let enumerationError = try #require(
    MacAudioPresentation.make(
      status: macStatus(failure: .enumerationFailed(code: 42)), sourcesSnapshot: nil))
  #expect(enumerationError.defaultOutputText == nil)
  #expect(enumerationError.stateText == nil)
  #expect(!enumerationError.isMissing)
  #expect(enumerationError.errorText == "Couldn't read Mac audio outputs. Try again.")
  #expect(enumerationError.errorIdentifier == "macAudio.error")
  #expect(enumerationError.openBluetoothSettingsAction != nil)
  #expect(enumerationError.retryAction?.isEnabled == true)
  #expect(enumerationError.refreshAction.isEnabled)

  let switchError = try #require(
    MacAudioPresentation.make(
      status: macStatus(
        snapshot: missingSnapshot, failure: .readBackMismatch(
          expectedDeviceName: "Bose QuietComfort Ultra", actualDeviceName: nil)),
      sourcesSnapshot: nil))
  #expect(switchError.errorText == "Couldn't change the Mac audio output. Try again.")
  #expect(switchError.isUsingThisMac == false)

  let refreshing = try #require(
    MacAudioPresentation.make(
      status: macStatus(isRefreshing: true), sourcesSnapshot: nil))
  #expect(refreshing.defaultOutputText == nil)
  #expect(refreshing.recoveryStatusText == "Checking Mac audio…")
  #expect(refreshing.recoveryStatusIdentifier == "macAudio.recoveryStatus")
  #expect(refreshing.showsProgress)
  #expect(refreshing.refreshAction.isEnabled == false)
  #expect(refreshing.refreshAction.showsProgress)
  #expect(refreshing.retryAction == nil)
}

@Test func pollingCancelAndNameConfirmationStatesHaveEnableRulesAndIdentifiers() throws {
  let readySnapshot = macSnapshot(
    devices: [macPresentationBuiltin, macPresentationBose], defaultID: 1)
  let polling = try #require(
    MacAudioPresentation.make(
      status: macStatus(snapshot: readySnapshot, isRecovering: true), sourcesSnapshot: nil))
  #expect(polling.isRecovering)
  #expect(polling.recoveryStatusText == "Looking for Mac audio…")
  #expect(polling.recoveryStatusIdentifier == "macAudio.recoveryStatus")
  #expect(polling.showsProgress)
  #expect(polling.stopAction?.title == "Stop")
  #expect(polling.stopAction?.isEnabled == true)
  #expect(polling.stopAction?.accessibilityIdentifier == "macAudio.stopButton")
  #expect(polling.refreshAction.isEnabled == false)
  #expect(polling.useThisMacAction?.isEnabled == false)

  let cancelled = try #require(
    MacAudioPresentation.make(
      status: macStatus(snapshot: readySnapshot, recoveryResult: .cancelled),
      sourcesSnapshot: nil))
  #expect(cancelled.recoveryStatusText == "Stopped looking for Mac audio.")
  #expect(cancelled.recoveryStatusIdentifier == "macAudio.recoveryStatus")
  #expect(cancelled.showsProgress == false)
  #expect(cancelled.stopAction == nil)
  #expect(cancelled.useThisMacAction?.isEnabled == true)

  let nameOnlySnapshot = macSnapshot(
    devices: [macPresentationBuiltin, macPresentationBose],
    defaultID: 1,
    localAddress: nil
  )
  let nameMatch = try #require(nameOnlySnapshot.boseMatch)
  let confirmation = try #require(
    MacAudioPresentation.make(
      status: macStatus(
        snapshot: nameOnlySnapshot,
        recoveryResult: .requiresConfirmation(snapshot: nameOnlySnapshot, match: nameMatch)),
      sourcesSnapshot: nil))
  #expect(confirmation.recoveryStatusText?.contains("Bose QuietComfort Ultra") == true)
  #expect(confirmation.recoveryStatusText?.contains("Choose Use This Mac") == true)
  #expect(confirmation.showsProgress == false)
  #expect(confirmation.useThisMacAction?.isEnabled == true)
  #expect(confirmation.matchConfidenceText == "Matched by name")
}

@Test func activeSourceNotesCoverThisMacOtherUnknownUnreportedAndAuxiliary() throws {
  let snapshot = macSnapshot(
    devices: [macPresentationBuiltin, macPresentationBose], defaultID: 2)
  func make(_ sources: AudioSourcesSnapshot?) throws -> MacAudioPresentation {
    try #require(
      MacAudioPresentation.make(
        status: macStatus(snapshot: snapshot), sourcesSnapshot: sources))
  }

  let thisMac = try make(
    sourceSnapshot(activeAddress: macPresentationLocal, thisMacAddress: macPresentationLocal))
  #expect(thisMac.noteText == nil)
  #expect(thisMac.noteIdentifier == nil)

  let other = try make(
    sourceSnapshot(activeAddress: macPresentationOther, thisMacAddress: macPresentationLocal))
  #expect(other.noteText == L10n.macAudioNoteOtherSource)
  #expect(other.noteIdentifier == "macAudio.note")

  let unknownLocal = try make(
    sourceSnapshot(activeAddress: macPresentationOther, thisMacAddress: nil))
  #expect(unknownLocal.noteText == L10n.macAudioNoteUnreported)

  let unreported = try make(
    sourceSnapshot(
      activeAddress: macPresentationLocal,
      thisMacAddress: macPresentationLocal,
      activeReported: false))
  #expect(unreported.noteText == L10n.macAudioNoteUnreported)

  let unavailableSources = try make(nil)
  #expect(unavailableSources.noteText == L10n.macAudioNoteUnreported)

  let auxiliary = try make(
    sourceSnapshot(
      activeAddress: nil, thisMacAddress: macPresentationLocal, auxiliaryActive: true))
  #expect(auxiliary.noteText == L10n.macAudioNoteOtherSource)

  let none = try make(
    sourceSnapshot(activeAddress: nil, thisMacAddress: macPresentationLocal))
  #expect(none.noteText == L10n.macAudioNoteOtherSource)
}

@Test func audioSourcesPresentationIntegratesMacAudioOnlyWhenStatusIsNonEmpty() throws {
  let empty = AudioSourcesPresentation.make(
    status: .empty, isReady: true, isRefreshing: false, macAudioStatus: .empty)
  #expect(empty.macAudio == nil)

  let snapshot = macSnapshot(
    devices: [macPresentationBuiltin, macPresentationBose], defaultID: 1)
  let status = macStatus(snapshot: snapshot)
  let integrated = AudioSourcesPresentation.make(
    status: .empty, isReady: true, isRefreshing: false, macAudioStatus: status)
  let macAudio = try #require(integrated.macAudio)
  #expect(macAudio.defaultOutputText == "Mac audio: MacBook Pro Speakers")
  #expect(integrated.sectionAccessibilityValue.contains("Mac audio: MacBook Pro Speakers"))
  #expect(integrated.sectionAccessibilityValue.contains("Bose output found"))
}

@Test func macAudioLocalizedKeysResolveToNonKeyCopy() {
  let values = [
    L10n.sectionMacAudioTitle,
    L10n.macAudioAccessibilityLabel,
    L10n.macAudioDefaultOutput("Device"),
    L10n.macAudioDefaultOutputNone,
    L10n.macAudioUsingThisMac,
    L10n.macAudioCandidate("Bose"),
    L10n.macAudioMatchUID,
    L10n.macAudioMatchName,
    L10n.macAudioUseThisMacButton,
    L10n.macAudioUseThisMacHelp("Bose"),
    L10n.macAudioRefreshButton,
    L10n.macAudioRefreshHelp,
    L10n.macAudioUnavailable,
    L10n.macAudioGuidanceMissing,
    L10n.macAudioOpenBluetoothSettingsButton,
    L10n.macAudioOpenBluetoothSettingsHelp,
    L10n.macAudioRetryButton,
    L10n.macAudioRetryHelp,
    L10n.macAudioStopButton,
    L10n.macAudioStopHelp,
    L10n.macAudioLookingForOutput,
    L10n.macAudioChecking,
    L10n.macAudioStoppedLooking,
    L10n.macAudioConfirmByName("Bose"),
    L10n.macAudioNoteOtherSource,
    L10n.macAudioNoteUnreported,
    L10n.macAudioErrorEnumeration,
    L10n.macAudioErrorDefaultOutputRead,
    L10n.macAudioErrorSwitch,
    L10n.macAudioErrorDeviceNotFound,
    L10n.macAudioErrorNotOutput,
    L10n.macAudioErrorMissing,
    L10n.macAudioErrorCancelled,
    L10n.macAudioErrorBusy,
    L10n.macAudioErrorGeneric,
  ]
  for value in values {
    #expect(!value.isEmpty)
    #expect(!value.hasPrefix("macAudio."))
    #expect(!value.hasPrefix("section.macAudio."))
  }
}
