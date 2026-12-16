import Foundation
import Testing

@testable import BmapCore

private func roundTrip(_ packet: BmapPacket) throws -> BmapPacket {
  let bytes = try packet.encoded()
  let decoded = try BmapPacket(decoding: bytes)
  #expect(decoded == packet)
  return decoded
}

@Test func getRequestBuildersMatchGoldenWireBytes() throws {
  let cases: [(BmapPacket, [UInt8])] = [
    (BmapRequests.getProductID(), [0x00, 0x03, 0x01, 0x00]),
    (BmapRequests.getFirmware(), [0x00, 0x05, 0x01, 0x00]),
    (BmapRequests.getBattery(), [0x02, 0x02, 0x01, 0x00]),
    (BmapRequests.getCurrentMode(), [0x1F, 0x03, 0x01, 0x00]),
    (try BmapRequests.getModeConfig(index: 5), [0x1F, 0x06, 0x01, 0x01, 0x05]),
    (BmapRequests.getLiveSettings(), [0x1F, 0x0A, 0x01, 0x00]),
    (BmapRequests.getSpatialGen1(), [0x05, 0x0F, 0x01, 0x00]),
    (BmapRequests.getEQ(), [0x01, 0x07, 0x01, 0x00]),
    (BmapRequests.getHosts(), [0x04, 0x04, 0x01, 0x00]),
    (BmapRequests.getLocalAddress(), [0x04, 0x09, 0x01, 0x00]),
    (BmapRequests.getActiveSource(), [0x05, 0x01, 0x01, 0x00]),
    (BmapRequests.getPairingState(), [0x04, 0x08, 0x01, 0x00]),
    (BmapRequests.getCharging(), [0x02, 0x05, 0x01, 0x00]),
  ]

  for (packet, expected) in cases {
    #expect(try packet.encoded() == expected, "\(packet.address)")
    _ = try roundTrip(packet)
  }

  // Alias builders stay in sync.
  #expect(try BmapRequests.getFirmwareVersion().encoded() == [0x00, 0x05, 0x01, 0x00])
  #expect(try BmapRequests.getListeningMode().encoded() == [0x1F, 0x03, 0x01, 0x00])
  #expect(try BmapRequests.getHostList().encoded() == [0x04, 0x04, 0x01, 0x00])
  #expect(try BmapRequests.getAudioModesSettings().encoded() == [0x1F, 0x0A, 0x01, 0x00])
  #expect(try BmapRequestBuilder.getBattery().encoded() == [0x02, 0x02, 0x01, 0x00])
}

@Test func hostInfoGetBuilderUsesValidatedSixByteAddress() throws {
  let address = try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, 0x01])
  let packet = BmapRequests.getHostInfo(address: address)
  #expect(
    try packet.encoded() == [
      0x04, 0x05, 0x01, 0x06, 0x02, 0x00, 0x00, 0x00, 0x00, 0x01,
    ])
  _ = try roundTrip(packet)
}

@Test func modeStartBuilderValidatesIndexAndAnnounce() throws {
  #expect(
    try BmapRequests.startMode(index: 2, announce: false).encoded()
      == [0x1F, 0x03, 0x05, 0x02, 0x02, 0x00])
  #expect(
    try BmapRequests.startMode(index: 0, announce: true).encoded()
      == [0x1F, 0x03, 0x05, 0x02, 0x00, 0x01])
  #expect(
    try BmapRequests.startMode(index: 10, announce: 1).encoded()
      == [0x1F, 0x03, 0x05, 0x02, 0x0A, 0x01])
  _ = try roundTrip(try BmapRequests.startMode(index: 3, announce: true))
  _ = try roundTrip(try BmapRequests.startListeningMode(index: 4))

  #expect(throws: BmapValidationError.invalidModeIndex(11)) {
    try BmapRequests.startMode(index: 11, announce: false)
  }
  #expect(throws: BmapValidationError.invalidModeIndex(0xFF)) {
    try BmapRequests.startMode(index: 0xFF, announce: false)
  }
  #expect(throws: BmapValidationError.invalidAnnounce(2)) {
    try BmapRequests.startMode(index: 0, announce: 2)
  }
  #expect(throws: BmapValidationError.invalidModeIndex(12)) {
    try BmapRequests.getModeConfig(index: 12)
  }
  #expect(throws: BmapValidationError.invalidModeIndex(0xFF)) {
    try BmapRequests.getModeConfig(index: 0xFF)
  }
}

