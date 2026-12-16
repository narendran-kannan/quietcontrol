import Foundation

public enum PacketStreamParserError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The 1-byte length field declared more payload bytes than the parser's
  /// configured maximum. (The protocol maximum is 255; a lower limit can be
  /// configured to harden against malformed or hostile streams.)
  case malformedLength(declared: Int, maximum: Int)
  /// A complete candidate packet failed validation.
  case decodeFailed(BmapPacketError)

  public var description: String {
    switch self {
    case .malformedLength(let declared, let maximum):
      "malformed packet length: declared \(declared) bytes, maximum \(maximum)"
    case .decodeFailed(let error):
      "packet decode failed: \(error)"
    }
  }
}

/// One outcome produced by `PacketStreamParser.append(_:)`, in wire order.
public enum PacketStreamEvent: Equatable, Sendable {
  case packet(BmapPacket)
  case error(PacketStreamParserError)
}

/// Incremental parser for a stream of raw BMAP packet bytes (after any LE
/// segment reassembly).
///
/// Call `append(_:)` with each notification/chunk. It returns zero or more
/// events in order: complete packets and recoverable errors. Partial packets
/// are retained across calls, so a packet split across feeds (including
/// byte-by-byte feeding) is emitted once its final byte arrives.
///
/// The BMAP length field is one byte, so a single packet is at most 259 bytes
/// and a partial packet can buffer at most 258 bytes. `maximumPayloadLength`
/// can be lowered by callers that want stricter validation (for example fuzzing
/// or profile-specific limits); the default is the protocol maximum of 255.
///
/// Error recovery:
/// - A header whose declared length exceeds `maximumPayloadLength` emits
///   `.error(.malformedLength(...))`, discards that 4-byte header, and resumes
///   parsing at the next byte. Subsequent aligned packets are still parsed.
/// - Any other decode failure emits `.error(.decodeFailed(...))`, discards one
///   byte to resynchronise, and continues.
/// - The parser always makes forward progress on buffered bytes, so arbitrary
///   junk cannot cause an infinite loop.
public struct PacketStreamParser: Sendable {
  public let maximumPayloadLength: Int
  private var buffer: [UInt8] = []

  /// Creates a parser. `maximumPayloadLength` is clamped to `0...255`.
  public init(maximumPayloadLength: Int = BmapPacket.maximumPayloadLength) {
    self.maximumPayloadLength = max(0, min(maximumPayloadLength, BmapPacket.maximumPayloadLength))
  }

  /// Number of bytes currently retained for an incomplete packet or header.
  public var bufferedByteCount: Int {
    buffer.count
  }

  /// Discards any buffered partial packet (for example on reconnect).
  public mutating func reset() {
    buffer.removeAll(keepingCapacity: false)
  }

  /// Appends received bytes and returns all complete packets/errors in order.
  ///
  /// An empty input returns no events and leaves any partial packet untouched.
  public mutating func append(_ bytes: [UInt8]) -> [PacketStreamEvent] {
    guard !bytes.isEmpty else { return [] }
    buffer.append(contentsOf: bytes)
    return drain()
  }

  private mutating func drain() -> [PacketStreamEvent] {
    var events: [PacketStreamEvent] = []
    var cursor = 0

    while buffer.count - cursor >= BmapPacket.headerLength {
      let declaredLength = Int(buffer[cursor + 3])
      guard declaredLength <= maximumPayloadLength else {
        events.append(
          .error(.malformedLength(declared: declaredLength, maximum: maximumPayloadLength))
        )
        // The malformed header is exactly 4 bytes; skip it and resume at the
        // next aligned byte, allowing later valid packets to be recovered.
        cursor += BmapPacket.headerLength
        continue
      }

      let totalLength = BmapPacket.headerLength + declaredLength
      guard buffer.count - cursor >= totalLength else {
        break
      }

      let candidate = Array(buffer[cursor..<(cursor + totalLength)])
      do {
        let packet = try BmapPacket(decoding: candidate)
        events.append(.packet(packet))
        cursor += totalLength
      } catch let error as BmapPacketError {
        events.append(.error(.decodeFailed(error)))
        // Advance one byte so malformed data can never stall the loop.
        cursor += 1
      } catch {
        events.append(.error(.decodeFailed(.truncated(expected: totalLength, actual: candidate.count))))
        cursor += 1
      }
    }

    if cursor > 0 {
      buffer.removeFirst(cursor)
    }
    return events
  }
}
