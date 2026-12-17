import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
private let fixedLocale = Locale(identifier: "en_US_POSIX")
private let fixedTimeZone = TimeZone(secondsFromGMT: 0)!

// MARK: - BatteryStatus derivation

@Test func batteryStatusSingleComponentPreservesValuesAndMinutes() {
  let records = [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)
  ]
  let status = BatteryStatus(records: records, lastUpdated: fixedDate)
  #expect(status.percent == 80)
  #expect(status.remainingMinutes == 120)
  #expect(status.components.count == 1)
  #expect(status.components.first?.component == 0)
  #expect(status.components.first?.name == "primary")
  #expect(status.components.first?.percent == 80)
  #expect(status.components.first?.minutesRemaining == 120)
  #expect(status.isUnknown == false)
  #expect(status.isLow == false)
  #expect(status.isStale == false)
  #expect(status.lastUpdated == fixedDate)
  #expect(status.failure == nil)
  #expect(status.isCharging == nil)
}

@Test func batteryStatusEarbudsPreferCombinedAndPreservePerBudUnknowns() {
  let records = [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
    BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
  ]
  let status = BatteryStatus(records: records)
  #expect(status.components.count == 4)
  #expect(status.components.map(\.name) == ["right", "left", "case", "combined"])
  #expect(status.components[0].percent == 80)
  #expect(status.components[1].minutesRemaining == nil)
  #expect(status.components[2].percent == nil)
  #expect(status.components[3].percent == 78)
  // Combined record wins for the header aggregate and keeps its minutes.
  #expect(status.percent == 78)
  #expect(status.remainingMinutes == 120)
  #expect(status.isUnknown == false)

  // Without a combined record, use the lower known right/left bud and exclude
  // the charging case. Minutes follow the representative (lower) bud.
  let lowerBud = BatteryStatus(records: [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 70, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 10, minutesRemaining: nil, component: 3),
  ])
  #expect(lowerBud.percent == 70)
  #expect(lowerBud.remainingMinutes == nil)

  // Ties keep the deterministic right bud as representative.
  let tied = BatteryStatus(records: [
    BatteryRecord(percent: 75, minutesRemaining: 75, component: 2),
    BatteryRecord(percent: 75, minutesRemaining: 80, component: 1),
  ])
  #expect(tied.percent == 75)
  #expect(tied.remainingMinutes == 80)

  // Only the case reports a known level -> the aggregate stays unknown; the
  // case is never shown as the main battery.
  let caseOnly = BatteryStatus(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 1),
    BatteryRecord(percent: 55, minutesRemaining: 30, component: 3),
  ])
  #expect(caseOnly.percent == nil)
  #expect(caseOnly.remainingMinutes == nil)
  #expect(caseOnly.chargingCase?.percent == 55)
  #expect(caseOnly.chargingCase?.minutesRemaining == 30)
  #expect(caseOnly.isUnknown)
  #expect(caseOnly.isLow == false)
}

@Test func batteryStatusUnknownAllFFIsUnknownNeverZero() {
  let status = BatteryStatus(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 4),
  ])
  #expect(status.percent == nil)
  #expect(status.isUnknown)
  #expect(status.isLow == false)
  #expect(status.remainingMinutes == nil)
  #expect(status.components.allSatisfy { $0.percent == nil })
}

@Test func batteryStatusRealZeroIsLowAndDistinctFromUnknown() {
  let zero = BatteryStatus(records: [
    BatteryRecord(percent: 0, minutesRemaining: 0, component: 0)
  ])
  #expect(zero.percent == 0)
  #expect(zero.isUnknown == false)
  #expect(zero.isLow)
  #expect(zero.remainingMinutes == 0)

  let unknownPercent = BatteryStatus(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: 0, component: 0)
  ])
  #expect(unknownPercent.percent == nil)
  #expect(unknownPercent.isUnknown)
  #expect(unknownPercent.isLow == false)
  // Aggregate time follows the representative record; with no known percent
  // there is no representative, while the per-component minutes stay intact.
  #expect(unknownPercent.remainingMinutes == nil)
  #expect(unknownPercent.components.first?.minutesRemaining == 0)
}

@Test func batteryStatusLowThresholdIsTwentyAndBelow() {
  for (percent, expectedLow) in [(20, true), (19, true), (0, true), (21, false), (80, false)] {
    let status = BatteryStatus(records: [
      BatteryRecord(percent: UInt8(percent), minutesRemaining: nil, component: 0)
    ])
    #expect(status.isLow == expectedLow, "percent \(percent)")
  }
  let unknown = BatteryStatus(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0)
  ])
  #expect(unknown.isLow == false)
}