@Test func eqSetGetBuilderWritesSignedTwosComplementBytes() throws {
  let cases: [(Int, EQBand, [UInt8])] = [
    (-10, .bass, [0x01, 0x07, 0x02, 0x02, 0xF6, 0x00]),
    (-3, .mid, [0x01, 0x07, 0x02, 0x02, 0xFD, 0x01]),
    (0, .treble, [0x01, 0x07, 0x02, 0x02, 0x00, 0x02]),
    (7, .bass, [0x01, 0x07, 0x02, 0x02, 0x07, 0x00]),
    (10, .mid, [0x01, 0x07, 0x02, 0x02, 0x0A, 0x01]),
  ]

  for (value, band, expected) in cases {
    let packet = try BmapRequests.setGetEQ(value: value, band: band)
    #expect(try packet.encoded() == expected)
    #expect(packet.operator == .setGet)
    _ = try roundTrip(packet)
  }

  // Raw band overload validates the band id.
  #expect(
    try BmapRequests.setGetEQ(value: -7, band: UInt8(2)).encoded()
      == [0x01, 0x07, 0x02, 0x02, 0xF9, 0x02])

  #expect(throws: BmapValidationError.invalidEQValue(-11)) {
    try BmapRequests.setGetEQ(value: -11, band: .bass)
  }
  #expect(throws: BmapValidationError.invalidEQValue(11)) {
    try BmapRequests.setGetEQ(value: 11, band: .bass)
  }
  #expect(throws: BmapValidationError.invalidEQBand(3)) {
    try BmapRequests.setGetEQ(value: 0, band: UInt8(3))
  }
}

@Test func pairingBuildersMatchGoldenBytes() throws {
  #expect(try BmapRequests.startPairing().encoded() == [0x04, 0x08, 0x05, 0x01, 0x01])
  #expect(try BmapRequests.cancelPairing().encoded() == [0x04, 0x08, 0x05, 0x01, 0x00])
  #expect(try BmapRequests.setPairing(true).encoded() == [0x04, 0x08, 0x05, 0x01, 0x01])
  #expect(try BmapRequests.setPairing(false).encoded() == [0x04, 0x08, 0x05, 0x01, 0x00])
  _ = try roundTrip(BmapRequests.startPairing())
  _ = try roundTrip(BmapRequests.cancelPairing())
}

@Test func hostConnectDisconnectRouteBuildersMatchGoldenBytes() throws {
  let address = try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, 0x01])

  let connect = BmapRequests.startHostConnect(address: address)
  #expect(
    try connect.encoded() == [
      0x04, 0x01, 0x05, 0x07,
      0x00, 0x02, 0x00, 0x00, 0x00, 0x00, 0x01,
    ])
  _ = try roundTrip(connect)

  let disconnect = BmapRequests.startHostDisconnect(address: address)
  #expect(
    try disconnect.encoded() == [
      0x04, 0x02, 0x05, 0x06,
      0x02, 0x00, 0x00, 0x00, 0x00, 0x01,
    ])
  _ = try roundTrip(disconnect)

  let route = BmapRequests.startRouteSource(address: address)
  #expect(
    try route.encoded() == [
      0x04, 0x0C, 0x05, 0x07,
      0x82, 0x02, 0x00, 0x00, 0x00, 0x00, 0x01,
    ])
  _ = try roundTrip(route)

  // Aliases match primary builders.
  #expect(BmapRequests.connectHost(address: address) == connect)
  #expect(BmapRequests.disconnectHost(address: address) == disconnect)
  #expect(BmapRequests.routeSource(address: address) == route)
}

