import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private func switchPresentationAddress(_ suffix: UInt8) throws -> DeviceAddress {
  try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
}

private func switchPresentationHost(
  _ address: DeviceAddress,
  name: String? = nil,
  connected: Bool = false,
  connectionKnown: Bool = false,
  active: Bool = false,
  thisMac: Bool = false,
  flags: UInt8 = 0,
  metadataState: HostMetadataState = .loaded
) -> RememberedHost {
  RememberedHost(
    address: address,
    name: name,
    isConnected: connected,
    isConnectionKnown: connectionKnown,
    isActive: active,
    isThisMac: thisMac,
    flags: flags,
    metadataState: metadataState
  )
}

private func switchPresentationSnapshot(
  remembered: [RememberedHost],
  active: DeviceAddress? = nil,
  activeAddresses: [DeviceAddress] = [],
  thisMac: DeviceAddress? = nil,
  activeReported: Bool = true,
  hostListFailure: AudioSourcesFailure? = nil,
  activeSourceFailure: AudioSourcesFailure? = nil
) -> AudioSourcesSnapshot {
  AudioSourcesSnapshot(
    remembered: remembered,
    activeAddress: active,
    activeAddresses: activeAddresses,
    auxiliaryActive: false,
    thisMacAddress: thisMac,
    activeReported: activeReported,
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
    hostListFailure: hostListFailure,
    activeSourceFailure: activeSourceFailure
  )
}

private func switchPresentationStatus(
  _ snapshot: AudioSourcesSnapshot,
  isStale: Bool = false,
  failure: AudioSourcesFailure? = nil,
  metadataInProgress: Bool = false
) -> AudioSourcesStatus {
  AudioSourcesStatus(
    snapshot: snapshot,
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
    isStale: isStale,
    failure: failure,
    metadataPassInProgress: metadataInProgress
  )
}