@Test func batteryStatusMarkedStaleRetainsKnownValueTimestampAndComponents() {
  let fresh = BatteryStatus(
    records: [
      BatteryRecord(percent: 34, minutesRemaining: 45, component: 0)
    ],
    lastUpdated: fixedDate
  )
  let stale = fresh.markedStale(failure: .timeout)
  #expect(stale.percent == 34)
  #expect(stale.remainingMinutes == 45)
  #expect(stale.lastUpdated == fixedDate)
  #expect(stale.components == fresh.components)
  #expect(stale.isStale)
  #expect(stale.failure == .timeout)
  #expect(stale.isUnknown == false)

  // Preserves an existing failure when marking stale without a new reason.
  #expect(stale.markedStale().failure == .timeout)

  let empty = BatteryStatus.empty
  #expect(empty.isUnknown)
  #expect(empty.isStale)
  #expect(empty.isEmpty)
}

@Test func batteryFailureMapsSessionAndLinkErrors() {
  #expect(BatteryFailure.map(SessionError.notReady) == .notReady)
  #expect(BatteryFailure.map(BmapLinkError.cancelled) == .cancelled)
  #expect(BatteryFailure.map(BmapLinkError.notConnected) == .disconnected)
  #expect(BatteryFailure.map(BmapLinkError.transportClosed) == .disconnected)
  #expect(
    BatteryFailure.map(
      BmapLinkError.timeout(
        address: BmapRequests.batteryAddress,
        expectation: .status,
        duration: .seconds(4)
      )
    ) == .timeout
  )
  #expect(BatteryFailure.map(BmapDecodeError.emptyPayload(field: "battery")) == .malformedResponse)
  #expect(BatteryFailure.map(BatteryFailure.failed("x")) == .failed("x"))
  #expect(BatteryFailure.map(CancellationError()) == .cancelled)
}

// MARK: - Timestamp / duration formatting

