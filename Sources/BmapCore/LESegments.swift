import Foundation

/// BLE framing for Bose BMAP: each BLE write/notification chunk carries one
/// header byte followed by up to 19 raw BMAP packet bytes.
///
/// Header layout: `(lastIndex << 4) | index`, where `index` is this segment's
/// 0-based position and `lastIndex` is the index of the final segment. A
/// single-segment packet has header `0x00`; a 40-byte packet needs three
/// segments with headers `0x20`, `0x21`, `0x22`.
///
/// The header byte belongs to the BLE chunk only. `BmapCore` packet bytes remain
/// the raw BMAP packet `[block, function, flags, length, payload...]`; the
/// transport must not prepend an extra `0x00` framing byte.
///
/// Wire examples:
///
///     -> 00 02 02 01 00
///        header 0x00 + raw BMAP GET 2.2 [02 02 01 00]
///     <- 00 02 02 03 04 32 FF FF 00
///        header 0x00 + raw BMAP STATUS 2.2 [02 02 03 04 32 FF FF 00]
public enum LESegmenter {
  /// Maximum packet bytes carried by one BLE segment (20-byte ATT payload
  /// minus the one-byte framing header).
  public static let maxPacketBytesPerSegment = 19
  /// The 4-bit header index/last-index fields can represent at most 16 segments.
  public static let maxSegments = 16
  /// Maximum raw packet length representable by one segmented sequence:
  /// 16 segments × 19 packet bytes = 304 bytes. The BMAP protocol maximum is
  /// smaller (259 bytes = 14 segments), so valid BMAP packets always fit.
  public static let maximumPacketBytes = maxSegments * maxPacketBytesPerSegment
  /// Maximum wire size of one BLE segment including its header byte (20 bytes).
  public static let maximumSegmentBytes = maxPacketBytesPerSegment + 1

  /// Splits raw BMAP packet bytes into BLE write chunks, each prefixed with its
  /// segment header `(lastIndex << 4) | index`.
  ///
  /// Empty input is defined as one header-only segment `[0x00]` (which the
  /// reassembler round-trips to an empty byte array). Input up to
  /// `maximumPacketBytes` (304 bytes, 16 segments) is split into chunks of at
  /// most 19 bytes. Input longer than 304 bytes cannot encode its segment index
  /// in the 4-bit header; instead of trapping, `split` returns `[]`. Valid BMAP
  /// packets are at most 259 bytes (14 segments), so this boundary is never hit
  /// by encoded `BmapPacket` values.
  public static func split(_ packetBytes: [UInt8]) -> [[UInt8]] {
    if packetBytes.isEmpty {
      return [[0x00]]
    }
    guard packetBytes.count <= maximumPacketBytes else {
      return []
    }

    let lastIndex = (packetBytes.count - 1) / maxPacketBytesPerSegment
    var segments: [[UInt8]] = []
    segments.reserveCapacity(lastIndex + 1)

    var index = 0
    var start = 0
    while start < packetBytes.count {
      let end = min(start + maxPacketBytesPerSegment, packetBytes.count)
      let header = UInt8((lastIndex << 4) | index)
      var segment: [UInt8] = [header]
      segment.append(contentsOf: packetBytes[start..<end])
      segments.append(segment)
      start = end
      index += 1
    }
    return segments
  }
}

public enum LESegmentReassemblyError: Error, Equatable, Sendable, CustomStringConvertible {
  case emptySegment
  case segmentPayloadTooLong(actual: Int, maximum: Int)
  case indexOutOfRange(index: Int, lastIndex: Int)
  case inconsistentLastIndex(expected: Int, got: Int)
  case duplicateSegment(index: Int)
  case missingSegment(expected: Int, got: Int)

  public var description: String {
    switch self {
    case .emptySegment:
      "empty segment"
    case .segmentPayloadTooLong(let actual, let maximum):
      "segment payload \(actual) bytes exceeds maximum \(maximum)"
    case .indexOutOfRange(let index, let lastIndex):
      "segment index \(index) exceeds last index \(lastIndex)"
    case .inconsistentLastIndex(let expected, let got):
      "inconsistent last index: expected \(expected), got \(got)"
    case .duplicateSegment(let index):
      "duplicate segment index \(index)"
    case .missingSegment(let expected, let got):
      "missing segment index \(expected) before index \(got)"
    }
  }
}

