import Foundation
import Testing

@testable import BmapCore

private func bytesFromHex(_ hex: String) -> [UInt8]? {
  let tokens = hex.split(whereSeparator: { $0.isWhitespace })
  var result: [UInt8] = []
  result.reserveCapacity(tokens.count)
  for token in tokens {
    guard let byte = UInt8(token, radix: 16) else { return nil }
    result.append(byte)
  }
  return result
}

private func fixtureURL(_ filename: String) -> URL {
  URL(filePath: #filePath)
    .deletingLastPathComponent()  // BmapCoreTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root
    .appending(path: "Fixtures/ble/\(filename)")
}

private func packets(in events: [PacketStreamEvent]) -> [BmapPacket] {
  events.compactMap { event in
    if case .packet(let packet) = event { return packet }
    return nil
  }
}

private func errors(in events: [PacketStreamEvent]) -> [PacketStreamParserError] {
  events.compactMap { event in
    if case .error(let error) = event { return error }
    return nil
  }
}

@Test func packetGoldenEncodings() throws {
  let batteryGet = BmapPacket(block: 2, function: 2, operator: .get)
  #expect(try batteryGet.encoded() == [0x02, 0x02, 0x01, 0x00])

  let modeGet = BmapPacket(block: 31, function: 3, operator: .get)
  #expect(try modeGet.encoded() == [0x1F, 0x03, 0x01, 0x00])

  let modeStart = BmapPacket(block: 31, function: 3, operator: .start, payload: [0x02, 0x00])
  #expect(try modeStart.encoded() == [0x1F, 0x03, 0x05, 0x02, 0x02, 0x00])

  let zeroLengthGet = BmapPacket(block: 0, function: 3, operator: .get, payload: [])
  #expect(try zeroLengthGet.encoded() == [0x00, 0x03, 0x01, 0x00])
  #expect(try BmapPacket(decoding: [0x00, 0x03, 0x01, 0x00]) == zeroLengthGet)
}

@Test func packetMaxLengthPayloadRoundTrips() throws {
  let payload = (0..<255).map { UInt8($0) }
  let packet = BmapPacket(block: 1, function: 7, operator: .status, payload: payload)
  let encoded = try packet.encoded()

  #expect(encoded.count == 259)
  #expect(encoded[3] == 0xFF)
  #expect(Array(encoded.dropFirst(4)) == payload)

  let decoded = try BmapPacket(decoding: encoded)
  #expect(decoded == packet)
  #expect(decoded.payload == payload)
}

@Test func packetFlagsMaskDeviceAndPort() throws {
  let packet = BmapPacket(
    block: 0x10, function: 0x20, device: 0xFF, port: 0xFE, operator: .status, payload: [0xAA])
  #expect(packet.device == 3)
  #expect(packet.port == 2)
  // flags = (device << 6) | (port << 4) | operator = C0 | 20 | 03
  #expect(packet.flags == 0xE3)
  let encoded = try packet.encoded()
  #expect(encoded == [0x10, 0x20, 0xE3, 0x01, 0xAA])
  let decoded = try BmapPacket(decoding: encoded)
  #expect(decoded == packet)
  #expect(decoded.device == 3)
  #expect(decoded.port == 2)
  #expect(decoded.operator == .status)
}

@Test func packetRejectsTruncatedAndOversizedInput() {
  #expect(throws: BmapPacketError.truncated(expected: 4, actual: 0)) {
    try BmapPacket(decoding: [])
  }
  #expect(throws: BmapPacketError.truncated(expected: 4, actual: 2)) {
    try BmapPacket(decoding: [0x02, 0x02])
  }
  #expect(throws: BmapPacketError.truncated(expected: 4, actual: 3)) {
    try BmapPacket(decoding: [0x02, 0x02, 0x01])
  }
  // Header declares 4 payload bytes but only 2 are present.
  #expect(throws: BmapPacketError.truncated(expected: 8, actual: 6)) {
    try BmapPacket(decoding: [0x02, 0x02, 0x03, 0x04, 0xAA, 0xBB])
  }
  // Extra bytes beyond the declared length are rejected, not ignored.
  #expect(throws: BmapPacketError.trailingBytes(expected: 4, actual: 6)) {
    try BmapPacket(decoding: [0x02, 0x02, 0x01, 0x00, 0xAA, 0xBB])
  }
  #expect(throws: BmapPacketError.payloadTooLong(256)) {
    try BmapPacket(
      block: 0, function: 1, operator: .get, payload: Array(repeating: 0, count: 256)
    ).encoded()
  }
  #expect(throws: BmapPacketError.invalidOperator(16)) {
    try BmapPacket(block: 0, function: 1, operator: BmapOperator(rawValue: 16)).encoded()
  }
}

