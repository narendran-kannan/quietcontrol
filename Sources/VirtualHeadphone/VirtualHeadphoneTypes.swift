import BmapCore
import Foundation

/// Synthetic, locally administered addresses used by the simulator.
///
/// They are deliberately not derived from any real Bluetooth device: the
/// locally administered bit is set (first byte `0x02`) and only the final byte
/// varies. Tests and fixtures should use these instead of real MACs.
public enum VirtualAddress {
  public static let phone = synthetic(0x01)
  public static let thisMac = synthetic(0x02)
  public static let tablet = synthetic(0x03)

  public static func synthetic(_ suffix: UInt8) -> DeviceAddress {
    do {
      return try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
    } catch {
      preconditionFailure("synthetic address must always be six bytes: \(error)")
    }
  }
}

/// `31.6` mode record configured in the simulator.
///
/// The 48-byte wire layout matches `ModeConfig`: name at offset 6 (32 bytes,
/// NUL padded), `cnc` 42, `autoCNC` 43, `spatial` 44, reserved 45, `wind` 46,
/// `anc` 47.
public struct VirtualModeConfig: Equatable, Sendable {
  public var headerBytes: [UInt8]
  public var name: String
  public var cnc: UInt8
  public var autoCNC: UInt8
  public var spatial: SpatialAudioSetting
  public var reserved45: UInt8
  public var windBlock: UInt8
  public var anc: UInt8

  public init(
    name: String,
    cnc: UInt8 = 3,
    autoCNC: UInt8 = 0,
    spatial: SpatialAudioSetting = .off,
    reserved45: UInt8 = 0,
    windBlock: UInt8 = 0,
    anc: UInt8 = 1,
    headerBytes: [UInt8] = []
  ) {
    self.headerBytes = headerBytes
    self.name = name
    self.cnc = cnc
    self.autoCNC = autoCNC
    self.spatial = spatial
    self.reserved45 = reserved45
    self.windBlock = windBlock
    self.anc = anc
  }

  /// Encodes the complete 48-byte `31.6` STATUS payload for the given slot.
  public func encodedPayload(index: UInt8) -> [UInt8] {
    var payload = Array(repeating: UInt8(0), count: 48)
    let header = Array(headerBytes.prefix(6))
    for offset in 0..<header.count {
      payload[offset] = header[offset]
    }
    let nameBytes = Array(name.utf8.prefix(32))
    for offset in 0..<nameBytes.count {
      payload[6 + offset] = nameBytes[offset]
    }
    payload[42] = cnc
    payload[43] = autoCNC
    payload[44] = spatial.rawValue
    payload[45] = reserved45
    payload[46] = windBlock
    payload[47] = anc
    _ = index
    return payload
  }

  public static func defaultConfigs() -> [VirtualModeConfig] {
    var configs: [VirtualModeConfig] = [
      VirtualModeConfig(name: "Quiet", cnc: 3, spatial: .off, anc: 1),
      VirtualModeConfig(name: "Aware", cnc: 0, spatial: .off, anc: 0),
      VirtualModeConfig(name: "Immersion", cnc: 3, spatial: .still, anc: 1),
      VirtualModeConfig(name: "Cinema", cnc: 3, spatial: .motion, anc: 1),
    ]
    for index in 4...10 {
      configs.append(VirtualModeConfig(name: "Custom \(index)"))
    }
    return configs
  }
}

/// One remembered host in the simulator (`4.4` / `4.5` / `4.1` / `4.2`).
///
/// `4.5` only documents `status & 0x01` as the linked bit; other bits are left
/// zero. `playing` is simulator state reflected in `5.1` active-source
/// selection, not an invented bit in `4.5`.
public struct VirtualHost: Equatable, Sendable {
  public var address: DeviceAddress
  public var name: String
  public var linked: Bool
  public var playing: Bool
  public var reservedBytes: [UInt8]
  /// Optional raw name bytes override for testing NUL-padded, empty, or
  /// invalid UTF-8 `4.5` names. When nil, `name.utf8` is used.
  public var rawNameBytes: [UInt8]?

