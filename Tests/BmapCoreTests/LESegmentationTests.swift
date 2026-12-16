import Foundation
import Testing

@testable import BmapCore

private func patternBytes(_ count: Int, seed: UInt8 = 0) -> [UInt8] {
  (0..<count).map { UInt8(($0 + Int(seed)) & 0xFF) }
}

@Test func segmenterProducesGoldenWireExamples() throws {
  let get = try BmapPacket(block: 2, function: 2, operator: .get).encoded()
  #expect(LESegmenter.split(get) == [[0x00, 0x02, 0x02, 0x01, 0x00]])

  let notification: [UInt8] = [0x00, 0x02, 0x02, 0x03, 0x04, 0x32, 0xFF, 0xFF, 0x00]
  var reassembler = LESegmentReassembler()
  let expectedPacketBytes: [UInt8] = [0x02, 0x02, 0x03, 0x04, 0x32, 0xFF, 0xFF, 0x00]
  #expect(reassembler.feed(notification) == .complete(expectedPacketBytes))
  #expect(
    try BmapPacket(decoding: expectedPacketBytes)
      == BmapPacket(block: 2, function: 2, operator: .status, payload: [0x32, 0xFF, 0xFF, 0x00])
  )
}

@Test(arguments: [0, 1, 5, 18, 19, 20, 38, 39, 40, 255, 256])
func segmenterSplitsExactChunksAndRoundTrips(length: Int) {
  let packet = patternBytes(length)
  let segments = LESegmenter.split(packet)
  let expectedSegmentCount =
    length == 0
    ? 1
    : (length + LESegmenter.maxPacketBytesPerSegment - 1) / LESegmenter.maxPacketBytesPerSegment
  #expect(segments.count == expectedSegmentCount)

  let lastIndex = expectedSegmentCount - 1
  for index in 0..<expectedSegmentCount {
    #expect(segments[index].first == UInt8((lastIndex << 4) | index))
    #expect(segments[index].count <= LESegmenter.maximumSegmentBytes)

    let start = index * LESegmenter.maxPacketBytesPerSegment
    let end = min(start + LESegmenter.maxPacketBytesPerSegment, length)
    let expectedChunk = end > start ? Array(packet[start..<end]) : []
    #expect(Array(segments[index].dropFirst()) == expectedChunk)
  }

  var reassembler = LESegmentReassembler()
  for (index, segment) in segments.enumerated() {
    let event = reassembler.feed(segment)
    if index == segments.count - 1 {
      #expect(event == .complete(packet))
    } else {
      #expect(event == .needMore)
      #expect(reassembler.bufferedSegmentCount == index + 1)
    }
  }
  #expect(reassembler.bufferedSegmentCount == 0)
  #expect(reassembler.bufferedByteCount == 0)
}

@Test func reassemblerHandlesOutOfOrderAndDuplicates() {
  let packet = patternBytes(45)  // 3 segments, lastIndex 2
  let segments = LESegmenter.split(packet)
  #expect(segments.count == 3)
  #expect(segments.map(\.first) == [0x20, 0x21, 0x22])

  var reassembler = LESegmentReassembler()
  #expect(reassembler.feed(segments[2]) == .needMore)
  #expect(reassembler.bufferedSegmentCount == 1)
  #expect(reassembler.feed(segments[0]) == .needMore)
  #expect(reassembler.feed(segments[2]) == .error(.duplicateSegment(index: 2)))
  #expect(reassembler.bufferedSegmentCount == 0)
  #expect(reassembler.bufferedByteCount == 0)

  // After the duplicate error, a complete valid packet is accepted.
  #expect(reassembler.feed(segments[0]) == .needMore)
  #expect(reassembler.feed(segments[1]) == .needMore)
  #expect(reassembler.feed(segments[2]) == .complete(packet))

  // Duplicate index 0 with the same payload drops the active partial packet.
  #expect(reassembler.feed(segments[0]) == .needMore)
  #expect(reassembler.feed(segments[0]) == .error(.duplicateSegment(index: 0)))
  #expect(reassembler.bufferedSegmentCount == 0)

  #expect(reassembler.feed(segments[0]) == .needMore)
  #expect(reassembler.feed(segments[1]) == .needMore)
  #expect(reassembler.feed(segments[1]) == .error(.duplicateSegment(index: 1)))
  #expect(reassembler.bufferedSegmentCount == 0)
}

