import BmapCore
import BmapLink
import Foundation

/// Typed failure for now-playing metadata reads (QC-23). Transport/decode
/// types are mapped at the session boundary so AppModel/UI never see them.
public enum NowPlayingFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case disconnected
  case cancelled
  case timeout
  /// Device reported `FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported`.
  case unsupported
  /// Device acknowledged `5.6` START but reported no usable metadata (for
  /// example Gen 1 firmware returns PROCESSING then ERROR InvalidData when no
  /// AVRCP track metadata is available). Treat as an honest unavailable state,
  /// not a retry loop.
  case unavailable
  case malformedResponse
  case deviceError(String)
  case protocolError(String)
  case unexpectedResponse(String)
  case failed(String)

  public var description: String {
    switch self {
    case .notReady:
      "Headphone session is not ready"
    case .disconnected:
      "Connection closed before now-playing metadata completed"
    case .cancelled:
      "Now-playing metadata read was cancelled"
    case .timeout:
      "Now-playing metadata read timed out"
    case .unsupported:
      "Now-playing metadata is not supported on this device"
    case .unavailable:
      "Now-playing metadata is unavailable"
    case .malformedResponse:
      "Invalid now-playing metadata response"
    case .deviceError(let detail):
      "Device error: \(detail)"
    case .protocolError(let detail):
      "Protocol error: \(detail)"
    case .unexpectedResponse(let detail):
      "Unexpected now-playing response: \(detail)"
    case .failed(let detail):
      "Now-playing metadata request failed: \(detail)"
    }
  }

  public var isUnsupported: Bool {
    self == .unsupported
  }

  public var isRetryable: Bool {
    switch self {
    case .notReady, .cancelled, .disconnected, .unsupported, .unavailable:
      false
    case .timeout, .malformedResponse, .deviceError, .protocolError, .unexpectedResponse,
      .failed:
      true
    }
  }

  public static func map(_ error: Error) -> NowPlayingFailure {
    if let failure = error as? NowPlayingFailure {
      return failure
    }
    if error is BmapDecodeError || error is BmapValidationError {
      return .malformedResponse
    }
    if let sessionError = error as? SessionError {
      switch sessionError {
      case .notReady:
        return .notReady
      case .timeout:
        return .timeout
      case .cancelled:
        return .cancelled
      case .transportClosed:
        return .disconnected
      case .protocolError(let detail):
        return .deviceError(detail.description)
      default:
        return .failed(sessionError.description)
      }
    }
    if let linkError = error as? BmapLinkError {
      switch linkError {
      case .timeout:
        return .timeout
      case .cancelled:
        return .cancelled
      case .notConnected, .transportClosed:
        return .disconnected
      case .protocolError(let detail):
        switch detail.code.protocolErrorKind {
        case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
          return .unsupported
        case .invalidData:
          // Observed on Gen 1 firmware for `5.6` START with no AVRCP track
          // metadata: PROCESSING then ERROR InvalidData (code 6).
          return .unavailable
        default:
          return .deviceError(detail.description)
        }
      case .transportFailure(let detail):
        return .failed(detail)
      case .malformedResponse:
        return .malformedResponse
      case .unconfirmed:
        return .unexpectedResponse("unconfirmed now-playing reply")
      case .unexpectedResponse(let response):
        return .unexpectedResponse("\(response.operator) payload [\(hexString(response.payload))]")
      case .invalidRequest(let detail):
        return .failed(detail)
      }
    }
    if error is CancellationError {
      return .cancelled
    }
    return .failed(String(describing: error))
  }
}

/// Read-only now-playing result. `track == nil` means no current track (empty
/// enumeration, Runtime "nothing playing", or attribute records without a
/// usable title); malformed/unknown attributes are counted without leaking
/// values.
public struct NowPlayingReadResult: Equatable, Sendable {
  public let track: NowPlayingTrack?
  public let connectionGeneration: UInt64
  public let attributePayloadCount: Int
  public let malformedAttributeCount: Int
  public let unknownAttributeIDs: [UInt8]
  public let duplicateAttributeIDs: [UInt8]
  /// False for the Runtime "nothing playing" empty outcome; true when at least
  /// one STATUS attribute record was collected.
  public let didCollectAttributes: Bool

  public init(
    track: NowPlayingTrack?,
    connectionGeneration: UInt64,
    attributePayloadCount: Int = 0,
    malformedAttributeCount: Int = 0,
    unknownAttributeIDs: [UInt8] = [],
    duplicateAttributeIDs: [UInt8] = [],
    didCollectAttributes: Bool = false
  ) {
    self.track = track
    self.connectionGeneration = connectionGeneration
    self.attributePayloadCount = attributePayloadCount
    self.malformedAttributeCount = malformedAttributeCount
    self.unknownAttributeIDs = unknownAttributeIDs
    self.duplicateAttributeIDs = duplicateAttributeIDs
    self.didCollectAttributes = didCollectAttributes
  }

  public var hasTrack: Bool { track != nil }
}

/// Read-only BMAP `5.6` enumeration helper over one `BmapLink`.
///
/// Sends a single `START 5.6 [0]` and collects the returned `STATUS` attribute
/// stream until the quiet window elapses or `stopAfter` records arrive, bounded
/// by the overall timeout. Device `ERROR Runtime` on START is treated as "no
/// track" (device documented behavior); `FuncNotSupported`/`OpNotSupported`/
/// `FBlockNotSupported` map to `.unsupported`; other errors map typed. No other
/// writes (including EQ) are ever sent by this reader.
public struct NowPlayingReader: Sendable {
  public let connectionGeneration: UInt64
  public let timeout: Duration
  public let quietWindow: Duration
  public let stopAfter: Int

  public init(
    connectionGeneration: UInt64,
    timeout: Duration = .seconds(4),
    quietWindow: Duration = .milliseconds(120),
    stopAfter: Int = 32
  ) {
    self.connectionGeneration = connectionGeneration
    self.timeout = timeout
    self.quietWindow = quietWindow
    self.stopAfter = max(1, stopAfter)
  }

  public func read(using link: BmapLink) async throws -> NowPlayingReadResult {
    let responses: [BmapResponse]
    do {
      responses = try await link.collect(
        BmapRequests.startNowPlaying(),
        expecting: .statusStream(quietWindow: quietWindow, stopAfter: stopAfter),
        timeout: timeout,
        tag: "session.nowPlaying.start"
      )
    } catch let linkError as BmapLinkError {
      if case .protocolError(let detail) = linkError,
        detail.code.protocolErrorKind == .runtime
      {
        // Documented "nothing playing" device response.
        return NowPlayingReadResult(
          track: nil,
          connectionGeneration: connectionGeneration
        )
      }
      throw NowPlayingFailure.map(linkError)
    } catch {
      throw NowPlayingFailure.map(error)
    }

    let payloads = responses.map(\.payload)
    let decoded = NowPlayingDecoder.decode(attributePayloads: payloads)
    return NowPlayingReadResult(
      track: decoded.track,
      connectionGeneration: connectionGeneration,
      attributePayloadCount: decoded.attributePayloadCount,
      malformedAttributeCount: decoded.malformedPayloadCount,
      unknownAttributeIDs: decoded.unknownAttributeIDs,
      duplicateAttributeIDs: decoded.duplicateAttributeIDs,
      didCollectAttributes: !payloads.isEmpty
    )
  }
}
