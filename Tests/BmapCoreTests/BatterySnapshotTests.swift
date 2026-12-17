import BmapCore
import Foundation
import Testing

@Test func batterySnapshotGroupsEarbudsByComponentInAnyOrder() {
  let records = [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
    BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
  ]
  let snapshot = BatterySnapshot(records: records)
  #expect(snapshot.aggregatePercent == 78)
  #expect(snapshot.aggregateMinutesRemaining == 120)
  #expect(snapshot.aggregateComponent == 4)
  #expect(snapshot.components.map(\.component) == [1, 2, 3, 4])
  #expect(snapshot.components.map(\.name) == ["right", "left", "case", "combined"])
  #expect(snapshot.right?.percent == 80)
  #expect(snapshot.right?.minutesRemaining == 120)
  #expect(snapshot.left?.percent == 75)
  #expect(snapshot.left?.minutesRemaining == nil)
  #expect(snapshot.chargingCase?.percent == nil)
  #expect(snapshot.chargingCase?.isPercentUnknown == true)
  #expect(snapshot.combined?.percent == 78)
  #expect(snapshot.hasNonPrimaryComponents)
  #expect(snapshot.duplicateComponentIDs.isEmpty)

  // Shuffled wire order yields the same grouped snapshot and aggregate.
  let shuffled = BatterySnapshot(records: [
    records[3], records[1], records[2], records[0],
  ])
  #expect(shuffled == snapshot)
  #expect(shuffled.percent == 78)
  #expect(shuffled.remainingMinutes == 120)
  #expect(shuffled.isUnknown == false)

  let reversed = BatterySnapshot(records: Array(records.reversed()))
  #expect(reversed == snapshot)
}

@Test func batterySnapshotFallsBackToLowerKnownBudWithoutCombined() {
  let records = [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 45, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 90, minutesRemaining: 600, component: 3),
  ]
  let snapshot = BatterySnapshot(records: records)
  #expect(snapshot.aggregatePercent == 45)
  #expect(snapshot.aggregateMinutesRemaining == nil)
  #expect(snapshot.aggregateComponent == 2)
  #expect(snapshot.chargingCase?.percent == 90)

  // An unknown combined record (0xFF) is skipped in favour of known buds.
  let combinedUnknown = BatterySnapshot(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: 30, component: 4),
    BatteryRecord(percent: 60, minutesRemaining: 10, component: 1),
    BatteryRecord(percent: 55, minutesRemaining: 20, component: 2),
  ])
  #expect(combinedUnknown.aggregatePercent == 55)
  #expect(combinedUnknown.aggregateMinutesRemaining == 20)
  #expect(combinedUnknown.aggregateComponent == 2)

  // A lone known bud is used as the single-value fallback.
  let loneBud = BatterySnapshot(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 61, minutesRemaining: 40, component: 1),
  ])
  #expect(loneBud.aggregatePercent == 61)
  #expect(loneBud.aggregateMinutesRemaining == 40)
  #expect(loneBud.aggregateComponent == 1)

  // Equal bud levels keep the deterministic right-bud representative.
  let tied = BatterySnapshot(records: [
    BatteryRecord(percent: 62, minutesRemaining: 33, component: 2),
    BatteryRecord(percent: 62, minutesRemaining: 44, component: 1),
  ])
  #expect(tied.aggregatePercent == 62)
  #expect(tied.aggregateMinutesRemaining == 44)
  #expect(tied.aggregateComponent == 1)
}

@Test func batterySnapshotNeverUsesCaseOrUnknownComponentForAggregate() {
  let caseOnly = BatterySnapshot(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 1),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 55, minutesRemaining: 30, component: 3),
  ])
  #expect(caseOnly.aggregatePercent == nil)
  #expect(caseOnly.aggregateMinutesRemaining == nil)
  #expect(caseOnly.aggregateComponent == nil)
  #expect(caseOnly.isUnknown)
  #expect(caseOnly.chargingCase?.percent == 55)
  #expect(caseOnly.chargingCase?.minutesRemaining == 30)

  // Unknown component IDs are preserved but never selected as aggregate.
  let unknown = BatterySnapshot(records: [
    BatteryRecord(percent: 91, minutesRemaining: 100, component: 7),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 1),
    BatteryRecord(percent: 55, minutesRemaining: 30, component: 3),
  ])
  #expect(unknown.aggregatePercent == nil)
  #expect(unknown.aggregateComponent == nil)
  #expect(unknown.component(7)?.percent == 91)
  #expect(unknown.component(7)?.name == "component 7")
  #expect(unknown.components.map(\.component) == [1, 3, 7])

  let allUnknown = BatterySnapshot(records: [
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 4),
  ])
  #expect(allUnknown.aggregatePercent == nil)
  #expect(allUnknown.isUnknown)
}

@Test func batterySnapshotLegacySinglePrimaryRecordIsUnchanged() {
  let snapshot = BatterySnapshot(records: [
    BatteryRecord(percent: 60, minutesRemaining: nil, component: 0)
  ])
  #expect(snapshot.aggregatePercent == 60)
  #expect(snapshot.aggregateMinutesRemaining == nil)
  #expect(snapshot.aggregateComponent == 0)
  #expect(snapshot.primary?.percent == 60)
  #expect(snapshot.components.count == 1)
  #expect(snapshot.hasNonPrimaryComponents == false)

}

