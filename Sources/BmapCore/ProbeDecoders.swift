import Foundation

public enum BmapDecodeError: Error, Equatable, Sendable, CustomStringConvertible {
  case malformedPayload(field: String, expectedAtLeast: Int, actual: Int)
  case invalidLength(field: String, actual: Int, multipleOf: Int)
  case emptyPayload(field: String)
  case invalidUTF8(field: String)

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
    self.value = (UInt16(payload[0]) << 8) | UInt16(payload[1])
    self.variant = payload[2]
  }

  public var hex: String {
    String(format: "0x%04X", value)
  }
}

/// `0.5` firmware response payload: an ASCII/UTF-8 version string, optionally
/// NUL-terminated.
public struct FirmwareVersion: Equatable, Sendable {
  public let rawBytes: [UInt8]
  public let string: String

  public init(payload: [UInt8]) throws {
    var trimmed = payload
    while trimmed.last == 0 {
      trimmed.removeLast()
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

  public static func decode(_ payload: [UInt8]) throws -> [BatteryRecord] {
    guard !payload.isEmpty, payload.count % 4 == 0 else {
      throw BmapDecodeError.invalidLength(
        field: "battery", actual: payload.count, multipleOf: 4)
    }
    return stride(from: 0, to: payload.count, by: 4).map { offset in
      let rawMinutes = (UInt16(payload[offset + 1]) << 8) | UInt16(payload[offset + 2])
      return BatteryRecord(
        percent: payload[offset],
        minutesRemaining: rawMinutes == 0xFFFF ? nil : rawMinutes,
        component: payload[offset + 3]
      )
    }
  }
}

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
    return ListeningMode(rawValue: first)
  }
}
