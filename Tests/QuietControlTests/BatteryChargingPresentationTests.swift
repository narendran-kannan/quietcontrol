import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private let chargingPresentationDate = Date(timeIntervalSince1970: 1_700_000_000)
private let chargingPresentationLocale = Locale(identifier: "en_US_POSIX")
private let chargingPresentationTimeZone = TimeZone(secondsFromGMT: 0)!

private func makeEarbudsPresentation(
  status: BatteryStatus,
  isReady: Bool = true
) -> BatteryPresentation {
  let capabilities = DeviceCapabilityResolver.resolve(productID: 0x4062, firmware: "1.2.0")
  return BatteryPresentation.make(
    status: status,
    isReady: isReady,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
}

@Test func batteryStatusChargingMappingAndWithChargingPreserveBatteryFields() {
  let status = BatteryStatus(
    records: [
      BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
      BatteryRecord(percent: 70, minutesRemaining: nil, component: 2),
      BatteryRecord(percent: 55, minutesRemaining: 30, component: 3),
    ],
    lastUpdated: chargingPresentationDate,
    charging: .cableConnected
  )
  #expect(status.percent == 70)
  #expect(status.isCharging == true)
  #expect(status.charging == .cableConnected)
  #expect(status.right?.percent == 80)
  #expect(status.left?.percent == 70)
  #expect(status.chargingCase?.percent == 55)
  #expect(status.combined == nil)
  #expect(status.hasComponentBreakdown)

  let onBattery = status.withCharging(.onBattery)
  #expect(onBattery.isCharging == false)
  #expect(onBattery.percent == status.percent)
  #expect(onBattery.components == status.components)
  #expect(onBattery.lastUpdated == status.lastUpdated)
  #expect(onBattery.isStale == status.isStale)
  #expect(onBattery.charging == .onBattery)

  let unsupported = status.withCharging(.unsupported)
  #expect(unsupported.isCharging == nil)
  #expect(unsupported.charging.isUnsupported)
  #expect(unsupported.charging.isKnown == false)

  let stale = status.markedStale(failure: .timeout)
  #expect(stale.charging == .cableConnected)
  #expect(stale.isCharging == true)
  #expect(stale.failure == .timeout)

  let legacyInit = BatteryStatus(
    records: [BatteryRecord(percent: 50, minutesRemaining: nil, component: 0)],
    isCharging: true
  )
  #expect(legacyInit.charging == .cableConnected)
  #expect(legacyInit.isCharging == true)
}

@Test func batteryPresentationEarbudsComponentsChargingAndCopy() {
  let capabilities = DeviceCapabilityResolver.resolve(productID: 0x4062, firmware: "1.2.0")
  let status = BatteryStatus(
    records: [
      BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
      BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
      BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
      BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
    ],
    lastUpdated: chargingPresentationDate,
    charging: .cableConnected
  )
  let presentation = BatteryPresentation.make(
    status: status,
    isReady: true,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(presentation.valueText == "78%")
  #expect(presentation.percent == 78)
  #expect(presentation.aggregateAccessibilityIdentifier == "battery.aggregate")
  #expect(presentation.showsComponents)
  #expect(presentation.components.map(\.label) == ["Right", "Left", "Case"])
  #expect(presentation.components.map(\.valueText) == ["80%", "75%", "—"])
  #expect(presentation.components.map(\.isUnknown) == [false, false, true])
  #expect(presentation.components.map(\.accessibilityIdentifier) == [
    "battery.component.right",
    "battery.component.left",
    "battery.component.case",
  ])
  #expect(presentation.components.map(\.isLow) == [false, false, false])
  #expect(presentation.components[0].helpText.contains("2 hr remaining"))
  #expect(presentation.components[0].accessibilityLabel == "Right battery 80%")
  #expect(presentation.components[1].accessibilityLabel == "Left battery 75%")
  #expect(presentation.components[2].accessibilityLabel == "Case battery level unknown")
  #expect(presentation.components[2].helpText == "Case battery level unknown")
  #expect(presentation.charging?.state == .cableConnected)
  #expect(presentation.charging?.text == "Cable connected")
  #expect(presentation.charging?.helpText.contains("charging rate not reported") == true)
  #expect(presentation.charging?.accessibilityLabel == "Charging cable connected")
  #expect(presentation.charging?.accessibilityIdentifier == "battery.cableConnected")
  #expect(presentation.charging?.containerAccessibilityIdentifier == "battery.charging")
  #expect(!presentation.charging!.systemImage.isEmpty)
  #expect(presentation.helpText.contains("Cable connected"))
  #expect(presentation.helpText.contains("Right battery 80%"))
  #expect(presentation.accessibilityLabel.contains("Right battery 80%"))
  #expect(presentation.accessibilityLabel.contains("Left battery 75%"))
  #expect(presentation.accessibilityLabel.contains("Case battery level unknown"))
  #expect(presentation.accessibilityLabel.contains("Charging cable connected"))
  #expect(presentation.accessibilityLabel.contains("Battery 78%"))

  let onBattery = makeEarbudsPresentation(
    status: BatteryStatus(
      records: [
        BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
        BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
        BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
        BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
      ],
      lastUpdated: chargingPresentationDate,
      charging: .onBattery
    ))
  #expect(onBattery.charging?.state == .onBattery)
  #expect(onBattery.charging?.text == "On battery")
  #expect(onBattery.charging?.accessibilityLabel == "Running on battery")
  #expect(onBattery.charging?.accessibilityIdentifier == "battery.onBattery")
  #expect(onBattery.charging?.containerAccessibilityIdentifier == "battery.charging")
  #expect(onBattery.helpText.contains("Running on battery"))
  #expect(onBattery.accessibilityLabel.contains("Running on battery"))
}