@Test func operatorKnownAndUnknownValuesAreLossless() throws {
  let expected: [(BmapOperator, UInt8, String)] = [
    (.set, 0, "SET"),
    (.get, 1, "GET"),
    (.setGet, 2, "SETGET"),
    (.status, 3, "STATUS"),
    (.error, 4, "ERROR"),
    (.start, 5, "START"),
    (.result, 6, "RESULT"),
    (.processing, 7, "PROCESSING"),
  ]
  for (operatorValue, raw, name) in expected {
    #expect(operatorValue.rawValue == raw)
    #expect(operatorValue.description == name)
    #expect(operatorValue.isKnown)
  }

  let unknownNine = BmapOperator(rawValue: 9)
  #expect(unknownNine.rawValue == 9)
  #expect(!unknownNine.isKnown)
  #expect(unknownNine.description == "OP(9)")

  let unknownFifteen = BmapOperator(rawValue: 15)
  let packet = BmapPacket(block: 2, function: 2, operator: unknownFifteen, payload: [0x42])
  let encoded = try packet.encoded()
  #expect(encoded == [0x02, 0x02, 0x0F, 0x01, 0x42])
  let decoded = try BmapPacket(decoding: encoded)
  #expect(decoded.operator == unknownFifteen)
  #expect(decoded.operator.rawValue == 15)
  #expect(decoded == packet)
}

@Test func errorCodesMapKnownAndPreserveUnknownValues() {
  let known: [(UInt8, String)] = [
    (1, "Length"),
    (2, "Checksum"),
    (3, "FBlockNotSupported"),
    (4, "FuncNotSupported"),
    (5, "OpNotSupported"),
    (6, "InvalidData"),
    (7, "DataUnavailable"),
    (8, "Runtime"),
    (9, "Timeout"),
    (10, "InvalidState"),
    (11, "DeviceNotFound"),
    (12, "Busy"),
    (255, "FblockSpecific"),
  ]
  for (raw, name) in known {
    let code = BmapErrorCode(rawValue: raw)
    #expect(code.rawValue == raw)
    #expect(code.name == name)
    #expect(code.description == "\(raw) (\(name))")
  }

  let unknown = BmapErrorCode(rawValue: 200)
  #expect(unknown.rawValue == 200)
  #expect(unknown.name == "Unknown(200)")
  #expect(unknown.description == "200 (Unknown(200))")
  #expect(BmapErrorCode.busy == BmapErrorCode(rawValue: 12))
  #expect(BmapErrorCode.fblockSpecific == BmapErrorCode(rawValue: 255))
}

@Test func responseDecodesErrorsAndPreservesUnknownBytes() throws {
  let statusPacket = try BmapPacket(
    block: 2, function: 2, operator: .status, payload: [60, 0xFF, 0xFF, 0])
  let statusResponse = BmapResponse(packet: statusPacket)
  #expect(statusResponse.address == BmapAddress(block: 2, function: 2))
  #expect(statusResponse.operator == .status)
  #expect(statusResponse.payload == [60, 0xFF, 0xFF, 0])
  #expect(!statusResponse.isError)
  #expect(statusResponse.error == nil)
  #expect(statusResponse.errorCode == nil)

  let knownErrorPacket = try BmapPacket(
    block: 0, function: 5, operator: .error, payload: [4, 0xAA, 0xBB])
  let knownError = BmapResponse(packet: knownErrorPacket)
  #expect(knownError.isError)
  #expect(knownError.operator == .error)
  #expect(knownError.payload == [4, 0xAA, 0xBB])
  #expect(knownError.errorCode == .funcNotSupported)
  #expect(knownError.error?.code == BmapErrorCode(rawValue: 4))
  #expect(knownError.error?.extraBytes == [0xAA, 0xBB])

  let unknownErrorPacket = try BmapPacket(
    block: 31, function: 3, operator: .error, payload: [0x7A, 0x01, 0x02])
  let unknownError = BmapResponse(packet: unknownErrorPacket)
  #expect(unknownError.errorCode?.rawValue == 0x7A)
  #expect(unknownError.errorCode?.name == "Unknown(122)")
  #expect(unknownError.error?.extraBytes == [0x01, 0x02])
  #expect(unknownError.payload == [0x7A, 0x01, 0x02])

  let emptyError = BmapResponse(
    packet: try BmapPacket(block: 0, function: 1, operator: .error, payload: []))
  #expect(emptyError.isError)
  #expect(emptyError.error == nil)
  #expect(emptyError.errorCode == nil)

  let constructed = BmapResponse(
    address: BmapAddress(block: 1, function: 7),
    operator: .result,
    payload: [0x01]
  )
  #expect(constructed.address == BmapAddress(block: 1, function: 7))
  #expect(constructed.operator == .result)
  #expect(constructed.payload == [0x01])
}

