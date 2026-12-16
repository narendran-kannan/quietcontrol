import Foundation

/// Transport boundary between BMAP byte streams and the request broker.
///
/// ## Byte contract
///
/// Both directions carry **complete raw BMAP packet bytes** (`[block, function,
/// flags, length, payload...]`), never BLE LE-framed segments and never an extra
/// `0x00` framing byte:
///
/// - `send(_:)` accepts one raw BMAP packet (or concatenated packet bytes). The
///   BLE transport splits it into LE segments with `LESegmenter.split` and writes
///   them in order; an RFCOMM transport would write the same bytes unchanged.
/// - `notifications` yields complete reassembled raw BMAP packet byte runs. The
///   BLE transport collects raw GATT notifications, feeds them through
///   `LESegmentReassembler`, and emits each completed run. A future RFCOMM
///   transport can yield its byte runs directly, so the broker above this
///   protocol behaves identically on both transports.
///
/// The transport deliberately knows nothing about request matching, response
/// timeouts, or protocol decoders; those belong to the broker/session layers.
/// Malformed inbound segments are tolerated and dropped rather than crashing the
/// transport.
public protocol BmapTransport: AnyObject, Sendable {
  /// Sends complete raw BMAP packet bytes. Framing (LE segmentation for BLE) is
  /// owned by the transport. Throws a transport error such as `BLEError` when
  /// the link is closed, disconnected, or cannot write.
  func send(_ bytes: [UInt8]) async throws

  /// Complete reassembled raw BMAP packet byte runs. The stream finishes when
  /// the link is closed or the peripheral disconnects.
  var notifications: AsyncStream<[UInt8]> { get }

  /// Closes the link and finishes `notifications` exactly once. Idempotent.
  func close() async
}
