import BmapCore
import Foundation

/// Why the session cannot currently connect for an environment/adapter reason.
///
/// `.unavailable` is used for conditions the user or operating system must
/// resolve (Bluetooth off/unauthorized/unsupported, or no headphones found),
/// while `.failed` is used for protocol/device failures that automatic retries
/// cannot fix.
public enum UnavailableReason: Equatable, Sendable, CustomStringConvertible {
  case bluetoothOff
  case bluetoothUnauthorized
  case bluetoothUnsupported
  case bluetoothUnavailable(String)
  case headphonesNotFound
  case timedOut(operation: String)

  public var description: String {
    switch self {
    case .bluetoothOff:
      "Bluetooth is powered off"
    case .bluetoothUnauthorized:
      "Bluetooth access is not authorized"
    case .bluetoothUnsupported:
      "Bluetooth Low Energy is unsupported"
    case .bluetoothUnavailable(let detail):
      "Bluetooth is unavailable: \(detail)"
    case .headphonesNotFound:
      "No compatible headphones were found"
    case .timedOut(let operation):
      "Timed out during \(operation)"
    }
  }
}

/// Why the session entered `.failed`.
public enum SessionFailureReason: Equatable, Sendable, CustomStringConvertible {
  case connectionFailed(String)
  case capabilityProbeFailed(String)
  case protocolViolation(String)
  case unexpected(String)
  case classicFallback(ClassicFallbackFailure)

  public var description: String {
    switch self {
    case .connectionFailed(let detail):
      "Connection failed: \(detail)"
    case .capabilityProbeFailed(let detail):
      "Capability probe failed: \(detail)"
    case .protocolViolation(let detail):
      "Protocol violation: \(detail)"
    case .unexpected(let detail):
      "Unexpected failure: \(detail)"
    case .classicFallback(let failure):
      "Classic fallback failed: \(failure)"
    }
  }
}

/// Typed state exposed by `HeadphoneSession`.
///
/// The state machine is deliberately UI-independent; the app layer mirrors the
/// snapshot/async stream into `@Observable` model state.
public enum SessionState: Equatable, Sendable, CustomStringConvertible {
  /// No active session: initial state, after idle release, deactivation,
  /// manual disconnect, or shutdown.
  case idle
  /// A connection attempt (including read-only capability probing) is in flight.
  case connecting
  /// Connected, identity verified, and capabilities resolved.
  case ready(DeviceInfo)
  /// Waiting for or performing an automatic reconnect. `attempt` starts at 1
  /// for the immediate fresh retry after a drop and increments for backoff
  /// retries.
  case reconnecting(attempt: Int)
  /// Environment/adapter/peripheral availability problem; automatic retries
  /// are stopped until `retryNow()`/`activate()`/`panelDidOpen()`.
  case unavailable(UnavailableReason)
  /// Protocol or capability failure; automatic retries are stopped.
  case failed(SessionFailureReason)

  public var description: String {
    switch self {
    case .idle:
      "idle"
    case .connecting:
      "connecting"
    case .ready(let info):
      "ready(\(info))"
    case .reconnecting(let attempt):
      "reconnecting(attempt: \(attempt))"
    case .unavailable(let reason):
      "unavailable(\(reason))"
    case .failed(let reason):
      "failed(\(reason))"
    }
  }
}

/// Typed errors recorded in `HeadphoneSession.lastError` and thrown by session
/// helpers. Identifiers/details in associated strings are redacted before
/// logging (never put into `DeviceInfo` log lines).
public enum SessionError: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
  case bluetoothOff
  case bluetoothUnauthorized
  case bluetoothUnsupported
  case bluetoothUnavailable(String)
  case headphonesNotFound
  case timeout(operation: String)
  case cancelled
  case connectionFailed(String)
  case transportClosed
  case transportFailure(String)
  case capabilityProbeFailed(String)
  case protocolError(BmapResponseError)
  case notReady
  case unexpected(String)
  case classicFallbackFailed(ClassicFallbackFailure)

  public var errorDescription: String? { description }

  public var description: String {
    switch self {
    case .bluetoothOff:
      "Bluetooth is powered off"
    case .bluetoothUnauthorized:
      "Bluetooth access is not authorized"
    case .bluetoothUnsupported:
      "Bluetooth Low Energy is unsupported"
    case .bluetoothUnavailable(let detail):
      "Bluetooth is unavailable: \(detail)"
    case .headphonesNotFound:
      "No compatible headphones were found"
    case .timeout(let operation):
      "Timed out during \(operation)"
    case .cancelled:
      "Connection attempt was cancelled"
    case .connectionFailed(let detail):
      "Connection failed: \(detail)"
    case .transportClosed:
      "Transport closed unexpectedly"
    case .transportFailure(let detail):
      "Transport failure: \(detail)"
    case .capabilityProbeFailed(let detail):
      "Capability probe failed: \(detail)"
    case .protocolError(let detail):
      "BMAP protocol error: \(detail)"
    case .notReady:
      "Headphone session is not ready"
    case .unexpected(let detail):
      "Unexpected session failure: \(detail)"
    case .classicFallbackFailed(let failure):
      "Classic RFCOMM fallback failed: \(failure)"
    }
  }
}

/// Point-in-time snapshot of the session's public read model.
public struct SessionSnapshot: Equatable, Sendable {
  public let state: SessionState
  public let deviceInfo: DeviceInfo?
  public let capabilities: DeviceCapabilities?
  public let lastError: SessionError?
  /// Monotonic generation of the currently attached link/connection (`0` when
  /// no link is attached). Battery pushes/results carry the same generation so
  /// stale link data can be ignored after reconnect.
  public let connectionGeneration: UInt64
  /// Session-scoped `4.12` route-source capability for the current connection
  /// generation (QC-17). Starts from the product profile (usually `.unknown`),
  /// becomes `.supported` after a matching route reply or `.unsupported` when
  /// firmware answers `FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported`,
  /// and resets on reconnect/product change.
  public let audioSourceRoutingCapability: RoutingCapability
  /// Pairing state machine snapshot for the current connection generation
  /// (QC-18). Cleared/reset on reconnect; disconnect/shutdown never leaves a
  /// stale pairing stage active.
  public let pairingStatus: PairingStatus
  /// Last Classic RFCOMM fallback failure observed for the current attempt
  /// (QC-24). Cleared on the next fresh activation or successful connect.
  public let lastFallbackFailure: ClassicFallbackFailure?

  public init(
    state: SessionState,
    deviceInfo: DeviceInfo?,
    capabilities: DeviceCapabilities?,
    lastError: SessionError?,
    connectionGeneration: UInt64 = 0,
    audioSourceRoutingCapability: RoutingCapability = .unknown,
    pairingStatus: PairingStatus = .initial,
    lastFallbackFailure: ClassicFallbackFailure? = nil
  ) {
    self.state = state
    self.deviceInfo = deviceInfo
    self.capabilities = capabilities
    self.lastError = lastError
    self.connectionGeneration = connectionGeneration
    self.audioSourceRoutingCapability = audioSourceRoutingCapability
    self.pairingStatus = pairingStatus
    self.lastFallbackFailure = lastFallbackFailure
  }

  /// Active transport kind derived from the ready link's redacted diagnostics.
  public var transportKind: TransportKind {
    guard deviceInfo != nil else { return .unknown }
    return TransportKind(transport: deviceInfo?.diagnostics.transport)
  }
}
