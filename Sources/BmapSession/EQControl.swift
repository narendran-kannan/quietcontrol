import BmapCore
import BmapLink
import Foundation

/// Transport-agnostic failure for EQ reads and verified band/preset writes
/// (QC-15). `BmapLinkError`, `BmapDecodeError`, `BmapValidationError`, and
/// `SessionError` are mapped here at the session boundary and never leak into
/// `AppModel`/UI.
public indirect enum EQFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case disconnected
  case cancelled
  case timeout
  case busy
  /// Device reported `FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported`
  /// (for example BMAP error code 4/5); callers show an unavailable EQ state.
  case unsupported
  case invalidValue(Int)
  case invalidBand(UInt8)
  case outOfRange(band: EQBand, value: Int, min: Int, max: Int)
  case malformedResponse
  case deviceError(String)
  case protocolError(String)
  case unexpectedResponse(String)
  case echoMismatch(expected: [UInt8], actual: [UInt8])
  case readBackMismatch(band: EQBand, expected: Int, actual: Int)
  case siblingBandChanged(band: EQBand, expected: Int, actual: Int)
  /// A preset/multi-band apply stopped at `failedBand`; `applied` holds the
  /// bands that were already written and verified before the failure.
  case partialApply(failedBand: EQBand, applied: [EQBand: Int], failure: EQFailure)
  case failed(String)

  public var description: String {
    switch self {
    case .notReady:
      return "Headphone session is not ready"
    case .disconnected:
      return "Connection closed before the EQ request completed"
    case .cancelled:
      return "EQ request was cancelled"
    case .timeout:
      return "EQ request timed out"
    case .busy:
      return "Another EQ change is already in progress"
    case .unsupported:
      return "Equalizer is not supported on this device"
    case .invalidValue(let value):
      return "EQ value \(value) is outside the supported -10...+10 range"
    case .invalidBand(let band):
      return "EQ band \(band) is not 0 (Bass), 1 (Mid), or 2 (Treble)"
    case .outOfRange(let band, let value, let min, let max):
      return "EQ \(band) value \(value) is outside the device range \(min)...\(max)"
    case .malformedResponse:
      return "Invalid EQ response"
    case .deviceError(let detail):
      return "Device error: \(detail)"
    case .protocolError(let detail):
      return "Protocol error: \(detail)"
    case .unexpectedResponse(let detail):
      return "Unexpected EQ response: \(detail)"
    case .echoMismatch(let expected, let actual):
      return "EQ echo mismatch: expected [\(hexString(expected))], got [\(hexString(actual))]"
    case .readBackMismatch(let band, let expected, let actual):
      return "EQ read-back mismatch for \(band): expected \(expected), got \(actual)"
    case .siblingBandChanged(let band, let expected, let actual):
      return "EQ sibling band \(band) changed from \(expected) to \(actual)"
    case .partialApply(let failedBand, let applied, let failure):
      let appliedText = EQBand.allCases
        .compactMap { band in applied[band].map { "\(band)=\($0)" } }
        .joined(separator: ", ")
      return "EQ apply failed at \(failedBand) after [\(appliedText)]: \(failure)"
    case .failed(let detail):
      return "EQ request failed: \(detail)"
    }
  }

  /// True when the device reported an unsupported operation, including when
  /// wrapped inside a partial preset application failure.
  public var isUnsupported: Bool {
    switch self {
    case .unsupported:
      return true
    case .partialApply(_, _, let failure):
      return failure.isUnsupported
    default:
      return false
    }
  }

  /// The innermost failure for display/detail mapping.
  public var rootFailure: EQFailure {
    if case .partialApply(_, _, let failure) = self {
      return failure.rootFailure
    }
    return self
  }

  /// Whether retrying the same operation can reasonably succeed once the
  /// session is ready again. Invalid input, capability refusal, cancellation,
  /// and busy are not retryable.
  public var isRetryable: Bool {
    switch self {
    case .notReady, .disconnected, .cancelled, .busy, .unsupported, .invalidValue,
      .invalidBand, .outOfRange:
      return false
    case .timeout, .malformedResponse, .deviceError, .protocolError, .unexpectedResponse,
      .echoMismatch, .readBackMismatch, .siblingBandChanged, .failed:
      return true
    case .partialApply(_, _, let failure):
      return failure.isRetryable
    }
  }

  /// Maps errors thrown by `HeadphoneSession`, `BmapLink`, `BmapCore`, and
  /// validation helpers without leaking transport types into the app layer.
  /// Device `FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported` map to
  /// `.unsupported` so unsupported EQ is handled gracefully.
  public static func map(_ error: Error) -> EQFailure {
    if let failure = error as? EQFailure {
      return failure
    }
    if let validationError = error as? BmapValidationError {
      switch validationError {
      case .invalidEQValue(let value):
        return .invalidValue(value)
      case .invalidEQBand(let band):
        return .invalidBand(band)
      default:
        return .failed(validationError.description)
      }
    }
    if let decodeError = error as? BmapDecodeError {
      _ = decodeError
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
        default:
          return .deviceError(detail.description)
        }
      case .transportFailure(let detail):
        return .failed(detail)
      case .malformedResponse:
        return .malformedResponse
      case .unconfirmed(let address, let expected, let actual):
        _ = address
        return .echoMismatch(expected: expected, actual: actual)
      case .unexpectedResponse(let response):
        return .unexpectedResponse(
          "\(response.operator) payload [\(hexString(response.payload))]")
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

/// Result of a read-only `1.7` GET EQ profile read.
public struct EQReadResult: Equatable, Sendable {
  public let profile: EQProfile
  public let connectionGeneration: UInt64
  /// Raw STATUS payload for diagnostics/model truthfulness.
  public let rawPayload: [UInt8]

  public init(
    profile: EQProfile,
    connectionGeneration: UInt64,
    rawPayload: [UInt8] = []
  ) {
    self.profile = profile
    self.connectionGeneration = connectionGeneration
    self.rawPayload = rawPayload
  }
}

/// Confirmed result of a single-band `1.7` SETGET + reply/read-back check.
public struct EQBandWriteResult: Equatable, Sendable {
  public let band: EQBand
  public let requestedValue: Int
  /// False when the freshly read current value already equaled the target
  /// (zero SETGET writes were sent).
  public let didWrite: Bool
  public let profileBefore: EQProfile
  public let profileAfter: EQProfile
  public let connectionGeneration: UInt64

  public init(
    band: EQBand,
    requestedValue: Int,
    didWrite: Bool,
    profileBefore: EQProfile,
    profileAfter: EQProfile,
    connectionGeneration: UInt64
  ) {
    self.band = band
    self.requestedValue = requestedValue
    self.didWrite = didWrite
    self.profileBefore = profileBefore
    self.profileAfter = profileAfter
    self.connectionGeneration = connectionGeneration
  }

  public var confirmedProfile: EQProfile { profileAfter }
}

/// Confirmed result of applying a set of band targets (preset/reset) through
/// one serialized session operation. `bandResults` contains only bands whose
/// current value differed and were written/verified, in Bass → Mid → Treble
/// order.
public struct EQApplyResult: Equatable, Sendable {
  public let targets: [EQBand: Int]
  public let bandResults: [EQBandWriteResult]
  public let profileBefore: EQProfile
  public let profileAfter: EQProfile
  public let connectionGeneration: UInt64

  public init(
    targets: [EQBand: Int],
    bandResults: [EQBandWriteResult],
    profileBefore: EQProfile,
    profileAfter: EQProfile,
    connectionGeneration: UInt64
  ) {
    self.targets = targets
    self.bandResults = bandResults
    self.profileBefore = profileBefore
    self.profileAfter = profileAfter
    self.connectionGeneration = connectionGeneration
  }

  public var didWrite: Bool { !bandResults.isEmpty }

  public var appliedBands: [EQBand] { bandResults.map(\.band) }
}

/// Pure EQ protocol helper over a single `BmapLink`.
///
/// Every write performs a fresh `1.7` GET, validates the target against the
/// device-reported `min...max` (and protocol −10…+10), sends one `1.7` SETGET,
/// validates the reply (either the two-byte echo `[signed_value, band]` or the
/// updated 12-byte EQ profile returned by Gen 1 hardware, which must report
/// the requested target with unchanged siblings), then reads back `1.7` and
/// verifies the target band equals the requested value and every sibling band
/// is unchanged. Preset/multi-band apply diffs the fresh profile and writes
/// only differing bands sequentially in Bass → Mid → Treble order, stopping on
/// the first failure with no retry/fallback write.
public struct EQController: Sendable {
  public let connectionGeneration: UInt64
  public let readTimeout: Duration
  public let writeTimeout: Duration

  public init(
    connectionGeneration: UInt64,
    readTimeout: Duration = .seconds(4),
    writeTimeout: Duration = .seconds(4)
  ) {
    self.connectionGeneration = connectionGeneration
    self.readTimeout = readTimeout
    self.writeTimeout = writeTimeout
  }

  // MARK: - Read

  /// Read-only `1.7` GET expecting STATUS; strict 12-byte decode via
  /// `EQProfile(payload:)` preserving signed device min/max/current values.
  public func read(using link: BmapLink) async throws -> EQReadResult {
    let profile: EQProfile
    let rawPayload: [UInt8]
    do {
      let response = try await link.request(
        BmapRequests.getEQ(),
        expecting: .status,
        timeout: readTimeout,
        tag: "session.eq.read"
      )
      rawPayload = response.payload
      profile = try EQProfile(payload: response.payload)
    } catch {
      throw EQFailure.map(error)
    }
    return EQReadResult(
      profile: profile,
      connectionGeneration: connectionGeneration,
      rawPayload: rawPayload
    )
  }

  // MARK: - Single band

  /// Sets one band with fresh read, device-range validation, SETGET reply
  /// verification (echo or updated profile), and read-back sibling
  /// verification. Rejects invalid/out of range values before any SETGET is
  /// sent; returns a zero-write no-op when the freshly read current value
  /// already equals `value`.
  public func setBand(
    _ band: EQBand,
    to value: Int,
    using link: BmapLink
  ) async throws -> EQBandWriteResult {
    guard BmapValidation.validEQRange.contains(value) else {
      throw EQFailure.invalidValue(value)
    }
    let before = try await read(using: link)
    let level = try requireLevel(band, in: before.profile)
    try validate(value: value, band: band, level: level)
    if Int(level.current) == value {
      return EQBandWriteResult(
        band: band,
        requestedValue: value,
        didWrite: false,
        profileBefore: before.profile,
        profileAfter: before.profile,
        connectionGeneration: connectionGeneration
      )
    }
    let after = try await writeAndVerify(
      band: band,
      value: value,
      before: before.profile,
      using: link
    )
    return EQBandWriteResult(
      band: band,
      requestedValue: value,
      didWrite: true,
      profileBefore: before.profile,
      profileAfter: after,
      connectionGeneration: connectionGeneration
    )
  }

  // MARK: - Preset / multi-band apply

  /// Applies the requested band targets inside one serialized session closure:
  /// fresh read, upfront validation of every target against the device range,
  /// diff, then sequential verified writes in Bass → Mid → Treble order only
  /// for bands that differ. On the first failure, stops immediately (no
  /// remaining writes, no retry/fallback) and throws `.partialApply` with the
  /// failed band and already-applied bands.
  public func apply(
    _ targets: [EQBand: Int],
    using link: BmapLink
  ) async throws -> EQApplyResult {
    for band in EQBand.allCases {
      if let value = targets[band], !BmapValidation.validEQRange.contains(value) {
        throw EQFailure.invalidValue(value)
      }
    }

    let before = try await read(using: link)

    // Validate every requested target against the fresh device profile before
    // any write is issued.
    for band in EQBand.allCases {
      guard let value = targets[band] else { continue }
      let level = try requireLevel(band, in: before.profile)
      try validate(value: value, band: band, level: level)
    }

    var currentProfile = before.profile
    var results: [EQBandWriteResult] = []

    for band in EQBand.allCases {
      guard let value = targets[band] else { continue }
      guard let level = currentProfile[band] else {
        throw EQFailure.malformedResponse
      }
      if Int(level.current) == value { continue }
      do {
        try validate(value: value, band: band, level: level)
        let after = try await writeAndVerify(
          band: band,
          value: value,
          before: currentProfile,
          using: link
        )
        results.append(
          EQBandWriteResult(
            band: band,
            requestedValue: value,
            didWrite: true,
            profileBefore: currentProfile,
            profileAfter: after,
            connectionGeneration: connectionGeneration
          )
        )
        currentProfile = after
      } catch {
        let mapped = EQFailure.map(error)
        let applied = Dictionary(
          uniqueKeysWithValues: results.map { ($0.band, $0.requestedValue) })
        throw EQFailure.partialApply(failedBand: band, applied: applied, failure: mapped)
      }
    }

    return EQApplyResult(
      targets: targets,
      bandResults: results,
      profileBefore: before.profile,
      profileAfter: currentProfile,
      connectionGeneration: connectionGeneration
    )
  }

  // MARK: - Helpers

  private func requireLevel(_ band: EQBand, in profile: EQProfile) throws -> EQBandLevel {
    guard let level = profile[band] else {
      throw EQFailure.malformedResponse
    }
    return level
  }

  private func validate(value: Int, band: EQBand, level: EQBandLevel) throws {
    guard BmapValidation.validEQRange.contains(value) else {
      throw EQFailure.invalidValue(value)
    }
    let minValue = Int(level.min)
    let maxValue = Int(level.max)
    guard value >= minValue, value <= maxValue else {
      throw EQFailure.outOfRange(
        band: band, value: value, min: minValue, max: maxValue)
    }
  }

  /// Sends one validated `1.7` SETGET, validates the reply payload (exact
  /// two-byte echo or updated 12-byte profile), then reads back a fresh profile
  /// and verifies the target band and siblings.
  private func writeAndVerify(
    band: EQBand,
    value: Int,
    before: EQProfile,
    using link: BmapLink
  ) async throws -> EQProfile {
    let echo = [UInt8(bitPattern: Int8(value)), band.rawValue]
    let packet: BmapPacket
    do {
      packet = try BmapRequests.setGetEQ(value: value, band: band)
    } catch {
      throw EQFailure.map(error)
    }
    do {
      let response = try await link.request(
        packet,
        expecting: .setGetStatus,
        timeout: writeTimeout,
        tag: "session.eq.set.\(band.description)"
      )
      try validateSetGetReply(
        response.payload, expectedEcho: echo, band: band, value: value, before: before)
    } catch {
      throw EQFailure.map(error)
    }

    let afterResult: EQReadResult
    do {
      afterResult = try await read(using: link)
    } catch {
      throw EQFailure.map(error)
    }
    let after = afterResult.profile

    guard let targetAfter = after[band] else {
      throw EQFailure.malformedResponse
    }
    guard Int(targetAfter.current) == value else {
      throw EQFailure.readBackMismatch(
        band: band, expected: value, actual: Int(targetAfter.current))
    }
    for sibling in EQBand.allCases where sibling != band {
      guard let expected = before[sibling], let actual = after[sibling] else {
        throw EQFailure.malformedResponse
      }
      guard actual.current == expected.current else {
        throw EQFailure.siblingBandChanged(
          band: sibling,
          expected: Int(expected.current),
          actual: Int(actual.current)
        )
      }
    }
    return after
  }

  /// Validates the STATUS payload returned for a `1.7` SETGET. Real Gen 1
  /// hardware answers with the updated 12-byte EQ profile (`[min, max,
  /// current, band] × 3`); some firmware/simulators echo the two request bytes
  /// `[value, band]`. Both are accepted only when the requested target is
  /// confirmed and sibling bands are unchanged; anything else is a typed
  /// failure (never a silent success).
  private func validateSetGetReply(
    _ payload: [UInt8],
    expectedEcho: [UInt8],
    band: EQBand,
    value: Int,
    before: EQProfile
  ) throws {
    if payload == expectedEcho {
      return
    }
    guard let replyProfile = try? EQProfile(payload: payload) else {
      throw EQFailure.echoMismatch(expected: expectedEcho, actual: payload)
    }
    guard let target = replyProfile[band] else {
      throw EQFailure.malformedResponse
    }
    guard Int(target.current) == value else {
      throw EQFailure.echoMismatch(expected: expectedEcho, actual: payload)
    }
    for sibling in EQBand.allCases where sibling != band {
      guard let expected = before[sibling], let actual = replyProfile[sibling] else {
        throw EQFailure.malformedResponse
      }
      guard actual.current == expected.current else {
        throw EQFailure.siblingBandChanged(
          band: sibling,
          expected: Int(expected.current),
          actual: Int(actual.current)
        )
      }
    }
  }
}