  public init(
    address: DeviceAddress,
    name: String,
    linked: Bool = false,
    playing: Bool = false,
    reservedBytes: [UInt8] = [0x00, 0x00],
    rawNameBytes: [UInt8]? = nil
  ) {
    self.address = address
    self.name = name
    self.linked = linked
    self.playing = playing
    self.reservedBytes = reservedBytes
    self.rawNameBytes = rawNameBytes
  }

  public var statusByte: UInt8 {
    linked ? 0x01 : 0x00
  }

  /// `4.5` STATUS payload: `[addr×6, status, reserved×2, name...]`.
  public func infoPayload() -> [UInt8] {
    let paddedReserved = Array((reservedBytes + [0x00, 0x00]).prefix(2))
    let nameBytes = rawNameBytes ?? Array(name.utf8)
    return address.bytes + [statusByte] + paddedReserved + nameBytes
  }
}

/// Synthetic now-playing record for `5.6`.
///
/// ## Wire-layout approximation
///
/// The real `5.6` attribute payload format is not yet hardware-verified (QC-23
/// tracks community hints: title id 0, trackNumber 3, totalTracks 4, genre 6,
/// artist/album ids 1/2 probable). The simulator uses one documented synthetic
/// approximation: `START 5.6` emits one `STATUS` per attribute with payload
/// `[attributeID, UTF-8 value bytes...]`. Numeric track fields are ASCII
/// decimal strings. Replace this layout once real hardware notes pin it down.
public struct VirtualNowPlayingRecord: Equatable, Sendable {
  public enum Attribute: UInt8, Equatable, Sendable, CaseIterable {
    case title = 0
    case artist = 1
    case album = 2
    case trackNumber = 3
    case totalTracks = 4
    case genre = 6
  }

  public var title: String
  public var artist: String?
  public var album: String?
  public var trackNumber: UInt16?
  public var totalTracks: UInt16?
  public var genre: String?

  public init(
    title: String,
    artist: String? = nil,
    album: String? = nil,
    trackNumber: UInt16? = nil,
    totalTracks: UInt16? = nil,
    genre: String? = nil
  ) {
    self.title = title
    self.artist = artist
    self.album = album
    self.trackNumber = trackNumber
    self.totalTracks = totalTracks
    self.genre = genre
  }

  public static let synthetic = VirtualNowPlayingRecord(
    title: "Synthetic Song",
    artist: "Synthetic Artist",
    album: "Synthetic Album",
    trackNumber: 1,
    totalTracks: 10,
    genre: "Electronic"
  )

  /// Attribute payloads in deterministic order.
  public func attributePayloads() -> [(id: UInt8, value: String)] {
    var result: [(UInt8, String)] = [(Attribute.title.rawValue, title)]
    if let artist { result.append((Attribute.artist.rawValue, artist)) }
    if let album { result.append((Attribute.album.rawValue, album)) }
    if let trackNumber { result.append((Attribute.trackNumber.rawValue, String(trackNumber))) }
    if let totalTracks { result.append((Attribute.totalTracks.rawValue, String(totalTracks))) }
    if let genre { result.append((Attribute.genre.rawValue, genre)) }
    return result
  }

