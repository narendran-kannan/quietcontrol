import Foundation

/// `31.6` mode record: 48 bytes.
///
/// Layout: name at offset 6 (32 bytes), `cnc` 42, `autoCNC` 43, `spatial` 44,
/// `wind` 46, `anc` 47. Bytes not mapped here are preserved in `rawBytes`.
public struct ModeConfig: Equatable, Hashable, Sendable {
  public static let payloadLength = 48
  public static let nameOffset = 6
  public static let nameLength = 32

  public let rawBytes: [UInt8]
  public let name: String
  public let cnc: UInt8
  public let autoCNC: UInt8
  public let spatial: SpatialAudioSetting
  public let windBlock: UInt8
  public let anc: UInt8

  public init(payload: [UInt8]) throws {
    guard payload.count >= Self.payloadLength else {
      throw BmapDecodeError.malformedPayload(
        field: "mode config", expectedAtLeast: Self.payloadLength, actual: payload.count)
    }
    guard payload.count == Self.payloadLength else {
      throw BmapDecodeError.unexpectedLength(
        field: "mode config", expected: Self.payloadLength, actual: payload.count)
    }
    let nameBytes = Array(
      payload[Self.nameOffset..<(Self.nameOffset + Self.nameLength)])
    let trimmed: [UInt8]
    if let nul = nameBytes.firstIndex(of: 0) {
      trimmed = Array(nameBytes[..<nul])
    } else {
      trimmed = nameBytes
    }
    guard let decodedName = String(bytes: trimmed, encoding: .utf8) else {
      throw BmapDecodeError.invalidUTF8(field: "mode config name")
    }
    self.rawBytes = payload
    self.name = decodedName
    self.cnc = payload[42]
    self.autoCNC = payload[43]
    self.spatial = SpatialAudioSetting(rawValue: payload[44])
    self.windBlock = payload[46]
    self.anc = payload[47]
  }

  /// Alias matching the protocol table's `wind` field name.
  public var wind: UInt8 { windBlock }

  /// Reserved byte at offset 45 (preserved in `rawBytes`).
  public var reserved45: UInt8 { rawBytes[45] }
}

/// `1.7` EQ band identifier: 0 bass, 1 mid, 2 treble.
public enum EQBand: UInt8, Equatable, Hashable, Sendable, CaseIterable, CustomStringConvertible {
  case bass = 0
  case mid = 1
  case treble = 2

  public var description: String {
    switch self {
    case .bass: "bass"
    case .mid: "mid"
    case .treble: "treble"
    }
  }
}

/// One `1.7` EQ band group: `[min, max, current, band]` with signed values
/// in −10…+10.
public struct EQBandLevel: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let band: EQBand
  public let min: Int8
  public let max: Int8
  public let current: Int8

  public init(band: EQBand, min: Int8, max: Int8, current: Int8) {
    self.band = band
    self.min = min
    self.max = max
    self.current = current
  }

  public var description: String {
    "\(band): \(current) (range \(min)...\(max))"
  }
}

/// `1.7` GET EQ profile: three 4-byte groups (`[min, max, current, band]`).
public struct EQProfile: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let levels: [EQBandLevel]

  public init(payload: [UInt8]) throws {
    guard payload.count % 4 == 0 else {
      throw BmapDecodeError.invalidLength(
        field: "EQ profile", actual: payload.count, multipleOf: 4)
    }
    guard payload.count == 12 else {
      throw BmapDecodeError.unexpectedLength(
        field: "EQ profile", expected: 12, actual: payload.count)
    }

    var levels: [EQBandLevel] = []
    levels.reserveCapacity(3)
    var seenBands: Set<EQBand> = []
    for recordIndex in 0..<3 {
      let offset = recordIndex * 4
      let minByte = payload[offset]
      let maxByte = payload[offset + 1]
      let currentByte = payload[offset + 2]
      let bandByte = payload[offset + 3]
      let minValue = Int8(bitPattern: minByte)
      let maxValue = Int8(bitPattern: maxByte)
      let currentValue = Int8(bitPattern: currentByte)

      guard let band = EQBand(rawValue: bandByte) else {
        throw BmapDecodeError.unsupportedValue(field: "EQ band", value: Int(bandByte))
      }
      try Self.validateSigned(minValue, field: "EQ min")
      try Self.validateSigned(maxValue, field: "EQ max")
      try Self.validateSigned(currentValue, field: "EQ current")
      guard minValue <= maxValue else {
        throw BmapDecodeError.malformed(
          field: "EQ profile",
          reason: "band \(band.rawValue) min \(minValue) exceeds max \(maxValue)")
      }
      guard currentValue >= minValue, currentValue <= maxValue else {
        throw BmapDecodeError.malformed(
          field: "EQ profile",
          reason: "band \(band.rawValue) current \(currentValue) outside \(minValue)...\(maxValue)")
      }
      guard seenBands.insert(band).inserted else {
        throw BmapDecodeError.malformed(
          field: "EQ profile", reason: "duplicate band \(band.rawValue)")
      }
      levels.append(
        EQBandLevel(band: band, min: minValue, max: maxValue, current: currentValue))
    }
    self.levels = levels
  }

  public subscript(band: EQBand) -> EQBandLevel? {
    levels.first { $0.band == band }
  }

  public var description: String {
    levels.map(\.description).joined(separator: ", ")
  }

  private static func validateSigned(_ value: Int8, field: String) throws {
    let intValue = Int(value)
    guard BmapValidation.validEQRange.contains(intValue) else {
      throw BmapDecodeError.valueOutOfRange(
        field: field, value: intValue, min: -10, max: 10)
    }
  }
}

