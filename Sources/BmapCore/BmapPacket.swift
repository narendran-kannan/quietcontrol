import Foundation

/// A BMAP address, logically `(block, function)`.
///
/// Documentation and logs use **decimal** `block.function` notation (for example
/// `31.3`), matching community notes and the probe output. The bytes on the wire
/// are **hexadecimal** (`1F 03`), available through `wireDescription`. Keep the
/// two notations clearly labelled: `description` is always decimal and
/// `wireDescription` is always space-separated uppercase hex.
public struct BmapAddress: Hashable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible
{
  public let block: UInt8
  public let function: UInt8

  public init(block: UInt8, function: UInt8) {
    self.block = block
    self.function = function
  }

  /// Parses decimal `block.function` notation (for example `"31.3"`).
  ///
  /// Surrounding whitespace is ignored. Both components must be decimal
  /// integers in `0...255`.
  public init(parsing string: String) throws {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2 else {
      throw BmapAddressParsingError.invalidDecimalFormat(string)
    }

    let block = try Self.parseDecimalByte(parts[0], original: string)
    let function = try Self.parseDecimalByte(parts[1], original: string)
    self.init(block: block, function: function)
  }

  /// Parses wire hex notation (for example `"1F 03"` or `"1f03"`).
  ///
  /// Exactly two hexadecimal bytes are required; internal whitespace is
  /// ignored.
  public init(wireHex string: String) throws {
    let compact = string.filter { !$0.isWhitespace }
    let characters = Array(compact)
    guard characters.count == 4, characters.allSatisfy({ $0.isHexDigit }) else {
      throw BmapAddressParsingError.invalidWireHexFormat(string)
    }
    let blockText = String(characters[0...1])
    let functionText = String(characters[2...3])
    guard let block = UInt8(blockText, radix: 16),
      let function = UInt8(functionText, radix: 16)
    else {
      throw BmapAddressParsingError.invalidWireHexFormat(string)
    }
    self.init(block: block, function: function)
  }

  /// Decimal debug/address notation, for example `"31.3"`.
  public var description: String {
    "\(block).\(function)"
  }

  /// Explicitly labelled debug representation showing both notations.
  public var debugDescription: String {
    "\(description) (wire \(wireDescription))"
  }

  /// Wire notation, two uppercase space-separated hex bytes, for example `"1F 03"`.
  public var wireDescription: String {
    String(format: "%02X %02X", block, function)
  }

  private static func parseDecimalByte(_ part: Substring, original: String) throws -> UInt8 {
    guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }) else {
      throw BmapAddressParsingError.invalidDecimalFormat(original)
    }
    guard let value = Int(part), value <= Int(UInt8.max) else {
      throw BmapAddressParsingError.componentOutOfRange(original)
    }
    return UInt8(value)
  }
}

public enum BmapAddressParsingError: Error, Equatable, Sendable, CustomStringConvertible {
  case invalidDecimalFormat(String)
  case componentOutOfRange(String)
  case invalidWireHexFormat(String)

  public var description: String {
    switch self {
    case .invalidDecimalFormat(let input):
      "invalid decimal BMAP address '\(input)' (expected block.function, e.g. 31.3)"
    case .componentOutOfRange(let input):
      "BMAP address component out of range in '\(input)' (expected 0...255)"
    case .invalidWireHexFormat(let input):
      "invalid wire hex BMAP address '\(input)' (expected two hex bytes, e.g. 1F 03)"
    }
  }
}

/// BMAP operator nibble.
///
/// Known values are 0...7. Unknown nibble values (8...15) are preserved
/// losslessly through `rawValue`; constructing an operator with a value that
/// does not fit the 4-bit wire field is safe, but `BmapPacket.encoded()` throws
/// `BmapPacketError.invalidOperator` instead of silently truncating it.
public struct BmapOperator: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  public static let set = BmapOperator(rawValue: 0)
  public static let get = BmapOperator(rawValue: 1)
  public static let setGet = BmapOperator(rawValue: 2)
  public static let status = BmapOperator(rawValue: 3)
  public static let error = BmapOperator(rawValue: 4)
  public static let start = BmapOperator(rawValue: 5)
  public static let result = BmapOperator(rawValue: 6)
  public static let processing = BmapOperator(rawValue: 7)

  /// True for the eight defined protocol operators (0...7).
  public var isKnown: Bool {
    rawValue <= 7
  }

  public var description: String {
    switch rawValue {
    case 0: "SET"
    case 1: "GET"
    case 2: "SETGET"
    case 3: "STATUS"
    case 4: "ERROR"
    case 5: "START"
    case 6: "RESULT"
    case 7: "PROCESSING"
    default: "OP(\(rawValue))"
    }
  }
}

