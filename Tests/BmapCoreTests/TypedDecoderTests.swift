import Foundation
import Testing

@testable import BmapCore

private struct DeterministicRNG {
  private var state: UInt64

  init(seed: UInt64) {
    self.state = seed
  }

  mutating func nextByte() -> UInt8 {
    state = state &* 6364136223846793005 &+ 1442695040888963407
    return UInt8(truncatingIfNeeded: state >> 33)
  }

  mutating func bytes(_ count: Int) -> [UInt8] {
    (0..<count).map { _ in nextByte() }
  }
}

private func modeConfigPayload(
  name: [UInt8] = Array("Synthetic Mode".utf8),
  cnc: UInt8 = 2,
  autoCNC: UInt8 = 0,
  spatial: UInt8 = 1,
  reserved45: UInt8 = 0,
  wind: UInt8 = 3,
  anc: UInt8 = 1
) -> [UInt8] {
  var payload = Array(repeating: UInt8(0), count: 48)
  payload[0..<6] = [1, 2, 3, 4, 5, 6]
  let paddedName = Array(name.prefix(32)) + Array(
    repeating: UInt8(0), count: max(0, 32 - min(name.count, 32)))
  payload[6..<38] = paddedName[...]
  payload[42] = cnc
  payload[43] = autoCNC
  payload[44] = spatial
  payload[45] = reserved45
  payload[46] = wind
  payload[47] = anc
  return payload
}

@Test func productIDClassifiesKnownModelsAndRejectsMalformedPayloads() throws {
  let gen1 = try ProductID(payload: [0x40, 0x66, 0x01])
  #expect(gen1.value == 0x4066)
  #expect(gen1.variant == 1)
  #expect(gen1.hex == "0x4066")
  #expect(gen1.model == .qcUltraGen1)

  let gen2 = try ProductID(payload: [0x40, 0x82, 0x00])
  #expect(gen2.value == 0x4082)
  #expect(gen2.model == .qcUltraGen2)

  let earbuds = try ProductID(payload: [0x40, 0x62, 0x02])
  #expect(earbuds.value == 0x4062)
  #expect(earbuds.model == .qcUltraEarbuds2)

  let unknown = try ProductID(payload: [0x12, 0x34, 0x00])
  #expect(unknown.model == .unknown(0x1234))

  #expect(throws: BmapDecodeError.malformedPayload(
    field: "product ID", expectedAtLeast: 3, actual: 2)) {
    try ProductID(payload: [0x40, 0x66])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "product ID", expected: 3, actual: 4)) {
    try ProductID(payload: [0x40, 0x66, 0x01, 0xAA])
  }
}

@Test func firmwareHandlesNULTerminationAndRejectsInvalidBytes() throws {
  let plain = try FirmwareVersion(payload: Array("1.6.7+g6ebabd2".utf8))
  #expect(plain.string == "1.6.7+g6ebabd2")
  #expect(plain.rawBytes == Array("1.6.7+g6ebabd2".utf8))

  let trailingNUL = try FirmwareVersion(payload: Array("1.6.7".utf8) + [0, 0])
  #expect(trailingNUL.string == "1.6.7")
  #expect(trailingNUL.rawBytes.count == 7)

  let embeddedNUL = try FirmwareVersion(
    payload: Array("1.6.7".utf8) + [0] + Array("junk".utf8))
  #expect(embeddedNUL.string == "1.6.7")

  #expect(throws: BmapDecodeError.emptyPayload(field: "firmware")) {
    try FirmwareVersion(payload: [])
  }
  #expect(throws: BmapDecodeError.emptyPayload(field: "firmware")) {
    try FirmwareVersion(payload: [0, 0])
  }
  #expect(throws: BmapDecodeError.invalidUTF8(field: "firmware")) {
    try FirmwareVersion(payload: [0xFF, 0xFE])
  }
}