  /// Decodes the simulator's synthetic `5.6` attribute payloads back into a
  /// record. Unknown attribute IDs are ignored; malformed UTF-8 or numeric
  /// fields throw.
  public static func decode(attributePayloads payloads: [[UInt8]]) throws -> VirtualNowPlayingRecord? {
    var title: String?
    var artist: String?
    var album: String?
    var trackNumber: UInt16?
    var totalTracks: UInt16?
    var genre: String?

    for payload in payloads {
      guard let id = payload.first else {
        throw BmapDecodeError.emptyPayload(field: "now-playing attribute")
      }
      let valueBytes = Array(payload.dropFirst())
      guard let value = String(bytes: valueBytes, encoding: .utf8) else {
        throw BmapDecodeError.invalidUTF8(field: "now-playing attribute")
      }
      switch Attribute(rawValue: id) {
      case .title: title = value
      case .artist: artist = value
      case .album: album = value
      case .trackNumber:
        guard let parsed = UInt16(value) else {
          throw BmapDecodeError.malformed(
            field: "now-playing trackNumber", reason: "expected decimal number, got '\(value)'")
        }
        trackNumber = parsed
      case .totalTracks:
        guard let parsed = UInt16(value) else {
          throw BmapDecodeError.malformed(
            field: "now-playing totalTracks", reason: "expected decimal number, got '\(value)'")
        }
        totalTracks = parsed
      case .genre: genre = value
      case nil: continue
      }
    }
    guard let title else { return nil }
    return VirtualNowPlayingRecord(
      title: title,
      artist: artist,
      album: album,
      trackNumber: trackNumber,
      totalTracks: totalTracks,
      genre: genre
    )
  }
}

/// Selectable Immersive Audio path used by the simulator.
public enum VirtualImmersivePath: String, Equatable, Sendable, CaseIterable, CustomStringConvertible {
  case spatial5_15
  case liveSettings31_10

  public var description: String {
    switch self {
    case .spatial5_15: "5.15 spatial"
    case .liveSettings31_10: "31.10 live settings"
    }
  }
}

/// `4.12` route-source response style.
public enum VirtualRoute412Behavior: Equatable, Sendable, CustomStringConvertible {
  case result
  case status
  case funcNotSupported
  case opNotSupported
  case fblockNotSupported

  public var errorCode: BmapErrorCode? {
    switch self {
    case .result, .status: nil
    case .funcNotSupported: .funcNotSupported
    case .opNotSupported: .opNotSupported
    case .fblockNotSupported: .fblockNotSupported
    }
  }

  public var description: String {
    switch self {
    case .result: "RESULT"
    case .status: "STATUS"
    case .funcNotSupported: "ERROR FuncNotSupported"
    case .opNotSupported: "ERROR OpNotSupported"
    case .fblockNotSupported: "ERROR FBlockNotSupported"
    }
  }
}

/// Feature flags / capability configuration exposed by the simulator.
public struct VirtualCapabilities: Equatable, Sendable {
  public var listeningModesSupported: Bool
  public var audioSourcesSupported: Bool
  public var pairingSupported: Bool
  public var modeConfigSupported: Bool
  public var nowPlayingSupported: Bool
  public var immersivePaths: Set<VirtualImmersivePath>
  public var routing4_12: VirtualRoute412Behavior
  /// Per-operation overrides for audio-sources reads; `audioSourcesSupported`
  /// remains the master switch for all `4.4`/`4.5`/`4.9`/`5.1` responders.
  public var hostListSupported: Bool
  public var hostInfoSupported: Bool
  public var localAddressSupported: Bool
  public var activeSourceSupported: Bool
  /// `2.5` charging-state GET support (QC-20). When false the responder
  /// returns `ERROR FuncNotSupported`; default true keeps existing fixtures.
  public var chargingSupported: Bool

  public init(
    listeningModesSupported: Bool = true,
    audioSourcesSupported: Bool = true,
    pairingSupported: Bool = true,
    modeConfigSupported: Bool = true,
    nowPlayingSupported: Bool = true,
    immersivePaths: Set<VirtualImmersivePath> = [],
    routing4_12: VirtualRoute412Behavior = .result,
    hostListSupported: Bool = true,
    hostInfoSupported: Bool = true,
    localAddressSupported: Bool = true,
    activeSourceSupported: Bool = true,
    chargingSupported: Bool = true
  ) {
    self.listeningModesSupported = listeningModesSupported
    self.audioSourcesSupported = audioSourcesSupported
    self.pairingSupported = pairingSupported
    self.modeConfigSupported = modeConfigSupported
    self.nowPlayingSupported = nowPlayingSupported
    self.immersivePaths = immersivePaths
    self.routing4_12 = routing4_12
    self.hostListSupported = hostListSupported
    self.hostInfoSupported = hostInfoSupported
    self.localAddressSupported = localAddressSupported
    self.activeSourceSupported = activeSourceSupported
    self.chargingSupported = chargingSupported
  }
}