@Test func reassemblerRecoversWhenNewPacketStartsAtIndexZero() {
  let oldPacket = patternBytes(40, seed: 0x11)
  let newPacket = patternBytes(40, seed: 0x80)
  let oldSegments = LESegmenter.split(oldPacket)
  let newSegments = LESegmenter.split(newPacket)

  var reassembler = LESegmentReassembler()
  #expect(reassembler.feed(oldSegments[0]) == .needMore)
  #expect(reassembler.feed(oldSegments[2]) == .needMore)  // missing index 1

  // Same lastIndex, new index-0 payload: error reports the missing segment and
  // the new partial starts with the new segment 0 retained.
  #expect(reassembler.feed(newSegments[0]) == .error(.missingSegment(expected: 1, got: 0)))
  #expect(reassembler.bufferedSegmentCount == 1)
  #expect(reassembler.bufferedByteCount == 19)
  #expect(reassembler.feed(newSegments[1]) == .needMore)
  #expect(reassembler.feed(newSegments[2]) == .complete(newPacket))
  #expect(reassembler.bufferedSegmentCount == 0)

  // Later valid packets continue to reassemble normally.
  #expect(reassembler.feed(oldSegments[0]) == .needMore)
  #expect(reassembler.feed(oldSegments[1]) == .needMore)
  #expect(reassembler.feed(oldSegments[2]) == .complete(oldPacket))
}

@Test func reassemblerReportsMalformedHeadersAndRecovers() {
  let packet = patternBytes(40)
  let segments = LESegmenter.split(packet)

  var reassembler = LESegmentReassembler()
  #expect(reassembler.feed([]) == .error(.emptySegment))
  #expect(reassembler.feed([0x01, 0xAA]) == .error(.indexOutOfRange(index: 1, lastIndex: 0)))
  #expect(reassembler.feed([0x1F, 0xAA]) == .error(.indexOutOfRange(index: 15, lastIndex: 1)))

  // Inconsistent lastIndex resets both the partial packet and the bad segment.
  #expect(reassembler.feed([0x10, 0xAA]) == .needMore)
  #expect(reassembler.feed([0x20, 0xBB]) == .error(.inconsistentLastIndex(expected: 1, got: 2)))
  #expect(reassembler.bufferedSegmentCount == 0)
  #expect(reassembler.bufferedByteCount == 0)

  // Trailing data in a segment (payload longer than 19 bytes) drops the partial.
  #expect(reassembler.feed(segments[0]) == .needMore)
  let oversized = [segments[1][0]] + Array(repeating: 0xCC, count: 20)
  #expect(
    reassembler.feed(oversized)
      == .error(.segmentPayloadTooLong(actual: 20, maximum: 19))
  )
  #expect(reassembler.bufferedSegmentCount == 0)
  #expect(reassembler.bufferedByteCount == 0)

  // Empty segment while a partial is active also resets it.
  #expect(reassembler.feed(segments[0]) == .needMore)
  #expect(reassembler.feed([]) == .error(.emptySegment))
  #expect(reassembler.bufferedSegmentCount == 0)

  // Subsequent valid packet is accepted after all of the above errors.
  #expect(reassembler.feed(segments[0]) == .needMore)
  #expect(reassembler.feed(segments[1]) == .needMore)
  #expect(reassembler.feed(segments[2]) == .complete(packet))
}

@Test func reassemblerHandlesHeaderOnlyAndBackToBackPackets() {
  var reassembler = LESegmentReassembler()
  #expect(reassembler.feed([0x00]) == .complete([]))
  #expect(reassembler.bufferedSegmentCount == 0)

  let first = patternBytes(5)
  let second = patternBytes(40, seed: 0x40)
  let firstSegments = LESegmenter.split(first)
  let secondSegments = LESegmenter.split(second)

  #expect(reassembler.feed(firstSegments[0]) == .complete(first))
  #expect(reassembler.feed(secondSegments[0]) == .needMore)
  #expect(reassembler.feed(secondSegments[1]) == .needMore)
  #expect(reassembler.feed(secondSegments[2]) == .complete(second))

  // Two multi-segment packets back to back.
  let third = patternBytes(40, seed: 0x70)
  let thirdSegments = LESegmenter.split(third)
  #expect(reassembler.feed(secondSegments[0]) == .needMore)
  #expect(reassembler.feed(secondSegments[1]) == .needMore)
  #expect(reassembler.feed(secondSegments[2]) == .complete(second))
  #expect(reassembler.feed(thirdSegments[0]) == .needMore)
  #expect(reassembler.feed(thirdSegments[1]) == .needMore)
  #expect(reassembler.feed(thirdSegments[2]) == .complete(third))
  #expect(reassembler.bufferedSegmentCount == 0)
}

