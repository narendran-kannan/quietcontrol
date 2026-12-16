import BmapCore
import Foundation

/// Structured trace record for one outgoing or incoming BMAP packet.
///
/// `BmapLink` never logs to files or `os_log` by default. Tracing is opt-in via
/// the `trace` closure passed to `BmapLink.init`, and the closure is only
/// invoked when non-nil (no event construction/string formatting occurs when
/// tracing is disabled).
///
/// Trace events contain the raw packet hex including payload. **Redaction is
/// the caller's responsibility**: a trace closure that persists logs should
/// replace payload bytes (for example with `redactingPayload()`) when the
/// payload may contain host addresses, names, or other private data.
public struct BmapTraceEvent: Equatable, Sendable, CustomStringConvertible {
  public enum Direction: String, Equatable, Sendable {
    case outgoing
    case incoming
  }

  /// Which way the packet travelled.
  public let direction: Direction
  /// Complete raw BMAP packet bytes as space-separated uppercase hex.
  public let packetHex: String
  /// First four header bytes as space-separated uppercase hex.
  public let headerHex: String
  /// Payload bytes as space-separated uppercase hex (empty string if none).
  public let payloadHex: String
  /// Decimal block.function address.
  public let address: BmapAddress
  /// BMAP operator of the packet.
  public let `operator`: BmapOperator
  /// Caller-supplied tag of the request context, when any.
  public let tag: String?
  /// Elapsed milliseconds since the active request started (or since the
  /// link was created for unsolicited packets received while idle).
  public let elapsedMilliseconds: Double

  public init(
    direction: Direction,
    packetHex: String,
    headerHex: String,
    payloadHex: String,
    address: BmapAddress,
    operator: BmapOperator,
    tag: String?,
    elapsedMilliseconds: Double
  ) {
    self.direction = direction
    self.packetHex = packetHex
    self.headerHex = headerHex
    self.payloadHex = payloadHex
    self.address = address
    self.`operator` = `operator`
    self.tag = tag
    self.elapsedMilliseconds = elapsedMilliseconds
  }

  /// Returns a copy with the payload portion of `packetHex`/`payloadHex`
  /// replaced by `replacement`, leaving the header, address, operator, tag and
  /// timing intact. Callers may use this inside their trace closure before
  /// persisting or displaying an event.
  public func redactingPayload(_ replacement: String = "<redacted>") -> BmapTraceEvent {
    let redactedPacketHex =
      payloadHex.isEmpty ? headerHex : "\(headerHex) \(replacement)"
    return BmapTraceEvent(
      direction: direction,
      packetHex: redactedPacketHex,
      headerHex: headerHex,
      payloadHex: payloadHex.isEmpty ? "" : replacement,
      address: address,
      operator: `operator`,
      tag: tag,
      elapsedMilliseconds: elapsedMilliseconds
    )
  }

  public var description: String {
    let tagPart = tag.map { " tag=\($0)" } ?? ""
    return
      "\(direction.rawValue) \(address) \(`operator`) [\(packetHex)]\(tagPart) +\(String(format: "%.3f", elapsedMilliseconds))ms"
  }
}
