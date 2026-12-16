import BmapCore
import Foundation

/// Events emitted by `BmapLink.events` that are not consumed by an active
/// request, plus link lifecycle notifications.
///
/// The stream uses `.unbounded` buffering so no unsolicited packet is dropped
/// for a slow consumer. Consumers should attach a single long-lived listener
/// (for example in `HeadphoneSession`) and process events promptly; buffered
/// events are released when the link/stream is finished. The stream finishes
/// after `.closed` or `.transportClosed` is delivered.
public enum BmapEvent: Equatable, Sendable, CustomStringConvertible {
  /// A complete packet that did not resolve the active request: an
  /// unsolicited `STATUS` push, a packet for another address, a late reply
  /// after timeout/cancellation, or a packet received during drain/deferred
  /// send phases.
  case unsolicited(BmapPacket)
  /// A recoverable parser error from a malformed inbound byte run. The parser
  /// resynchronises and continues; pending requests are not failed by junk.
  case malformedStream(PacketStreamParserError)
  /// The transport notification stream finished unexpectedly (disconnect or
  /// remote close). Any pending/queued requests were failed with
  /// `BmapLinkError.transportClosed`; the event stream finishes after this
  /// event.
  case transportClosed
  /// `BmapLink.close()` was called locally. Any pending/queued requests were
  /// failed with `BmapLinkError.notConnected`; the event stream finishes after
  /// this event.
  case closed

  public var description: String {
    switch self {
    case .unsolicited(let packet):
      return "unsolicited \(packet.description)"
    case .malformedStream(let error):
      return "malformed stream: \(error)"
    case .transportClosed:
      return "transportClosed"
    case .closed:
      return "closed"
    }
  }
}