@Test func segmenterBoundsAndReassemblerMemoryCaps() {
  #expect(LESegmenter.maximumPacketBytes == 304)
  #expect(LESegmenter.maximumSegmentBytes == 20)
  #expect(LESegmenter.maxSegments == LESegmentReassembler.maximumSegments)

  // Exactly 16 segments (304 bytes) uses headers 0xF0...0xFF.
  let maxPacket = patternBytes(304)
  let maxSegments = LESegmenter.split(maxPacket)
  #expect(maxSegments.count == 16)
  #expect(maxSegments.first?.first == 0xF0)
  #expect(maxSegments.last?.first == 0xFF)
  #expect(maxSegments.allSatisfy { $0.count == 20 })

  // 305 bytes cannot be represented by a 4-bit segment index; no trap, [] sentinel.
  #expect(LESegmenter.split(patternBytes(305)).isEmpty)

  // The BMAP protocol maximum (259 bytes) needs 14 segments with headers 0xD0...0xDD.
  let bmapMax = patternBytes(BmapPacket.maximumEncodedLength)
  #expect(bmapMax.count == 259)
  let bmapSegments = LESegmenter.split(bmapMax)
  #expect(bmapSegments.count == 14)
  #expect(bmapSegments.first?.first == 0xD0)
  #expect(bmapSegments.last?.first == 0xDD)

  var reassembler = LESegmentReassembler()
  for (index, segment) in maxSegments.enumerated() {
    let event = reassembler.feed(segment)
    #expect(event == (index == maxSegments.count - 1 ? .complete(maxPacket) : .needMore))
  }
  #expect(reassembler.bufferedSegmentCount == 0)
  #expect(reassembler.bufferedByteCount == 0)

  // Hostile 4-bit index that exceeds lastIndex is rejected without trapping.
  #expect(reassembler.feed([0x1F, 0xAA]) == .error(.indexOutOfRange(index: 15, lastIndex: 1)))
  #expect(reassembler.bufferedByteCount == 0)

  // Hostile oversized segment is rejected before buffering.
  let huge = Array(repeating: UInt8(0xEE), count: 5000)
  #expect(
    reassembler.feed(huge) == .error(.segmentPayloadTooLong(actual: 4999, maximum: 19))
  )
  #expect(reassembler.bufferedByteCount == 0)

  // Maximum valid partial (16 segments) stays bounded, then a duplicate resets it.
  #expect(reassembler.feed([0xF0] + Array(repeating: 0xAB, count: 19)) == .needMore)
  #expect(reassembler.feed([0xFF] + Array(repeating: 0xCD, count: 19)) == .needMore)
  #expect(reassembler.bufferedSegmentCount == 2)
  #expect(reassembler.bufferedByteCount == 38)
  #expect(
    reassembler.feed([0xF0] + Array(repeating: 0xAB, count: 19))
      == .error(.duplicateSegment(index: 0))
  )
  #expect(reassembler.bufferedSegmentCount == 0)
  #expect(reassembler.bufferedByteCount == 0)

  // Deterministic hostile streams keep buffered state bounded and recover.
  var hostile = LESegmentReassembler()
  var generator: UInt8 = 7
  for step in 0..<500 {
    var segment: [UInt8] = [UInt8((step * 17) & 0xFF)]
    let payloadCount = Int(generator % 25)  // includes malformed >19-byte payloads
    for _ in 0..<payloadCount {
      generator = generator &* 31 &+ 13
      segment.append(generator)
    }
    _ = hostile.feed(segment)
    #expect(hostile.bufferedSegmentCount <= LESegmentReassembler.maximumSegments)
    #expect(hostile.bufferedByteCount <= LESegmenter.maximumPacketBytes)
  }
  hostile.reset()
  let valid = patternBytes(10)
  #expect(hostile.feed(LESegmenter.split(valid)[0]) == .complete(valid))
}

