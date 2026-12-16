import Foundation

/// BLE framing for Bose BMAP: each write/notification carries one header byte
/// `(lastIndex << 4) | index` followed by up to 19 packet bytes.
///
/// The header belongs to the BLE chunk only; the raw BMAP packet never gets an
/// extra leading `0x00` byte. A single-segment packet has header `0x00`.
public enum LESegmenter {
  public static let maxPacketBytesPerSegment = 19
  public static let maxSegments = 16

  /// Splits raw BMAP packet bytes into BLE write chunks.
  ///
  /// Empty input is defined as one header-only segment `[0x00]`.
  public static func split(_ packetBytes: [UInt8]) -> [[UInt8]] {
    if packetBytes.isEmpty {
      return [[0x00]]
    }
    let chunks = stride(from: 0, to: packetBytes.count, by: maxPacketBytesPerSegment).map { start in
      Array(packetBytes[start..<min(start + maxPacketBytesPerSegment, packetBytes.count)])
    }
    precondition(
      chunks.count <= maxSegments,
      "packet requires \(chunks.count) segments; 4-bit header supports at most \(maxSegments)"
    )
    let lastIndex = chunks.count - 1
    return chunks.enumerated().map { index, chunk in
      let header = UInt8(((lastIndex << 4) | index) & 0xFF)
      return [header] + chunk
    }
  }
}

public enum LESegmentReassemblyError: Error, Equatable, Sendable, CustomStringConvertible {
  case emptySegment
  case indexOutOfRange(index: Int, lastIndex: Int)
  case inconsistentLastIndex(expected: Int, got: Int)
  case duplicateSegment(index: Int)
  case missingSegment(expected: Int, got: Int)

  public var description: String {
    switch self {
    case .emptySegment:
      "empty segment"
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

/// Minimal, bounded reassembler for one BMAP packet at a time.
///
/// Out-of-order segments are buffered by index. Malformed headers, duplicates
/// and inconsistent last-index values discard the partial packet and report an
/// error so the caller can continue with the next notification.
public struct LESegmentReassembler: Sendable {
  private var expectedLastIndex: Int?
  private var segments: [Int: [UInt8]] = [:]

  public init() {}

  public mutating func reset() {
    expectedLastIndex = nil
    segments.removeAll()
  }

  public mutating func feed(_ segment: [UInt8]) -> LESegmentReassemblyEvent {
    guard let header = segment.first else {
      reset()
      return .error(.emptySegment)
    }
    let index = Int(header & 0x0F)
    let lastIndex = Int((header >> 4) & 0x0F)
    guard index <= lastIndex else {
      reset()
      return .error(.indexOutOfRange(index: index, lastIndex: lastIndex))
    }

    if let expected = expectedLastIndex {
      if lastIndex != expected {
        reset()
        return .error(.inconsistentLastIndex(expected: expected, got: lastIndex))
      }
      if let existing = segments[index] {
        if index == 0 && existing != Array(segment.dropFirst()) {
          // A new packet starting while the previous one was incomplete:
          // drop the partial packet and begin buffering the new one.
          let missing = (0...expected).first { segments[$0] == nil } ?? 0
          reset()
          expectedLastIndex = lastIndex
          segments[index] = Array(segment.dropFirst())
          if lastIndex == 0 {
            let bytes = segments[0] ?? []
            reset()
            return .complete(bytes)
          }
          return .error(.missingSegment(expected: missing, got: index))
        }
        reset()
        return .error(.duplicateSegment(index: index))
      }
    } else {
      expectedLastIndex = lastIndex
    }

    segments[index] = Array(segment.dropFirst())
    for i in 0...lastIndex where segments[i] == nil {
      return .needMore
    }
    var bytes: [UInt8] = []
    for i in 0...lastIndex {
      bytes.append(contentsOf: segments[i] ?? [])
    }
    reset()
    return .complete(bytes)
  }
}