/// Safety-feature and write-quirk configuration for Immersive Audio.
public struct VirtualImmersiveConfiguration: Equatable, Sendable {
  public var liveSettings: AudioModesSettings
  public var gen1Spatial: SpatialAudioSetting
  /// Simulates firmware acknowledging but ignoring a `31.10` write: the echo
  /// returns the old tuple unchanged.
  public var ignoreLiveSettingsWrites: Bool
  /// Simulates firmware acknowledging but ignoring a `5.15` write.
  public var ignoreGen1SpatialWrites: Bool
  /// Optional ERROR returned for `31.10` SETGET.
  public var liveSettingsWriteError: BmapErrorCode?
  /// Optional ERROR returned for `5.15` SETGET.
  public var gen1SpatialWriteError: BmapErrorCode?
  /// Mutates protected bytes on a `31.10` write, keyed by tuple index:
  /// 0 `cnc`, 1 `autoCNC`, 2 `spatial`, 3 `windBlock`, 4 `anc`. Used to test
  /// echo/read-back rejection when firmware changes a sibling field.
  public var liveSettingsProtectedFieldMutationOnWrite: [Int: UInt8]
  /// Replaces the `31.10` SETGET echo payload (state still follows the write
  /// unless ignored) to simulate an echo mismatch.
  public var liveSettingsEchoOverride: [UInt8]?
  /// Replaces the `5.15` SETGET echo byte.
  public var gen1EchoOverride: UInt8?
  /// When true a `31.10` write detaches the active preset: `31.3` becomes
  /// `0xFF` (live-modified).
  public var liveSettingsWriteSetsLiveModifiedMode: Bool

  public init(
    liveSettings: AudioModesSettings = AudioModesSettings(
      cnc: 3, autoCNC: 0, spatial: .off, windBlock: 0, anc: 1),
    gen1Spatial: SpatialAudioSetting = .off,
    ignoreLiveSettingsWrites: Bool = false,
    ignoreGen1SpatialWrites: Bool = false,
    liveSettingsWriteError: BmapErrorCode? = nil,
    gen1SpatialWriteError: BmapErrorCode? = nil,
    liveSettingsProtectedFieldMutationOnWrite: [Int: UInt8] = [:],
    liveSettingsEchoOverride: [UInt8]? = nil,
    gen1EchoOverride: UInt8? = nil,
    liveSettingsWriteSetsLiveModifiedMode: Bool = false
  ) {
    self.liveSettings = liveSettings
    self.gen1Spatial = gen1Spatial
    self.ignoreLiveSettingsWrites = ignoreLiveSettingsWrites
    self.ignoreGen1SpatialWrites = ignoreGen1SpatialWrites
    self.liveSettingsWriteError = liveSettingsWriteError
    self.gen1SpatialWriteError = gen1SpatialWriteError
    self.liveSettingsProtectedFieldMutationOnWrite = liveSettingsProtectedFieldMutationOnWrite
    self.liveSettingsEchoOverride = liveSettingsEchoOverride
    self.gen1EchoOverride = gen1EchoOverride
    self.liveSettingsWriteSetsLiveModifiedMode = liveSettingsWriteSetsLiveModifiedMode
  }
}