@Test func batteryDecodesMultiComponentUnknownsAndRejectsMalformed() throws {
  let payload: [UInt8] = [
    80, 0x00, 0x78, 1,  // 80%, 120 min, right
    45, 0xFF, 0xFF, 2,  // 45%, unknown minutes, left
    0xFF, 0xFF, 0xFF, 3,  // unknown percent/minutes, case
    60, 0x00, 0x3C, 4,  // 60%, 60 min, combined
  ]
  let records: [BatteryReading] = try BatteryRecord.decode(payload)
  #expect(records.count == 4)
  #expect(records[0].percentValue == 80)
  #expect(records[0].minutesRemaining == 120)
  #expect(records[0].isPercentUnknown == false)
  #expect(records[0].isTimeUnknown == false)
  #expect(records[0].componentName == "right")

  #expect(records[1].percent == 45)
  #expect(records[1].minutesRemaining == nil)
  #expect(records[1].isTimeUnknown)
  #expect(records[1].componentName == "left")

  #expect(records[2].isPercentUnknown)
  #expect(records[2].percentValue == nil)
  #expect(records[2].minutesRemaining == nil)
  #expect(records[2].componentName == "case")

  #expect(records[3].componentName == "combined")

  #expect(throws: BmapDecodeError.invalidLength(
    field: "battery", actual: 3, multipleOf: 4)) {
    try BatteryRecord.decode([1, 2, 3])
  }
  #expect(throws: BmapDecodeError.invalidLength(
    field: "battery", actual: 5, multipleOf: 4)) {
    try BatteryRecord.decode([1, 2, 3, 0, 4])
  }
  #expect(throws: BmapDecodeError.invalidLength(
    field: "battery", actual: 0, multipleOf: 4)) {
    try BatteryRecord.decode([])
  }
  #expect(throws: BmapDecodeError.valueOutOfRange(
    field: "battery percent", value: 101, min: 0, max: 100)) {
    try BatteryRecord.decode([101, 0, 10, 0])
  }
}

@Test func listeningModeStateDistinguishesPresetsModifiedAndUnknown() throws {
  for index: UInt8 in 0...10 {
    let state = try ListeningModeState.decode([index])
    #expect(state.rawValue == index)
    #expect(state.isSavedPreset)
    #expect(state.presetIndex == index)
    #expect(state.isLiveModified == false)
  }
  #expect(try ListeningModeState.decode([0]) == .quiet)
  #expect(try ListeningModeState.decode([1]) == .aware)
  #expect(try ListeningModeState.decode([2]) == .immersion)
  #expect(try ListeningModeState.decode([3]) == .cinema)
  #expect(try ListeningModeState.decode([10]) == .custom(10))

  let live = try ListeningModeState.decode([0xFF])
  #expect(live == .liveModified)
  #expect(live.isLiveModified)
  #expect(!live.isSavedPreset)
  #expect(live.presetIndex == nil)

  let unknown = try ListeningModeState.decode([200])
  #expect(unknown == .unknown(200))
  #expect(!unknown.isSavedPreset)
  #expect(unknown.presetIndex == nil)
  #expect(!unknown.isLiveModified)

  #expect(throws: BmapDecodeError.emptyPayload(field: "listening mode")) {
    try ListeningModeState.decode([])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "listening mode", expected: 1, actual: 2)) {
    try ListeningModeState.decode([0, 1])
  }
}

@Test func modeConfigDecodesDocumentedOffsetsAndValidatesBounds() throws {
  let payload = modeConfigPayload()
  let config = try ModeConfig(payload: payload)
  #expect(config.rawBytes == payload)
  #expect(config.name == "Synthetic Mode")
  #expect(config.cnc == 2)
  #expect(config.autoCNC == 0)
  #expect(config.spatial == .still)
  #expect(config.windBlock == 3)
  #expect(config.wind == 3)
  #expect(config.anc == 1)
  #expect(config.reserved45 == 0)

  // NUL-terminated names and reserved bytes are preserved.
  let nulName = modeConfigPayload(
    name: Array("Short".utf8) + [0] + Array("Ignored".utf8), reserved45: 0xAA)
  let nulConfig = try ModeConfig(payload: nulName)
  #expect(nulConfig.name == "Short")
  #expect(nulConfig.reserved45 == 0xAA)

  // Unknown spatial is classified unsupported, not guessed.
  let unknownSpatial = try ModeConfig(payload: modeConfigPayload(spatial: 7))
  #expect(unknownSpatial.spatial == .unsupported(7))

  #expect(throws: BmapDecodeError.malformedPayload(
    field: "mode config", expectedAtLeast: 48, actual: 47)) {
    try ModeConfig(payload: Array(payload.dropLast()))
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "mode config", expected: 48, actual: 49)) {
    try ModeConfig(payload: payload + [0])
  }
  #expect(throws: BmapDecodeError.invalidUTF8(field: "mode config name")) {
    try ModeConfig(payload: modeConfigPayload(name: [0xFF]))
  }
}

