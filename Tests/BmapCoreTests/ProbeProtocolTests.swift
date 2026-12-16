import Foundation
import Testing

@testable import BmapCore

@Test func getPacketsMatchGoldenEncodings() throws {
  #expect(try BmapPacket(block: 0, function: 3, operator: .get).encoded() == [0x00, 0x03, 0x01, 0x00])
  #expect(try BmapPacket(block: 0, function: 5, operator: .get).encoded() == [0x00, 0x05, 0x01, 0x00])
  #expect(try BmapPacket(block: 2, function: 2, operator: .get).encoded() == [0x02, 0x02, 0x01, 0x00])
  #expect(try BmapPacket(block: 31, function: 3, operator: .get).encoded() == [0x1F, 0x03, 0x01, 0x00])
}

@Test func packetRoundTripsAndRejectsMalformedInput() throws {
  let original = BmapPacket(
    block: 2, function: 2, device: 1, port: 2, operator: .status,
    payload: [0x32, 0xFF, 0xFF, 0x00])
  let bytes = try original.encoded()
  #expect(bytes == [0x02, 0x02, 0x63, 0x04, 0x32, 0xFF, 0xFF, 0x00])
  #expect(try BmapPacket(decoding: bytes) == original)
  #expect(throws: BmapPacketError.truncated(expected: 4, actual: 3)) {
    try BmapPacket(decoding: [0x02, 0x02, 0x03])
  }
  #expect(throws: BmapPacketError.truncated(expected: 8, actual: 6)) {
    try BmapPacket(decoding: [0x02, 0x02, 0x03, 0x04, 0x32, 0xFF])
  }
  #expect(throws: BmapPacketError.trailingBytes(expected: 4, actual: 5)) {
    try BmapPacket(decoding: [0x02, 0x02, 0x01, 0x00, 0xAA])
  }
  #expect(throws: BmapPacketError.payloadTooLong(256)) {
    try BmapPacket(block: 0, function: 1, operator: .get, payload: Array(repeating: 0, count: 256))
      .encoded()
  }
  #expect(BmapOperator(rawValue: 9).rawValue == 9)
  #expect(BmapOperator(rawValue: 9).description == "OP(9)")
}

@Test func decodePrefixReadsConcatenatedPackets() throws {
  let first = try BmapPacket(block: 0, function: 3, operator: .status, payload: [0x40, 0x66, 0x00]).encoded()
  let second = try BmapPacket(block: 2, function: 2, operator: .status, payload: [50, 0xFF, 0xFF, 0]).encoded()
  let combined = first + second
  let one = BmapPacket.decodePrefix(combined)
  #expect(one?.consumed == first.count)
  #expect(one?.packet.address == BmapAddress(block: 0, function: 3))
  let rest = Array(combined[first.count...])
  let two = BmapPacket.decodePrefix(rest)
  #expect(two?.consumed == second.count)
  #expect(two?.packet.address == BmapAddress(block: 2, function: 2))
  #expect(BmapPacket.decodePrefix([0x02, 0x02, 0x03, 0x04, 0x32]) == nil)
}

@Test func segmenterUsesLastAndIndexNibbles() throws {
  let get = try BmapPacket(block: 2, function: 2, operator: .get).encoded()
  #expect(LESegmenter.split(get) == [[0x00, 0x02, 0x02, 0x01, 0x00]])

  let oneChunk = Array(0..<19).map { UInt8($0) }
  let oneSegments = LESegmenter.split(oneChunk)
  #expect(oneSegments.count == 1)
  #expect(oneSegments[0].first == 0x00)
  #expect(Array(oneSegments[0].dropFirst()) == oneChunk)

  let twenty = Array(0..<20).map { UInt8($0) }
  let twoSegments = LESegmenter.split(twenty)
  #expect(twoSegments.count == 2)
  #expect(twoSegments[0][0] == 0x10)
  #expect(twoSegments[1][0] == 0x11)
  #expect(twoSegments[0].count == 20)
  #expect(twoSegments[1].count == 2)
  #expect(Array(twoSegments[0].dropFirst()) + Array(twoSegments[1].dropFirst()) == twenty)

  let forty = Array(0..<40).map { UInt8($0) }
  let threeSegments = LESegmenter.split(forty)
  #expect(threeSegments.map(\.first) == [0x20, 0x21, 0x22])

  #expect(LESegmenter.split([]) == [[0x00]])
}