/// `4.4` remembered host list: `[?, addr×6 ...]`.
///
/// The order is not stable between reads; callers should key by address.
/// Empty payload is treated as an empty list.
public struct HostList: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let headerByte: UInt8?
  public let addresses: [DeviceAddress]

  public init(payload: [UInt8]) throws {
    guard let header = payload.first else {
      self.headerByte = nil
      self.addresses = []
      return
    }
    let body = Array(payload.dropFirst())
    guard body.count % DeviceAddress.byteCount == 0 else {
      throw BmapDecodeError.invalidLength(
        field: "host list", actual: body.count, multipleOf: DeviceAddress.byteCount)
    }
    var addresses: [DeviceAddress] = []
    addresses.reserveCapacity(body.count / DeviceAddress.byteCount)
    for offset in stride(from: 0, to: body.count, by: DeviceAddress.byteCount) {
      let chunk = Array(body[offset..<(offset + DeviceAddress.byteCount)])
      addresses.append(try DeviceAddress(bytes: chunk))
    }
    self.headerByte = header
    self.addresses = addresses
  }

  /// Alias for `addresses` matching the model naming in the issue docs.
  public var hosts: [DeviceAddress] { addresses }

  public func contains(_ address: DeviceAddress) -> Bool {
    addresses.contains(address)
  }

  public var description: String {
    "hosts [\(addresses.map(\.description).joined(separator: ", "))]"
  }
}

/// `4.5` per-host metadata response:
/// `[addr×6, status, ?, ?, name...]`.
public struct HostInfo: Equatable, Hashable, Sendable, CustomStringConvertible {
  public static let minimumPayloadLength = 9

  public let address: DeviceAddress
  public let status: UInt8
  public let reservedBytes: [UInt8]
  public let name: String
  public let rawPayload: [UInt8]

  public init(payload: [UInt8]) throws {
    guard payload.count >= Self.minimumPayloadLength else {
      throw BmapDecodeError.malformedPayload(
        field: "host info",
        expectedAtLeast: Self.minimumPayloadLength,
        actual: payload.count
      )
    }
    self.address = try DeviceAddress(bytes: Array(payload[0..<6]))
    self.status = payload[6]
    self.reservedBytes = Array(payload[7..<9])
    let nameBytes = Array(payload.dropFirst(9))
    let trimmed: [UInt8]
    if let nul = nameBytes.firstIndex(of: 0) {
      trimmed = Array(nameBytes[..<nul])
    } else {
      trimmed = nameBytes
    }
    guard let decodedName = String(bytes: trimmed, encoding: .utf8) else {
      throw BmapDecodeError.invalidUTF8(field: "host name")
    }
    self.name = decodedName
    self.rawPayload = payload
  }

  /// `status & 0x01` is the documented "linked now" flag.
  public var isLinked: Bool {
    (status & 0x01) != 0
  }

  public var description: String {
    "\(address) linked=\(isLinked) name=\"\(name)\" status=\(status)"
  }
}

/// `5.1` active source type: 0 none, 1 Bluetooth, 2 auxiliary.
public enum AudioSourceType: Equatable, Hashable, Sendable, CustomStringConvertible {
  case none
  case bluetooth
  case auxiliary
  case unknown(UInt8)

  public init(rawValue: UInt8) {
    switch rawValue {
    case 0: self = .none
    case 1: self = .bluetooth
    case 2: self = .auxiliary
    default: self = .unknown(rawValue)
    }
  }

  public var rawValue: UInt8 {
    switch self {
    case .none: 0
    case .bluetooth: 1
    case .auxiliary: 2
    case .unknown(let value): value
    }
  }