/// Protocol-timing and quirk configuration for default responders.
public struct VirtualResponderBehavior: Equatable, Sendable {
  /// `31.3` START emits PROCESSING before RESULT when true.
  public var modeSwitchSendsProcessing: Bool
  /// `4.1` / `4.2` emit PROCESSING-only when true (normal hardware behavior).
  public var hostConnectDisconnectSendsProcessing: Bool
  /// Delay before `4.1` / `4.2` update the host's linked state.
  public var hostConnectDisconnectDelay: Duration
  /// `4.8` START emits PROCESSING before RESULT when true.
  public var pairingSendsProcessing: Bool
  /// `4.8` START emits RESULT when true; false models PROCESSING-only firmware
  /// that must be confirmed with a `4.8` GET read-back.
  public var pairingSendsResult: Bool
  /// `4.8` START mutates `pairingState` when true; false models an ignored
  /// START so read-back stays at the old phase.
  public var pairingUpdatesState: Bool
  /// Delay before the `4.8` START RESULT is emitted.
  public var pairingResultDelay: Duration
  /// Header byte prepended to the `4.4` host list.
  public var hostListHeaderByte: UInt8
  /// SETGET addresses that acknowledge writes but echo the old value unchanged.
  public var ignoredWriteAddresses: Set<BmapAddress>
  /// `5.6` START with no configured records returns ERROR Runtime when true.
  public var emptyNowPlayingReturnsRuntimeError: Bool
  /// When true, disconnecting the active Bluetooth host promotes the first
  /// remaining linked host to active (`5.1`), approximating multipoint
  /// takeover. Defaults to false so historical disconnect fixtures keep
  /// reporting "none" until another request sets the source.
  public var autoActivateRemainingLinkedHostOnDisconnect: Bool

  public init(
    modeSwitchSendsProcessing: Bool = true,
    hostConnectDisconnectSendsProcessing: Bool = true,
    hostConnectDisconnectDelay: Duration = .zero,
    pairingSendsProcessing: Bool = true,
    pairingSendsResult: Bool = true,
    pairingUpdatesState: Bool = true,
    pairingResultDelay: Duration = .zero,
    hostListHeaderByte: UInt8 = 0x01,
    ignoredWriteAddresses: Set<BmapAddress> = [],
    emptyNowPlayingReturnsRuntimeError: Bool = true,
    autoActivateRemainingLinkedHostOnDisconnect: Bool = false
  ) {
    self.modeSwitchSendsProcessing = modeSwitchSendsProcessing
    self.hostConnectDisconnectSendsProcessing = hostConnectDisconnectSendsProcessing
    self.hostConnectDisconnectDelay = hostConnectDisconnectDelay
    self.pairingSendsProcessing = pairingSendsProcessing
    self.pairingSendsResult = pairingSendsResult
    self.pairingUpdatesState = pairingUpdatesState
    self.pairingResultDelay = pairingResultDelay
    self.hostListHeaderByte = hostListHeaderByte
    self.ignoredWriteAddresses = ignoredWriteAddresses
    self.emptyNowPlayingReturnsRuntimeError = emptyNowPlayingReturnsRuntimeError
    self.autoActivateRemainingLinkedHostOnDisconnect = autoActivateRemainingLinkedHostOnDisconnect
  }
}

/// Complete simulator state: device identity/read models, capabilities,
/// Immersive safety quirks, and responder timing behavior.
public struct VirtualHeadphoneState: Equatable, Sendable {
  public var productID: UInt16
  public var variant: UInt8
  public var firmware: String
  public var batteryRecords: [BatteryRecord]
  public var isCharging: Bool
  /// `0...10` saved mode index or `0xFF` live-modified.
  public var currentMode: UInt8
  /// Indexed by mode slot `0...10`.
  public var modeConfigs: [VirtualModeConfig]
  public var eqMin: Int8
  public var eqMax: Int8
  /// Three signed band values indexed 0 bass, 1 mid, 2 treble.
  public var eqLevels: [Int8]
  public var immersive: VirtualImmersiveConfiguration
  public var capabilities: VirtualCapabilities
  public var behavior: VirtualResponderBehavior
  public var hosts: [VirtualHost]
  public var localAddress: DeviceAddress
  public var activeSourceType: AudioSourceType
  public var activeSourceAddresses: [DeviceAddress]
  public var activeSourceSupportedMask: UInt16
  /// Raw `4.8` pairing state byte: 0 idle, 1 pairing (other values preserved).
  public var pairingState: UInt8
  public var nowPlayingRecords: [VirtualNowPlayingRecord]