@Test func rowActionsReflectActiveConnectSwitchDisabledReasonsAndPendingSpinner() throws {
  let phone = try switchPresentationAddress(0x01)
  let mac = try switchPresentationAddress(0x02)
  let tablet = try switchPresentationAddress(0x03)
  let snapshot = switchPresentationSnapshot(
    remembered: [
      switchPresentationHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01),
      switchPresentationHost(
        mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
        flags: 0x01),
      switchPresentationHost(tablet, name: "Synthetic Tablet", connectionKnown: true),
    ],
    active: phone,
    activeAddresses: [phone],
    thisMac: mac
  )
  let status = switchPresentationStatus(snapshot)
  let presentation = AudioSourcesPresentation.make(status: status, isReady: true, isRefreshing: false)
  #expect(presentation.rows.count == 3)
  let phoneAction = presentation.rows[0].action
  #expect(phoneAction.title == "Switch")
  #expect(!phoneAction.isEnabled)
  #expect(phoneAction.disabledReason == "Already playing on this source.")
  #expect(phoneAction.accessibilityIdentifier == "audioSources.switch.action.\(phone.description)")
  let macAction = presentation.rows[1].action
  #expect(macAction.title == "Switch")
  #expect(macAction.isEnabled)
  #expect(macAction.disabledReason == nil)
  #expect(macAction.help.contains("Synthetic Mac"))
  let tabletAction = presentation.rows[2].action
  #expect(tabletAction.title == "Connect")
  #expect(tabletAction.isEnabled)
  #expect(tabletAction.help.contains("Synthetic Tablet"))

  // Pending target: spinner + Connecting/Switching label; siblings busy.
  let pendingStatus = AudioSourceSwitchStatus(
    pendingTarget: tablet,
    progress: .waitingForLink(target: tablet, attempt: 1),
    isSwitching: true,
    routingCapability: .unknown
  )
  let pending = AudioSourcesPresentation.make(
    status: status, isReady: true, isRefreshing: false, switchStatus: pendingStatus)
  let pendingTablet = pending.rows[2]
  #expect(pendingTablet.action.showsProgress)
  #expect(!pendingTablet.action.isEnabled)
  #expect(pendingTablet.action.title == "Connecting…")
  #expect(pendingTablet.pendingSpinnerIdentifier
    == "audioSources.switch.spinner.\(tablet.description)")
  #expect(pendingTablet.action.accessibilityIdentifier
    == "audioSources.switch.action.\(tablet.description)")
  #expect(pending.rows[1].action.disabledReason == "Another source switch is in progress.")
  #expect(!pending.rows[1].action.isEnabled)

  let routingStatus = AudioSourceSwitchStatus(
    pendingTarget: mac,
    progress: .routing(target: mac),
    isSwitching: true
  )
  let routing = AudioSourcesPresentation.make(
    status: status, isReady: true, isRefreshing: false, switchStatus: routingStatus)
  #expect(routing.rows[1].action.title == "Switching…")
  #expect(routing.rows[1].action.showsProgress)

  // Stale/not-ready/loading/failed metadata disabled explanations.
  let stale = AudioSourcesPresentation.make(
    status: switchPresentationStatus(snapshot, isStale: true),
    isReady: true, isRefreshing: false)
  #expect(stale.rows[1].action.disabledReason == "Refresh audio sources before switching.")
  #expect(!stale.rows[1].action.isEnabled)
  let notReady = AudioSourcesPresentation.make(
    status: status, isReady: false, isRefreshing: false)
  #expect(notReady.rows[1].action.disabledReason == "Connect to the headphones to switch sources.")
  #expect(!notReady.rows[1].action.isEnabled)

  let loadingSnapshot = switchPresentationSnapshot(
    remembered: [
      switchPresentationHost(phone, name: "Synthetic Phone", connected: true, connectionKnown: true,
        active: true, flags: 0x01),
      switchPresentationHost(mac, name: nil, metadataState: .loading),
    ],
    active: phone, thisMac: mac)
  let loading = AudioSourcesPresentation.make(
    status: switchPresentationStatus(loadingSnapshot, metadataInProgress: true),
    isReady: true, isRefreshing: false)
  #expect(loading.rows[1].action.disabledReason == "Waiting for device details.")
  #expect(!loading.rows[1].action.isEnabled)

  let failedMetaSnapshot = switchPresentationSnapshot(
    remembered: [
      switchPresentationHost(phone, name: "Synthetic Phone", connected: true, connectionKnown: true,
        active: true, flags: 0x01),
      switchPresentationHost(mac, name: "Synthetic Mac", metadataState: .failed(.unsupported)),
    ],
    active: phone, thisMac: mac)
  let failedMeta = AudioSourcesPresentation.make(
    status: switchPresentationStatus(failedMetaSnapshot), isReady: true, isRefreshing: false)
  #expect(failedMeta.rows[1].action.title == "Switch")
  #expect(failedMeta.rows[1].action.isEnabled)
  #expect(failedMeta.rows[1].action.help.contains("Connection state unknown"))

  let unsupportedStatus = AudioSourcesStatus(
    snapshot: nil, lastUpdated: nil, isStale: false, failure: .unsupported,
    metadataPassInProgress: false)
  let unsupported = AudioSourcesPresentation.make(
    status: unsupportedStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(routingCapability: .unsupported))
  #expect(unsupported.isUnsupported)
  #expect(unsupported.routingUnsupportedText == nil)
  #expect(unsupported.rows.isEmpty)
}

@Test func duplicateNamesAreNumberedInLocalizedOrderAndAccessibility() throws {
  let first = try switchPresentationAddress(0x01)
  let second = try switchPresentationAddress(0x02)
  let third = try switchPresentationAddress(0x03)
  let fourth = try switchPresentationAddress(0x04)
  let snapshot = switchPresentationSnapshot(
    remembered: [
      switchPresentationHost(first, name: "Synthetic Phone", connected: true, connectionKnown: true,
        active: true, flags: 0x01),
      switchPresentationHost(second, name: "Synthetic Phone", connected: true, connectionKnown: true),
      switchPresentationHost(third, name: "Synthetic Phone"),
      switchPresentationHost(fourth, name: nil),
    ],
    active: first,
    activeAddresses: [first],
    thisMac: second
  )
  let presentation = AudioSourcesPresentation.make(
    status: switchPresentationStatus(snapshot), isReady: true, isRefreshing: false)
  #expect(presentation.rows.map(\.displayName) == [
    "Synthetic Phone", "Synthetic Phone (2)", "Synthetic Phone (3)", "Unnamed device",
  ])
  #expect(presentation.rows[1].accessibilityLabel.contains("Synthetic Phone (2)"))
  #expect(presentation.rows[2].displayName == L10n.audioSourcesDuplicateName("Synthetic Phone", 3))
  #expect(presentation.rows[2].identifier
    == "audioSources.row.\(third.description)")

  // Duplicate active second row updates the active summary with its number.
  let activeSecond = switchPresentationSnapshot(
    remembered: [
      switchPresentationHost(first, name: "Synthetic Phone", connected: true, connectionKnown: true,
        flags: 0x01),
      switchPresentationHost(second, name: "Synthetic Phone", connected: true, connectionKnown: true,
        active: true, flags: 0x01),
    ],
    active: second,
    activeAddresses: [second],
    thisMac: second
  )
  let activePresentation = AudioSourcesPresentation.make(
    status: switchPresentationStatus(activeSecond), isReady: true, isRefreshing: false)
  #expect(activePresentation.activeSummaryText == "Playing on Synthetic Phone (2)")
  #expect(activePresentation.rows[1].isActive)
}