@Test func addressFormatsAndParsesDecimalAndWireNotation() throws {
  let address = BmapAddress(block: 31, function: 3)
  #expect(address.description == "31.3")
  #expect(address.wireDescription == "1F 03")
  #expect(address.debugDescription == "31.3 (wire 1F 03)")
  #expect(BmapAddress(block: 0, function: 3).description == "0.3")
  #expect(BmapAddress(block: 0, function: 3).wireDescription == "00 03")
  #expect(BmapAddress(block: 255, function: 255).wireDescription == "FF FF")

  #expect(try BmapAddress(parsing: "31.3") == address)
  #expect(try BmapAddress(parsing: " 0.3 ") == BmapAddress(block: 0, function: 3))
  #expect(try BmapAddress(parsing: "255.255") == BmapAddress(block: 255, function: 255))
  #expect(try BmapAddress(wireHex: "1F 03") == address)
  #expect(try BmapAddress(wireHex: "1f03") == address)
  #expect(try BmapAddress(wireHex: " 1F\t03 ") == address)

  #expect(throws: BmapAddressParsingError.invalidDecimalFormat("")) {
    try BmapAddress(parsing: "")
  }
  #expect(throws: BmapAddressParsingError.invalidDecimalFormat("31")) {
    try BmapAddress(parsing: "31")
  }
  #expect(throws: BmapAddressParsingError.invalidDecimalFormat("31.")) {
    try BmapAddress(parsing: "31.")
  }
  #expect(throws: BmapAddressParsingError.invalidDecimalFormat(".3")) {
    try BmapAddress(parsing: ".3")
  }
  #expect(throws: BmapAddressParsingError.invalidDecimalFormat("31.3.1")) {
    try BmapAddress(parsing: "31.3.1")
  }
  #expect(throws: BmapAddressParsingError.invalidDecimalFormat("a.b")) {
    try BmapAddress(parsing: "a.b")
  }
  #expect(throws: BmapAddressParsingError.invalidDecimalFormat("-1.2")) {
    try BmapAddress(parsing: "-1.2")
  }
  #expect(throws: BmapAddressParsingError.componentOutOfRange("256.1")) {
    try BmapAddress(parsing: "256.1")
  }
  #expect(throws: BmapAddressParsingError.componentOutOfRange("1.999")) {
    try BmapAddress(parsing: "1.999")
  }
  #expect(throws: BmapAddressParsingError.invalidWireHexFormat("1F")) {
    try BmapAddress(wireHex: "1F")
  }
  #expect(throws: BmapAddressParsingError.invalidWireHexFormat("1F 03 04")) {
    try BmapAddress(wireHex: "1F 03 04")
  }
  #expect(throws: BmapAddressParsingError.invalidWireHexFormat("ZZ ZZ")) {
    try BmapAddress(wireHex: "ZZ ZZ")
  }
}

@Test func streamParserEmitsMultipleConcatenatedPackets() throws {
  let first = BmapPacket(block: 0, function: 3, operator: .status, payload: [0x40, 0x66, 0x01])
  let second = BmapPacket(block: 2, function: 2, operator: .status, payload: [60, 0xFF, 0xFF, 0])
  let third = BmapPacket(block: 31, function: 3, operator: .status, payload: [0])
  let combined = try first.encoded() + second.encoded() + third.encoded()

  var parser = PacketStreamParser()
  let events = parser.append(combined)
  #expect(packets(in: events) == [first, second, third])
  #expect(errors(in: events).isEmpty)
  #expect(parser.bufferedByteCount == 0)
}