  public init(
    productID: UInt16 = 0x4066,
    variant: UInt8 = 1,
    firmware: String = "1.6.7+virtual",
    batteryRecords: [BatteryRecord] = [
      BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)
    ],
    isCharging: Bool = false,
    currentMode: UInt8 = 0,
    modeConfigs: [VirtualModeConfig] = VirtualModeConfig.defaultConfigs(),
    eqMin: Int8 = -10,
    eqMax: Int8 = 10,
    eqLevels: [Int8] = [0, 0, 0],
    immersive: VirtualImmersiveConfiguration = VirtualImmersiveConfiguration(),
    capabilities: VirtualCapabilities = VirtualCapabilities(),
    behavior: VirtualResponderBehavior = VirtualResponderBehavior(),
    hosts: [VirtualHost] = VirtualHeadphoneState.defaultHosts(),
    localAddress: DeviceAddress = VirtualAddress.thisMac,
    activeSourceType: AudioSourceType = .bluetooth,
    activeSourceAddresses: [DeviceAddress] = [VirtualAddress.phone],
    activeSourceSupportedMask: UInt16 = 0x0001,
    pairingState: UInt8 = 0,
    nowPlayingRecords: [VirtualNowPlayingRecord] = [.synthetic]
  ) {
    self.productID = productID
    self.variant = variant
    self.firmware = firmware
    self.batteryRecords = batteryRecords
    self.isCharging = isCharging
    self.currentMode = currentMode
    self.modeConfigs = modeConfigs
    self.eqMin = eqMin
    self.eqMax = eqMax
    self.eqLevels = eqLevels
    self.immersive = immersive
    self.capabilities = capabilities
    self.behavior = behavior
    self.hosts = hosts
    self.localAddress = localAddress
    self.activeSourceType = activeSourceType
    self.activeSourceAddresses = activeSourceAddresses
    self.activeSourceSupportedMask = activeSourceSupportedMask
    self.pairingState = pairingState
    self.nowPlayingRecords = nowPlayingRecords
  }

  public static func defaultHosts() -> [VirtualHost] {
    [
      VirtualHost(address: VirtualAddress.phone, name: "Synthetic Phone", linked: true, playing: true),
      VirtualHost(address: VirtualAddress.thisMac, name: "Synthetic Mac", linked: false, playing: false),
      VirtualHost(address: VirtualAddress.tablet, name: "Synthetic Tablet", linked: false, playing: false),
    ]
  }

  /// Builds a model preset derived from the product ID.
  public static func preset(
    productID: UInt16,
    variant: UInt8 = 1,
    firmware: String? = nil
  ) -> VirtualHeadphoneState {
    let resolvedFirmware: String
    let paths: Set<VirtualImmersivePath>
    let battery: [BatteryRecord]
    switch productID {
    case 0x4066:
      resolvedFirmware = firmware ?? "1.6.7+virtual"
      paths = [.spatial5_15]
      battery = [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)]
    case 0x4082:
      resolvedFirmware = firmware ?? "2.0.1+virtual"
      paths = [.liveSettings31_10]
      battery = [BatteryRecord(percent: 80, minutesRemaining: 120, component: 0)]
    case 0x4062:
      resolvedFirmware = firmware ?? "1.2.0+virtual"
      paths = [.liveSettings31_10]
      battery = [
        BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
        BatteryRecord(percent: 75, minutesRemaining: nil, component: 2),
        BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
        BatteryRecord(percent: 78, minutesRemaining: 120, component: 4),
      ]
    default:
      resolvedFirmware = firmware ?? "0.0.0+virtual"
      paths = []
      battery = [BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 0)]
    }
    return VirtualHeadphoneState(
      productID: productID,
      variant: variant,
      firmware: resolvedFirmware,
      batteryRecords: battery,
      capabilities: VirtualCapabilities(immersivePaths: paths)
    )
  }

  public static var qcUltraGen1: VirtualHeadphoneState {
    preset(productID: 0x4066, variant: 1)
  }

  public static var qcUltraGen2: VirtualHeadphoneState {
    preset(productID: 0x4082, variant: 1)
  }

  public static var qcUltraEarbuds2: VirtualHeadphoneState {
    preset(productID: 0x4062, variant: 1)
  }
}