public enum LESegmentReassemblyEvent: Equatable, Sendable {
  case needMore
  case complete([UInt8])
  case error(LESegmentReassemblyError)
}

/// Minimal, memory-bounded reassembler for one BMAP packet at a time.
///
/// Out-of-order segments are buffered by index. The 4-bit header limits a
/// packet to 16 segments and each accepted segment payload is at most 19 bytes,
/// so buffered state is bounded to 16 segments / 304 payload bytes regardless
/// of input.
///
/// Recovery rules (all discard the active partial packet and return `.error`):
/// - Empty segment: `.emptySegment`.
/// - Segment payload longer than 19 bytes (trailing data): `.segmentPayloadTooLong`.
/// - `index > lastIndex`: `.indexOutOfRange`.
/// - A segment whose `lastIndex` differs from the active packet:
///   `.inconsistentLastIndex`; the mismatching segment is discarded too.
/// - A duplicate index: `.duplicateSegment`. For index 0, an identical payload
///   is treated as a duplicate of the active packet.
/// - A new packet starting at index 0 with a different payload while the active
///   packet is incomplete and has the same `lastIndex` (the missing-segment
///   recovery case): the old partial packet is dropped, `.missingSegment` reports
///   the first missing index, and the new index-0 payload is retained as the
///   start of the new packet. Its remaining segments can then complete normally.
///   Callers should not clear unrelated state just because `.error` was returned;
///   the reassembler has already performed the documented reset/restart.
/// - After any error, subsequent valid packets are accepted normally.
///
/// A single header-only segment `[0x00]` completes with `[]`, round-tripping
/// `LESegmenter.split([])`.
public struct LESegmentReassembler: Sendable {
  public static let maximumSegments = LESegmenter.maxSegments
  public static let maximumSegmentBytes = LESegmenter.maximumSegmentBytes

  private var expectedLastIndex: Int?
  private var segments: [Int: [UInt8]] = [:]

  public init() {}

  /// Number of distinct segment indexes currently buffered for the active
  /// partial packet (at most `maximumSegments`).
  public var bufferedSegmentCount: Int {
    segments.count
  }

  /// Total payload bytes currently buffered for the active partial packet
  /// (at most `LESegmenter.maximumPacketBytes` = 304 bytes).
  public var bufferedByteCount: Int {
    segments.values.reduce(0) { $0 + $1.count }
  }

  public mutating func reset() {
    expectedLastIndex = nil
    segments.removeAll(keepingCapacity: false)
  }

  public mutating func feed(_ segment: [UInt8]) -> LESegmentReassemblyEvent {
    guard let header = segment.first else {
      reset()
      return .error(.emptySegment)
    }
    let payloadCount = segment.count - 1
    guard payloadCount <= LESegmenter.maxPacketBytesPerSegment else {
      reset()
      return .error(
        .segmentPayloadTooLong(
          actual: payloadCount, maximum: LESegmenter.maxPacketBytesPerSegment)
      )
    }

    let index = Int(header & 0x0F)
    let lastIndex = Int((header >> 4) & 0x0F)
    guard index <= lastIndex else {
      reset()
      return .error(.indexOutOfRange(index: index, lastIndex: lastIndex))
    }
    // `lastIndex` comes from a 4-bit nibble (0...15), so it is always below
    // `maximumSegments` (16); the dictionary cannot exceed 16 entries.

    let payload = Array(segment.dropFirst())

    if let expected = expectedLastIndex {
      if lastIndex != expected {
        reset()
        return .error(.inconsistentLastIndex(expected: expected, got: lastIndex))
      }
      if let existing = segments[index] {
        if index == 0 && existing != payload {
          // A new packet's index-0 segment arrived while the previous packet
          // was incomplete. Report the abandoned partial packet's first missing
          // index, but keep the new segment 0 so the new packet can complete.
          let missing = firstMissingIndex(upTo: expected)
          reset()
          expectedLastIndex = lastIndex
          segments[0] = payload
          // Defensive only: an incomplete active packet cannot have
          // expectedLastIndex == 0 because any valid index-0/last-0 segment
          // completes immediately.
          if lastIndex == 0 {
            reset()
            return .complete(payload)
          }
          return .error(.missingSegment(expected: missing, got: index))
        }
        reset()
        return .error(.duplicateSegment(index: index))
      }
    } else {
      expectedLastIndex = lastIndex
    }

    segments[index] = payload

    var bytes: [UInt8] = []
    bytes.reserveCapacity((lastIndex + 1) * LESegmenter.maxPacketBytesPerSegment)
    for segmentIndex in 0...lastIndex {
      guard let part = segments[segmentIndex] else {
        return .needMore
      }
      bytes.append(contentsOf: part)
    }
    reset()
    return .complete(bytes)
  }

