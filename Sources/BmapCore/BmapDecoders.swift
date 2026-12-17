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
/// The wire order is not stable between reads, so `addresses` is normalized
/// once at decode time: duplicate addresses are removed and the unique
/// addresses are sorted lexicographically by their six raw bytes. Callers can
/// therefore key/order by address and never rely on the device's wire order.
/// `rawAddresses` preserves the unmodified wire order for diagnostics/tests.
///
/// The leading header byte is firmware-defined; any value is accepted and
/// preserved in `headerByte` (an empty payload is an empty list with `nil`
/// header). A trailing partial address (body length not a multiple of six)
/// is rejected with `BmapDecodeError.invalidLength` rather than guessed.
public struct HostList: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let headerByte: UInt8?
  /// Canonical, unique host addresses sorted by raw six-byte address.
  public let addresses: [DeviceAddress]
  /// Addresses in the order received on the wire (duplicates preserved).
  public let rawAddresses: [DeviceAddress]

  public init(payload: [UInt8]) throws {
    guard let header = payload.first else {
      self.headerByte = nil
      self.addresses = []
      self.rawAddresses = []
      return
    }
    let body = Array(payload.dropFirst())
    guard body.count % DeviceAddress.byteCount == 0 else {
      throw BmapDecodeError.invalidLength(
        field: "host list", actual: body.count, multipleOf: DeviceAddress.byteCount)
    }
    var parsed: [DeviceAddress] = []
    parsed.reserveCapacity(body.count / DeviceAddress.byteCount)
    for offset in stride(from: 0, to: body.count, by: DeviceAddress.byteCount) {
      let chunk = Array(body[offset..<(offset + DeviceAddress.byteCount)])
      parsed.append(try DeviceAddress(bytes: chunk))
    }
    let canonical = Self.canonicalized(parsed)
    self.headerByte = header
    self.rawAddresses = parsed
    self.addresses = canonical
  }

  /// Alias for `addresses` matching the model naming in the issue docs.
  public var hosts: [DeviceAddress] { addresses }

  public func contains(_ address: DeviceAddress) -> Bool {
    addresses.contains(address)
  }

  /// Deduplicates and sorts addresses by raw bytes so repeated reads that
  /// return the same hosts in a different wire order produce equal models.
  public static func canonicalized(_ addresses: [DeviceAddress]) -> [DeviceAddress] {
    let sorted = addresses.sorted { lhs, rhs in
      lhs.bytes.lexicographicallyPrecedes(rhs.bytes)
    }
    var unique: [DeviceAddress] = []
    unique.reserveCapacity(sorted.count)
    for address in sorted where unique.last != address {
      unique.append(address)
    }
    return unique
  }

  public var description: String {
    "hosts [\(addresses.map(\.description).joined(separator: ", "))]"
  }
}

/// `4.5` per-host metadata response:
/// `[addr×6, status, ?, ?, name...]`.
///
/// Defensive name handling:
/// - Bytes at or after the first NUL are treated as padding and ignored.
/// - Empty, whitespace-only, NUL-only, or invalid UTF-8 names decode to
///   `name == nil` (never throws or force-unwraps). `rawNameBytes` preserves
///   the bytes after the fixed header for diagnostics.
/// - `status & 0x01` is the documented "linked now" flag. All other raw
///   `status` bits are preserved in `status`/`flags` without invented meaning.
public struct HostInfo: Equatable, Hashable, Sendable, CustomStringConvertible {
  public static let minimumPayloadLength = 9