@Test func spatialAudioSettingClassifiesUnknownValuesAsUnsupported() throws {
  #expect(try SpatialAudioSetting.decode(payload: [0]) == .off)
  #expect(try SpatialAudioSetting.decode(payload: [1]) == .still)
  #expect(try SpatialAudioSetting.decode(payload: [2]) == .motion)
  #expect(SpatialAudioSetting.room == .still)
  #expect(SpatialAudioSetting.head == .motion)
  #expect(SpatialAudioSetting(rawValue: 0).isSupported)
  #expect(SpatialAudioSetting(rawValue: 2).rawValue == 2)

  let unknown = try SpatialAudioSetting.decode(payload: [3])
  #expect(unknown == .unsupported(3))
  #expect(!unknown.isSupported)
  #expect(unknown.rawValue == 3)
  #expect(unknown.label.contains("Unsupported"))
  #expect(try SpatialAudioSetting.decode(payload: [0xFF]) == .unsupported(255))

  #expect(throws: BmapDecodeError.emptyPayload(field: "spatial audio")) {
    try SpatialAudioSetting.decode(payload: [])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "spatial audio", expected: 1, actual: 2)) {
    try SpatialAudioSetting.decode(payload: [1, 2])
  }
}

@Test func audioModesSettingsDecodesAndPreservesSiblingsOnReplacement() throws {
  let original = try AudioModesSettings(payload: [0x04, 0x00, 0x01, 0x07, 0x01])
  #expect(original.cnc == 4)
  #expect(original.autoCNC == 0)
  #expect(original.spatial == .still)
  #expect(original.windBlock == 7)
  #expect(original.anc == 1)
  #expect(original.payload == [0x04, 0x00, 0x01, 0x07, 0x01])

  let replaced = try original.replacingSpatial(.motion)
  #expect(replaced.spatial == .motion)
  #expect(replaced.cnc == 4)
  #expect(replaced.autoCNC == 0)
  #expect(replaced.windBlock == 7)
  #expect(replaced.anc == 1)
  #expect(replaced.payload == [0x04, 0x00, 0x02, 0x07, 0x01])

  let replacedRaw = try original.replacingSpatial(rawValue: 0)
  #expect(replacedRaw.spatial == .off)
  #expect(replacedRaw.payload == [0x04, 0x00, 0x00, 0x07, 0x01])

  #expect(throws: BmapValidationError.invalidSpatialValue(3)) {
    try original.replacingSpatial(.unsupported(3))
  }
  #expect(throws: BmapValidationError.invalidSpatialValue(9)) {
    try original.replacingSpatial(rawValue: 9)
  }

  let unsupported = try AudioModesSettings(payload: [0x04, 0x00, 0x09, 0x07, 0x01])
  #expect(unsupported.spatial == .unsupported(9))

  #expect(throws: BmapDecodeError.malformedPayload(
    field: "audio modes settings", expectedAtLeast: 5, actual: 4)) {
    try AudioModesSettings(payload: [0x04, 0x00, 0x01, 0x07])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "audio modes settings", expected: 5, actual: 6)) {
    try AudioModesSettings(payload: [0x04, 0x00, 0x01, 0x07, 0x01, 0x00])
  }
}

