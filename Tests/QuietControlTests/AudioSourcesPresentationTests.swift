import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private func presentationAddress(_ suffix: UInt8) throws -> DeviceAddress {
  try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
}

private func presentationHost(
  _ address: DeviceAddress,
  name: String? = nil,
  connected: Bool = false,
  connectionKnown: Bool = false,
  active: Bool = false,
  thisMac: Bool = false,
  flags: UInt8 = 0,
  metadataState: HostMetadataState = .loading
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

@Test func sectionStatesForUnavailableLoadingUnsupportedStaleAndError() {
  let empty = AudioSourcesStatus.empty
  let unavailable = AudioSourcesPresentation.make(status: empty, isReady: false, isRefreshing: false)
  #expect(unavailable.isUnavailable)
  #expect(unavailable.statusText == "Connect to your headphones to view audio sources.")
  #expect(unavailable.statusIdentifier == "audioSources.unavailable")
  #expect(!unavailable.refresh.isEnabled)
  #expect(unavailable.accessibilityIdentifier == "section.audioSources")
  #expect(unavailable.refresh.accessibilityIdentifier == "audioSources.refreshButton")

  let loading = AudioSourcesPresentation.make(status: empty, isReady: true, isRefreshing: false)
  #expect(loading.showsLoading)
  #expect(loading.statusText == "Loading audio sources…")
  #expect(loading.statusIdentifier == "audioSources.status")
  #expect(loading.refresh.isEnabled)

  let unsupportedStatus = AudioSourcesStatus(
    snapshot: nil, lastUpdated: nil, isStale: false, failure: .unsupported,
    metadataPassInProgress: false)
  let unsupported = AudioSourcesPresentation.make(
    status: unsupportedStatus, isReady: true, isRefreshing: false)
  #expect(unsupported.isUnsupported)
  #expect(unsupported.statusText == "Audio sources are not supported on this device.")
  #expect(!unsupported.refresh.isEnabled)

  let snapshot = AudioSourcesSnapshot(
    remembered: [],
    activeAddress: nil,
    auxiliaryActive: false,
    thisMacAddress: nil,
    activeReported: true,
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000)
  )
  let failedStatus = AudioSourcesStatus(
    snapshot: snapshot,
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
    isStale: true,
    failure: .timeout,
    metadataPassInProgress: false
  )
  let failed = AudioSourcesPresentation.make(
    status: failedStatus, isReady: true, isRefreshing: false)
  #expect(failed.isStale)
  #expect(failed.statusText == "Couldn't read audio sources. Try again.")
  #expect(failed.statusIdentifier == "audioSources.error")
  #expect(failed.refresh.isEnabled)

  let staleStatus = AudioSourcesStatus(
    snapshot: snapshot,
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
    isStale: true,
    failure: .notReady,
    metadataPassInProgress: false
  )
  let stale = AudioSourcesPresentation.make(
    status: staleStatus, isReady: false, isRefreshing: false)
  #expect(stale.isStale)
  #expect(stale.statusText == "Audio sources may be out of date.")
  #expect(!stale.refresh.isEnabled)
}

@Test func rowsShowActiveConnectedRememberedThisMacAndMetadataStates() throws {
  let phone = try presentationAddress(0x01)
  let mac = try presentationAddress(0x02)
  let tablet = try presentationAddress(0x03)
  let snapshot = AudioSourcesSnapshot(
    remembered: [
      presentationHost(
        phone, name: "Synthetic Phone", connected: true, connectionKnown: true, active: true,
        flags: 0x01, metadataState: .loaded),
      presentationHost(mac, thisMac: true, metadataState: .loading),
      presentationHost(
        tablet, name: nil, connectionKnown: false, metadataState: .failed(.unsupported)),
    ],
    activeAddress: phone,
    activeAddresses: [phone],
    auxiliaryActive: false,
    thisMacAddress: mac,
    activeReported: true,
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000)
  )
  let status = AudioSourcesStatus(
    snapshot: snapshot,
    lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
    isStale: false,
    failure: nil,
    metadataPassInProgress: true
  )
  let presentation = AudioSourcesPresentation.make(
    status: status, isReady: true, isRefreshing: false)

  #expect(presentation.rows.map(\.address) == [phone, mac, tablet])
  #expect(presentation.rows.map(\.identifier) == [
    "audioSources.row.\(phone.description)",
    "audioSources.row.\(mac.description)",
    "audioSources.row.\(tablet.description)",
  ])

  let phoneRow = presentation.rows[0]
  #expect(phoneRow.displayName == "Synthetic Phone")
  #expect(phoneRow.addressText == phone.description)
  #expect(phoneRow.isActive)
  #expect(phoneRow.isConnected)
  #expect(phoneRow.isConnectionKnown)
  #expect(phoneRow.isMetadataLoaded)
  #expect(phoneRow.flags == 0x01)
  #expect(phoneRow.metadataText == nil)
  #expect(phoneRow.badges.map(\.accessibilityIdentifier) == [
    "audioSources.activeBadge",
    "audioSources.connected",
  ])
  #expect(phoneRow.accessibilityLabel.contains("Synthetic Phone"))
  #expect(phoneRow.accessibilityValue.contains("Playing"))

  let macRow = presentation.rows[1]
  #expect(macRow.displayName == mac.description)
  #expect(macRow.isMetadataLoading)
  #expect(macRow.isThisMac)
  #expect(!macRow.isConnected)
  #expect(macRow.metadataText == "Loading name…")
  #expect(macRow.metadataIdentifier == "audioSources.metadataLoading.\(mac.description)")
  #expect(macRow.badges.map(\.accessibilityIdentifier) == [
    "audioSources.remembered",
    "audioSources.thisMac",
  ])

  let tabletRow = presentation.rows[2]
  #expect(tabletRow.displayName == tablet.description)
  #expect(tabletRow.isMetadataFailed)
  #expect(tabletRow.metadataText == "Details unavailable")
  #expect(tabletRow.metadataIdentifier == "audioSources.metadataFailed.\(tablet.description)")

  #expect(presentation.activeSummaryText == "Playing on Synthetic Phone")
  #expect(presentation.activeSummaryIdentifier == "audioSources.active")
  #expect(presentation.metadataLoadingText == "Loading device details…")
  #expect(presentation.metadataLoadingIdentifier == "audioSources.metadataLoading")
  #expect(presentation.issues.isEmpty)
}