  private func firstMissingIndex(upTo lastIndex: Int) -> Int {
    for index in 0...lastIndex where segments[index] == nil {
      return index
    }
    return 0
  }
}

public enum LESegmentStreamError: Error, Equatable, Sendable, CustomStringConvertible {
  case reassembly(LESegmentReassemblyError)
  case packetStream(PacketStreamParserError)

  public var description: String {
    switch self {
    case .reassembly(let error):
      "segment reassembly failed: \(error)"
    case .packetStream(let error):
      "packet stream error: \(error)"
    }
  }
}

public enum LESegmentStreamEvent: Equatable, Sendable {
  case packet(BmapPacket)
  case error(LESegmentStreamError)
}

/// Combines `LESegmentReassembler` with `PacketStreamParser`.
///
/// Feed each BLE notification/write segment; complete reassembled byte runs are
/// piped through `PacketStreamParser`, which yields one or more `BmapPacket`
/// values when concatenated packets are present and reports malformed declared
/// lengths via its error events.
///
/// If a complete reassembled run ends with an incomplete packet/header (its
/// declared payload length exceeds the reassembled data, or fewer than 4 header
/// bytes remain), the helper emits
/// `.error(.packetStream(.decodeFailed(.truncated(...))))` and resets the parser
/// so the malformed run cannot poison subsequent packets. Normally each
/// reassembled BLE packet is self-contained; the parser is only used within one
/// reassembled run.
///
/// Wire example:
///
///     <- 00 02 02 03 04 32 FF FF 00
///        completes raw bytes [02 02 03 04 32 FF FF 00] and yields one
///        `BmapPacket` (2.2 STATUS, payload [32 FF FF 00]).
public struct LESegmentStreamAssembler: Sendable {
  private var reassembler = LESegmentReassembler()
  private var parser: PacketStreamParser

  public init(maximumPayloadLength: Int = BmapPacket.maximumPayloadLength) {
    self.parser = PacketStreamParser(maximumPayloadLength: maximumPayloadLength)
  }

  /// Number of segment indexes buffered for an incomplete BLE packet.
  public var bufferedSegmentCount: Int {
    reassembler.bufferedSegmentCount
  }

  /// Number of reassembled bytes buffered for an incomplete BLE packet.
  public var bufferedReassembledByteCount: Int {
    reassembler.bufferedByteCount
  }

  /// Number of bytes retained by the packet stream parser. After `feed(_:)`
  /// this is always zero because incomplete trailing runs are rejected and
  /// reset; it exists for diagnostics and state checks.
  public var bufferedParserByteCount: Int {
    parser.bufferedByteCount
  }

  public mutating func reset() {
    reassembler.reset()
    parser.reset()
  }

  /// Feeds one BLE segment and returns any packets/errors produced in order.
  public mutating func feed(_ segment: [UInt8]) -> [LESegmentStreamEvent] {
    switch reassembler.feed(segment) {
    case .needMore:
      return []
    case .error(let error):
      parser.reset()
      return [.error(.reassembly(error))]
    case .complete(let bytes):
      return consumeReassembledBytes(bytes)
    }
  }

  private mutating func consumeReassembledBytes(_ bytes: [UInt8]) -> [LESegmentStreamEvent] {
    var events: [LESegmentStreamEvent] = []
    for event in parser.append(bytes) {
      switch event {
      case .packet(let packet):
        events.append(.packet(packet))
      case .error(let error):
        events.append(.error(.packetStream(error)))
      }
    }

    let buffered = parser.bufferedByteCount
    guard buffered > 0 else { return events }

    let leftover = Array(bytes.suffix(buffered))
    let expected: Int
    if leftover.count >= BmapPacket.headerLength {
      expected = BmapPacket.headerLength + Int(leftover[3])
    } else {
      expected = BmapPacket.headerLength
    }
    if expected > leftover.count {
      events.append(
        .error(.packetStream(.decodeFailed(.truncated(expected: expected, actual: leftover.count))))
      )
    }
    parser.reset()
    return events
  }
}