@Test func eqProfileDecodesSignedBytesAndRejectsMalformedRecords() throws {
  let payload: [UInt8] = [
    0xF6, 0x0A, 0xF6, 0x00,  // bass: min -10, max +10, current -10
    0xF6, 0x0A, 0x00, 0x01,  // mid: current 0
    0xF6, 0x0A, 0x0A, 0x02,  // treble: current +10
  ]
  let profile = try EQProfile(payload: payload)
  #expect(profile.levels.count == 3)
  #expect(profile[.bass]?.min == -10)
  #expect(profile[.bass]?.max == 10)
  #expect(profile[.bass]?.current == -10)
  #expect(profile[.mid]?.current == 0)
  #expect(profile[.treble]?.current == 10)
  #expect(profile[.bass]?.band == .bass)
  #expect(profile[.mid]?.band == .mid)
  #expect(profile[.treble]?.band == .treble)

  // Negative values like 0xF6 and 0xFD are decoded as signed bytes.
  let negative = try EQProfile(payload: [
    0xF6, 0x0A, 0xFD, 0x00,
    0xF6, 0x0A, 0xFB, 0x01,
    0xF6, 0x0A, 0xF6, 0x02,
  ])
  #expect(negative[.bass]?.current == -3)
  #expect(negative[.mid]?.current == -5)
  #expect(negative[.treble]?.current == -10)

  #expect(throws: BmapDecodeError.invalidLength(
    field: "EQ profile", actual: 11, multipleOf: 4)) {
    try EQProfile(payload: Array(payload.prefix(11)))
  }
  #expect(throws: BmapDecodeError.invalidLength(
    field: "EQ profile", actual: 13, multipleOf: 4)) {
    try EQProfile(payload: payload + [0])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "EQ profile", expected: 12, actual: 0)) {
    try EQProfile(payload: [])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "EQ profile", expected: 12, actual: 8)) {
    try EQProfile(payload: Array(payload.prefix(8)))
  }
  #expect(throws: BmapDecodeError.unsupportedValue(field: "EQ band", value: 3)) {
    try EQProfile(payload: [
      0xF6, 0x0A, 0x00, 0x03,
      0xF6, 0x0A, 0x00, 0x01,
      0xF6, 0x0A, 0x00, 0x02,
    ])
  }
  #expect(throws: BmapDecodeError.valueOutOfRange(
    field: "EQ current", value: 11, min: -10, max: 10)) {
    try EQProfile(payload: [
      0xF6, 0x0A, 0x0B, 0x00,
      0xF6, 0x0A, 0x00, 0x01,
      0xF6, 0x0A, 0x00, 0x02,
    ])
  }
  #expect(throws: BmapDecodeError.valueOutOfRange(
    field: "EQ min", value: -11, min: -10, max: 10)) {
    try EQProfile(payload: [
      0xF5, 0x0A, 0x00, 0x00,
      0xF6, 0x0A, 0x00, 0x01,
      0xF6, 0x0A, 0x00, 0x02,
    ])
  }
  #expect(throws: BmapDecodeError.malformed(
    field: "EQ profile", reason: "band 0 min 5 exceeds max -5")) {
    try EQProfile(payload: [
      0x05, 0xFB, 0x00, 0x00,
      0xF6, 0x0A, 0x00, 0x01,
      0xF6, 0x0A, 0x00, 0x02,
    ])
  }
  #expect(throws: BmapDecodeError.malformed(
    field: "EQ profile", reason: "band 1 current 6 outside -5...5")) {
    try EQProfile(payload: [
      0xF6, 0x0A, 0x00, 0x00,
      0xFB, 0x05, 0x06, 0x01,
      0xF6, 0x0A, 0x00, 0x02,
    ])
  }
  #expect(throws: BmapDecodeError.malformed(
    field: "EQ profile", reason: "duplicate band 0")) {
    try EQProfile(payload: [
      0xF6, 0x0A, 0x00, 0x00,
      0xF6, 0x0A, 0x00, 0x00,
      0xF6, 0x0A, 0x00, 0x02,
    ])
  }
}