@Test func reassemblerHandlesSingleMultiOutOfOrderAndErrors() {
  var reassembler = LESegmentReassembler()

  let packet = Array(0..<40).map { UInt8($0) }
  let segments = LESegmenter.split(packet)

  #expect(reassembler.feed(segments[0]) == .needMore)
  #expect(reassembler.feed(segments[2]) == .needMore)
  #expect(reassembler.feed(segments[1]) == .complete(packet))

  let single = [UInt8]([0x00, 0x02, 0x02, 0x03, 0x04, 0x32, 0xFF, 0xFF, 0x00])
  #expect(reassembler.feed(single) == .complete(Array(single.dropFirst())))

  #expect(reassembler.feed([]) == .error(.emptySegment))
  #expect(reassembler.feed([0x01, 0xAA]) == .error(.indexOutOfRange(index: 1, lastIndex: 0)))
  #expect(reassembler.feed([0x10, 0xAA]) == .needMore)
  #expect(reassembler.feed([0x20, 0xBB]) == .error(.inconsistentLastIndex(expected: 1, got: 2)))
  // State was reset by the error; a subsequent valid packet still works.
  #expect(reassembler.feed(single) == .complete(Array(single.dropFirst())))
}

@Test func productIDAndFirmwareDecode() throws {
  let product = try ProductID(payload: [0x40, 0x66, 0x01])
  #expect(product.value == 0x4066)
  #expect(product.hex == "0x4066")
  #expect(product.variant == 1)
  #expect(throws: BmapDecodeError.malformedPayload(field: "product ID", expectedAtLeast: 3, actual: 2)) {
    try ProductID(payload: [0x40, 0x66])
  }

  let firmware = try FirmwareVersion(payload: Array("1.6.7".utf8) + [0x00, 0x00])
  #expect(firmware.string == "1.6.7")
  #expect(throws: BmapDecodeError.emptyPayload(field: "firmware")) {
    try FirmwareVersion(payload: [0x00])
  }
}

@Test func batteryRecordsDecode() throws {
  let payload: [UInt8] = [
    50, 0xFF, 0xFF, 0,  // 50%, unknown minutes, component 0
    80, 0x00, 0x78, 1,  // 80%, 120 minutes, right
    45, 0x01, 0x2C, 2,  // 45%, 300 minutes, left
  ]
  let records = try BatteryRecord.decode(payload)
  #expect(records.count == 3)
  #expect(records[0] == BatteryRecord(percent: 50, minutesRemaining: nil, component: 0))
  #expect(records[0].componentName == "primary")
  #expect(records[1] == BatteryRecord(percent: 80, minutesRemaining: 120, component: 1))
  #expect(records[1].componentName == "right")
  #expect(records[2].minutesRemaining == 300)
  #expect(records[2].componentName == "left")

  #expect(throws: BmapDecodeError.invalidLength(field: "battery", actual: 3, multipleOf: 4)) {
    try BatteryRecord.decode([1, 2, 3])
  }
  #expect(throws: BmapDecodeError.invalidLength(field: "battery", actual: 0, multipleOf: 4)) {
    try BatteryRecord.decode([])
  }
}

@Test func listeningModeDecodesPresetsAndLiveModified() throws {
  #expect(try ListeningMode.decode([0]) == .quiet)
  #expect(try ListeningMode.decode([1]) == .aware)
  #expect(try ListeningMode.decode([2]) == .immersion)
  #expect(try ListeningMode.decode([3]) == .cinema)
  #expect(try ListeningMode.decode([5]) == .custom(5))
  let live = try ListeningMode.decode([0xFF])
  #expect(live == .liveModified)
  #expect(!live.isSavedPreset)
  #expect(live.label.contains("live-modified"))
  #expect(try ListeningMode.decode([200]) == .unknown(200))
  #expect(throws: BmapDecodeError.emptyPayload(field: "listening mode")) {
    try ListeningMode.decode([])
  }
}
