import Foundation

/// Immersive Audio spatial setting. Values 0/1/2 are the documented protocol
/// values; anything else is preserved as `.unsupported` and never guessed.
public enum SpatialAudioSetting: Equatable, Hashable, Sendable, CustomStringConvertible {
  case off
  case still
  case motion
  case unsupported(UInt8)

  public init(rawValue: UInt8) {
    switch rawValue {
    case 0: self = .off
    case 1: self = .still
    case 2: self = .motion
    default: self = .unsupported(rawValue)
    }
  }

  public var rawValue: UInt8 {
    switch self {
    case .off: 0
    case .still: 1
    case .motion: 2
    case .unsupported(let value): value
    }
  }

  public var isSupported: Bool {
    switch self {
    case .off, .still, .motion: true
    case .unsupported: false
    }
  }

  /// Alias matching the protocol wording "Still/room".
  public static var room: SpatialAudioSetting { .still }
  /// Alias matching the protocol wording "Motion/head".
  public static var head: SpatialAudioSetting { .motion }

  public var label: String {
    switch self {
    case .off: "Off"
    case .still: "Still (room)"
    case .motion: "Motion (head)"
    case .unsupported(let value): "Unsupported spatial value \(value)"
    }
  }

  public var description: String {
    label
  }

  /// Decodes the `5.15` spatial payload `[spatial]`.
  ///
  /// Unknown values are returned as `.unsupported(raw)` rather than guessed.
  public static func decode(payload: [UInt8]) throws -> SpatialAudioSetting {
    guard let first = payload.first else {
      throw BmapDecodeError.emptyPayload(field: "spatial audio")
    }
    guard payload.count == 1 else {
      throw BmapDecodeError.unexpectedLength(
        field: "spatial audio", expected: 1, actual: payload.count)
    }
    return SpatialAudioSetting(rawValue: first)
  }
}

/// `31.10` live-settings tuple: `[cnc, autoCNC, spatial, windBlock, anc]`.
///
/// The sibling bytes (`cnc`, `autoCNC`, `windBlock`, `anc`) must be preserved
/// on writes; use `replacingSpatial(_:)` for read-modify-write.
public struct AudioModesSettings: Equatable, Hashable, Sendable {
  public static let payloadLength = 5

  public let cnc: UInt8
  public let autoCNC: UInt8
  public let spatial: SpatialAudioSetting
  public let windBlock: UInt8
  public let anc: UInt8

  public init(
    cnc: UInt8,
    autoCNC: UInt8,
    spatial: SpatialAudioSetting,
    windBlock: UInt8,
    anc: UInt8
  ) {
    self.cnc = cnc
    self.autoCNC = autoCNC
    self.spatial = spatial
    self.windBlock = windBlock
    self.anc = anc
  }

  public init(payload: [UInt8]) throws {
    guard payload.count >= Self.payloadLength else {
      throw BmapDecodeError.malformedPayload(
        field: "audio modes settings", expectedAtLeast: Self.payloadLength, actual: payload.count)
    }
    guard payload.count == Self.payloadLength else {
      throw BmapDecodeError.unexpectedLength(
        field: "audio modes settings", expected: Self.payloadLength, actual: payload.count)
    }
    self.cnc = payload[0]
    self.autoCNC = payload[1]
    self.spatial = SpatialAudioSetting(rawValue: payload[2])
    self.windBlock = payload[3]
    self.anc = payload[4]
  }

  /// The five wire bytes, preserving every sibling field.
  public var payload: [UInt8] {
    [cnc, autoCNC, spatial.rawValue, windBlock, anc]
  }

  /// Returns a copy with only the spatial byte replaced. Sibling bytes are
  /// preserved verbatim. Rejects unsupported spatial values with a typed error.
  public func replacingSpatial(_ setting: SpatialAudioSetting) throws -> AudioModesSettings {
    let validated = try BmapValidation.validateSpatial(setting)
    return AudioModesSettings(
      cnc: cnc,
      autoCNC: autoCNC,
      spatial: validated,
      windBlock: windBlock,
      anc: anc
    )
  }

  public func replacingSpatial(rawValue: UInt8) throws -> AudioModesSettings {
    try replacingSpatial(BmapValidation.validateSpatial(rawValue: rawValue))
  }
}