  /// Alias for `.bluetooth`.
  public static var bt: AudioSourceType { .bluetooth }

  public var description: String {
    switch self {
    case .none: "none"
    case .bluetooth: "Bluetooth"
    case .auxiliary: "auxiliary"
    case .unknown(let value): "unknown(\(value))"
    }
  }
}

/// `5.1` active source payload:
/// `[mask_hi, mask_lo, type, addr×6 ...]`.
public struct AudioSource: Equatable, Hashable, Sendable, CustomStringConvertible {
  public static let minimumPayloadLength = 3

  public let supportedMask: UInt16
  public let type: AudioSourceType
  public let addresses: [DeviceAddress]
  public let rawPayload: [UInt8]

  public init(payload: [UInt8]) throws {
    guard payload.count >= Self.minimumPayloadLength else {
      throw BmapDecodeError.malformedPayload(
        field: "audio source",
        expectedAtLeast: Self.minimumPayloadLength,
        actual: payload.count
      )
    }
    self.supportedMask = (UInt16(payload[0]) << 8) | UInt16(payload[1])
    self.type = AudioSourceType(rawValue: payload[2])
    let trailing = Array(payload.dropFirst(3))
    guard trailing.count % DeviceAddress.byteCount == 0 else {
      throw BmapDecodeError.invalidLength(
        field: "audio source addresses",
        actual: trailing.count,
        multipleOf: DeviceAddress.byteCount
      )
    }
    var addresses: [DeviceAddress] = []
    addresses.reserveCapacity(trailing.count / DeviceAddress.byteCount)
    for offset in stride(from: 0, to: trailing.count, by: DeviceAddress.byteCount) {
      let chunk = Array(trailing[offset..<(offset + DeviceAddress.byteCount)])
      addresses.append(try DeviceAddress(bytes: chunk))
    }
    self.addresses = addresses
    self.rawPayload = payload
  }

  public var isNone: Bool {
    type == .none
  }

  public var isBluetooth: Bool {
    type == .bluetooth
  }

  public var isAuxiliary: Bool {
    type == .auxiliary
  }

  public var description: String {
    "source \(type) addresses [\(addresses.map(\.description).joined(separator: ", "))]"
  }
}

/// `4.8` pairing phase. 0 idle, 1 pairing; other values are preserved unknown.
public enum PairingPhase: Equatable, Hashable, Sendable, CustomStringConvertible {
  case idle
  case pairing
  case unknown(UInt8)

  public init(rawValue: UInt8) {
    switch rawValue {
    case 0: self = .idle
    case 1: self = .pairing
    default: self = .unknown(rawValue)
    }
  }

  public var rawValue: UInt8 {
    switch self {
    case .idle: 0
    case .pairing: 1
    case .unknown(let value): value
    }
  }

  public var description: String {
    switch self {
    case .idle: "idle"
    case .pairing: "pairing"
    case .unknown(let value): "unknown(\(value))"
    }
  }
}

/// `4.8` GET/reset state: `[state]`; START RESULT: `[state, 1]`.
public struct PairingState: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let phase: PairingPhase
  public let confirmation: UInt8?
  public let rawPayload: [UInt8]

  public init(payload: [UInt8]) throws {
    guard let first = payload.first else {
      throw BmapDecodeError.emptyPayload(field: "pairing state")
    }
    guard payload.count <= 2 else {
      throw BmapDecodeError.malformed(
        field: "pairing state",
        reason: "unexpected payload length \(payload.count); expected 1 or 2"
      )
    }
    self.phase = PairingPhase(rawValue: first)
    self.confirmation = payload.count == 2 ? payload[1] : nil
    self.rawPayload = payload
  }

  public var state: UInt8 { phase.rawValue }

  public var isPairing: Bool {
    phase == .pairing
  }

  public var description: String {
    "pairing state \(phase)\(confirmation.map { " confirmation \($0)" } ?? "")"
  }
}

/// `2.5` charging state payload `[0/1]`.
public struct ChargingState: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let isCharging: Bool
  public let rawValue: UInt8

  public init(payload: [UInt8]) throws {
    guard let first = payload.first else {
      throw BmapDecodeError.emptyPayload(field: "charging state")
    }
    guard payload.count == 1 else {
      throw BmapDecodeError.unexpectedLength(
        field: "charging state", expected: 1, actual: payload.count)
    }
    switch first {
    case 0: self.isCharging = false
    case 1: self.isCharging = true
    default:
      throw BmapDecodeError.unsupportedValue(field: "charging state", value: Int(first))
    }
    self.rawValue = first
  }

  public var description: String {
    isCharging ? "charging" : "not charging"
  }
}

public typealias ChargingStatus = ChargingState