public enum BmapPacketError: Error, Equatable, Sendable, CustomStringConvertible {
  case payloadTooLong(Int)
  case invalidOperator(UInt8)
  case truncated(expected: Int, actual: Int)
  case trailingBytes(expected: Int, actual: Int)

  public var description: String {
    switch self {
    case .payloadTooLong(let count):
      "payload too long: \(count) bytes (max \(BmapPacket.maximumPayloadLength))"
    case .invalidOperator(let rawValue):
      "operator \(rawValue) does not fit in the 4-bit flags nibble"
    case .truncated(let expected, let actual):
      "truncated packet: expected \(expected) bytes, got \(actual)"
    case .trailingBytes(let expected, let actual):
      "unexpected trailing bytes: expected \(expected), got \(actual)"
    }
  }
}

/// A single BMAP packet: `[block, function, flags, length, payload...]`.
///
/// `flags = (device << 6) | (port << 4) | operator`. `device` and `port` are
/// 2-bit fields; `init` masks incoming values with `0x03` so the stored packet
/// always round-trips through the wire representation. The operator is stored
/// as a `BmapOperator` and must fit in 4 bits to be encoded.
///
/// The type keeps the `BmapPacket` name from the QC-02 probe spike so the probe
/// and its existing tests continue to build without duplicate types.
public struct BmapPacket: Equatable, Hashable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible
{
  public static let headerLength = 4
  public static let maximumPayloadLength = 255
  public static let maximumEncodedLength = headerLength + maximumPayloadLength

  public var block: UInt8
  public var function: UInt8
  public var device: UInt8
  public var port: UInt8
  public var `operator`: BmapOperator
  public var payload: [UInt8]

  /// Creates a packet. `device` and `port` are masked to their 2-bit protocol
  /// fields.
  public init(
    block: UInt8,
    function: UInt8,
    device: UInt8 = 0,
    port: UInt8 = 0,
    operator: BmapOperator,
    payload: [UInt8] = []
  ) {
    self.block = block
    self.function = function
    self.device = device & 0x03
    self.port = port & 0x03
    self.operator = `operator`
    self.payload = payload
  }

  public var address: BmapAddress {
    BmapAddress(block: block, function: function)
  }

  /// The encoded flags byte. The low nibble is the operator; callers that need
  /// lossless encoding should use `encoded()`, which rejects operators outside
  /// the 4-bit field.
  public var flags: UInt8 {
    ((device & 0x03) << 6) | ((port & 0x03) << 4) | (`operator`.rawValue & 0x0F)
  }

  /// Encodes the packet bytes. The returned bytes are the raw BMAP packet;
  /// LE segment headers are added separately by `LESegmenter`.
  ///
  /// Throws `BmapPacketError.payloadTooLong` when the payload exceeds 255 bytes
  /// and `BmapPacketError.invalidOperator` when the operator does not fit in
  /// the 4-bit flags nibble.
  public func encoded() throws -> [UInt8] {
    guard payload.count <= Self.maximumPayloadLength else {
      throw BmapPacketError.payloadTooLong(payload.count)
    }
    guard `operator`.rawValue <= 0x0F else {
      throw BmapPacketError.invalidOperator(`operator`.rawValue)
    }
    return [block, function, flags, UInt8(payload.count)] + payload
  }

  /// Decodes one complete packet, rejecting truncated or trailing bytes.
  ///
  /// The header length is one byte, so the maximum valid packet is 259 bytes
  /// (4-byte header + 255-byte payload). Input longer than the declared length
  /// is rejected as `trailingBytes`, not silently truncated.
  public init(decoding bytes: [UInt8]) throws {
    guard bytes.count >= Self.headerLength else {
      throw BmapPacketError.truncated(expected: Self.headerLength, actual: bytes.count)
    }
    let length = Int(bytes[3])
    let expected = Self.headerLength + length
    guard bytes.count >= expected else {
      throw BmapPacketError.truncated(expected: expected, actual: bytes.count)
    }
    guard bytes.count == expected else {
      throw BmapPacketError.trailingBytes(expected: expected, actual: bytes.count)
    }
    let flags = bytes[2]
    self.init(
      block: bytes[0],
      function: bytes[1],
      device: (flags >> 6) & 0x03,
      port: (flags >> 4) & 0x03,
      operator: BmapOperator(rawValue: flags & 0x0F),
      payload: Array(bytes[Self.headerLength..<expected])
    )
  }

  /// Decodes the first complete packet from a byte run, returning the packet
  /// and how many bytes it consumed. Returns nil when more bytes are needed or
  /// the prefix is not a valid packet. Prefer `PacketStreamParser` for stream
  /// handling with explicit recovery events.
  public static func decodePrefix(_ bytes: [UInt8]) -> (packet: BmapPacket, consumed: Int)? {
    guard bytes.count >= Self.headerLength else { return nil }
    let expected = Self.headerLength + Int(bytes[3])
    guard bytes.count >= expected else { return nil }
    guard let packet = try? BmapPacket(decoding: Array(bytes[0..<expected])) else {
      return nil
    }
    return (packet, expected)
  }