@Test func streamAssemblerYieldsPacketsAndHandlesMalformedLengths() throws {
  let first = BmapPacket(
    block: 2, function: 2, operator: .status, payload: [0x32, 0xFF, 0xFF, 0x00])
  let second = BmapPacket(block: 0, function: 3, operator: .status, payload: [0x40, 0x66, 0x00])
  let firstBytes = try first.encoded()
  let secondBytes = try second.encoded()

  var assembler = LESegmentStreamAssembler()
  #expect(assembler.feed(LESegmenter.split(firstBytes)[0]) == [.packet(first)])
  #expect(assembler.bufferedParserByteCount == 0)

  // Multi-segment reassembly piped through the stream parser.
  let big = BmapPacket(
    block: 2, function: 2, operator: .status, payload: patternBytes(30))
  let bigBytes = try big.encoded()
  let bigSegments = LESegmenter.split(bigBytes)
  #expect(bigSegments.count == 2)
  #expect(assembler.feed(bigSegments[0]).isEmpty)
  #expect(assembler.feed(bigSegments[1]) == [.packet(big)])

  // Concatenated BMAP packets inside one reassembled run.
  let combined = firstBytes + secondBytes
  #expect(combined.count <= LESegmenter.maxPacketBytesPerSegment)
  #expect(assembler.feed([0x00] + combined) == [.packet(first), .packet(second)])

  // Concatenated packets spanning multiple BLE segments.
  let combinedBig = bigBytes + firstBytes
  let combinedBigSegments = LESegmenter.split(combinedBig)
  #expect(combinedBigSegments.count == 3)
  var multiAssembler = LESegmentStreamAssembler()
  #expect(multiAssembler.feed(combinedBigSegments[0]).isEmpty)
  #expect(multiAssembler.feed(combinedBigSegments[1]).isEmpty)
  #expect(multiAssembler.feed(combinedBigSegments[2]) == [.packet(big), .packet(first)])

  // Valid packet followed by trailing partial header bytes: packet plus error.
  let trailingSegment: [UInt8] = [0x00] + firstBytes + [0xDE, 0xAD]
  #expect(
    assembler.feed(trailingSegment)
      == [
        .packet(first),
        .error(.packetStream(.decodeFailed(.truncated(expected: 4, actual: 2)))),
      ]
  )
  #expect(assembler.feed(LESegmenter.split(secondBytes)[0]) == [.packet(second)])

  // Declared payload length exceeds the configured parser maximum.
  var capped = LESegmentStreamAssembler(maximumPayloadLength: 8)
  let malformedHeader: [UInt8] = [0x00, 0x02, 0x02, 0x03, 0x09]
  #expect(
    capped.feed(malformedHeader)
      == [.error(.packetStream(.malformedLength(declared: 9, maximum: 8)))]
  )
  #expect(capped.bufferedParserByteCount == 0)

  // Declared payload length exceeds the reassembled data; parser holds a
  // partial packet, so the helper rejects it as truncated and resets the parser.
  var truncatedAssembler = LESegmentStreamAssembler()
  let truncated: [UInt8] = [0x00, 0x02, 0x02, 0x03, 0x0A, 0xAA, 0xBB]
  #expect(
    truncatedAssembler.feed(truncated)
      == [.error(.packetStream(.decodeFailed(.truncated(expected: 14, actual: 6))))]
  )
  #expect(truncatedAssembler.bufferedParserByteCount == 0)
  #expect(truncatedAssembler.bufferedSegmentCount == 0)
  #expect(truncatedAssembler.feed(LESegmenter.split(firstBytes)[0]) == [.packet(first)])

  // Reassembly errors surface and do not corrupt subsequent valid packets.
  #expect(truncatedAssembler.feed([]) == [.error(.reassembly(.emptySegment))])
  #expect(truncatedAssembler.feed(LESegmenter.split(secondBytes)[0]) == [.packet(second)])
}
