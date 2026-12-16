import Foundation

/// Typed errors returned by request builders and pure validation helpers.
///
/// Builders never trap on bad user or device data; every range/enum/address
/// failure is reported through one of these cases.
public enum BmapValidationError: Error, Equatable, Sendable, CustomStringConvertible {
  case invalidAddressLength(actual: Int, expected: Int)
  case invalidAddressFormat(String)
  case invalidModeIndex(UInt8)
  case invalidAnnounce(UInt8)
  case invalidEQBand(UInt8)
  case invalidEQValue(Int)
  case invalidSpatialValue(UInt8)
  case invalidPayloadLength(field: String, expected: Int, actual: Int)

  public var description: String {
    switch self {
    case .invalidAddressLength(let actual, let expected):
      "invalid device address length \(actual) (expected \(expected) bytes)"
    case .invalidAddressFormat(let input):
      "invalid device address '\(input)' (expected 6 hex bytes)"
    case .invalidModeIndex(let index):
      "invalid mode index \(index) (expected 0...10; 0xFF is live-modified, not a saved preset)"
    case .invalidAnnounce(let value):
      "invalid mode announce byte \(value) (expected 0 or 1)"
    case .invalidEQBand(let band):
      "invalid EQ band \(band) (expected 0 bass, 1 mid, or 2 treble)"
    case .invalidEQValue(let value):
      "invalid EQ value \(value) (expected -10...+10)"
    case .invalidSpatialValue(let value):
      "invalid/unsupported spatial value \(value) (expected 0 off, 1 still, or 2 motion)"
    case .invalidPayloadLength(let field, let expected, let actual):
      "\(field): invalid payload length \(actual) (expected \(expected))"
    }
  }
}

/// A 6-byte Bluetooth device/host address (MAC).
///
/// Constructing this type is the validation boundary for all request builders
/// that need a host address. Raw byte arrays never need to reach callers.
public struct DeviceAddress: Equatable, Hashable, Sendable, CustomStringConvertible {
  public static let byteCount = 6

  public let bytes: [UInt8]

  public init(bytes: [UInt8]) throws {
    guard bytes.count == Self.byteCount else {
      throw BmapValidationError.invalidAddressLength(
        actual: bytes.count, expected: Self.byteCount)
    }
    self.bytes = bytes
  }

  /// Parses 6 hex bytes written as `AA:BB:CC:DD:EE:FF`, `AA-BB-...`,
  /// space-separated, or compact 12 hex digits.
  public init(parsing string: String) throws {
    let separators: Set<Character> = [":", "-", " "]
    let filtered = string.filter { !separators.contains($0) }
    let characters = Array(filtered)
    guard characters.count == Self.byteCount * 2,
      characters.allSatisfy({ $0.isHexDigit })
    else {
      throw BmapValidationError.invalidAddressFormat(string)
    }
    var parsed: [UInt8] = []
    parsed.reserveCapacity(Self.byteCount)
    for offset in stride(from: 0, to: characters.count, by: 2) {
      let pair = String(characters[offset...offset + 1])
      guard let byte = UInt8(pair, radix: 16) else {
        throw BmapValidationError.invalidAddressFormat(string)
      }
      parsed.append(byte)
    }
    self.bytes = parsed
  }

  /// Uppercase colon-separated form, for example `02:00:00:00:00:01`.
  public var description: String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
  }

  /// Wire form, six uppercase space-separated hex bytes.
  public var wireDescription: String {
    hexString(bytes)
  }
}

/// Pure range/enum validators shared by request builders and decoders.
public enum BmapValidation {
  public static let validModeIndices: ClosedRange<UInt8> = 0...10
  public static let validEQRange: ClosedRange<Int> = -10...10

  /// Saved mode indices are `0...10`. `0xFF` is an explicit live-modified
  /// state reported by the device, never a valid index to send in START.
  @discardableResult
  public static func validateModeIndex(_ index: UInt8) throws -> UInt8 {
    guard validModeIndices.contains(index) else {
      throw BmapValidationError.invalidModeIndex(index)
    }
    return index
  }

  @discardableResult
  public static func validateAnnounce(_ announce: UInt8) throws -> UInt8 {
    guard announce == 0 || announce == 1 else {
      throw BmapValidationError.invalidAnnounce(announce)
    }
    return announce
  }

  @discardableResult
  public static func validateEQBand(_ rawValue: UInt8) throws -> EQBand {
    guard let band = EQBand(rawValue: rawValue) else {
      throw BmapValidationError.invalidEQBand(rawValue)
    }
    return band
  }

  /// Validates an EQ value in −10…+10 and returns its signed byte value.
  public static func validateEQValue(_ value: Int) throws -> Int8 {
    guard validEQRange.contains(value) else {
      throw BmapValidationError.invalidEQValue(value)
    }
    return Int8(value)
  }

  /// Validates a spatial raw value (0/1/2) and returns a supported setting.
  public static func validateSpatial(rawValue: UInt8) throws -> SpatialAudioSetting {
    let setting = SpatialAudioSetting(rawValue: rawValue)
    guard setting.isSupported else {
      throw BmapValidationError.invalidSpatialValue(rawValue)
    }
    return setting
  }

  public static func validateSpatial(_ setting: SpatialAudioSetting) throws -> SpatialAudioSetting {
    guard setting.isSupported else {
      throw BmapValidationError.invalidSpatialValue(setting.rawValue)
    }
    return setting
  }
}
