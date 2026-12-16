import Foundation
import Testing

@testable import BmapCore

private struct SafetyRNG {
  private var state: UInt64

  init(seed: UInt64) {
    self.state = seed
  }

  mutating func nextByte() -> UInt8 {
    state = state &* 2862933555777941757 &+ 3037000493
    return UInt8(truncatingIfNeeded: state >> 32)
  }

  mutating func bytes(_ count: Int) -> [UInt8] {
    (0..<count).map { _ in nextByte() }
  }
}

@Test func audioModesSettingsGuardAllowsOnlySpatialChangeInImmersion() throws {
  let original = try AudioModesSettings(payload: [0x03, 0x00, 0x00, 0x05, 0x01])

  for spatial: SpatialAudioSetting in [.off, .still, .motion] {
    let target = try original.replacingSpatial(spatial)
    let validated = try AudioModesSettingsWriteGuard.validate(
      original: original, target: target, immersionActive: true)
    #expect(validated.spatial == spatial)
    #expect(validated.cnc == original.cnc)
    #expect(validated.autoCNC == original.autoCNC)
    #expect(validated.windBlock == original.windBlock)
    #expect(validated.anc == original.anc)
    #expect(validated.payload == [0x03, 0x00, spatial.rawValue, 0x05, 0x01])

    let packet = try AudioModesSettingsWriteGuard.setGetRequest(
      original: original, target: target, immersionActive: true)
    #expect(packet.address == BmapAddress(block: 31, function: 10))
    #expect(packet.operator == .setGet)
    #expect(packet.payload == [0x03, 0x00, spatial.rawValue, 0x05, 0x01])
    #expect(
      try packet.encoded() == [
        0x1F, 0x0A, 0x02, 0x05, 0x03, 0x00, spatial.rawValue, 0x05, 0x01,
      ])
  }

  // The returned tuple preserves siblings even if a target is constructed with
  // the same siblings and only spatial differs.
  let motion = try original.replacingSpatial(.motion)
  let request = try AudioModesSettingsWriteGuard.setGetRequest(
    original: original, target: motion, immersionActive: true)
  #expect(request.payload == [0x03, 0x00, 0x02, 0x05, 0x01])
}

@Test func audioModesSettingsGuardRefusesAutoCNCActive() throws {
  let original = try AudioModesSettings(payload: [0x03, 0x01, 0x00, 0x05, 0x01])
  let target = try original.replacingSpatial(.still)

  #expect(throws: AudioModesSettingsWriteGuardError.autoCNCActive(1)) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: target, immersionActive: true)
  }
  #expect(throws: AudioModesSettingsWriteGuardError.autoCNCActive(1)) {
    try AudioModesSettingsWriteGuard.setGetRequest(
      original: original, target: target, immersionActive: true)
  }
}

@Test func audioModesSettingsGuardRefusesNonImmersionContext() throws {
  let original = try AudioModesSettings(payload: [0x03, 0x00, 0x00, 0x05, 0x01])
  let target = try original.replacingSpatial(.motion)

  #expect(throws: AudioModesSettingsWriteGuardError.notInImmersionContext) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: target, immersionActive: false)
  }
  #expect(throws: AudioModesSettingsWriteGuardError.notInImmersionContext) {
    try BmapRequests.setGetLiveSettings(
      original: original, target: target, immersionActive: false)
  }
}

@Test func audioModesSettingsGuardRefusesInvalidTargetSpatial() throws {
  let original = try AudioModesSettings(payload: [0x03, 0x00, 0x00, 0x05, 0x01])
  let target = try AudioModesSettings(payload: [0x03, 0x00, 0x09, 0x05, 0x01])

  #expect(throws: AudioModesSettingsWriteGuardError.unsupportedTargetSpatial(9)) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: target, immersionActive: true)
  }
  let target255 = try AudioModesSettings(payload: [0x03, 0x00, 0xFF, 0x05, 0x01])
  #expect(throws: AudioModesSettingsWriteGuardError.unsupportedTargetSpatial(255)) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: target255, immersionActive: true)
  }
}

@Test func audioModesSettingsGuardRefusesEveryProtectedFieldChange() throws {
  let original = try AudioModesSettings(payload: [0x03, 0x00, 0x00, 0x05, 0x01])

  let cncChanged = try AudioModesSettings(payload: [0x04, 0x00, 0x01, 0x05, 0x01])
  #expect(throws: AudioModesSettingsWriteGuardError.protectedFieldChanged(
    field: "cnc", original: 3, requested: 4)) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: cncChanged, immersionActive: true)
  }

  let autoCNCChanged = try AudioModesSettings(payload: [0x03, 0x01, 0x01, 0x05, 0x01])
  #expect(throws: AudioModesSettingsWriteGuardError.protectedFieldChanged(
    field: "autoCNC", original: 0, requested: 1)) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: autoCNCChanged, immersionActive: true)
  }

  let windChanged = try AudioModesSettings(payload: [0x03, 0x00, 0x01, 0x06, 0x01])
  #expect(throws: AudioModesSettingsWriteGuardError.protectedFieldChanged(
    field: "windBlock", original: 5, requested: 6)) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: windChanged, immersionActive: true)
  }

  let ancChanged = try AudioModesSettings(payload: [0x03, 0x00, 0x01, 0x05, 0x00])
  #expect(throws: AudioModesSettingsWriteGuardError.protectedFieldChanged(
    field: "anc", original: 1, requested: 0)) {
    try AudioModesSettingsWriteGuard.validate(
      original: original, target: ancChanged, immersionActive: true)
  }
}