@Test func hostListParsesAddressesAndRejectsMisalignedRecords() throws {
  let address1 = try DeviceAddress(parsing: "02:00:00:00:00:01")
  let address2 = try DeviceAddress(parsing: "02:00:00:00:00:02")
  let payload: [UInt8] = [0x01] + address1.bytes + address2.bytes
  let list = try HostList(payload: payload)
  #expect(list.headerByte == 0x01)
  #expect(list.addresses == [address1, address2])
  #expect(list.hosts == list.addresses)
  #expect(list.contains(address1))
  #expect(!list.contains(try DeviceAddress(parsing: "02:00:00:00:00:03")))

  // Order independence: reversed payload canonicalizes to the same sorted
  // address order (never rely on wire order), while rawAddresses preserves it.
  let reversed = try HostList(payload: [0x01] + address2.bytes + address1.bytes)
  #expect(reversed.addresses == [address1, address2])
  #expect(reversed.rawAddresses == [address2, address1])
  #expect(Set(list.addresses) == Set(reversed.addresses))

  let empty = try HostList(payload: [])
  #expect(empty.headerByte == nil)
  #expect(empty.addresses.isEmpty)

  let headerOnly = try HostList(payload: [0x00])
  #expect(headerOnly.headerByte == 0x00)
  #expect(headerOnly.addresses.isEmpty)

  #expect(throws: BmapDecodeError.invalidLength(
    field: "host list", actual: 5, multipleOf: 6)) {
    try HostList(payload: [0x01, 1, 2, 3, 4, 5])
  }
  #expect(throws: BmapDecodeError.invalidLength(
    field: "host list", actual: 7, multipleOf: 6)) {
    try HostList(payload: [0x01, 2, 0, 0, 0, 0, 1, 0xAA])
  }
}

@Test func hostInfoDecodesLinkedFlagAndSafelyHandlesNames() throws {
  let address = try DeviceAddress(parsing: "02:00:00:00:00:01")
  let linkedPayload: [UInt8] =
    address.bytes + [0x01, 0x00, 0x00] + Array("Synthetic Phone".utf8)
  let linked = try HostInfo(payload: linkedPayload)
  #expect(linked.address == address)
  #expect(linked.status == 0x01)
  #expect(linked.isLinked)
  #expect(linked.reservedBytes == [0x00, 0x00])
  #expect(linked.name == "Synthetic Phone")

  let unlinked = try HostInfo(payload: address.bytes + [0x02, 0xAA, 0xBB])
  #expect(unlinked.status == 0x02)
  #expect(!unlinked.isLinked)
  #expect(unlinked.reservedBytes == [0xAA, 0xBB])
  #expect(unlinked.name == nil)
  #expect(unlinked.flags == 0x02)
  #expect(unlinked.rawFlags == 0x02)

  let nulName = try HostInfo(
    payload: address.bytes + [0x03, 0x00, 0x00] + Array("Synthetic".utf8) + [0]
      + Array("Ignored".utf8))
  #expect(nulName.isLinked)
  #expect(nulName.name == "Synthetic")
  #expect(nulName.status == 0x03)
  #expect(nulName.flags == 0x03)

  // Empty, whitespace-only, NUL-only, and invalid UTF-8 names decode nil
  // instead of throwing or inventing a name.
  let nulOnly = try HostInfo(payload: address.bytes + [0x00, 0x00, 0x00, 0x00, 0x41])
  #expect(nulOnly.name == nil)
  let invalidUTF8 = try HostInfo(payload: address.bytes + [0x01, 0x00, 0x00, 0xFF])
  #expect(invalidUTF8.name == nil)
  #expect(invalidUTF8.isLinked)

  #expect(throws: BmapDecodeError.malformedPayload(
    field: "host info", expectedAtLeast: 9, actual: 8)) {
    try HostInfo(payload: Array(linkedPayload.prefix(8)))
  }
}