@Test func batteryPresentationEarbudsAggregateAndMenuBarNeverUseCase() {
  let caseOnly = BatteryStatus(
    records: [
      BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 1),
      BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 2),
      BatteryRecord(percent: 55, minutesRemaining: 30, component: 3),
    ],
    lastUpdated: chargingPresentationDate,
    charging: .onBattery
  )
  let presentation = makeEarbudsPresentation(status: caseOnly)
  #expect(presentation.percent == nil)
  #expect(presentation.valueText == "—")
  #expect(presentation.isUnknown)
  #expect(presentation.components.map(\.label) == ["Right", "Left", "Case"])
  #expect(presentation.components.map(\.valueText) == ["—", "—", "55%"])
  #expect(presentation.components[2].percent == 55)
  #expect(presentation.isLow == false)

  let info = DeviceInfo(productID: 0x4062, variant: 1, firmware: "1.2.0")
  let menu = MenuBarPresentation.make(for: .ready(info), battery: caseOnly)
  #expect(menu.percentageText == nil)
  #expect(menu.showsPercentage == false)
  #expect(menu.isLow == false)
  #expect(menu.warningSystemImage == nil)
  #expect(menu.accessibilityLabel.contains("unknown"))

  // Lower bud controls aggregate when combined is absent/unknown.
  let lowerBud = BatteryStatus(
    records: [
      BatteryRecord(percent: 15, minutesRemaining: 30, component: 1),
      BatteryRecord(percent: 80, minutesRemaining: nil, component: 2),
      BatteryRecord(percent: 99, minutesRemaining: nil, component: 3),
      BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 4),
    ],
    lastUpdated: chargingPresentationDate
  )
  let lowPresentation = makeEarbudsPresentation(status: lowerBud)
  #expect(lowPresentation.percent == 15)
  #expect(lowPresentation.valueText == "15%")
  #expect(lowPresentation.isLow)
  #expect(lowPresentation.components.map(\.isLow) == [true, false, false])
  let lowMenu = MenuBarPresentation.make(for: .ready(info), battery: lowerBud)
  #expect(lowMenu.percentageText == "15%")
  #expect(lowMenu.isLow)
  #expect(lowMenu.warningSystemImage == "exclamationmark.triangle")

  // Combined controls aggregate and menu bar even when one bud is low.
  let combined = BatteryStatus(
    records: [
      BatteryRecord(percent: 10, minutesRemaining: 10, component: 1),
      BatteryRecord(percent: 80, minutesRemaining: nil, component: 2),
      BatteryRecord(percent: 20, minutesRemaining: nil, component: 3),
      BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
    ],
    lastUpdated: chargingPresentationDate
  )
  let combinedPresentation = makeEarbudsPresentation(status: combined)
  #expect(combinedPresentation.percent == 78)
  #expect(combinedPresentation.isLow == false)
  #expect(combinedPresentation.components.map(\.isLow) == [true, false, true])
  let combinedMenu = MenuBarPresentation.make(for: .ready(info), battery: combined)
  #expect(combinedMenu.percentageText == "78%")
  #expect(combinedMenu.isLow == false)
  #expect(combinedMenu.warningSystemImage == nil)
}

