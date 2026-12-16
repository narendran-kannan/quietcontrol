import Foundation

public enum BmapDecodeError: Error, Equatable, Sendable, CustomStringConvertible {
  case malformedPayload(field: String, expectedAtLeast: Int, actual: Int)
  case invalidLength(field: String, actual: Int, multipleOf: Int)
  case emptyPayload(field: String)
  case invalidUTF8(field: String)
  case unexpectedLength(field: String, expected: Int, actual: Int)
  case valueOutOfRange(field: String, value: Int, min: Int, max: Int)
  case unsupportedValue(field: String, value: Int)
  case malformed(field: String, reason: String)

  public var description: String {
    switch self {
    case .malformedPayload(let field, let expected, let actual):
      "\(field): malformed payload (need at least \(expected) bytes, got \(actual))"
    case .invalidLength(let field, let actual, let multiple):
      "\(field): invalid payload length \(actual) (expected a non-zero multiple of \(multiple))"
    case .emptyPayload(let field):
      "\(field): empty payload"
    case .invalidUTF8(let field):
      "\(field): payload is not valid UTF-8"
    case .unexpectedLength(let field, let expected, let actual):
      "\(field): unexpected payload length \(actual) (expected \(expected))"
    case .valueOutOfRange(let field, let value, let min, let max):
      "\(field): value \(value) out of range \(min)...\(max)"
    case .unsupportedValue(let field, let value):
      "\(field): unsupported value \(value)"
    case .malformed(let field, let reason):
      "\(field): malformed payload (\(reason))"
    }
  }
}

/// Known QuietComfort Ultra product identifiers returned by `0.3`.
public enum ProductModel: Equatable, Hashable, Sendable, CustomStringConvertible {
  case qcUltraGen1
  case qcUltraGen2
  case qcUltraEarbuds2
  case unknown(UInt16)

  public init(productID: UInt16) {
    switch productID {
    case 0x4066: self = .qcUltraGen1
    case 0x4082: self = .qcUltraGen2
    case 0x4062: self = .qcUltraEarbuds2
    default: self = .unknown(productID)
    }
  }

  public var description: String {
    switch self {
    case .qcUltraGen1: "QuietComfort Ultra Headphones (Gen 1)"
    case .qcUltraGen2: "QuietComfort Ultra Headphones (Gen 2)"
    case .qcUltraEarbuds2: "QuietComfort Ultra Earbuds 2"
    case .unknown(let id): String(format: "unknown product 0x%04X", id)
    }
  }
}

/// `0.3` product ID response payload: `[product_id_hi, product_id_lo, variant]`.
public struct ProductID: Equatable, Sendable {
  public let value: UInt16
  public let variant: UInt8

  public init(value: UInt16, variant: UInt8) {
    self.value = value
    self.variant = variant
  }

  public init(payload: [UInt8]) throws {
    guard payload.count >= 3 else {
      throw BmapDecodeError.malformedPayload(
        field: "product ID", expectedAtLeast: 3, actual: payload.count)
    }
    guard payload.count == 3 else {
      throw BmapDecodeError.unexpectedLength(
        field: "product ID", expected: 3, actual: payload.count)
    }
    self.value = (UInt16(payload[0]) << 8) | UInt16(payload[1])
    self.variant = payload[2]
  }

  public var hex: String {
    String(format: "0x%04X", value)
  }

  public var model: ProductModel {
    ProductModel(productID: value)
  }
}

/// `0.5` firmware response payload: an ASCII/UTF-8 version string, optionally
/// NUL-terminated.
public struct FirmwareVersion: Equatable, Sendable {
  public let rawBytes: [UInt8]
  public let string: String

  public init(payload: [UInt8]) throws {
    // Firmware strings are ASCII/UTF-8 and may be NUL-terminated. Ignore
    // anything at or after the first NUL terminator.
    let trimmed: [UInt8]
    if let nulIndex = payload.firstIndex(of: 0) {
      trimmed = Array(payload[..<nulIndex])
    } else {
      trimmed = payload
    }
    guard !trimmed.isEmpty else {
      throw BmapDecodeError.emptyPayload(field: "firmware")
    }
    guard let text = String(bytes: trimmed, encoding: .utf8) else {
      throw BmapDecodeError.invalidUTF8(field: "firmware")
    }
    self.rawBytes = payload
    self.string = text
  }
}

/// One `2.2` battery record: `[percent, minutes_hi, minutes_lo, component]`.
///
/// `minutes == 0xFFFF` means remaining time is unknown.
public struct BatteryRecord: Equatable, Sendable {
  public let percent: UInt8
  public let minutesRemaining: UInt16?
  public let component: UInt8