@Test func audioSourceParsesTypesMasksAndWholeAddresses() throws {
  let address1 = try DeviceAddress(parsing: "02:00:00:00:00:01")
  let address2 = try DeviceAddress(parsing: "02:00:00:00:00:02")

  let none = try AudioSource(payload: [0x00, 0x00, 0x00])
  #expect(none.supportedMask == 0)
  #expect(none.type == .none)
  #expect(none.isNone)
  #expect(none.addresses.isEmpty)

  let bluetooth = try AudioSource(payload: [0x12, 0x34, 0x01] + address1.bytes + address2.bytes)
  #expect(bluetooth.supportedMask == 0x1234)
  #expect(bluetooth.type == .bluetooth)
  #expect(bluetooth.type == .bt)
  #expect(bluetooth.isBluetooth)
  #expect(bluetooth.addresses == [address1, address2])

  let aux = try AudioSource(payload: [0x00, 0x01, 0x02])
  #expect(aux.supportedMask == 1)
  #expect(aux.type == .auxiliary)
  #expect(aux.isAuxiliary)
  #expect(aux.addresses.isEmpty)

  let unknown = try AudioSource(payload: [0x00, 0x00, 0x09])
  #expect(unknown.type == .unknown(9))
  #expect(unknown.type.rawValue == 9)

  #expect(throws: BmapDecodeError.malformedPayload(
    field: "audio source", expectedAtLeast: 3, actual: 2)) {
    try AudioSource(payload: [0x00, 0x01])
  }
  #expect(throws: BmapDecodeError.malformedPayload(
    field: "audio source", expectedAtLeast: 3, actual: 0)) {
    try AudioSource(payload: [])
  }
  #expect(throws: BmapDecodeError.invalidLength(
    field: "audio source addresses", actual: 4, multipleOf: 6)) {
    try AudioSource(payload: [0x00, 0x01, 0x01, 1, 2, 3, 4])
  }
}

@Test func pairingAndChargingStatesDecodeAndRejectMalformedPayloads() throws {
  let idle = try PairingState(payload: [0])
  #expect(idle.phase == .idle)
  #expect(idle.state == 0)
  #expect(!idle.isPairing)
  #expect(idle.confirmation == nil)

  let pairing = try PairingState(payload: [1])
  #expect(pairing.phase == .pairing)
  #expect(pairing.isPairing)

  let confirmed = try PairingState(payload: [1, 1])
  #expect(confirmed.isPairing)
  #expect(confirmed.confirmation == 1)
  #expect(confirmed.rawPayload == [1, 1])

  let unknown = try PairingState(payload: [200])
  #expect(unknown.phase == .unknown(200))
  #expect(!unknown.isPairing)

  #expect(throws: BmapDecodeError.emptyPayload(field: "pairing state")) {
    try PairingState(payload: [])
  }
  #expect(throws: BmapDecodeError.malformed(
    field: "pairing state",
    reason: "unexpected payload length 3; expected 1 or 2")) {
    try PairingState(payload: [1, 1, 0])
  }

  let notCharging = try ChargingState(payload: [0])
  #expect(!notCharging.isCharging)
  #expect(notCharging.rawValue == 0)
  let charging: ChargingStatus = try ChargingState(payload: [1])
  #expect(charging.isCharging)
  #expect(charging.rawValue == 1)

  #expect(throws: BmapDecodeError.emptyPayload(field: "charging state")) {
    try ChargingState(payload: [])
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "charging state", expected: 1, actual: 2)) {
    try ChargingState(payload: [1, 0])
  }
  #expect(throws: BmapDecodeError.unsupportedValue(field: "charging state", value: 2)) {
    try ChargingState(payload: [2])
  }
}

@Test func allDecodersSurviveRandomAndTruncatedByteArrays() {
  var rng = DeterministicRNG(seed: 0x5EED_1234)
  for iteration in 0..<400 {
    let length = iteration % 96
    let bytes = rng.bytes(length)
    _ = try? ProductID(payload: bytes)
    _ = try? FirmwareVersion(payload: bytes)
    _ = try? BatteryRecord.decode(bytes)
    _ = try? ListeningModeState.decode(bytes)
    _ = try? ModeConfig(payload: bytes)
    _ = try? AudioModesSettings(payload: bytes)
    _ = try? SpatialAudioSetting.decode(payload: bytes)
    _ = try? EQProfile(payload: bytes)
    _ = try? HostList(payload: bytes)
    _ = try? HostInfo(payload: bytes)
    _ = try? AudioSource(payload: bytes)
    _ = try? LocalAddress(payload: bytes)
    _ = try? PairingState(payload: bytes)
    _ = try? ChargingState(payload: bytes)
    _ = try? BmapPacket(decoding: bytes)
  }
}
