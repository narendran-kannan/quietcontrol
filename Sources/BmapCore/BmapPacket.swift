import Foundation

/// BMAP address in decimal block.function notation (for example `31.3`).
///
/// Wire bytes are always hexadecimal (`1F 03`); use `wireDescription` when
/// logging packet bytes and `description` for human-facing addresses.
public struct BmapAddress: Hashable, Sendable, CustomStringConvertible {
  public let block: UInt8
  public let function: UInt8

  public init(block: UInt8, function: UInt8) {
    self.block = block
    self.function = function
  }

  public var description: String {
    "\(block).\(function)"
  }

  public var wireDescription: String {
    String(format: "%02X %02X", block, function)
  }
}

/// BMAP operator nibble. Unknown values are preserved losslessly.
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
  case truncated(expected: Int, actual: Int)
  case trailingBytes(expected: Int, actual: Int)

  public var description: String {
    switch self {
    case .payloadTooLong(let count):
      "payload too long: \(count) bytes (max 255)"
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
/// normally zero for host requests.
public struct BmapPacket: Equatable, Hashable, Sendable {
  public var block: UInt8
  public var function: UInt8
  public var device: UInt8
  public var port: UInt8
  public var `operator`: BmapOperator
  public var payload: [UInt8]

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
    self.device = device
    self.port = port
    self.operator = `operator`
    self.payload = payload
  }

  public var address: BmapAddress {
    BmapAddress(block: block, function: function)
  }

  public var flags: UInt8 {
    ((device & 0x03) << 6) | ((port & 0x03) << 4) | (`operator`.rawValue & 0x0F)
  }

  /// Encodes the packet bytes. The returned bytes are the raw BMAP packet;
  /// LE segment headers are added separately by `LESegmenter`.
  public func encoded() throws -> [UInt8] {
    guard payload.count <= 255 else {
      throw BmapPacketError.payloadTooLong(payload.count)
    }
    return [block, function, flags, UInt8(payload.count)] + payload
  }

  /// Decodes one complete packet, rejecting truncated or trailing bytes.
  public init(decoding bytes: [UInt8]) throws {
    guard bytes.count >= 4 else {
      throw BmapPacketError.truncated(expected: 4, actual: bytes.count)
    }
    let length = Int(bytes[3])
    let expected = 4 + length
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
      payload: Array(bytes[4..<expected])
    )
  }

  /// Decodes the first complete packet from a byte run, returning the packet
  /// and how many bytes it consumed. Returns nil when more bytes are needed.
  public static func decodePrefix(_ bytes: [UInt8]) -> (packet: BmapPacket, consumed: Int)? {
    guard bytes.count >= 4 else { return nil }
    let expected = 4 + Int(bytes[3])
    guard bytes.count >= expected else { return nil }
    guard let packet = try? BmapPacket(decoding: Array(bytes[0..<expected])) else {
      return nil
    }
    return (packet, expected)
  }
}

/// Error code carried as the first payload byte of an `ERROR` response.
public struct BmapErrorCode: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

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

/// Parsed BMAP response packet.
public struct BmapResponse: Equatable, Sendable {
  public let address: BmapAddress
  public let `operator`: BmapOperator
  public let payload: [UInt8]

  public init(packet: BmapPacket) {
    self.address = packet.address
    self.operator = packet.operator
    self.payload = packet.payload
  }

  public var errorCode: BmapErrorCode? {
    guard `operator` == .error, let first = payload.first else { return nil }
    return BmapErrorCode(rawValue: first)
  }
}

/// Formats bytes as space-separated uppercase hexadecimal.
public func hexString(_ bytes: [UInt8]) -> String {
  bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}
