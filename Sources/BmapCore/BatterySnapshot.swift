import Foundation

/// One grouped `2.2` battery component level (QC-20).
///
/// `percent` is `nil` when the wire byte is `0xFF` (unknown); `minutesRemaining`
/// is `nil` when the wire field is `0xFFFF` (unknown). Unknown component IDs
/// are preserved verbatim as `component`/`name`; only components `0...4` have
/// documented names.
public struct BatteryComponentLevel: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let component: UInt8
  public let rawPercent: UInt8
  public let percent: UInt8?
  public let minutesRemaining: UInt16?

  public init(component: UInt8, percent: UInt8, minutesRemaining: UInt16?) {
    self.component = component
    self.rawPercent = percent
    self.percent = percent == 0xFF ? nil : percent
    self.minutesRemaining = minutesRemaining
  }

  public init(record: BatteryRecord) {
    self.init(
      component: record.component,
      percent: record.percent,
      minutesRemaining: record.minutesRemaining
    )
  }

  public var isPercentUnknown: Bool { percent == nil }
  public var isTimeUnknown: Bool { minutesRemaining == nil }

  /// Documented component names: 0 primary/single/headphones, 1 right, 2 left,
  /// 3 charging case, 4 combined buds. Unknown IDs keep "component N".
  public var name: String {
    switch component {
    case 0: "primary"
    case 1: "right"
    case 2: "left"
    case 3: "case"
    case 4: "combined"
    default: "component \(component)"
    }
  }

  public var description: String {
    let percentText = percent.map { "\($0)%" } ?? "unknown%"
    let minutesText = minutesRemaining.map { "\($0) min" } ?? "unknown time"
    return "\(name): \(percentText), \(minutesText)"
  }
}

/// Grouped `2.2` battery snapshot (QC-20).
///
/// Components are grouped by the record's component ID, never by wire position,
/// and exposed in canonical component-ID order. Duplicate component records are
/// ignored after the first record for that component (the duplicate IDs are
/// retained in `duplicateComponentIDs`); unknown component IDs are preserved in
/// `components` but never contribute to the aggregate.
///
/// ## Aggregate selection
///
/// The single header/menu-bar percentage is chosen with this deterministic
/// rule (the charging case, component `3`, is never used as the aggregate):
/// 1. A known `combined` (component `4`) record.
/// 2. Otherwise the lower of the known right (`1`) / left (`2`) bud levels
///    (ties prefer right; if only one bud is known, that known level is used).
/// 3. Otherwise a known legacy/primary (`0`) single/headphones record.
/// 4. Otherwise `nil` (unknown) — never `0 %`, and never the charging case.
///
/// `aggregateMinutesRemaining` comes from the record selected as the aggregate
/// representative and is `nil` when that record reports `0xFFFF`.
public struct BatterySnapshot: Equatable, Sendable, CustomStringConvertible {
  /// Raw decoded records in wire order, including duplicates.
  public let records: [BatteryRecord]
  /// Canonical component levels (unique component IDs, sorted ascending).
  public let components: [BatteryComponentLevel]
  /// Duplicate component IDs observed on the wire (sorted, unique).
  public let duplicateComponentIDs: [UInt8]
  public let aggregatePercent: UInt8?
  public let aggregateMinutesRemaining: UInt16?
  /// Component ID of the record chosen for the aggregate, or `nil` when
  /// unknown/no aggregate is available.
  public let aggregateComponent: UInt8?

  public init(records: [BatteryRecord]) {
    var byComponent: [UInt8: BatteryComponentLevel] = [:]
    var duplicateIDs: Set<UInt8> = []
    for record in records {
      if byComponent[record.component] != nil {
        duplicateIDs.insert(record.component)
        continue
      }
      byComponent[record.component] = BatteryComponentLevel(record: record)
    }
    let canonicalComponents = byComponent.values.sorted { $0.component < $1.component }

    let aggregate = Self.selectAggregate(from: byComponent)
    self.records = records
    self.components = canonicalComponents
    self.duplicateComponentIDs = duplicateIDs.sorted()
    self.aggregatePercent = aggregate.percent
    self.aggregateMinutesRemaining = aggregate.minutes
    self.aggregateComponent = aggregate.component
  }

