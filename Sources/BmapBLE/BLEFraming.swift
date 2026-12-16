import Foundation
import BmapCore

/// Outbound framing: raw BMAP packet bytes → ordered BLE write segments.
///
/// Uses 1 header byte + up to 19 packet bytes per segment. The header belongs to
/// the BLE chunk only; the transport never prepends a second `0x00` framing byte
/// to BMAP packet bytes.
public enum BLEOutboundFramer {
  /// Returns one segment per write, in order. Throws `BLEError.oversizedData`
  /// when the input exceeds the 16-segment / 304-byte LE framing limit.
  public static func segments(for packetBytes: [UInt8]) throws -> [[UInt8]] {
    let segments = LESegmenter.split(packetBytes)
    guard !segments.isEmpty else {
      throw BLEError.oversizedData(
        actual: packetBytes.count, maximum: LESegmenter.maximumPacketBytes)
    }
    return segments
  }
}

/// One inbound framing outcome.
public enum BLEInboundFrameEvent: Equatable, Sendable {
  /// A completed reassembled raw BMAP packet byte run.
  case packet([UInt8])
  /// A malformed segment was dropped; the framer is ready for subsequent input.
  case malformed(LESegmentReassemblyError)
}

/// Inbound framing: raw GATT notification segments → complete BMAP packet byte
/// runs. Malformed/hostile segments produce a `.malformed` event instead of
/// trapping, and the reassembler recovers for the next valid packet.
public struct BLEInboundFramer: Sendable {
  private var reassembler = LESegmentReassembler()

  public init() {}

  public var bufferedSegmentCount: Int {
    reassembler.bufferedSegmentCount
  }

  public mutating func reset() {
    reassembler.reset()
  }

  public mutating func feed(_ segment: [UInt8]) -> [BLEInboundFrameEvent] {
    switch reassembler.feed(segment) {
    case .needMore:
      return []
    case .error(let error):
      return [.malformed(error)]
    case .complete(let bytes):
      return [.packet(bytes)]
    }
  }
}