/// Matches an incoming packet by address and optional operator.
public struct VirtualOperationKey: Hashable, Sendable, CustomStringConvertible {
  public let address: BmapAddress
  public let op: BmapOperator?

  public init(address: BmapAddress, op: BmapOperator? = nil) {
    self.address = address
    self.op = op
  }

  public func matches(_ packet: BmapPacket) -> Bool {
    packet.address == address && (op == nil || op == packet.operator)
  }

  public var description: String {
    "\(address) op=\(op.map(String.init(describing:)) ?? "any")"
  }
}

/// One-shot or persistent fault injected into the simulator.
public enum VirtualFault: Equatable, Sendable {
  /// Delay processing/response using the injected virtual clock.
  case delay(Duration)
  /// Reply with an ERROR packet carrying the code plus optional extra bytes.
  case errorCode(BmapErrorCode, extraBytes: [UInt8])
  /// Finish the notification stream and mark the link closed; later sends throw.
  case dropConnection
  /// Emit these packets before the normal response (or before another fault),
  /// e.g. an unsolicited STATUS push.
  case unsolicitedPush([BmapPacket])
  /// Emit the normal response twice.
  case duplicateResponse
  /// Replace the normal response with a packet of the same address carrying
  /// malformed payload bytes (STATUS for GET/SETGET, RESULT for START).
  case malformedPayload([UInt8])
  /// Emit raw malformed bytes as one notification and emit no normal response.
  case malformedBytes([UInt8])
  /// Emit no response at all (the caller times out).
  case silence
  /// Acknowledge a SETGET without applying it, echoing the old stored value.
  case ignoreWrite

  public static func error(_ code: BmapErrorCode, extraBytes: [UInt8] = []) -> VirtualFault {
    .errorCode(code, extraBytes: extraBytes)
  }
}

/// Step in a scripted custom response.
public enum VirtualScriptStep: Equatable, Sendable {
  /// Emit one packet as its own notification.
  case packet(BmapPacket)
  /// Emit several packets concatenated in a single notification.
  case packetBatch([BmapPacket])
  /// Emit raw bytes as one notification (may be malformed).
  case rawBytes([UInt8])
  /// Wait on the simulator's injected clock before continuing.
  case delay(Duration)
}

/// One entry in the simulator's sent/emitted wire traffic log.
public struct VirtualWireEvent: Equatable, Sendable, CustomStringConvertible {
  public enum Direction: String, Equatable, Sendable {
    case sent
    case emitted
  }

  public let direction: Direction
  /// Exact raw bytes seen on the transport in that direction.
  public let bytes: [UInt8]
  /// Complete BMAP packets decoded from `bytes` (empty for malformed runs).
  public let packets: [BmapPacket]
  public let timestampNanos: UInt64

  public init(direction: Direction, bytes: [UInt8], packets: [BmapPacket], timestampNanos: UInt64) {
    self.direction = direction
    self.bytes = bytes
    self.packets = packets
    self.timestampNanos = timestampNanos
  }

  public var description: String {
    "\(direction.rawValue) [\(hexString(bytes))]"
  }
}

/// Transport errors thrown by `VirtualHeadphone.send(_:)`.
public enum VirtualHeadphoneError: Error, Equatable, Sendable, CustomStringConvertible {
  case closed
  case malformedRequest(String)

  public var description: String {
    switch self {
    case .closed:
      "VirtualHeadphone is closed"
    case .malformedRequest(let detail):
      "Malformed BMAP request bytes: \(detail)"
    }
  }
}