@Test func activeSummaryAuxiliaryNoneNotReportedAndPartialIssues() throws {
  let mac = try presentationAddress(0x02)
  let baseHost = presentationHost(
    mac, name: "Synthetic Mac", connected: true, connectionKnown: true, thisMac: true,
    metadataState: .loaded)

  func make(
    activeAddress: DeviceAddress? = nil,
    auxiliary: Bool = false,
    reported: Bool = true,
    hostListFailure: AudioSourcesFailure? = nil,
    activeFailure: AudioSourcesFailure? = nil,
    localFailure: AudioSourcesFailure? = nil,
    remembered: [RememberedHost]? = nil
  ) -> AudioSourcesPresentation {
    let snapshot = AudioSourcesSnapshot(
      remembered: remembered ?? [baseHost],
      activeAddress: activeAddress,
      auxiliaryActive: auxiliary,
      thisMacAddress: mac,
      activeReported: reported,
      lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
      hostListFailure: hostListFailure,
      activeSourceFailure: activeFailure,
      localAddressFailure: localFailure
    )
    return AudioSourcesPresentation.make(
      status: AudioSourcesStatus(
        snapshot: snapshot,
        lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
        isStale: false,
        failure: nil,
        metadataPassInProgress: false
      ),
      isReady: true,
      isRefreshing: false
    )
  }

  #expect(make(auxiliary: true).activeSummaryText == "Playing on auxiliary input")
  #expect(make(reported: true).activeSummaryText == "No active source")
  #expect(make(reported: false).activeSummaryText == "Active stream not reported")
  #expect(make(activeAddress: mac).activeSummaryText == "Playing on Synthetic Mac")
  #expect(make(activeAddress: mac).rows[0].isActive)

  let partial = make(
    reported: false,
    hostListFailure: .timeout,
    activeFailure: .unsupported,
    localFailure: .timeout,
    remembered: []
  )
  #expect(partial.activeSummaryText == "Active stream not reported")
  #expect(partial.rows.isEmpty)
  #expect(partial.issues.map(\.accessibilityIdentifier) == [
    "audioSources.error.hostList",
    "audioSources.error.activeSource",
    "audioSources.error.localAddress",
  ])
  #expect(!partial.isUnavailable)

  let allUnsupported = make(
    reported: false,
    hostListFailure: .unsupported,
    activeFailure: .unsupported,
    remembered: []
  )
  #expect(allUnsupported.isUnsupported)
  #expect(allUnsupported.statusText == "Audio sources are not supported on this device.")
  #expect(allUnsupported.issues.isEmpty)

  let empty = make(reported: true, remembered: [])
  #expect(empty.emptyText == "No remembered sources")
  #expect(empty.emptyIdentifier == "audioSources.empty")
  #expect(empty.activeSummaryText == "No active source")

  let metadataFailedHost = presentationHost(
    mac, connected: false, metadataState: .failed(.timeout))
  let failedMeta = make(remembered: [metadataFailedHost])
  #expect(failedMeta.rows[0].metadataText == "Name unavailable")
  #expect(failedMeta.rows[0].displayName == mac.description)
}