  public let address: DeviceAddress
  public let status: UInt8
  public let reservedBytes: [UInt8]
  public let name: String?
  public let rawNameBytes: [UInt8]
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
    self.rawNameBytes = nameBytes
    let trimmedBytes: ArraySlice<UInt8> =
      nameBytes.firstIndex(of: 0).map { index in nameBytes[..<index] } ?? nameBytes[...]
    if let decoded = String(bytes: trimmedBytes, encoding: .utf8) {
      let normalized = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
      self.name = normalized.isEmpty ? nil : normalized
    } else {
      self.name = nil
    }
    self.rawPayload = payload
  }

  /// Raw `status` flags byte; only bit 0 is currently documented (linked).
  public var flags: UInt8 { status }
  public var rawFlags: UInt8 { status }

  /// `status & 0x01` is the documented "linked now" flag.
  public var isLinked: Bool {
    (status & 0x01) != 0
  }

  /// Alias matching the audio-sources snapshot terminology.
  public var isConnected: Bool { isLinked }

  /// Privacy: descriptions intentionally omit the host name/address so they
  /// are safe to include in generic diagnostics; callers that need the values
  /// for local UI use them directly.
  public var description: String {
    "host info linked=\(isLinked) status=\(status) named=\(name != nil)"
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
///
/// Documented type values are 0 none, 1 Bluetooth, 2 auxiliary. Some firmware
/// variants put an address count in byte 2 instead of the type (for example
/// `[mask_hi, mask_lo, 3, addr, addr, addr]`). Decoding accepts both shapes
/// defensively:
/// - `typeByte == 0` -> `.none` (trailing aligned addresses are preserved but
///   never treated as active).
/// - `typeByte == 1` -> `.bluetooth` with every complete trailing 6-byte
///   address parsed; `activeAddress` is the first address deterministically.
/// - `typeByte == 2` -> `.auxiliary` when no trailing addresses follow. If
///   exactly two complete addresses follow (the count-style shape), byte 2 is
///   interpreted as a two-address count and the source is `.bluetooth`. If a
///   different whole number of addresses follows, the documented type wins and
///   it stays `.auxiliary`.
/// - `typeByte > 2` -> if `typeByte == addresses.count` (non-zero) it is
///   treated as count-style `.bluetooth`; otherwise `.unknown(typeByte)`.
///
/// A trailing partial address (payload after the three-byte header not a
/// multiple of six) is rejected via `BmapDecodeError.invalidLength`.
/// `activeReported` is true only when byte 2 yields a recognized none/BT/aux
/// state with the identity needed to report it (BT requires at least one
/// complete address); unknown types or address-less BT report
/// `activeReported == false` so callers can show "Active stream not reported"
/// rather than guessing.
public struct AudioSource: Equatable, Hashable, Sendable, CustomStringConvertible {
  public static let minimumPayloadLength = 3

  public let supportedMask: UInt16
  public let type: AudioSourceType
  /// Raw byte 2 before the type/count heuristic was applied.
  public let rawTypeByte: UInt8
  /// True when byte 2 was interpreted as an address count (count-style
  /// firmware quirk) rather than the documented source type.
  public let interpretedAsAddressCount: Bool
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
    let mask = (UInt16(payload[0]) << 8) | UInt16(payload[1])
    let rawType = payload[2]
    let trailing = Array(payload.dropFirst(3))
    guard trailing.count % DeviceAddress.byteCount == 0 else {
      throw BmapDecodeError.invalidLength(
        field: "audio source addresses",
        actual: trailing.count,
        multipleOf: DeviceAddress.byteCount
      )
    }
    var parsedAddresses: [DeviceAddress] = []
    parsedAddresses.reserveCapacity(trailing.count / DeviceAddress.byteCount)
    for offset in stride(from: 0, to: trailing.count, by: DeviceAddress.byteCount) {
      let chunk = Array(trailing[offset..<(offset + DeviceAddress.byteCount)])
      parsedAddresses.append(try DeviceAddress(bytes: chunk))
    }

    let interpretedType: AudioSourceType
    let countStyle: Bool
    switch rawType {
    case 0:
      interpretedType = .none
      countStyle = false
    case 1:
      interpretedType = .bluetooth
      countStyle = false
    case 2:
      if parsedAddresses.isEmpty {
        interpretedType = .auxiliary
        countStyle = false
      } else if parsedAddresses.count == 2 {
        interpretedType = .bluetooth
        countStyle = true
      } else {
        interpretedType = .auxiliary
        countStyle = false
      }
    default:
      if !parsedAddresses.isEmpty && rawType == UInt8(parsedAddresses.count) {
        interpretedType = .bluetooth
        countStyle = true
      } else {
        interpretedType = AudioSourceType(rawValue: rawType)
        countStyle = false
      }
    }

    self.supportedMask = mask
    self.type = interpretedType
    self.rawTypeByte = rawType
    self.interpretedAsAddressCount = countStyle
    self.addresses = parsedAddresses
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

  /// First Bluetooth address deterministically (wire order), or nil for
  /// none/auxiliary/unknown/no-address payloads.
  public var activeAddress: DeviceAddress? {
    guard type == .bluetooth else { return nil }
    return addresses.first
  }

  /// True only for the auxiliary source type.
  public var auxiliaryActive: Bool {
    type == .auxiliary
  }

  /// Whether `5.1` reported a usable active-source state. A failed/unknown
  /// payload yields false, which callers surface as "Active stream not
  /// reported" instead of guessing.
  public var activeReported: Bool {
    switch type {
    case .none, .auxiliary:
      return true
    case .bluetooth:
      return addresses.first != nil
    case .unknown:
      return false
    }
  }

  /// Privacy-safe description (omits raw addresses).
  public var description: String {
    "source \(type) addresses \(addresses.count) reported=\(activeReported)"
  }
}

/// `4.9` local (this Mac's) Bluetooth address: exactly one six-byte
/// `DeviceAddress`. Short/long payloads are rejected defensively; callers map
/// decode/unsupported failures to an unknown `thisMac` address.
public struct LocalAddress: Equatable, Hashable, Sendable, CustomStringConvertible {
  public let address: DeviceAddress

  public init(payload: [UInt8]) throws {
    guard payload.count >= DeviceAddress.byteCount else {
      throw BmapDecodeError.malformedPayload(
        field: "local address",
        expectedAtLeast: DeviceAddress.byteCount,
        actual: payload.count
      )
    }
    guard payload.count == DeviceAddress.byteCount else {
      throw BmapDecodeError.unexpectedLength(
        field: "local address",
        expected: DeviceAddress.byteCount,
        actual: payload.count
      )
    }
    self.address = try DeviceAddress(bytes: payload)
  }

  public var bytes: [UInt8] { address.bytes }

  public var description: String {
    "local address \(address.description)"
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
///
/// Per the QC-20 protocol notes, `1` indicates the charging cable is connected
/// (not necessarily that the battery is actively charging or at any charge
/// rate) and `0` indicates the device is running on battery. `isCharging` is
/// retained for source compatibility; new UI copy uses `isCableConnected` /
/// `isOnBattery` ("Cable connected" vs "On battery").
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

  /// `true` when `2.5` reports `1` (charging cable connected).
  public var isCableConnected: Bool { isCharging }

  /// `true` when `2.5` reports `0` (running on battery).
  public var isOnBattery: Bool { !isCharging }

  /// Accuracy note: `1` means cable connected, not a measured charge rate.
  public var description: String {
    isCharging ? "cable connected" : "on battery"
  }
}

public typealias ChargingStatus = ChargingState