@Test func batterySnapshotHandlesDuplicatesAndUnknownComponentIDsDefensively() {
  let duplicate = BatterySnapshot(records: [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 50, minutesRemaining: 60, component: 1),
    BatteryRecord(percent: 70, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 10, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 99, minutesRemaining: nil, component: 4),
    BatteryRecord(percent: 40, minutesRemaining: nil, component: 4),
  ])
  // First occurrence per component wins; duplicates are counted, not invented.
  #expect(duplicate.duplicateComponentIDs == [1, 2, 4])
  #expect(duplicate.components.map(\.component) == [1, 2, 4])
  #expect(duplicate.right?.percent == 80)
  #expect(duplicate.left?.percent == 70)
  #expect(duplicate.combined?.percent == 99)
  #expect(duplicate.aggregatePercent == 99)
  #expect(duplicate.records.count == 6)

  // Same duplicate values in a different wire order compare equal.
  let a = BatterySnapshot(records: [
    BatteryRecord(percent: 60, minutesRemaining: 10, component: 1),
    BatteryRecord(percent: 40, minutesRemaining: 20, component: 2),
    BatteryRecord(percent: 55, minutesRemaining: nil, component: 9),
  ])
  let b = BatterySnapshot(records: [
    BatteryRecord(percent: 55, minutesRemaining: nil, component: 9),
    BatteryRecord(percent: 40, minutesRemaining: 20, component: 2),
    BatteryRecord(percent: 60, minutesRemaining: 10, component: 1),
  ])
  #expect(a == b)
  #expect(a.aggregatePercent == 40)
  #expect(a.component(9)?.name == "component 9")
}

@Test func batterySnapshotDecodesPayloadAndRejectsMalformedOrShortPayloads() throws {
  let payload: [UInt8] = [
    80, 0x00, 0x78, 1,  // right 80%, 120 min
    45, 0xFF, 0xFF, 2,  // left 45%, unknown min
    0xFF, 0xFF, 0xFF, 3,  // case unknown
  ]
  let snapshot = try BatterySnapshot(payload: payload)
  #expect(snapshot.records.count == 3)
  #expect(snapshot.aggregatePercent == 45)
  #expect(snapshot.left?.minutesRemaining == nil)
  #expect(snapshot.chargingCase?.percent == nil)
  #expect(snapshot.components.map(\.name) == ["right", "left", "case"])

  let records = try BatteryRecord.decode(payload)
  #expect(records.map(\.component) == [1, 2, 3])
  #expect(records[0].percentValue == 80)
  #expect(records[1].isTimeUnknown)
  #expect(records[2].isPercentUnknown)

  // Short/unaligned payloads and out-of-range percentages are rejected.
  for invalid: [UInt8] in [[], [40], [40, 0], [40, 0, 10], [40, 0, 10, 0, 5]] {
    #expect(throws: BmapDecodeError.invalidLength(
      field: "battery", actual: invalid.count, multipleOf: 4)) {
      try BatterySnapshot(payload: invalid)
    }
    #expect(throws: BmapDecodeError.invalidLength(
      field: "battery", actual: invalid.count, multipleOf: 4)) {
      try BatteryRecord.decode(invalid)
    }
  }
  #expect(throws: BmapDecodeError.valueOutOfRange(
    field: "battery percent", value: 101, min: 0, max: 100)) {
    try BatterySnapshot(payload: [101, 0, 10, 0])
  }

  // Unknown component IDs decode and group without throwing.
  let unknownID = try BatterySnapshot(payload: [90, 0x00, 0x0A, 42])
  #expect(unknownID.component(42)?.percent == 90)
  #expect(unknownID.aggregatePercent == nil)
  #expect(unknownID.components.first?.name == "component 42")
}

@Test func chargingStateDistinguishesCableConnectedFromOnBattery() throws {
  let onBattery = try ChargingState(payload: [0])
  #expect(onBattery.rawValue == 0)
  #expect(onBattery.isCharging == false)
  #expect(onBattery.isOnBattery)
  #expect(onBattery.isCableConnected == false)
  #expect(onBattery.description == "on battery")

  let cable = try ChargingState(payload: [1])
  #expect(cable.rawValue == 1)
  #expect(cable.isCharging == true)
  #expect(cable.isCableConnected)
  #expect(cable.isOnBattery == false)
  #expect(cable.description == "cable connected")

  #expect(throws: BmapDecodeError.emptyPayload(field: "charging state")) {
    try ChargingState(payload: [])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "charging state", expected: 1, actual: 2)) {
    try ChargingState(payload: [0, 0])
  }
  #expect(throws: BmapDecodeError.unsupportedValue(
    field: "charging state", value: 2)) {
    try ChargingState(payload: [2])
  }
  #expect(throws: BmapDecodeError.unsupportedValue(
    field: "charging state", value: 0xFF)) {
    try ChargingState(payload: [0xFF])
  }
}