@Test func deviceAddressRejectsInvalidLengthsAndFormats() throws {
  #expect(throws: BmapValidationError.invalidAddressLength(actual: 0, expected: 6)) {
    try DeviceAddress(bytes: [])
  }
  #expect(throws: BmapValidationError.invalidAddressLength(actual: 5, expected: 6)) {
    try DeviceAddress(bytes: [1, 2, 3, 4, 5])
  }
  #expect(throws: BmapValidationError.invalidAddressLength(actual: 7, expected: 6)) {
    try DeviceAddress(bytes: [1, 2, 3, 4, 5, 6, 7])
  }
  #expect(throws: BmapValidationError.invalidAddressFormat("nope")) {
    try DeviceAddress(parsing: "nope")
  }
  #expect(throws: BmapValidationError.invalidAddressFormat("02:00:00:00:00")) {
    try DeviceAddress(parsing: "02:00:00:00:00")
  }
  #expect(throws: BmapValidationError.invalidAddressFormat("02:00:00:00:00:GG")) {
    try DeviceAddress(parsing: "02:00:00:00:00:GG")
  }

  let fromColons = try DeviceAddress(parsing: "02:00:00:00:00:0A")
  #expect(fromColons.bytes == [0x02, 0x00, 0x00, 0x00, 0x00, 0x0A])
  #expect(fromColons.description == "02:00:00:00:00:0A")
  #expect(fromColons.wireDescription == "02 00 00 00 00 0A")
  #expect(try DeviceAddress(parsing: "02000000000a") == fromColons)
  #expect(try DeviceAddress(parsing: "02-00-00-00-00-0A") == fromColons)
  #expect(try DeviceAddress(parsing: "02 00 00 00 00 0A") == fromColons)
}

@Test func spatialGen1SetGetBuilderMatchesGoldenBytesAndRejectsInvalidValues() throws {
  #expect(try BmapRequests.setGetSpatialGen1(.off).encoded() == [0x05, 0x0F, 0x02, 0x01, 0x00])
  #expect(try BmapRequests.setGetSpatialGen1(.still).encoded() == [0x05, 0x0F, 0x02, 0x01, 0x01])
  #expect(try BmapRequests.setGetSpatialGen1(.motion).encoded() == [0x05, 0x0F, 0x02, 0x01, 0x02])
  _ = try roundTrip(try BmapRequests.setGetSpatialGen1(.motion))
  #expect(
    try BmapRequests.setGetSpatialGen1(rawValue: 1).encoded()
      == [0x05, 0x0F, 0x02, 0x01, 0x01])

  #expect(throws: BmapValidationError.invalidSpatialValue(3)) {
    try BmapRequests.setGetSpatialGen1(.unsupported(3))
  }
  #expect(throws: BmapValidationError.invalidSpatialValue(255)) {
    try BmapRequests.setGetSpatialGen1(rawValue: 255)
  }
}

@Test func liveSettingsSetGetOnlySucceedsThroughGuard() throws {
  let original = try AudioModesSettings(payload: [0x03, 0x00, 0x00, 0x00, 0x01])
  let target = try original.replacingSpatial(.motion)

  let packet = try BmapRequests.setGetLiveSettings(
    original: original, target: target, immersionActive: true)
  #expect(
    try packet.encoded() == [
      0x1F, 0x0A, 0x02, 0x05, 0x03, 0x00, 0x02, 0x00, 0x01,
    ])
  _ = try roundTrip(packet)

  #expect(throws: AudioModesSettingsWriteGuardError.notInImmersionContext) {
    try BmapRequests.setGetLiveSettings(
      original: original, target: target, immersionActive: false)
  }

  // The explicitly unsafe API is still typed and validates spatial values.
  let unsafePacket = try BmapRequests.unsafeSetGetLiveSettings(target)
  #expect(unsafePacket == packet)

  let unsupported = try AudioModesSettings(payload: [0x03, 0x00, 0x09, 0x00, 0x01])
  #expect(throws: BmapValidationError.invalidSpatialValue(9)) {
    try BmapRequests.unsafeSetGetLiveSettings(unsupported)
  }
}