/// Refusal reasons from `AudioModesSettingsWriteGuard`.
public enum AudioModesSettingsWriteGuardError: Error, Equatable, Sendable, CustomStringConvertible {
  case notInImmersionContext
  case autoCNCActive(UInt8)
  case unsupportedTargetSpatial(UInt8)
  case protectedFieldChanged(field: String, original: UInt8, requested: UInt8)

  public var description: String {
    switch self {
    case .notInImmersionContext:
      "refused: 31.10 live-settings write requires Immersion to be active"
    case .autoCNCActive(let value):
      "refused: autoCNC is active (\(value)); 31.10 write could leave ANC off"
    case .unsupportedTargetSpatial(let value):
      "refused: target spatial value \(value) is not 0/1/2"
    case .protectedFieldChanged(let field, let original, let requested):
      "refused: 31.10 write would change protected field \(field) "
        + "from \(original) to \(requested)"
    }
  }
}

/// Pure safety validator for `31.10` live-settings writes.
///
/// Hazard: writing `31.10` while a preset is active can detach the mode
/// (`31.3` becomes `0xFF`) and leave ANC off. A write is only allowed when
/// Immersion is active, Auto-CNC is off, only the spatial byte changes, and the
/// target spatial value is 0/1/2. On success the original sibling bytes are
/// preserved verbatim.
public enum AudioModesSettingsWriteGuard {
  /// Validates a read-modify-write and returns the settings to send.
  public static func validate(
    original: AudioModesSettings,
    target: AudioModesSettings,
    immersionActive: Bool
  ) throws -> AudioModesSettings {
    guard immersionActive else {
      throw AudioModesSettingsWriteGuardError.notInImmersionContext
    }
    guard original.autoCNC == 0 else {
      throw AudioModesSettingsWriteGuardError.autoCNCActive(original.autoCNC)
    }
    guard target.spatial.isSupported else {
      throw AudioModesSettingsWriteGuardError.unsupportedTargetSpatial(target.spatial.rawValue)
    }
    guard target.cnc == original.cnc else {
      throw AudioModesSettingsWriteGuardError.protectedFieldChanged(
        field: "cnc", original: original.cnc, requested: target.cnc)
    }
    guard target.autoCNC == original.autoCNC else {
      throw AudioModesSettingsWriteGuardError.protectedFieldChanged(
        field: "autoCNC", original: original.autoCNC, requested: target.autoCNC)
    }
    guard target.windBlock == original.windBlock else {
      throw AudioModesSettingsWriteGuardError.protectedFieldChanged(
        field: "windBlock", original: original.windBlock, requested: target.windBlock)
    }
    guard target.anc == original.anc else {
      throw AudioModesSettingsWriteGuardError.protectedFieldChanged(
        field: "anc", original: original.anc, requested: target.anc)
    }
    return try original.replacingSpatial(target.spatial)
  }

  /// Validates and returns the `SETGET 31.10` packet.
  public static func setGetRequest(
    original: AudioModesSettings,
    target: AudioModesSettings,
    immersionActive: Bool
  ) throws -> BmapPacket {
    let validated = try validate(
      original: original, target: target, immersionActive: immersionActive)
    return try BmapRequests.unsafeSetGetLiveSettings(validated)
  }
}

/// Typed errors from the Gen 1 `5.15` five-byte packet validator.
public enum SpatialGen1ValidationError: Error, Equatable, Sendable, CustomStringConvertible {
  case invalidLength(actual: Int, expected: Int)
  case invalidBlock(UInt8)
  case invalidFunction(UInt8)
  case invalidFlags(UInt8)
  case invalidOperator(UInt8)
  case invalidPayloadLength(Int)
  case unsupportedSpatialValue(UInt8)