@Test func streamParserRetainsPartialPacketsAcrossFeeds() throws {
  let first = BmapPacket(block: 2, function: 2, operator: .status, payload: [60, 0xFF, 0xFF, 0])
  let second = BmapPacket(block: 31, function: 3, operator: .status, payload: [2])
  let combined = try first.encoded() + second.encoded()

  var parser = PacketStreamParser()
  #expect(parser.append([]).isEmpty)

  let firstCut = 3
  let firstEvents = parser.append(Array(combined[..<firstCut]))
  #expect(firstEvents.isEmpty)
  #expect(parser.bufferedByteCount == firstCut)

  let secondCut = firstCut + 3
  let secondEvents = parser.append(Array(combined[firstCut..<secondCut]))
  #expect(packets(in: secondEvents).isEmpty)
  #expect(parser.bufferedByteCount == secondCut)

  let lastEvents = parser.append(Array(combined[secondCut...]))
  #expect(packets(in: lastEvents) == [first, second])
  #expect(parser.bufferedByteCount == 0)
}

@Test func streamParserHandlesByteByByteFeeding() throws {
  let first = BmapPacket(block: 0, function: 3, operator: .status, payload: [0x40, 0x66, 0x01])
  let second = BmapPacket(block: 31, function: 3, operator: .start, payload: [2, 0])
  let combined = try first.encoded() + second.encoded()

  var parser = PacketStreamParser()
  var allEvents: [PacketStreamEvent] = []
  for (index, byte) in combined.enumerated() {
    let events = parser.append([byte])
    allEvents.append(contentsOf: events)
    if index < combined.count - 1 {
      #expect(parser.bufferedByteCount > 0 || !packets(in: events).isEmpty)
    }
  }
  #expect(packets(in: allEvents) == [first, second])
  #expect(errors(in: allEvents).isEmpty)
  #expect(parser.bufferedByteCount == 0)
}

@Test func streamParserRecoversAfterMalformedLength() throws {
  let valid = BmapPacket(block: 2, function: 2, operator: .get)
  let validBytes = try valid.encoded()
  let malformedHeader: [UInt8] = [0x02, 0x02, 0x03, 0x09]  // declares 9 > max 8

  var parser = PacketStreamParser(maximumPayloadLength: 8)
  #expect(parser.maximumPayloadLength == 8)

  let malformedEvents = parser.append(malformedHeader)
  #expect(malformedEvents == [.error(.malformedLength(declared: 9, maximum: 8))])
  #expect(parser.bufferedByteCount == 0)

  let recoveredEvents = parser.append(validBytes)
  #expect(packets(in: recoveredEvents) == [valid])
  #expect(parser.bufferedByteCount == 0)

  let combined = malformedHeader + validBytes
  let combinedEvents = parser.append(combined)
  #expect(combinedEvents.count == 2)
  #expect(combinedEvents[0] == .error(.malformedLength(declared: 9, maximum: 8)))
  #expect(combinedEvents[1] == .packet(valid))
  #expect(parser.bufferedByteCount == 0)

  // Malformed header followed by a valid packet split across feeds.
  let splitEvents = parser.append(malformedHeader + Array(validBytes.prefix(2)))
  #expect(splitEvents == [.error(.malformedLength(declared: 9, maximum: 8))])
  #expect(parser.bufferedByteCount == 2)
  #expect(packets(in: parser.append(Array(validBytes.dropFirst(2)))) == [valid])
}

@Test func streamParserClampsMaximumPayloadLengthAndResets() throws {
  #expect(PacketStreamParser(maximumPayloadLength: 1000).maximumPayloadLength == 255)
  #expect(PacketStreamParser(maximumPayloadLength: -5).maximumPayloadLength == 0)

  let valid = BmapPacket(block: 2, function: 2, operator: .get)
  let bytes = try valid.encoded()
  var parser = PacketStreamParser()
  #expect(parser.append(Array(bytes.prefix(2))).isEmpty)
  #expect(parser.bufferedByteCount == 2)
  parser.reset()
  #expect(parser.bufferedByteCount == 0)
  #expect(packets(in: parser.append(bytes)) == [valid])

  // With a zero payload cap, only zero-length packets are accepted and any
  // non-zero declared length is a recoverable malformed-length error.
  var zeroCapParser = PacketStreamParser(maximumPayloadLength: 0)
  let events = zeroCapParser.append([0x02, 0x02, 0x01, 0x01, 0x02, 0x02, 0x01, 0x00])
  #expect(events.count == 2)
  #expect(events[0] == .error(.malformedLength(declared: 1, maximum: 0)))
  #expect(events[1] == .packet(valid))
}