@Test func routingUnsupportedNoteProgressStopActionAndNoticePresentation() throws {
  let mac = try switchPresentationAddress(0x02)
  let phone = try switchPresentationAddress(0x01)
  let snapshot = switchPresentationSnapshot(
    remembered: [
      switchPresentationHost(phone, name: "Synthetic Phone", connected: true, connectionKnown: true,
        active: true, flags: 0x01),
      switchPresentationHost(mac, name: "Synthetic Mac", connected: true, connectionKnown: true,
        thisMac: true, flags: 0x01),
    ],
    active: phone, thisMac: mac
  )
  let baseStatus = switchPresentationStatus(snapshot)
  let unsupportedRouting = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(routingCapability: .unsupported))
  #expect(unsupportedRouting.routingCapability == .unsupported)
  #expect(unsupportedRouting.routingUnsupportedText?.contains("can't move playback directly") == true)
  #expect(unsupportedRouting.routingUnsupportedIdentifier == "audioSources.routing.unsupported")

  let preparing = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      pendingTarget: mac, progress: .preparing, isSwitching: true))
  #expect(preparing.switchProgressText == "Checking audio sources…")
  #expect(preparing.switchProgressIdentifier == "audioSources.switch.progress")
  #expect(preparing.switchStopAction?.title == "Cancel")
  #expect(preparing.switchStopAction?.accessibilityIdentifier == "audioSources.switch.cancelButton")
  #expect(preparing.switchStopAction?.help == L10n.audioSourcesSwitchCancelHelp)

  let waitingLink = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      pendingTarget: mac, progress: .waitingForLink(target: mac, attempt: 2), isSwitching: true))
  #expect(waitingLink.switchProgressText
    == "Still waiting for Synthetic Mac. Bose may finish connecting in the background.")
  #expect(waitingLink.switchStopAction?.title == "Stop Waiting")
  #expect(waitingLink.switchStopAction?.accessibilityIdentifier
    == "audioSources.switch.stopWaitingButton")
  #expect(waitingLink.switchStopAction?.help == L10n.audioSourcesSwitchStopWaitingHelp)

  let waitingActive = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      pendingTarget: mac, progress: .waitingForActiveSource(target: mac, attempt: 1),
      isSwitching: true))
  #expect(waitingActive.switchProgressText
    == "Still waiting for Synthetic Mac to become the active source.")
  #expect(waitingActive.switchStopAction?.accessibilityIdentifier
    == "audioSources.switch.stopWaitingButton")

  let routing = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      pendingTarget: mac, progress: .routing(target: mac), isSwitching: true))
  #expect(routing.switchProgressText == "Asking the headphones to switch to Synthetic Mac…")

  let disconnecting = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      pendingTarget: mac, progress: .disconnecting(host: phone), isSwitching: true))
  #expect(disconnecting.switchProgressText == "Disconnecting Synthetic Phone…")

  let confirming = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      pendingTarget: mac, progress: .confirming, isSwitching: true))
  #expect(confirming.switchProgressText == "Confirming the active source…")

  let notice = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      notice: .stoppedWaiting(target: mac), routingCapability: .supported))
  #expect(notice.switchNoticeText == L10n.audioSourcesSwitchNoticeStoppedWaiting)
  #expect(notice.switchNoticeIdentifier == "audioSources.switch.notice")
  #expect(notice.routingUnsupportedText == nil)
}