@Test func gen1SpatialValidatorAcceptsOnlyFiveByteTupleWithValidSpatial() throws {
  let expected: [([UInt8], SpatialAudioSetting)] = [
    ([0x05, 0x0F, 0x02, 0x01, 0x00], .off),
    ([0x05, 0x0F, 0x02, 0x01, 0x01], .still),
    ([0x05, 0x0F, 0x02, 0x01, 0x02], .motion),
  ]
  for (bytes, setting) in expected {
    #expect(try Gen1SpatialValidator.validate(encodedBytes: bytes) == setting)
    let packet = try BmapPacket(decoding: bytes)
    #expect(try Gen1SpatialValidator.validate(packet: packet) == setting)
    #expect(try Gen1SpatialValidator.validate(payload: [setting.rawValue]) == setting)
    #expect(try BmapRequests.setGetSpatialGen1(setting).encoded() == bytes)
  }

  #expect(throws: SpatialGen1ValidationError.invalidLength(actual: 4, expected: 5)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0F, 0x02, 0x01])
  }
  #expect(throws: SpatialGen1ValidationError.invalidLength(actual: 6, expected: 5)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0F, 0x02, 0x01, 0x02, 0x00])
  }
  #expect(throws: SpatialGen1ValidationError.invalidBlock(4)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x04, 0x0F, 0x02, 0x01, 0x01])
  }
  #expect(throws: SpatialGen1ValidationError.invalidFunction(14)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0E, 0x02, 0x01, 0x01])
  }
  #expect(throws: SpatialGen1ValidationError.invalidOperator(1)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0F, 0x01, 0x01, 0x01])
  }
  #expect(throws: SpatialGen1ValidationError.invalidFlags(0x12)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0F, 0x12, 0x01, 0x01])
  }
  #expect(throws: SpatialGen1ValidationError.invalidPayloadLength(2)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0F, 0x02, 0x02, 0x01])
  }
  #expect(throws: SpatialGen1ValidationError.unsupportedSpatialValue(3)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0F, 0x02, 0x01, 0x03])
  }
  #expect(throws: SpatialGen1ValidationError.unsupportedSpatialValue(255)) {
    try Gen1SpatialValidator.validate(encodedBytes: [0x05, 0x0F, 0x02, 0x01, 0xFF])
  }

  #expect(throws: SpatialGen1ValidationError.invalidPayloadLength(0)) {
    try Gen1SpatialValidator.validate(payload: [])
  }
  #expect(throws: SpatialGen1ValidationError.invalidPayloadLength(2)) {
    try Gen1SpatialValidator.validate(payload: [1, 2])
  }
  #expect(throws: SpatialGen1ValidationError.unsupportedSpatialValue(4)) {
    try Gen1SpatialValidator.validate(payload: [4])
  }

  let getPacket = BmapRequests.getSpatialGen1()
  #expect(throws: SpatialGen1ValidationError.invalidOperator(1)) {
    try Gen1SpatialValidator.validate(packet: getPacket)
  }
  let wrongDevice = BmapPacket(
    block: 5, function: 15, device: 1, port: 0, operator: .setGet, payload: [1])
  #expect(throws: SpatialGen1ValidationError.invalidFlags(wrongDevice.flags)) {
    try Gen1SpatialValidator.validate(packet: wrongDevice)
  }
  let wrongPayload = BmapPacket(
    block: 5, function: 15, operator: .setGet, payload: [1, 2])
  #expect(throws: SpatialGen1ValidationError.invalidPayloadLength(2)) {
    try Gen1SpatialValidator.validate(packet: wrongPayload)
  }
}

@Test func validatorsAndGuardSurviveRandomInputs() {
  var rng = SafetyRNG(seed: 0xC0DE_5AFE)
  for _ in 0..<500 {
    let length = Int(rng.nextByte() % 16)
    let bytes = rng.bytes(length)
    _ = try? Gen1SpatialValidator.validate(encodedBytes: bytes)
    _ = try? Gen1SpatialValidator.validate(payload: bytes)
    if let original = try? AudioModesSettings(payload: bytes),
      let target = try? AudioModesSettings(payload: rng.bytes(length))
    {
      _ = try? AudioModesSettingsWriteGuard.validate(
        original: original, target: target, immersionActive: rng.nextByte() & 1 == 1)
    }
    if let packet = try? BmapPacket(decoding: bytes) {
      _ = try? Gen1SpatialValidator.validate(packet: packet)
    }
    _ = try? BmapRequests.startMode(index: rng.nextByte(), announce: rng.nextByte())
    _ = try? BmapRequests.getModeConfig(index: rng.nextByte())
    _ = try? BmapRequests.setGetEQ(value: Int(rng.nextByte()) - 128, band: rng.nextByte())
    _ = try? BmapRequests.setGetSpatialGen1(rawValue: rng.nextByte())
  }
}