@Test func streamParserResistsJunkAndMakesProgress() throws {
  // Repeated malformed headers: every 4-byte chunk is discarded with an error
  // and parsing continues without stalling.
  let junk = Array(repeating: [UInt8]([0xFF, 0x01, 0x02, 0x05]), count: 500).flatMap { $0 }
  var parser = PacketStreamParser(maximumPayloadLength: 4)
  let junkEvents = parser.append(junk)
  #expect(errors(in: junkEvents).count == 500)
  #expect(packets(in: junkEvents).isEmpty)
  #expect(parser.bufferedByteCount == 0)
  #expect(junkEvents.allSatisfy {
    if case .error(.malformedLength(declared: 5, maximum: 4)) = $0 { return true }
    return false
  })

  let valid = BmapPacket(block: 2, function: 2, operator: .get)
  #expect(packets(in: parser.append(try valid.encoded())) == [valid])

  // Arbitrary junk with the default protocol cap stays memory-bounded and
  // always makes forward progress.
  var defaultParser = PacketStreamParser()
  let arbitraryJunk = (0..<2000).map { UInt8(($0 * 37 + 11) & 0xFF) }
  _ = defaultParser.append(arbitraryJunk)
  #expect(defaultParser.bufferedByteCount < BmapPacket.maximumEncodedLength)
}

@Test func sanitizedBLEFixturesDecodeAndRoundTrip() throws {
  let fixtures = [
    "2026-12-16-qc-ultra-gen1-battery-get.json",
    "2026-12-16-qc-ultra-gen1-firmware-get.json",
    "2026-12-16-qc-ultra-gen1-mode-get.json",
    "2026-12-16-qc-ultra-gen1-product-id-get.json",
  ]

  for fixture in fixtures {
    let data = try Data(contentsOf: fixtureURL(fixture))
    let json = try JSONSerialization.jsonObject(with: data)
    let root = try #require(json as? [String: Any])
    let request = try #require(root["request"] as? [String: Any])
    let response = try #require(root["response"] as? [String: Any])

    let addressText = try #require(request["address"] as? String)
    let requestHex = try #require(request["packet_hex"] as? String)
    let responseHex = try #require(response["packet_hex"] as? String)
    let notificationHex = try #require(response["notification_segment_hex"] as? String)
    let operatorName = try #require(response["operator"] as? String)

    let requestBytes = try #require(bytesFromHex(requestHex))
    let responseBytes = try #require(bytesFromHex(responseHex))
    let notificationBytes = try #require(bytesFromHex(notificationHex))

    let requestPacket = try BmapPacket(decoding: requestBytes)
    let responsePacket = try BmapPacket(decoding: responseBytes)
    let expectedAddress = try BmapAddress(parsing: addressText)

    #expect(try requestPacket.encoded() == requestBytes, "fixture \(fixture)")
    #expect(try responsePacket.encoded() == responseBytes, "fixture \(fixture)")
    #expect(requestPacket.address == expectedAddress, "fixture \(fixture)")
    #expect(responsePacket.address == expectedAddress, "fixture \(fixture)")
    #expect(requestPacket.operator == .get, "fixture \(fixture)")
    #expect(requestPacket.payload.isEmpty, "fixture \(fixture)")
    #expect(responsePacket.operator == .status, "fixture \(fixture)")
    #expect(operatorName == "STATUS", "fixture \(fixture)")
    #expect(Array(notificationBytes.dropFirst()) == responseBytes, "fixture \(fixture)")

    if let payloadHex = response["payload_hex"] as? String {
      #expect(hexString(responsePacket.payload) == payloadHex, "fixture \(fixture)")
    }

    var parser = PacketStreamParser()
    #expect(packets(in: parser.append(notificationBytes.dropFirst().map { $0 })) == [responsePacket])
  }
}