  /// Human-facing summary using decimal address notation.
  public var description: String {
    "\(address) \(`operator`) payload=[\(hexString(payload))]"
  }

  /// Wire bytes in uppercase hex, or a descriptive marker if the value cannot
  /// be encoded (payload > 255 or operator > 15).
  public var wireDescription: String {
    do {
      return hexString(try encoded())
    } catch {
      return "<unencodable: \(error)>"
    }
  }

  /// Full debug summary with both decimal address and wire address clearly labelled.
  public var debugDescription: String {
    "BmapPacket(address: \(address) [wire \(address.wireDescription)], "
      + "operator: \(`operator`), device: \(device), port: \(port), "
      + "payload: [\(hexString(payload))])"
  }
}

/// Error code carried as the first payload byte of an `ERROR` response.
///
/// Unknown codes are preserved losslessly in `rawValue`; `name` reports
/// `Unknown(n)` and decoding never traps.
public struct BmapErrorCode: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  public static let length = BmapErrorCode(rawValue: 1)
  public static let checksum = BmapErrorCode(rawValue: 2)
  public static let fblockNotSupported = BmapErrorCode(rawValue: 3)
  public static let funcNotSupported = BmapErrorCode(rawValue: 4)
  public static let opNotSupported = BmapErrorCode(rawValue: 5)
  public static let invalidData = BmapErrorCode(rawValue: 6)
  public static let dataUnavailable = BmapErrorCode(rawValue: 7)
  public static let runtime = BmapErrorCode(rawValue: 8)
  public static let timeout = BmapErrorCode(rawValue: 9)
  public static let invalidState = BmapErrorCode(rawValue: 10)
  public static let deviceNotFound = BmapErrorCode(rawValue: 11)
  public static let busy = BmapErrorCode(rawValue: 12)
  public static let fblockSpecific = BmapErrorCode(rawValue: 255)

  public var name: String {
    switch rawValue {
    case 1: "Length"
    case 2: "Checksum"
    case 3: "FBlockNotSupported"
    case 4: "FuncNotSupported"
    case 5: "OpNotSupported"
    case 6: "InvalidData"
    case 7: "DataUnavailable"
    case 8: "Runtime"
    case 9: "Timeout"
    case 10: "InvalidState"
    case 11: "DeviceNotFound"
    case 12: "Busy"
    case 255: "FblockSpecific"
    default: "Unknown(\(rawValue))"
    }
  }

  public var description: String {
    "\(rawValue) (\(name))"
  }
}

/// Decoded `ERROR` response detail: the error code plus any extra bytes that
/// followed it in the payload.
public struct BmapResponseError: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let code: BmapErrorCode
  public let extraBytes: [UInt8]

  public init(code: BmapErrorCode, extraBytes: [UInt8] = []) {
    self.code = code
    self.extraBytes = extraBytes
  }

  public var description: String {
    if extraBytes.isEmpty {
      return "\(code)"
    }
    return "\(code), extra: [\(hexString(extraBytes))]"
  }
}

/// Parsed BMAP response packet.
///
/// `payload` always preserves the complete raw response bytes. When the
/// operator is `.error`, `error` decodes the first payload byte as a
/// `BmapErrorCode` (unknown values preserved) and keeps any remaining bytes in
/// `extraBytes`.
public struct BmapResponse: Equatable, Hashable, Sendable {
  public let address: BmapAddress
  public let `operator`: BmapOperator
  public let payload: [UInt8]

  public init(address: BmapAddress, operator: BmapOperator, payload: [UInt8]) {
    self.address = address
    self.operator = `operator`
    self.payload = payload
  }

  public init(packet: BmapPacket) {
    self.init(address: packet.address, operator: packet.operator, payload: packet.payload)
  }

  /// True when this response uses the `.error` operator (even if its payload is empty).
  public var isError: Bool {
    `operator` == .error
  }

  /// Decoded error code when `operator == .error` and the payload is non-empty.
  public var errorCode: BmapErrorCode? {
    error?.code
  }

  /// Decoded error detail when `operator == .error` and the payload is non-empty.
  public var error: BmapResponseError? {
    guard `operator` == .error, let first = payload.first else { return nil }
    return BmapResponseError(
      code: BmapErrorCode(rawValue: first),
      extraBytes: Array(payload.dropFirst())
    )
  }
}

/// Formats bytes as space-separated uppercase hexadecimal (wire notation), for
/// example `[0x1F, 0x03]` becomes `"1F 03"`.
public func hexString(_ bytes: [UInt8]) -> String {
  bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}