@Test func batteryTimestampAndDurationFormattingIsDeterministic() {
  let time = BatteryTimestampFormatter.time(fixedDate, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(!time.isEmpty)
  #expect(time.contains("10:13"))
  let dateTime = BatteryTimestampFormatter.dateTime(
    fixedDate, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(!dateTime.isEmpty)
  #expect(dateTime.contains("10:13"))
  #expect(BatteryDurationFormatter.format(minutes: 59) == "59 min remaining")
  #expect(BatteryDurationFormatter.format(minutes: 60) == "1 hr remaining")
  #expect(BatteryDurationFormatter.format(minutes: 90) == "1 hr 30 min remaining")
}

// MARK: - BatteryPresentation

@Test func batteryPresentationFreshKnownLowUnknownAndStaleStates() {
  let fresh = BatteryStatus(
    records: [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)],
    lastUpdated: fixedDate
  )
  let freshPresentation = BatteryPresentation.make(
    status: fresh,
    isReady: true,
    locale: fixedLocale,
    timeZone: fixedTimeZone
  )
  let expectedTime = BatteryTimestampFormatter.time(
    fixedDate, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(freshPresentation.valueText == "80%")
  #expect(freshPresentation.percent == 80)
  #expect(freshPresentation.isUnknown == false)
  #expect(freshPresentation.isLow == false)
  #expect(freshPresentation.isStale == false)
  #expect(freshPresentation.isFresh)
  #expect(freshPresentation.caption == nil)
  #expect(freshPresentation.remainingText == "2 hr remaining")
  #expect(freshPresentation.helpText.contains("Battery 80%"))
  #expect(freshPresentation.helpText.contains("2 hr remaining"))
  #expect(freshPresentation.helpText.contains(expectedTime))
  #expect(freshPresentation.accessibilityLabel.contains("Battery 80%"))
  #expect(freshPresentation.accessibilityLabel.contains("2 hr remaining"))
  #expect(freshPresentation.accessibilityLabel.contains(expectedTime))

  let low = BatteryStatus(
    records: [BatteryRecord(percent: 20, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate
  )
  let lowPresentation = BatteryPresentation.make(
    status: low, isReady: true, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(lowPresentation.valueText == "20%")
  #expect(lowPresentation.isLow)
  #expect(lowPresentation.accessibilityLabel.contains("low battery"))

  let notLow = BatteryStatus(
    records: [BatteryRecord(percent: 21, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate
  )
  let notLowPresentation = BatteryPresentation.make(
    status: notLow, isReady: true, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(notLowPresentation.isLow == false)
  #expect(notLowPresentation.valueText == "21%")

  let zero = BatteryStatus(
    records: [BatteryRecord(percent: 0, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate
  )
  let zeroPresentation = BatteryPresentation.make(
    status: zero, isReady: true, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(zeroPresentation.valueText == "0%")
  #expect(zeroPresentation.isLow)
  #expect(zeroPresentation.isUnknown == false)

  let unknown = BatteryStatus(
    records: [BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate
  )
  let unknownPresentation = BatteryPresentation.make(
    status: unknown, isReady: true, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(unknownPresentation.valueText == "—")
  #expect(unknownPresentation.isUnknown)
  #expect(unknownPresentation.isLow == false)
  #expect(unknownPresentation.caption == nil)
  #expect(unknownPresentation.helpText.contains("Battery level unknown"))
  #expect(unknownPresentation.accessibilityLabel.contains("Battery level unknown"))
  #expect(!unknownPresentation.valueText.contains("0%"))

  let stale = fresh.markedStale(failure: .timeout)
  let stalePresentation = BatteryPresentation.make(
    status: stale, isReady: true, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(stalePresentation.valueText == "80%")
  #expect(stalePresentation.isStale)
  #expect(stalePresentation.isUnavailable)
  #expect(stalePresentation.isLow == false)
  #expect(stalePresentation.caption == "Battery unavailable")
  #expect(stalePresentation.helpText.contains("Battery unavailable"))
  #expect(stalePresentation.helpText.contains("request timed out"))
  #expect(stalePresentation.helpText.contains("Last known 80%"))
  #expect(stalePresentation.helpText.contains(expectedTime))
  #expect(stalePresentation.accessibilityLabel.contains("Battery unavailable"))
  #expect(stalePresentation.accessibilityLabel.lowercased().contains("last known 80%"))
  #expect(stalePresentation.accessibilityLabel.contains(expectedTime))

  let staleUnknown = BatteryStatus(
    records: [BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate,
    isStale: true,
    failure: .disconnected
  )
  let staleUnknownPresentation = BatteryPresentation.make(
    status: staleUnknown, isReady: true, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(staleUnknownPresentation.valueText == "—")
  #expect(staleUnknownPresentation.caption == "Battery unavailable")
  #expect(staleUnknownPresentation.helpText.contains("No recent reading"))

  // Not ready makes even a previously fresh read stale/unavailable.
  let notReady = BatteryPresentation.make(
    status: fresh, isReady: false, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(notReady.isStale)
  #expect(notReady.caption == "Battery unavailable")
  #expect(notReady.valueText == "80%")
}

// MARK: - Header presentation / status / actions

@Test func headerStatusCopyCoversEverySessionState() {
  let readyInfo = DeviceInfo(
    productID: 0x4066,
    variant: 1,
    firmware: "1.0.0",
    diagnostics: LinkDiagnostics(advertisedName: "Desk Headphones")
  )

  #expect(DeviceHeaderPresentation.make(for: .idle).status == "Not connected")
  #expect(DeviceHeaderPresentation.make(for: .connecting).status == "Connecting…")
  #expect(
    DeviceHeaderPresentation.make(for: .reconnecting(attempt: 3)).status
      == "Reconnecting (attempt 3)")
  #expect(
    DeviceHeaderPresentation.make(for: .unavailable(.headphonesNotFound)).status
      == "Headphones not found")
  for reason in [
    UnavailableReason.bluetoothOff,
    .bluetoothUnauthorized,
    .bluetoothUnsupported,
    .bluetoothUnavailable("adapter resetting"),
  ] {
    #expect(
      DeviceHeaderPresentation.make(for: .unavailable(reason)).status
        == "Bluetooth unavailable")
  }
  let timedOut = DeviceHeaderPresentation.make(
    for: .unavailable(.timedOut(operation: "connect")))
  #expect(timedOut.status.contains("Timed out"))
  #expect(timedOut.status.contains("connect"))

  let connectionFailed = DeviceHeaderPresentation.make(
    for: .failed(.connectionFailed("boom")))
  #expect(connectionFailed.status.contains("Connection failed"))
  #expect(connectionFailed.status.contains("boom"))

  let probeFailed = DeviceHeaderPresentation.make(
    for: .failed(.capabilityProbeFailed("bad identity")))
  #expect(probeFailed.status.contains("bad identity"))

  let protocolFailed = DeviceHeaderPresentation.make(
    for: .failed(.protocolViolation("unexpected op")))
  #expect(protocolFailed.status.contains("unexpected op"))

  let unexpectedFailed = DeviceHeaderPresentation.make(
    for: .failed(.unexpected("oops")))
  #expect(unexpectedFailed.status.contains("oops"))

  let ready = DeviceHeaderPresentation.make(for: .ready(readyInfo))
  #expect(ready.status == "Connected")
  #expect(ready.title == "Desk Headphones")
  #expect(ready.subtitle.contains("QuietComfort Ultra Headphones (Gen 1)"))
}

@Test func headerActionsMatchStateWithoutContradictions() {
  let idle = DeviceHeaderPresentation.make(for: .idle)
  #expect(idle.actions.map(\.kind) == [.connect])
  #expect(idle.actions.first?.accessibilityIdentifier == "header.connectButton")
  #expect(idle.actions.allSatisfy { !$0.title.isEmpty && !$0.help.isEmpty })

  let connecting = DeviceHeaderPresentation.make(for: .connecting)
  #expect(connecting.actions.map(\.kind) == [.cancel])
  #expect(connecting.showsDisconnect == false)

  let reconnecting = DeviceHeaderPresentation.make(for: .reconnecting(attempt: 2))
  #expect(reconnecting.actions.map(\.kind) == [.cancel])

  let info = DeviceInfo(productID: 0x4082, variant: 1, firmware: "2.0.1")
  let ready = DeviceHeaderPresentation.make(for: .ready(info))
  #expect(ready.actions.map(\.kind) == [.refresh, .disconnect])
  #expect(ready.showsDisconnect)
  #expect(ready.actions.first?.isEnabled == true)
  #expect(ready.actions.first?.showsProgress == false)
  #expect(ready.actions.first?.accessibilityIdentifier == "header.refreshButton")

  let refreshing = DeviceHeaderPresentation.make(
    for: .ready(info), isRefreshingBattery: true)
  #expect(refreshing.actions.first?.kind == .refresh)
  #expect(refreshing.actions.first?.isEnabled == false)
  #expect(refreshing.actions.first?.showsProgress == true)

  let bluetoothOff = DeviceHeaderPresentation.make(for: .unavailable(.bluetoothOff))
  #expect(bluetoothOff.actions.map(\.kind) == [.retry, .openBluetoothSettings])
  #expect(bluetoothOff.showsDisconnect == false)
  // Existing onboarding accessibility IDs stay stable after moving actions
  // into the header.
  #expect(bluetoothOff.actions[0].accessibilityIdentifier == "onboarding.retryButton")
  #expect(
    bluetoothOff.actions[1].accessibilityIdentifier
      == "onboarding.openBluetoothSettingsButton")

  let notFound = DeviceHeaderPresentation.make(for: .unavailable(.headphonesNotFound))
  #expect(notFound.actions.map(\.kind) == [.retry])

  let failed = DeviceHeaderPresentation.make(for: .failed(.connectionFailed("boom")))
  #expect(failed.actions.map(\.kind) == [.retry])
  #expect(failed.actions[0].accessibilityIdentifier == "onboarding.retryButton")
}

@Test func headerBatteryFreshnessLowStylingAndLongNamesAccessibility() {
  let longName = "QuietComfort Ultra Headphones " + String(repeating: "y", count: 80)
  let info = DeviceInfo(
    productID: 0x4082,
    variant: 1,
    firmware: "2.0.1",
    diagnostics: LinkDiagnostics(advertisedName: longName)
  )
  let lowBattery = BatteryStatus(
    records: [BatteryRecord(percent: 15, minutesRemaining: 30, component: 0)],
    lastUpdated: fixedDate
  )
  let header = DeviceHeaderPresentation.make(
    for: .ready(info),
    battery: lowBattery,
    locale: fixedLocale,
    timeZone: fixedTimeZone
  )
  #expect(header.title.count == DeviceNameFormatter.defaultMaxLength)
  #expect(header.fullTitle == longName)
  #expect(header.status == "Connected")
  #expect(header.battery.valueText == "15%")
  #expect(header.battery.isLow)
  #expect(header.battery.caption == nil)
  let expectedTime = BatteryTimestampFormatter.time(
    fixedDate, locale: fixedLocale, timeZone: fixedTimeZone)
  #expect(header.battery.helpText.contains(expectedTime))
  #expect(header.accessibilityLabel.contains(longName))
  #expect(header.accessibilityLabel.contains("Battery 15%"))
  #expect(header.accessibilityLabel.contains("low battery"))
  #expect(header.accessibilityLabel.contains(expectedTime))

  let staleHeader = DeviceHeaderPresentation.make(
    for: .reconnecting(attempt: 2),
    battery: lowBattery,
    locale: fixedLocale,
    timeZone: fixedTimeZone
  )
  #expect(staleHeader.status == "Reconnecting (attempt 2)")
  #expect(staleHeader.battery.isStale)
  #expect(staleHeader.battery.caption == "Battery unavailable")
  #expect(staleHeader.battery.isLow == false)
  #expect(staleHeader.battery.valueText == "15%")
  #expect(staleHeader.accessibilityLabel.contains(staleHeader.subtitle))
  #expect(staleHeader.accessibilityLabel.contains("Battery unavailable"))
}

// MARK: - Menu-bar presentation

@Test func menuBarPresentationShowsPercentageOnlyWhenReadyFreshKnown() {
  let fresh = BatteryStatus(
    records: [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)],
    lastUpdated: fixedDate
  )
  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.0.0")

  let normal = MenuBarPresentation.make(for: .ready(info), battery: fresh)
  #expect(normal.systemImage == "headphones")
  #expect(normal.warningSystemImage == nil)
  #expect(normal.percentageText == "80%")
  #expect(normal.showsPercentage)
  #expect(normal.isLow == false)
  #expect(normal.accessibilityLabel.contains("Connected"))
  #expect(normal.accessibilityLabel.contains("80%"))

  let low = BatteryStatus(
    records: [BatteryRecord(percent: 20, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate
  )
  let lowPresentation = MenuBarPresentation.make(for: .ready(info), battery: low)
  #expect(lowPresentation.percentageText == "20%")
  #expect(lowPresentation.warningSystemImage == "exclamationmark.triangle")
  #expect(lowPresentation.isLow)
  #expect(lowPresentation.accessibilityLabel.contains("low battery"))

  let notLow = BatteryStatus(
    records: [BatteryRecord(percent: 21, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate
  )
  let notLowPresentation = MenuBarPresentation.make(for: .ready(info), battery: notLow)
  #expect(notLowPresentation.warningSystemImage == nil)
  #expect(notLowPresentation.isLow == false)

  let unknown = BatteryStatus(
    records: [BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0)],
    lastUpdated: fixedDate
  )
  let unknownPresentation = MenuBarPresentation.make(for: .ready(info), battery: unknown)
  #expect(unknownPresentation.percentageText == nil)
  #expect(unknownPresentation.showsPercentage == false)
  #expect(unknownPresentation.warningSystemImage == nil)
  #expect(unknownPresentation.accessibilityLabel.contains("unknown"))

  let stale = fresh.markedStale(failure: .timeout)
  let stalePresentation = MenuBarPresentation.make(for: .ready(info), battery: stale)
  #expect(stalePresentation.percentageText == nil)
  #expect(stalePresentation.warningSystemImage == nil)
  #expect(stalePresentation.isLow == false)
  #expect(stalePresentation.accessibilityLabel.contains("unavailable"))

  let defaultBattery = MenuBarPresentation.make(for: .ready(info), battery: nil)
  #expect(defaultBattery.percentageText == nil)
  #expect(defaultBattery.accessibilityLabel.contains("unavailable"))
}

@Test func menuBarPresentationHidesPercentageWhenNotReady() {
  let fresh = BatteryStatus(
    records: [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)],
    lastUpdated: fixedDate
  )
  let states: [(SessionState, String)] = [
    (.idle, "Not connected"),
    (.connecting, "Connecting…"),
    (.reconnecting(attempt: 2), "Reconnecting (attempt 2)"),
    (.unavailable(.headphonesNotFound), "Headphones not found"),
    (.unavailable(.bluetoothOff), "Bluetooth unavailable"),
    (.failed(.connectionFailed("boom")), "boom"),
  ]
  for (state, expected) in states {
    let presentation = MenuBarPresentation.make(for: state, battery: fresh)
    #expect(presentation.systemImage == "headphones")
    #expect(presentation.percentageText == nil)
    #expect(presentation.warningSystemImage == nil)
    #expect(presentation.isLow == false)
    #expect(presentation.accessibilityLabel.contains(expected))
  }
}
