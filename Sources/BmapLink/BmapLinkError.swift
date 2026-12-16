import BmapCore
import Foundation

/// Classification of `BmapErrorCode` values received in an `ERROR` reply.
///
/// The original `BmapErrorCode`/`BmapResponseError` (raw code, name and extra
/// bytes) is always preserved losslessly in `BmapLinkError.protocolError`; this
/// kind is a convenient, stable classification for callers.
public enum BmapProtocolErrorKind: Equatable, Sendable, CustomStringConvertible {
  case length
  case checksum
  case blockNotSupported
  case functionNotSupported
  /// Error code 5 (`OpNotSupported`). Firmware also commonly returns this for
  /// auth-gated operations such as plain `SET`, because BMAP has no separate
  /// authentication-required error code on the wire. Treat it as
  /// "authentication required or unsupported operation" depending on the
  /// operation that failed.
  case operationNotSupportedOrAuthRequired
  case invalidData
  case dataUnavailable
  case runtime
  case timeout
  case invalidState
  case deviceNotFound
  case busy
  /// Error code 255 (`FblockSpecific`). Inspect `BmapResponseError.extraBytes`
  /// for block-specific detail.
  case blockSpecific
  case unknown(UInt8)

  public var description: String {
    switch self {
    case .length: "Length"
    case .checksum: "Checksum"
    case .blockNotSupported: "FBlockNotSupported"
    case .functionNotSupported: "FuncNotSupported"
    case .operationNotSupportedOrAuthRequired: "OpNotSupported (often auth-required)"
    case .invalidData: "InvalidData"
    case .dataUnavailable: "DataUnavailable"
    case .runtime: "Runtime"
    case .timeout: "Timeout"
    case .invalidState: "InvalidState"
    case .deviceNotFound: "DeviceNotFound"
    case .busy: "Busy"
    case .blockSpecific: "FblockSpecific"
    case .unknown(let rawValue): "Unknown(\(rawValue))"
    }
  }
}

extension BmapErrorCode {
  /// Stable classification of this wire error code. The original code is not
  /// altered; unknown values are preserved in `.unknown(rawValue)`.
  public var protocolErrorKind: BmapProtocolErrorKind {
    switch rawValue {
    case 1: .length
    case 2: .checksum
    case 3: .blockNotSupported
    case 4: .functionNotSupported
    case 5: .operationNotSupportedOrAuthRequired
    case 6: .invalidData
    case 7: .dataUnavailable
    case 8: .runtime
    case 9: .timeout
    case 10: .invalidState
    case 11: .deviceNotFound
    case 12: .busy
    case 255: .blockSpecific
    default: .unknown(rawValue)
    }
  }
}

/// Errors thrown by `BmapLink` requests and event stream processing.
public enum BmapLinkError: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
  /// No matching response arrived before the caller's timeout elapsed.
  case timeout(address: BmapAddress, expectation: ResponseExpectation, duration: Duration)
  /// The request was cancelled while queued or active.
  case cancelled
  /// The link was explicitly closed (locally) or was never usable.
  case notConnected
  /// The transport notification stream finished (disconnect/remote close)
  /// before the request completed, or a request was made on a finished link.
  case transportClosed
  /// `BmapTransport.send` threw an error other than cancellation/close. The
  /// original error description is preserved in the associated string.
  case transportFailure(String)
  /// A syntactically valid packet could not be interpreted as a response (for
  /// example an `ERROR` packet with an empty payload).
  case malformedResponse(String)
  /// A packet for the request address used an operator that is invalid in the
  /// current expectation phase (unsolicited `STATUS` pushes are forwarded to
  /// `events` instead).
  case unexpectedResponse(BmapResponse)
  /// A `SETGET` reply's payload did not byte-for-byte equal the requested echo.
  case unconfirmed(address: BmapAddress, expectedPayload: [UInt8], actualPayload: [UInt8])
  /// The device answered with an `ERROR` packet. The original code and extra
  /// bytes are preserved losslessly in `BmapResponseError`.
  case protocolError(BmapResponseError)
  /// The outgoing packet or expectation combination is invalid (for example a
  /// plain `SET`, a `SETGET` echo that differs from the request payload, or a
  /// non-positive `stopAfter`/negative duration).
  case invalidRequest(String)

  /// Convenience access to the error detail when this is `.protocolError`.
  public var protocolErrorDetail: BmapResponseError? {
    guard case .protocolError(let detail) = self else { return nil }
    return detail
  }

  /// Convenience classification when this is `.protocolError`.
  public var protocolErrorKind: BmapProtocolErrorKind? {
    protocolErrorDetail?.code.protocolErrorKind
  }

  public var errorDescription: String? {
    description
  }

  public var description: String {
    switch self {
    case .timeout(let address, let expectation, let duration):
      return "BMAP request \(address) timed out after \(duration) waiting for \(expectation)"
    case .cancelled:
      return "BMAP request was cancelled"
    case .notConnected:
      return "BMAP link is not connected"
    case .transportClosed:
      return "BMAP transport closed while the request was pending"
    case .transportFailure(let detail):
      return "BMAP transport send failed: \(detail)"
    case .malformedResponse(let detail):
      return "Malformed BMAP response: \(detail)"
    case .unexpectedResponse(let response):
      return
        "Unexpected BMAP response \(response.address) \(response.operator) payload=[\(hexString(response.payload))]"
    case .unconfirmed(let address, let expected, let actual):
      return
        "BMAP SETGET echo mismatch at \(address): expected [\(hexString(expected))], got [\(hexString(actual))]"
    case .protocolError(let detail):
      return "BMAP protocol error: \(detail)"
    case .invalidRequest(let detail):
      return "Invalid BMAP request: \(detail)"
    }
  }
}