@Test func batteryPresentationHeadphonesUnchangedEvenWithChargingKnown() {
  let capabilities = DeviceCapabilityResolver.resolve(productID: 0x4066, firmware: "1.6.7")
  let records = [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)]
  let plain = BatteryStatus(
    records: records,
    lastUpdated: chargingPresentationDate
  )
  let withCharging = BatteryStatus(
    records: records,
    lastUpdated: chargingPresentationDate,
    charging: .cableConnected
  )
  let plainPresentation = BatteryPresentation.make(
    status: plain,
    isReady: true,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  let chargingPresentation = BatteryPresentation.make(
    status: withCharging,
    isReady: true,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(chargingPresentation == plainPresentation)
  #expect(chargingPresentation.showsComponents == false)
  #expect(chargingPresentation.components.isEmpty)
  #expect(chargingPresentation.charging == nil)
  #expect(chargingPresentation.valueText == "80%")
  #expect(chargingPresentation.accessibilityLabel.contains("Battery 80%"))
  #expect(!chargingPresentation.accessibilityLabel.contains("Charging cable"))
  #expect(!chargingPresentation.accessibilityLabel.contains("Right battery"))

  let info = DeviceInfo(productID: 0x4066, variant: 1, firmware: "1.6.7")
  let header = DeviceHeaderPresentation.make(
    for: .ready(info),
    battery: withCharging,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(header.battery.showsComponents == false)
  #expect(header.battery.charging == nil)
  #expect(header.battery.valueText == "80%")
  #expect(!header.accessibilityLabel.contains("Charging cable"))
  let menu = MenuBarPresentation.make(for: .ready(info), battery: withCharging)
  #expect(menu.percentageText == "80%")
  #expect(menu.isLow == false)
}

@Test func batteryPresentationGenericMultiRecordAndMissingEarbudsComponents() {
  // Generic unknown product with multi-record IDs is grouped by component ID.
  let genericStatus = BatteryStatus(
    records: [
      BatteryRecord(percent: 40, minutesRemaining: 60, component: 1),
      BatteryRecord(percent: 44, minutesRemaining: nil, component: 2),
      BatteryRecord(percent: 90, minutesRemaining: nil, component: 3),
      BatteryRecord(percent: 88, minutesRemaining: nil, component: 7),
    ],
    lastUpdated: chargingPresentationDate,
    charging: .onBattery
  )
  let generic = BatteryPresentation.make(
    status: genericStatus,
    isReady: true,
    capabilities: nil,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(generic.showsComponents)
  #expect(generic.components.map(\.label) == ["Right", "Left", "Case", "Component 7"])
  #expect(generic.components.map(\.valueText) == ["40%", "44%", "90%", "88%"])
  #expect(generic.components.map(\.accessibilityIdentifier) == [
    "battery.component.right",
    "battery.component.left",
    "battery.component.case",
    "battery.component.7",
  ])
  #expect(generic.percent == 40)
  #expect(generic.charging?.text == "On battery")

  // Earbuds capability with no records yet still shows honest — placeholders.
  let empty = makeEarbudsPresentation(status: .empty)
  #expect(empty.valueText == "—")
  #expect(empty.showsComponents)
  #expect(empty.components.map(\.label) == ["Right", "Left", "Case"])
  #expect(empty.components.map(\.valueText) == ["—", "—", "—"])
  #expect(empty.components.allSatisfy { $0.isUnknown })
  #expect(empty.charging == nil)

  // A single legacy primary record stays a single-battery presentation.
  let legacy = BatteryStatus(
    records: [BatteryRecord(percent: 60, minutesRemaining: nil, component: 0)],
    lastUpdated: chargingPresentationDate
  )
  let legacyPresentation = BatteryPresentation.make(
    status: legacy,
    isReady: true,
    capabilities: nil,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(legacyPresentation.showsComponents == false)
  #expect(legacyPresentation.components.isEmpty)
  #expect(legacyPresentation.valueText == "60%")
}

@Test func batteryPresentationHidesChargingWhenUnsupportedUnknownStaleOrNotReady() {
  let capabilities = DeviceCapabilityResolver.resolve(productID: 0x4062, firmware: "1.2.0")
  let records = [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
    BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
  ]
  for charging: BatteryChargingStatus in [.unsupported, .unknown] {
    let status = BatteryStatus(
      records: records,
      lastUpdated: chargingPresentationDate,
      charging: charging
    )
    let presentation = BatteryPresentation.make(
      status: status,
      isReady: true,
      capabilities: capabilities,
      locale: chargingPresentationLocale,
      timeZone: chargingPresentationTimeZone
    )
    #expect(presentation.charging == nil, "\(charging)")
    #expect(presentation.showsComponents)
    #expect(presentation.isFresh)
    #expect(!presentation.accessibilityLabel.contains("Charging cable"))
    #expect(!presentation.accessibilityLabel.contains("Running on battery"))
  }

  let stale = BatteryStatus(
    records: records,
    lastUpdated: chargingPresentationDate,
    isStale: true,
    failure: .timeout,
    charging: .cableConnected
  )
  let stalePresentation = BatteryPresentation.make(
    status: stale,
    isReady: true,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(stalePresentation.charging == nil)
  #expect(stalePresentation.caption == "Battery unavailable")
  #expect(stalePresentation.components.allSatisfy { !$0.isLow })
  #expect(stalePresentation.components.allSatisfy { $0.isStale })

  let notReady = BatteryPresentation.make(
    status: BatteryStatus(
      records: records,
      lastUpdated: chargingPresentationDate,
      charging: .cableConnected
    ),
    isReady: false,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(notReady.charging == nil)
  #expect(notReady.isStale)
}

@Test func deviceHeaderAndMenuBarUseAggregateForEarbudsWithCapabilities() {
  let info = DeviceInfo(
    productID: 0x4062,
    variant: 1,
    firmware: "1.2.0",
    diagnostics: LinkDiagnostics(advertisedName: "Desk Earbuds")
  )
  let capabilities = DeviceCapabilityResolver.resolve(productID: 0x4062, firmware: "1.2.0")
  let status = BatteryStatus(
    records: [
      BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
      BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
      BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
      BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
    ],
    lastUpdated: chargingPresentationDate,
    charging: .cableConnected
  )
  let header = DeviceHeaderPresentation.make(
    for: .ready(info),
    battery: status,
    capabilities: capabilities,
    locale: chargingPresentationLocale,
    timeZone: chargingPresentationTimeZone
  )
  #expect(header.battery.valueText == "78%")
  #expect(header.battery.showsComponents)
  #expect(header.battery.components.map(\.valueText) == ["80%", "75%", "—"])
  #expect(header.battery.charging?.text == "Cable connected")
  #expect(header.accessibilityLabel.contains("Desk Earbuds"))
  #expect(header.accessibilityLabel.contains("Right battery 80%"))
  #expect(header.accessibilityLabel.contains("Charging cable connected"))
  let menu = MenuBarPresentation.make(for: .ready(info), battery: status)
  #expect(menu.percentageText == "78%")
  #expect(menu.isLow == false)
  #expect(menu.warningSystemImage == nil)
  #expect(menu.systemImage == "headphones")
}
