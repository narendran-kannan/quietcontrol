import BmapCore
import BmapLink
import Foundation

/// Typed Immersive Audio target accepted by the UI/session write path.
///
/// Only `still` (1) and `motion` (2) are writable targets. Off/unsupported are
/// intentionally not constructible, so no production API can ask the controller
/// to write spatial `0`, an unknown value, or a non-spatial field.
public enum ImmersiveSpatialTarget: String, Equatable, Hashable, Sendable, CaseIterable {
  case still
  case motion

  public var setting: SpatialAudioSetting {
    switch self {
    case .still: .still
    case .motion: .motion
    }
  }

  public var rawValue: UInt8 { setting.rawValue }

  /// Returns a target only for supported Still/Motion spatial values.
  public init?(setting: SpatialAudioSetting) {
    switch setting {
    case .still: self = .still
    case .motion: self = .motion
    case .off, .unsupported: return nil
    }
  }

  public var identifier: String { rawValueString }

  private var rawValueString: String {
    switch self {
    case .still: "still"
    case .motion: "motion"
    }
  }
}

/// Transport-agnostic failure for Immersive Audio reads, resolution, and
/// guarded writes. `BmapLinkError`/`BmapDecodeError`/guard errors are mapped
/// here at the session boundary and never leak into `AppModel`/UI.
public enum ImmersiveAudioFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case disconnected
  case cancelled
  case timeout
  case busy
  case unsupportedPath
  case writesDisabled
  case notInImmersion
  case autoCNCActive(UInt8)
  case invalidTarget(UInt8)
  case invalidPayloadLength(field: String, expected: Int, actual: Int)
  case unsupportedSpatialValue(UInt8)
  case malformedResponse
  case echoMismatch(expected: [UInt8], actual: [UInt8])
  case readBackMismatch(expected: SpatialAudioSetting, actual: SpatialAudioSetting)
  case protectedFieldChanged(field: String, expected: UInt8, actual: UInt8)
  case modeChangedUnexpectedly(expected: ListeningMode, actual: ListeningMode)
  case deviceError(String)
  case protocolError(String)
  case unexpectedResponse(String)
  case failed(String)

  public var description: String {
    switch self {
    case .notReady:
      "Headphone session is not ready"
    case .disconnected:
      "Connection closed before the Immersive Audio request completed"
    case .cancelled:
      "Immersive Audio request was cancelled"
    case .timeout:
      "Immersive Audio request timed out"
    case .busy:
      "Another Immersive Audio change is already in progress"
    case .unsupportedPath:
      "Immersive Audio is not supported on this device"
    case .writesDisabled:
      "Immersive Audio writes are disabled for this device profile"
    case .notInImmersion:
      "Immersive Audio can only be changed while Immersion is active"
    case .autoCNCActive(let value):
      "Auto-CNC is active (\(value)); Immersive Audio writes are refused"
    case .invalidTarget(let value):
      "Spatial target value \(value) is not writable (expected Still or Motion)"
    case .invalidPayloadLength(let field, let expected, let actual):
      "\(field): invalid payload length \(actual) (expected \(expected))"
    case .unsupportedSpatialValue(let value):
      "Unsupported spatial value \(value) (expected 0, 1, or 2)"
    case .malformedResponse:
      "Invalid Immersive Audio response"
    case .echoMismatch(let expected, let actual):
      "Immersive Audio echo mismatch: expected [\(hexString(expected))], got [\(hexString(actual))]"
    case .readBackMismatch(let expected, let actual):
      "Immersive Audio read-back mismatch: expected \(expected.label), got \(actual.label)"
    case .protectedFieldChanged(let field, let expected, let actual):
      "Protected live-settings field \(field) changed from \(expected) to \(actual)"
    case .modeChangedUnexpectedly(let expected, let actual):
      "Listening mode changed unexpectedly after Immersive Audio write "
        + "(expected \(expected), got \(actual))"
    case .deviceError(let detail):
      "Device error: \(detail)"
    case .protocolError(let detail):
      "Protocol error: \(detail)"
    case .unexpectedResponse(let detail):
      "Unexpected Immersive Audio response: \(detail)"
    case .failed(let detail):
      "Immersive Audio request failed: \(detail)"
    }
  }

  /// Whether retrying the same target can reasonably succeed once the session
  /// is ready again. Capability refusals and busy/cancelled/not-ready states
  /// are not retryable.
  public var isRetryable: Bool {
    switch self {
    case .notReady, .disconnected, .cancelled, .busy, .unsupportedPath, .writesDisabled,
      .invalidTarget:
      return false
    case .timeout, .notInImmersion, .autoCNCActive, .invalidPayloadLength,
      .unsupportedSpatialValue, .malformedResponse, .echoMismatch, .readBackMismatch,
      .protectedFieldChanged, .modeChangedUnexpectedly, .deviceError, .protocolError,
      .unexpectedResponse, .failed:
      return true
    }
  }

  /// Maps errors thrown by `HeadphoneSession` / `BmapLink` / `BmapCore` /
  /// safety guards without leaking transport types to the app layer.
  public static func map(_ error: Error) -> ImmersiveAudioFailure {
    if let failure = error as? ImmersiveAudioFailure {
      return failure
    }
    if let guardError = error as? AudioModesSettingsWriteGuardError {
      switch guardError {
      case .notInImmersionContext:
        return .notInImmersion
      case .autoCNCActive(let value):
        return .autoCNCActive(value)
      case .unsupportedTargetSpatial(let value):
        return .invalidTarget(value)
      case .protectedFieldChanged(let field, let original, let requested):
        return .protectedFieldChanged(field: field, expected: original, actual: requested)
      }
    }
    if let validationError = error as? SpatialGen1ValidationError {
      switch validationError {
      case .invalidPayloadLength(let length):
        return .invalidPayloadLength(field: "spatial audio", expected: 1, actual: length)
      case .unsupportedSpatialValue(let value):
        return .unsupportedSpatialValue(value)
      default:
        return .unexpectedResponse(validationError.description)
      }
    }
    if let validationError = error as? BmapValidationError {
      switch validationError {
      case .invalidSpatialValue(let value):
        return .invalidTarget(value)
      case .invalidPayloadLength(let field, let expected, let actual):
        return .invalidPayloadLength(field: field, expected: expected, actual: actual)
      default:
        return .failed(validationError.description)
      }
    }
    if let decodeError = error as? BmapDecodeError {
      switch decodeError {
      case .emptyPayload(let field):
        return .invalidPayloadLength(
          field: field, expected: AudioModesSettings.payloadLength, actual: 0)
      case .malformedPayload(_, _, let actual):
        return .invalidPayloadLength(
          field: "audio modes settings", expected: AudioModesSettings.payloadLength, actual: actual)
      case .unexpectedLength(_, _, let actual):
        return .invalidPayloadLength(
          field: "audio modes settings", expected: AudioModesSettings.payloadLength, actual: actual)
      case .unsupportedValue(_, let value):
        return .unsupportedSpatialValue(UInt8(truncatingIfNeeded: value))
      default:
        return .malformedResponse
      }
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
        return .protocolError(detail.description)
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
        return .deviceError(detail.description)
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

/// Result of a read-only Immersive Audio GET on the device's capability path.
public struct ImmersiveAudioReadResult: Equatable, Sendable {
  public let path: ImmersivePath
  public let connectionGeneration: UInt64
  /// Gen 1 `5.15`: decoded spatial setting. Nil on the Gen 2 path.
  public let spatial: SpatialAudioSetting?
  /// Gen 2 `31.10`: complete five-byte tuple (all sibling fields preserved).
  public let liveSettings: AudioModesSettings?
  /// Raw STATUS payload for diagnostics/model truthfulness.
  public let rawPayload: [UInt8]

  public init(
    path: ImmersivePath,
    connectionGeneration: UInt64,
    spatial: SpatialAudioSetting? = nil,
    liveSettings: AudioModesSettings? = nil,
    rawPayload: [UInt8]
  ) {
    self.path = path
    self.connectionGeneration = connectionGeneration
    self.spatial = spatial
    self.liveSettings = liveSettings
    self.rawPayload = rawPayload
  }

  /// Effective spatial value reported by either path.
  public var effectiveSpatial: SpatialAudioSetting? {
    spatial ?? liveSettings?.spatial
  }
}

/// Result of a read-only `31.3` + Immersive resolution (`0xFF` merge).
public struct ImmersiveModeResolution: Equatable, Sendable {
  public let mode: ListeningMode
  public let path: ImmersivePath
  public let connectionGeneration: UInt64
  /// Immersive read for mode 2 / `0xFF` when a supported path exists.
  public let reading: ImmersiveAudioReadResult?
  /// Set only when `31.3 == 0xFF` and the read-only Immersive read yielded a
  /// supported Still (1) or Motion (2). Off/unknown/unsupported/failed reads
  /// leave this nil (never a confirmed preset).
  public let resolvedModifiedSpatial: SpatialAudioSetting?
  /// Read failure for mode 2 / `0xFF` (nil for non-Immersion modes or success).
  public let readFailure: ImmersiveAudioFailure?

  public init(
    mode: ListeningMode,
    path: ImmersivePath,
    connectionGeneration: UInt64,
    reading: ImmersiveAudioReadResult? = nil,
    resolvedModifiedSpatial: SpatialAudioSetting? = nil,
    readFailure: ImmersiveAudioFailure? = nil
  ) {
    self.mode = mode
    self.path = path
    self.connectionGeneration = connectionGeneration
    self.reading = reading
    self.resolvedModifiedSpatial = resolvedModifiedSpatial
    self.readFailure = readFailure
  }

  /// True when the effective mode is Immersion (preset 2, or `0xFF` resolved
  /// to Still/Motion). Failed/off `0xFF` reads are not effective Immersion.
  public var isEffectiveImmersion: Bool {
    switch mode {
    case .immersion:
      return true
    case .liveModified:
      return resolvedModifiedSpatial == .still || resolvedModifiedSpatial == .motion
    default:
      return false
    }
  }

  public var isModifiedImmersion: Bool {
    mode == .liveModified
      && (resolvedModifiedSpatial == .still || resolvedModifiedSpatial == .motion)
  }

  /// Confirmed spatial value when the effective mode is Immersion.
  public var effectiveSpatial: SpatialAudioSetting? {
    switch mode {
    case .immersion:
      return reading?.effectiveSpatial
    case .liveModified:
      return resolvedModifiedSpatial
    default:
      return nil
    }
  }
}

/// Confirmed result of a guarded Still/Motion write.
public struct ImmersiveAudioSetResult: Equatable, Sendable {
  public let target: ImmersiveSpatialTarget
  public let path: ImmersivePath
  public let connectionGeneration: UInt64
  public let initialMode: ListeningMode
  public let modeAfter: ListeningMode
  /// Whether the write started from `31.3 == 0xFF` resolved as modified
  /// Immersion (vs preset index 2).
  public let startedFromLiveModified: Bool
  /// Fresh post-write read-back (contains the confirmed target + siblings).
  public let readingAfter: ImmersiveAudioReadResult?

  public init(
    target: ImmersiveSpatialTarget,
    path: ImmersivePath,
    connectionGeneration: UInt64,
    initialMode: ListeningMode,
    modeAfter: ListeningMode,
    startedFromLiveModified: Bool,
    readingBefore: ImmersiveAudioReadResult? = nil,
    readingAfter: ImmersiveAudioReadResult? = nil
  ) {
    self.target = target
    self.path = path
    self.connectionGeneration = connectionGeneration
    self.initialMode = initialMode
    self.modeAfter = modeAfter
    self.startedFromLiveModified = startedFromLiveModified
    self.readingAfter = readingAfter
    _ = readingBefore
  }

  public var confirmedSpatial: SpatialAudioSetting { target.setting }
}

/// Pure Immersive Audio protocol helper over a single `BmapLink`.
///
/// All methods issue only GETs except `set`, which performs the full guarded
/// read-modify-write sequence inside one `HeadphoneSession.withLink` closure:
/// fresh `31.3` mode check (+ read-only `0xFF` resolution), fresh Immersive
/// read, guarded SETGET with exact echo verification, read-back verification
/// of target + protected siblings, and a post-write `31.3` check. There is no
/// fallback/retry write path, and production code never calls the unsafe
/// `31.10` builder directly.
public struct ImmersiveAudioController: Sendable {
  public let path: ImmersivePath
  /// Effective write capability (`DeviceCapabilities.supportsImmersiveWrites`).
  public let writesEnabled: Bool
  public let connectionGeneration: UInt64
  public let readTimeout: Duration
  public let writeTimeout: Duration

  public init(
    path: ImmersivePath,
    writesEnabled: Bool,
    connectionGeneration: UInt64,
    readTimeout: Duration = .seconds(4),
    writeTimeout: Duration = .seconds(4)
  ) {
    self.path = path
    self.writesEnabled = writesEnabled
    self.connectionGeneration = connectionGeneration
    self.readTimeout = readTimeout
    self.writeTimeout = writeTimeout
  }

  // MARK: - Read

  /// Read-only Immersive read on the configured path. Strictly validates the
  /// payload (never guesses an empty/short/unknown value).
  public func read(using link: BmapLink) async throws -> ImmersiveAudioReadResult {
    switch path {
    case .none:
      throw ImmersiveAudioFailure.unsupportedPath
    case .spatialAudio5_15:
      let response: BmapResponse
      do {
        response = try await link.request(
          BmapRequests.getSpatialGen1(),
          expecting: .status,
          timeout: readTimeout,
          tag: "session.immersive.read.gen1"
        )
      } catch {
        throw ImmersiveAudioFailure.map(error)
      }
      let setting: SpatialAudioSetting
      do {
        // Complete one-byte GET STATUS payload validator: 0/1/2 only.
        setting = try Gen1SpatialValidator.validate(payload: response.payload)
      } catch {
        throw ImmersiveAudioFailure.map(error)
      }
      return ImmersiveAudioReadResult(
        path: path,
        connectionGeneration: connectionGeneration,
        spatial: setting,
        liveSettings: nil,
        rawPayload: response.payload
      )
    case .audioModesSettings31_10:
      let response: BmapResponse
      do {
        response = try await link.request(
          BmapRequests.getLiveSettings(),
          expecting: .status,
          timeout: readTimeout,
          tag: "session.immersive.read.gen2"
        )
      } catch {
        throw ImmersiveAudioFailure.map(error)
      }
      let settings: AudioModesSettings
      do {
        settings = try AudioModesSettings(payload: response.payload)
        guard settings.spatial.isSupported else {
          throw ImmersiveAudioFailure.unsupportedSpatialValue(settings.spatial.rawValue)
        }
      } catch {
        throw ImmersiveAudioFailure.map(error)
      }
      return ImmersiveAudioReadResult(
        path: path,
        connectionGeneration: connectionGeneration,
        spatial: nil,
        liveSettings: settings,
        rawPayload: response.payload
      )
    }
  }

  // MARK: - Resolve current mode (`0xFF` read-only merge)

  /// Performs a fresh read-only `31.3` GET, then a read-only Immersive read
  /// only when the mode is Immersion (2) or live-modified (`0xFF`). Never sends
  /// a SETGET/START.
  public func resolveCurrentMode(using link: BmapLink) async throws -> ImmersiveModeResolution {
    let mode: ListeningMode
    do {
      let response = try await link.request(
        BmapRequests.getCurrentMode(),
        expecting: .status,
        timeout: readTimeout,
        tag: "session.immersive.resolve.mode"
      )
      mode = try ListeningMode.decode(response.payload)
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }

    guard mode == .immersion || mode == .liveModified else {
      return ImmersiveModeResolution(
        mode: mode,
        path: path,
        connectionGeneration: connectionGeneration
      )
    }

    guard path != .none else {
      return ImmersiveModeResolution(
        mode: mode,
        path: path,
        connectionGeneration: connectionGeneration,
        readFailure: .unsupportedPath
      )
    }

    do {
      let reading = try await read(using: link)
      let spatial = reading.effectiveSpatial
      let modifiedSpatial: SpatialAudioSetting?
      if mode == .liveModified {
        switch spatial {
        case .still, .motion:
          modifiedSpatial = spatial
        default:
          modifiedSpatial = nil
        }
      } else {
        modifiedSpatial = nil
      }
      return ImmersiveModeResolution(
        mode: mode,
        path: path,
        connectionGeneration: connectionGeneration,
        reading: reading,
        resolvedModifiedSpatial: modifiedSpatial,
        readFailure: nil
      )
    } catch {
      return ImmersiveModeResolution(
        mode: mode,
        path: path,
        connectionGeneration: connectionGeneration,
        reading: nil,
        resolvedModifiedSpatial: nil,
        readFailure: ImmersiveAudioFailure.map(error)
      )
    }
  }

  // MARK: - Guarded set

  /// Guarded Still/Motion write.
  ///
  /// Sequence (all on the same link / withLink closure):
  /// 1. Fresh `31.3` GET. Refuse `.notInImmersion` unless mode is 2 or `0xFF`.
  /// 2. Fresh Immersive GET. For `0xFF`, refuse unless it resolves to Still or
  ///    Motion (off/unsupported never write).
  /// 3. Path-specific guarded SETGET (Gen 2 validates original tuple + target
  ///    with `AudioModesSettingsWriteGuard`, refuses autoCNC active and any
  ///    sibling mutation), expecting exact echo.
  /// 4. Read back, verify target spatial and (Gen 2) every protected sibling
  ///    byte exactly equals the pre-write tuple (ANC unchanged, autoCNC still 0).
  /// 5. Re-read `31.3` and verify Immersion stayed effective: on Gen 2 preset
  ///    2 must remain 2; on Gen 1 preset 2 may stay 2 or detach to `0xFF`
  ///    (observed on hardware, read-back already confirmed Still/Motion so it
  ///    resolves as modified Immersion); `0xFF` may remain `0xFF` or become 2.
  ///    Any other mode change fails with no retry/fallback write.
  ///
  /// Any failure throws a typed `ImmersiveAudioFailure`; no fallback write is
  /// attempted.
  public func set(
    _ target: ImmersiveSpatialTarget,
    using link: BmapLink
  ) async throws -> ImmersiveAudioSetResult {
    guard path != .none else {
      throw ImmersiveAudioFailure.unsupportedPath
    }
    guard writesEnabled else {
      throw ImmersiveAudioFailure.writesDisabled
    }

    let initialMode: ListeningMode
    do {
      initialMode = try await readMode(using: link, tag: "session.immersive.set.mode")
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }

    let startedFromLiveModified: Bool
    switch initialMode {
    case .immersion:
      startedFromLiveModified = false
    case .liveModified:
      startedFromLiveModified = true
    default:
      throw ImmersiveAudioFailure.notInImmersion
    }

    let readingBefore: ImmersiveAudioReadResult
    do {
      readingBefore = try await read(using: link)
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }

    let originalSpatial = readingBefore.effectiveSpatial
    if startedFromLiveModified {
      // 0xFF is only effective Immersion when the read-only Immersive read
      // yielded supported Still/Motion. Off/unknown/unsupported never writes.
      guard originalSpatial == .still || originalSpatial == .motion else {
        throw ImmersiveAudioFailure.notInImmersion
      }
    }

    switch path {
    case .spatialAudio5_15:
      return try await setGen1(
        target,
        using: link,
        initialMode: initialMode,
        startedFromLiveModified: startedFromLiveModified,
        readingBefore: readingBefore
      )
    case .audioModesSettings31_10:
      return try await setGen2(
        target,
        using: link,
        initialMode: initialMode,
        startedFromLiveModified: startedFromLiveModified,
        readingBefore: readingBefore
      )
    case .none:
      throw ImmersiveAudioFailure.unsupportedPath
    }
  }

  private func setGen1(
    _ target: ImmersiveSpatialTarget,
    using link: BmapLink,
    initialMode: ListeningMode,
    startedFromLiveModified: Bool,
    readingBefore: ImmersiveAudioReadResult
  ) async throws -> ImmersiveAudioSetResult {
    let packet: BmapPacket
    do {
      // Validated five-byte 5.15 SETGET (`[05 0F 02 01 spatial]`).
      packet = try BmapRequests.setGetSpatialGen1(target.setting)
      _ = try Gen1SpatialValidator.validate(packet: packet)
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }

    do {
      let response = try await link.request(
        packet,
        expecting: .setGet(echo: [target.setting.rawValue]),
        timeout: writeTimeout,
        tag: "session.immersive.set.gen1"
      )
      guard response.payload == [target.setting.rawValue] else {
        throw ImmersiveAudioFailure.echoMismatch(
          expected: [target.setting.rawValue], actual: response.payload)
      }
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }

    let readingAfter: ImmersiveAudioReadResult
    do {
      readingAfter = try await read(using: link)
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }
    guard let actual = readingAfter.spatial else {
      throw ImmersiveAudioFailure.malformedResponse
    }
    guard actual == target.setting else {
      throw ImmersiveAudioFailure.readBackMismatch(
        expected: target.setting, actual: actual)
    }

    let modeAfter: ListeningMode
    do {
      modeAfter = try await readMode(using: link, tag: "session.immersive.set.modeAfter")
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }
    try verifyPostWriteMode(
      startedFromLiveModified: startedFromLiveModified,
      modeAfter: modeAfter,
      allowPresetDetachToLiveModified: true
    )

    return ImmersiveAudioSetResult(
      target: target,
      path: path,
      connectionGeneration: connectionGeneration,
      initialMode: initialMode,
      modeAfter: modeAfter,
      startedFromLiveModified: startedFromLiveModified,
      readingBefore: readingBefore,
      readingAfter: readingAfter
    )
  }

  private func setGen2(
    _ target: ImmersiveSpatialTarget,
    using link: BmapLink,
    initialMode: ListeningMode,
    startedFromLiveModified: Bool,
    readingBefore: ImmersiveAudioReadResult
  ) async throws -> ImmersiveAudioSetResult {
    guard let original = readingBefore.liveSettings else {
      throw ImmersiveAudioFailure.malformedResponse
    }

    let validatedTarget: AudioModesSettings
    let packet: BmapPacket
    do {
      let candidate = try original.replacingSpatial(target.setting)
      validatedTarget = try AudioModesSettingsWriteGuard.validate(
        original: original,
        target: candidate,
        immersionActive: true
      )
      packet = try AudioModesSettingsWriteGuard.setGetRequest(
        original: original,
        target: candidate,
        immersionActive: true
      )
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }

    do {
      let response = try await link.request(
        packet,
        expecting: .setGet(echo: validatedTarget.payload),
        timeout: writeTimeout,
        tag: "session.immersive.set.gen2"
      )
      guard response.payload == validatedTarget.payload else {
        throw ImmersiveAudioFailure.echoMismatch(
          expected: validatedTarget.payload, actual: response.payload)
      }
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }

    let readingAfter: ImmersiveAudioReadResult
    do {
      readingAfter = try await read(using: link)
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }
    guard let after = readingAfter.liveSettings else {
      throw ImmersiveAudioFailure.malformedResponse
    }
    try verifyProtectedFields(original: original, actual: after)
    guard after.spatial == target.setting else {
      throw ImmersiveAudioFailure.readBackMismatch(
        expected: target.setting, actual: after.spatial)
    }

    let modeAfter: ListeningMode
    do {
      modeAfter = try await readMode(using: link, tag: "session.immersive.set.modeAfter")
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }
    try verifyPostWriteMode(
      startedFromLiveModified: startedFromLiveModified,
      modeAfter: modeAfter,
      allowPresetDetachToLiveModified: false
    )

    return ImmersiveAudioSetResult(
      target: target,
      path: path,
      connectionGeneration: connectionGeneration,
      initialMode: initialMode,
      modeAfter: modeAfter,
      startedFromLiveModified: startedFromLiveModified,
      readingBefore: readingBefore,
      readingAfter: readingAfter
    )
  }

  private func verifyProtectedFields(
    original: AudioModesSettings,
    actual: AudioModesSettings
  ) throws {
    guard actual.cnc == original.cnc else {
      throw ImmersiveAudioFailure.protectedFieldChanged(
        field: "cnc", expected: original.cnc, actual: actual.cnc)
    }
    guard actual.autoCNC == original.autoCNC else {
      throw ImmersiveAudioFailure.protectedFieldChanged(
        field: "autoCNC", expected: original.autoCNC, actual: actual.autoCNC)
    }
    guard actual.windBlock == original.windBlock else {
      throw ImmersiveAudioFailure.protectedFieldChanged(
        field: "windBlock", expected: original.windBlock, actual: actual.windBlock)
    }
    guard actual.anc == original.anc else {
      throw ImmersiveAudioFailure.protectedFieldChanged(
        field: "anc", expected: original.anc, actual: actual.anc)
    }
  }

  private func verifyPostWriteMode(
    startedFromLiveModified: Bool,
    modeAfter: ListeningMode,
    allowPresetDetachToLiveModified: Bool
  ) throws {
    if startedFromLiveModified {
      // Starting from resolved 0xFF: staying 0xFF (still resolves via the
      // verified read-back target) or becoming preset Immersion (2) is
      // acceptable only when Immersion remains effective. The read-back step
      // already verified target spatial.
      switch modeAfter {
      case .liveModified, .immersion:
        return
      default:
        throw ImmersiveAudioFailure.modeChangedUnexpectedly(
          expected: .liveModified, actual: modeAfter)
      }
    } else {
      // Starting from preset Immersion (2): staying 2 is the normal Gen 2
      // expectation. On real Gen 1 hardware (firmware 1.6.7+g6ebabd2),
      // changing 5.15 while Immersion is active detaches the saved preset to
      // 0xFF; the verified read-back spatial (Still/Motion) still resolves as
      // modified Immersion, so accept that documented Gen 1 transition. Any
      // other mode change is an error (no retry/fallback).
      if modeAfter == .immersion {
        return
      }
      if allowPresetDetachToLiveModified && modeAfter == .liveModified {
        return
      }
      throw ImmersiveAudioFailure.modeChangedUnexpectedly(
        expected: .immersion, actual: modeAfter)
    }
  }

  private func readMode(using link: BmapLink, tag: String) async throws -> ListeningMode {
    let response = try await link.request(
      BmapRequests.getCurrentMode(),
      expecting: .status,
      timeout: readTimeout,
      tag: tag
    )
    return try ListeningMode.decode(response.payload)
  }
}

// MARK: - App read model

/// Effective Immersive Audio state maintained by `AppModel`.
public enum ImmersiveEffectiveState: Equatable, Sendable {
  /// No active/confirmed Immersion state (non-Immersion mode or unresolved 0xFF).
  case none
  /// Preset Immersion (31.3 == 2) with a confirmed spatial read (`off` allowed).
  case presetImmersion(SpatialAudioSetting)
  /// Preset Immersion (31.3 == 2) but no Immersive read yet / read failed /
  /// unsupported path; UI shows a disabled/unavailable state.
  case presetImmersionUnresolved
  /// Live-modified `0xFF` resolved read-only to Immersion Still/Motion.
  case modifiedImmersion(SpatialAudioSetting)
}

/// A failed Immersive Audio set with the target needed for Retry.
public struct ImmersiveAudioSetFailure: Equatable, Sendable {
  public let target: ImmersiveSpatialTarget
  public let failure: ImmersiveAudioFailure
  public let isRetryable: Bool

  public init(target: ImmersiveSpatialTarget, failure: ImmersiveAudioFailure) {
    self.target = target
    self.failure = failure
    self.isRetryable = failure.isRetryable
  }
}

/// UI/read model for Immersive Audio (QC-14), analogous to `BatteryStatus` and
/// `ListeningModeStatus`.
public struct ImmersiveAudioStatus: Equatable, Sendable {
  /// Resolved Immersive path for the current device (nil before ready/cleared).
  public let path: ImmersivePath?
  /// Effective write capability (`DeviceCapabilities.supportsImmersiveWrites`).
  public let writesEnabled: Bool
  public let effectiveState: ImmersiveEffectiveState
  public let reading: ImmersiveAudioReadResult?
  public let lastUpdated: Date?
  public let isStale: Bool
  /// Last read/resolution failure (for preset Immersion read failures).
  public let failure: ImmersiveAudioFailure?
  public let pendingTarget: ImmersiveSpatialTarget?
  public let isSetting: Bool
  public let setFailure: ImmersiveAudioSetFailure?

  public init(
    path: ImmersivePath? = nil,
    writesEnabled: Bool = false,
    effectiveState: ImmersiveEffectiveState = .none,
    reading: ImmersiveAudioReadResult? = nil,
    lastUpdated: Date? = nil,
    isStale: Bool = true,
    failure: ImmersiveAudioFailure? = nil,
    pendingTarget: ImmersiveSpatialTarget? = nil,
    isSetting: Bool = false,
    setFailure: ImmersiveAudioSetFailure? = nil
  ) {
    self.path = path
    self.writesEnabled = writesEnabled
    self.effectiveState = effectiveState
    self.reading = reading
    self.lastUpdated = lastUpdated
    self.isStale = isStale
    self.failure = failure
    self.pendingTarget = pendingTarget
    self.isSetting = isSetting
    self.setFailure = setFailure
  }

  public static let empty = ImmersiveAudioStatus()

  public var isEmpty: Bool {
    effectiveState == .none && reading == nil && lastUpdated == nil && failure == nil
      && pendingTarget == nil && !isSetting && setFailure == nil
  }

  /// Confirmed spatial setting for the effective Immersion state, if any.
  public var confirmedSpatial: SpatialAudioSetting? {
    switch effectiveState {
    case .presetImmersion(let setting), .modifiedImmersion(let setting):
      return setting
    case .none, .presetImmersionUnresolved:
      return nil
    }
  }

  public var isEffectiveImmersion: Bool {
    switch effectiveState {
    case .presetImmersion, .presetImmersionUnresolved, .modifiedImmersion:
      return true
    case .none:
      return false
    }
  }

  public var isModifiedImmersion: Bool {
    if case .modifiedImmersion = effectiveState { return true }
    return false
  }

  public func updatingCapabilities(path: ImmersivePath?, writesEnabled: Bool)
    -> ImmersiveAudioStatus
  {
    ImmersiveAudioStatus(
      path: path,
      writesEnabled: writesEnabled,
      effectiveState: effectiveState,
      reading: reading,
      lastUpdated: lastUpdated,
      isStale: isStale,
      failure: failure,
      pendingTarget: pendingTarget,
      isSetting: isSetting,
      setFailure: setFailure
    )
  }

  /// Keeps the last confirmed reading/timestamp while marking it not current
  /// and cancelling pending/error UI (disconnect/reconnect/state change).
  public func markedStale(failure newFailure: ImmersiveAudioFailure? = nil)
    -> ImmersiveAudioStatus
  {
    ImmersiveAudioStatus(
      path: path,
      writesEnabled: writesEnabled,
      effectiveState: effectiveState,
      reading: reading,
      lastUpdated: lastUpdated,
      isStale: true,
      failure: newFailure,
      pendingTarget: nil,
      isSetting: false,
      setFailure: nil
    )
  }

  /// Clears the last known state (product change) and pending/error UI.
  public func cleared() -> ImmersiveAudioStatus {
    ImmersiveAudioStatus()
  }
}