  /// Decodes a complete `2.2` STATUS payload into a grouped snapshot. Malformed
  /// payloads use the same `BatteryRecord.decode` errors (invalid length,
  /// empty payload, percent out of range).
  public init(payload: [UInt8]) throws {
    self.init(records: try BatteryRecord.decode(payload))
  }

  public var percent: UInt8? { aggregatePercent }
  public var remainingMinutes: UInt16? { aggregateMinutesRemaining }
  public var isUnknown: Bool { aggregatePercent == nil }

  public func component(_ id: UInt8) -> BatteryComponentLevel? {
    components.first { $0.component == id }
  }

  public var primary: BatteryComponentLevel? { component(0) }
  public var right: BatteryComponentLevel? { component(1) }
  public var left: BatteryComponentLevel? { component(2) }
  public var chargingCase: BatteryComponentLevel? { component(3) }
  public var combined: BatteryComponentLevel? { component(4) }

  /// True when any component other than legacy/primary (`0`) is present; the
  /// app uses this (together with `DeviceCapabilities.earbudsBatteryComponents`)
  /// to choose the grouped earbuds UI for generic multi-record devices.
  public var hasNonPrimaryComponents: Bool {
    components.contains { $0.component != 0 }
  }

  public var description: String {
    let componentText = components.map(\.description).joined(separator: ", ")
    let aggregateText = aggregatePercent.map { "\($0)%" } ?? "unknown%"
    return "battery aggregate \(aggregateText) [\(componentText)]"
  }

  /// Equality is based on the grouped canonical components and aggregate, not
  /// on wire record order (`records` preserves raw order for diagnostics).
  public static func == (lhs: BatterySnapshot, rhs: BatterySnapshot) -> Bool {
    lhs.components == rhs.components
      && lhs.duplicateComponentIDs == rhs.duplicateComponentIDs
      && lhs.aggregatePercent == rhs.aggregatePercent
      && lhs.aggregateMinutesRemaining == rhs.aggregateMinutesRemaining
      && lhs.aggregateComponent == rhs.aggregateComponent
  }

  private static func selectAggregate(
    from byComponent: [UInt8: BatteryComponentLevel]
  ) -> (percent: UInt8?, minutes: UInt16?, component: UInt8?) {
    // 1. Combined buds (component 4) when its percent is known.
    if let combined = byComponent[4], let percent = combined.percent {
      return (percent, combined.minutesRemaining, 4)
    }

    // 2. Right/left buds: lower known value when both are known; a lone known
    //    bud is used as the single-value fallback. Ties prefer right (id 1).
    let knownBuds = [UInt8(1), UInt8(2)].compactMap { id -> BatteryComponentLevel? in
      guard let level = byComponent[id], level.percent != nil else { return nil }
      return level
    }
    if let lowest = knownBuds.min(by: { lhs, rhs in
      let lhsPercent = lhs.percent ?? UInt8.max
      let rhsPercent = rhs.percent ?? UInt8.max
      if lhsPercent != rhsPercent { return lhsPercent < rhsPercent }
      return lhs.component < rhs.component
    }), let percent = lowest.percent {
      return (percent, lowest.minutesRemaining, lowest.component)
    }

    // 3. Legacy/single/headphones primary record (component 0).
    if let primary = byComponent[0], let percent = primary.percent {
      return (percent, primary.minutesRemaining, 0)
    }

    // 4. Never use the charging case (component 3) or unknown IDs as the
    //    aggregate; never invent 0 %.
    return (nil, nil, nil)
  }
}