  public init(percent: UInt8, minutesRemaining: UInt16?, component: UInt8) {
    self.percent = percent
    self.minutesRemaining = minutesRemaining
    self.component = component
  }

  public var componentName: String {
    switch component {
    case 0: "primary"
    case 1: "right"
    case 2: "left"
    case 3: "case"
    case 4: "combined"
    default: "component \(component)"
    }
  }

  /// `true` when the percentage byte is `0xFF` (percentage unknown).
  public var isPercentUnknown: Bool {
    percent == 0xFF
  }

  /// Decoded percentage, or `nil` when the device reports `0xFF`.
  public var percentValue: UInt8? {
    isPercentUnknown ? nil : percent
  }

  /// `true` when the minutes field is `0xFFFF` (`minutesRemaining == nil`).
  public var isTimeUnknown: Bool {
    minutesRemaining == nil
  }

  public static func decode(_ payload: [UInt8]) throws -> [BatteryRecord] {
    guard !payload.isEmpty, payload.count % 4 == 0 else {
      throw BmapDecodeError.invalidLength(
        field: "battery", actual: payload.count, multipleOf: 4)
    }
    var records: [BatteryRecord] = []
    records.reserveCapacity(payload.count / 4)
    for offset in stride(from: 0, to: payload.count, by: 4) {
      let percent = payload[offset]
      if percent != 0xFF, percent > 100 {
        throw BmapDecodeError.valueOutOfRange(
          field: "battery percent", value: Int(percent), min: 0, max: 100)
      }
      let rawMinutes = (UInt16(payload[offset + 1]) << 8) | UInt16(payload[offset + 2])
      records.append(
        BatteryRecord(
          percent: percent,
          minutesRemaining: rawMinutes == 0xFFFF ? nil : rawMinutes,
          component: payload[offset + 3]
        )
      )
    }
    return records
  }
}

/// Compatibility name for the typed `2.2` battery record list.
public typealias BatteryReading = BatteryRecord

/// `31.3` listening mode index.
///
/// `0xFF` is not a preset: it means the current sound is a live-modified or
/// otherwise unknown mode and must be surfaced as such.
public enum ListeningMode: Equatable, Sendable {
  case quiet
  case aware
  case immersion
  case cinema
  case custom(UInt8)
  case liveModified
  case unknown(UInt8)

  public init(rawValue: UInt8) {
    switch rawValue {
    case 0: self = .quiet
    case 1: self = .aware
    case 2: self = .immersion
    case 3: self = .cinema
    case 4...10: self = .custom(rawValue)
    case 0xFF: self = .liveModified
    default: self = .unknown(rawValue)
    }
  }

  public var rawValue: UInt8 {
    switch self {
    case .quiet: 0
    case .aware: 1
    case .immersion: 2
    case .cinema: 3
    case .custom(let value): value
    case .liveModified: 0xFF
    case .unknown(let value): value
    }
  }

  public var isSavedPreset: Bool {
    switch self {
    case .liveModified, .unknown: false
    default: true
    }
  }

  /// True only for the explicitly live-modified `0xFF` state.
  public var isLiveModified: Bool {
    if case .liveModified = self { return true }
    return false
  }

  /// Saved preset index (`0...10`), or `nil` for modified/unknown states.
  public var presetIndex: UInt8? {
    switch self {
    case .quiet: 0
    case .aware: 1
    case .immersion: 2
    case .cinema: 3
    case .custom(let value): value
    case .liveModified, .unknown: nil
    }
  }

  public var label: String {
    switch self {
    case .quiet: "Quiet"
    case .aware: "Aware"
    case .immersion: "Immersion"
    case .cinema: "Cinema"
    case .custom(let value): "Custom \(value)"
    case .liveModified: "live-modified / unknown (not a saved preset)"
    case .unknown(let value): "unknown mode \(value)"
    }
  }

  public static func decode(_ payload: [UInt8]) throws -> ListeningMode {
    guard let first = payload.first else {
      throw BmapDecodeError.emptyPayload(field: "listening mode")
    }
    guard payload.count == 1 else {
      throw BmapDecodeError.unexpectedLength(
        field: "listening mode", expected: 1, actual: payload.count)
    }
    return ListeningMode(rawValue: first)
  }
}

/// Typed name used by QC-05 for the `31.3` mode state; `ListeningMode` remains
/// available for the probe and existing callers.
public typealias ListeningModeState = ListeningMode