  public var description: String {
    switch self {
    case .invalidLength(let actual, let expected):
      "invalid Gen 1 spatial packet length \(actual) (expected \(expected) bytes)"
    case .invalidBlock(let block):
      "invalid Gen 1 spatial block \(block) (expected 5)"
    case .invalidFunction(let function):
      "invalid Gen 1 spatial function \(function) (expected 15)"
    case .invalidFlags(let flags):
      "invalid Gen 1 spatial flags \(flags) (expected 0x02: SETGET, device/port 0)"
    case .invalidOperator(let op):
      "invalid Gen 1 spatial operator \(op) (expected SETGET = 2)"
    case .invalidPayloadLength(let length):
      "invalid Gen 1 spatial payload length \(length) (expected 1)"
    case .unsupportedSpatialValue(let value):
      "unsupported Gen 1 spatial value \(value) (expected 0, 1, or 2)"
    }
  }
}

/// Validates the Gen 1 Immersive Audio `5.15` path.
///
/// The write packet has exactly five wire bytes:
/// `[0x05, 0x0F, 0x02, 0x01, spatial]` with spatial 0/1/2. Anything else is
/// rejected as unsupported rather than guessed or rewritten.
public enum Gen1SpatialValidator {
  public static let encodedLength = 5
  public static let getPacketBytes: [UInt8] = [0x05, 0x0F, 0x01, 0x00]
  public static let setGetBlock: UInt8 = 5
  public static let setGetFunction: UInt8 = 15
  public static let setGetOperator: UInt8 = 2
  public static let setGetFlags: UInt8 = 0x02

  /// Validates a complete five-byte SETGET wire packet.
  public static func validate(encodedBytes bytes: [UInt8]) throws -> SpatialAudioSetting {
    guard bytes.count == Self.encodedLength else {
      throw SpatialGen1ValidationError.invalidLength(
        actual: bytes.count, expected: Self.encodedLength)
    }
    guard bytes[0] == Self.setGetBlock else {
      throw SpatialGen1ValidationError.invalidBlock(bytes[0])
    }
    guard bytes[1] == Self.setGetFunction else {
      throw SpatialGen1ValidationError.invalidFunction(bytes[1])
    }
    guard bytes[2] == Self.setGetFlags else {
      if bytes[2] & 0x0F != Self.setGetOperator {
        throw SpatialGen1ValidationError.invalidOperator(bytes[2] & 0x0F)
      }
      throw SpatialGen1ValidationError.invalidFlags(bytes[2])
    }
    guard bytes[3] == 1 else {
      throw SpatialGen1ValidationError.invalidPayloadLength(Int(bytes[3]))
    }
    let rawSpatial = bytes[4]
    guard let setting = validatedSpatial(rawSpatial) else {
      throw SpatialGen1ValidationError.unsupportedSpatialValue(rawSpatial)
    }
    return setting
  }

  /// Validates a model packet, requiring the same five-byte SETGET tuple.
  public static func validate(packet: BmapPacket) throws -> SpatialAudioSetting {
    guard packet.block == Self.setGetBlock else {
      throw SpatialGen1ValidationError.invalidBlock(packet.block)
    }
    guard packet.function == Self.setGetFunction else {
      throw SpatialGen1ValidationError.invalidFunction(packet.function)
    }
    guard packet.device == 0, packet.port == 0 else {
      throw SpatialGen1ValidationError.invalidFlags(packet.flags)
    }
    guard packet.operator.rawValue == Self.setGetOperator else {
      throw SpatialGen1ValidationError.invalidOperator(packet.operator.rawValue)
    }
    guard packet.payload.count == 1 else {
      throw SpatialGen1ValidationError.invalidPayloadLength(packet.payload.count)
    }
    let rawSpatial = packet.payload[0]
    guard let setting = validatedSpatial(rawSpatial) else {
      throw SpatialGen1ValidationError.unsupportedSpatialValue(rawSpatial)
    }
    return setting
  }

  /// Validates a single-byte spatial payload from a `5.15` GET STATUS response.
  public static func validate(payload: [UInt8]) throws -> SpatialAudioSetting {
    guard payload.count == 1 else {
      throw SpatialGen1ValidationError.invalidPayloadLength(payload.count)
    }
    let rawSpatial = payload[0]
    guard let setting = validatedSpatial(rawSpatial) else {
      throw SpatialGen1ValidationError.unsupportedSpatialValue(rawSpatial)
    }
    return setting
  }

  private static func validatedSpatial(_ raw: UInt8) -> SpatialAudioSetting? {
    let setting = SpatialAudioSetting(rawValue: raw)
    return setting.isSupported ? setting : nil
  }
}