@Test func promptAndErrorPresentationsCoverConsentFallbackAndCopy() throws {
  let phone = try switchPresentationAddress(0x01)
  let mac = try switchPresentationAddress(0x02)
  let tablet = try switchPresentationAddress(0x03)
  let snapshot = switchPresentationSnapshot(
    remembered: [
      switchPresentationHost(phone, name: "Synthetic Phone", connected: true, connectionKnown: true,
        active: true, flags: 0x01),
      switchPresentationHost(mac, name: "Synthetic Mac", connected: true, connectionKnown: true,
        thisMac: true, flags: 0x01),
      switchPresentationHost(tablet, name: "Synthetic Tablet"),
    ],
    active: phone, thisMac: mac
  )
  let baseStatus = switchPresentationStatus(snapshot)

  let disconnect = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      prompt: .disconnectFallback(host: phone, target: mac),
      routingCapability: .unsupported))
  let disconnectPrompt = try #require(disconnect.switchPrompt)
  #expect(disconnectPrompt.message == "Disconnect Synthetic Phone and switch to Synthetic Mac?")
  #expect(disconnectPrompt.detail?.contains("Synthetic Phone") == true)
  #expect(disconnectPrompt.confirmTitle == "Disconnect and Switch")
  #expect(disconnectPrompt.cancelTitle == "Cancel")
  #expect(disconnectPrompt.accessibilityIdentifier == "audioSources.switch.prompt")
  #expect(disconnectPrompt.messageIdentifier == "audioSources.switch.prompt.message")
  #expect(disconnectPrompt.detailIdentifier == "audioSources.switch.prompt.detail")
  #expect(disconnectPrompt.confirmIdentifier == "audioSources.switch.prompt.confirmButton")
  #expect(disconnectPrompt.cancelIdentifier == "audioSources.switch.prompt.cancelButton")

  let twoHosts = AudioSourcesPresentation.make(
    status: baseStatus, isReady: true, isRefreshing: false,
    switchStatus: AudioSourceSwitchStatus(
      prompt: .twoHostsWarning(target: tablet, linkedHosts: [phone, mac])))
  let twoHostsPrompt = try #require(twoHosts.switchPrompt)
  #expect(twoHostsPrompt.message
    == "Two devices are already connected. Connecting Synthetic Tablet may replace one of them.")
  #expect(twoHostsPrompt.detail == L10n.audioSourcesSwitchPromptTwoHostsDetail)
  #expect(twoHostsPrompt.confirmTitle == "Connect Anyway")
  #expect(twoHostsPrompt.cancelTitle == "Cancel")

  func makeError(
    _ failure: AudioSourceSwitchFailure,
    isReady: Bool = true,
    isSwitching: Bool = false
  ) -> AudioSourcesPresentation {
    AudioSourcesPresentation.make(
      status: baseStatus, isReady: isReady, isRefreshing: false,
      switchStatus: AudioSourceSwitchStatus(
        isSwitching: isSwitching,
        failure: AudioSourceSwitchFailureInfo(target: mac, failure: failure)))
  }

  let unconfirmed = try #require(makeError(.unconfirmed(.activeSourceNotTarget(lastObserved: phone))).switchError)
  #expect(unconfirmed.headline
    == "Streaming may have changed, but Bose did not confirm the active source.")
  #expect(unconfirmed.retryTitle == "Retry")
  #expect(unconfirmed.cancelTitle == "Cancel")
  #expect(unconfirmed.retryIdentifier == "audioSources.switch.retryButton")
  #expect(unconfirmed.cancelIdentifier == "audioSources.switch.cancelButton")
  #expect(unconfirmed.isRetryEnabled)
  #expect(!makeError(.notReady, isReady: false).switchError!.isRetryEnabled)
  #expect(!makeError(.busy).switchError!.isRetryEnabled)
  #expect(!makeError(.unconfirmed(.hostNotLinked), isSwitching: true).switchError!.isRetryEnabled)

  let notLinked = try #require(makeError(.unconfirmed(.hostNotLinked)).switchError)
  #expect(notLinked.headline == "Couldn't confirm the source switch. Try again.")
  #expect(notLinked.detail == L10n.audioSourcesSwitchErrorDetailTarget("Synthetic Mac"))

  let connectTimeout = try #require(makeError(.connectTimeout).switchError)
  #expect(connectTimeout.headline
    == "Couldn't confirm the connection. The headphones may still finish connecting in the background.")
  #expect(connectTimeout.detail
    == "Still waiting for Synthetic Mac. Bose may finish connecting in the background.")

  let routeTimeout = try #require(makeError(.routeTimeout).switchError)
  #expect(routeTimeout.headline
    == "The headphones didn't respond to the switch request. Try again.")

  let routingUnsupported = try #require(makeError(.routingUnsupported).switchError)
  #expect(routingUnsupported.headline
    == "Source switching is not supported by this firmware.")
  #expect(routingUnsupported.detail?.contains("Start playback on Synthetic Mac") == true)

  let unsupported = try #require(makeError(.unsupported).switchError)
  #expect(unsupported.headline == "Source switching is not supported on this device.")
  #expect(!unsupported.isRetryEnabled)

  let targetMissing = try #require(makeError(.targetNotRemembered).switchError)
  #expect(targetMissing.headline
    == "This device isn't in the headphones' remembered list.")
  #expect(!targetMissing.isRetryEnabled)
}
