import BmapCore
import BmapLink
import Foundation

/// Pairing operation kind (QC-18): `4.8` START `[1]`, START `[0]`, or the
/// read-only `4.8` GET state read-back.
public enum PairingOperation: String, Equatable, Sendable, CaseIterable,
  CustomStringConvertible
{
  case start
  case cancel
  case refresh

  public var description: String { rawValue }
}

/// Session-scoped `4.8` pairing capability for the current connection
/// generation. Starts from the product capability profile and becomes
/// `.unsupported` when firmware rejects `4.8` with `FuncNotSupported`,
/// `OpNotSupported`, or `FBlockNotSupported`. Resets on reconnect/product
/// change.
public enum PairingCapability: String, Equatable, Sendable, CaseIterable {
  case unknown
  case supported
  case unsupported
}

/// Why a pairing command was accepted (or timed out) without confirming the
/// requested `4.8` phase. Never treated as success.
public enum PairingUnconfirmed: Equatable, Sendable, CustomStringConvertible {
  /// Start was sent but bounded `4.8` GET read-backs never reported the
  /// pairing phase.
  case startNotConfirmed(lastObserved: PairingPhase?)
  /// Cancel was sent but bounded `4.8` GET read-backs never reported idle.
  case cancelNotConfirmed(lastObserved: PairingPhase?)
  /// A RESULT/STATUS/read-back reported a valid but unexpected phase.
  case unexpectedPhase(expected: PairingPhase, observed: PairingPhase)
  /// A START RESULT carried an unexpected confirmation byte (expected `1`).
  case unexpectedConfirmation(expected: UInt8, observed: UInt8?)

  public var description: String {
    switch self {
    case .startNotConfirmed(let lastObserved):
      "Pairing mode was not confirmed (last observed \(lastObserved.map(\.description) ?? "unknown"))"
    case .cancelNotConfirmed(let lastObserved):
      "Pairing mode stop was not confirmed (last observed \(lastObserved.map(\.description) ?? "unknown"))"
    case .unexpectedPhase(let expected, let observed):
      "Expected pairing phase \(expected) but headphones reported \(observed)"
    case .unexpectedConfirmation(let expected, let observed):
      "Expected pairing confirmation \(expected) but received \(observed.map(String.init) ?? "none")"
    }
  }
}

/// Typed failures for the QC-18 pairing state machine. Unsupported, rejected,
/// unconfirmed, timeout, malformed, and disconnected cases stay distinct so
/// the UI can show actionable copy for each.
public enum PairingFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case busy
  case cancelled
  case disconnected
  case timeout(PairingOperation)
  case unsupported
  case rejected(String)
  case unconfirmed(PairingUnconfirmed)
  case malformedResponse
  case deviceError(String)
  case protocolError(String)
  case unexpectedResponse(String)
  case failed(String)

  public var description: String {
    switch self {
    case .notReady:
      "Headphone session is not ready"
    case .busy:
      "Another pairing operation is already in progress"
    case .cancelled:
      "Pairing operation was cancelled"
    case .disconnected:
      "Connection closed before the pairing operation completed"
    case .timeout(let operation):
      "Pairing \(operation) timed out"
    case .unsupported:
      "Pairing mode is not supported on this device"
    case .rejected(let detail):
      "Headphones rejected the pairing request: \(detail)"
    case .unconfirmed(let reason):
      reason.description
    case .malformedResponse:
      "Invalid pairing response"
    case .deviceError(let detail):
      "Pairing device error: \(detail)"
    case .protocolError(let detail):
      "Pairing protocol error: \(detail)"
    case .unexpectedResponse(let detail):
      "Unexpected pairing response: \(detail)"
    case .failed(let detail):
      "Pairing failed: \(detail)"
    }
  }

  public var isUnsupported: Bool {
    if case .unsupported = self { return true }
    return false
  }

  public var isRetryable: Bool {
    switch self {
    case .notReady, .busy, .cancelled, .disconnected, .unsupported:
      false
    case .timeout, .rejected, .unconfirmed, .malformedResponse, .deviceError,
      .protocolError, .unexpectedResponse, .failed:
      true
    }
  }

  public static func map(_ error: Error, operation: PairingOperation) -> PairingFailure {
    if let failure = error as? PairingFailure {
      return failure
    }
    if error is CancellationError {
      return .cancelled
    }
    if let linkError = error as? BmapLinkError {
      switch linkError {
      case .timeout:
        return .timeout(operation)
      case .cancelled:
        return .cancelled
      case .notConnected, .transportClosed:
        return .disconnected
      case .protocolError(let detail):
        switch detail.code.protocolErrorKind {
        case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
          return .unsupported
        default:
          return .rejected(detail.description)
        }
      case .malformedResponse:
        return .malformedResponse
      case .unexpectedResponse(let response):
        return .unexpectedResponse(
          "\(response.address) \(response.operator) payload=[\(hexString(response.payload))]")
      case .transportFailure(let detail):
        return .failed(detail)
      case .unconfirmed:
        return .unexpectedResponse("confirmation mismatch")
      case .invalidRequest(let detail):
        return .failed(detail)
      }
    }
    if let sessionError = error as? SessionError {
      switch sessionError {
      case .notReady:
        return .notReady
      case .cancelled:
        return .cancelled
      case .transportClosed, .transportFailure:
        return .disconnected
      case .timeout:
        return .timeout(operation)
      case .protocolError(let detail):
        switch detail.code.protocolErrorKind {
        case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
          return .unsupported
        default:
          return .rejected(detail.description)
        }
      default:
        return .failed(sessionError.description)
      }
    }
    if error is BmapDecodeError || error is BmapValidationError || error is BmapPacketError {
      return .malformedResponse
    }
    return .failed(String(describing: error))
  }
}

/// State machine stage for QC-18 pairing.
public enum PairingStage: Equatable, Sendable, CustomStringConvertible {
  case idle
  case starting
  case pairing
  case canceling
  case failed(PairingFailure)
  case unsupported

  public var isActive: Bool {
    switch self {
    case .starting, .pairing, .canceling: true
    case .idle, .failed, .unsupported: false
    }
  }

  public var isBusy: Bool {
    switch self {
    case .starting, .canceling: true
    default: false
    }
  }

  public var isFailed: Bool {
    if case .failed = self { return true }
    return false
  }

  public var description: String {
    switch self {
    case .idle: "idle"
    case .starting: "starting"
    case .pairing: "pairing"
    case .canceling: "canceling"
    case .failed(let failure): "failed(\(failure))"
    case .unsupported: "unsupported"
    }
  }
}

/// Snapshot of the pairing state machine. `confirmedPhase` is only updated
/// from a confirmed `4.8` RESULT/STATUS, GET read-back, or unsolicited `4.8`
/// STATUS push on the current connection generation. Disconnect/shutdown
/// clears it so an old pairing state is never presented as active.
public struct PairingStatus: Equatable, Sendable {
  public let stage: PairingStage
  public let confirmedPhase: PairingPhase?
  public let lastUpdated: Date?
  public let lastConfirmedAt: Date?
  public let pairingStartedAt: Date?
  public let failure: PairingFailure?
  public let failedOperation: PairingOperation?
  public let connectionGeneration: UInt64
  public let capability: PairingCapability

  public init(
    stage: PairingStage = .idle,
    confirmedPhase: PairingPhase? = nil,
    lastUpdated: Date? = nil,
    lastConfirmedAt: Date? = nil,
    pairingStartedAt: Date? = nil,
    failure: PairingFailure? = nil,
    failedOperation: PairingOperation? = nil,
    connectionGeneration: UInt64 = 0,
    capability: PairingCapability = .unknown
  ) {
    self.stage = stage
    self.confirmedPhase = confirmedPhase
    self.lastUpdated = lastUpdated
    self.lastConfirmedAt = lastConfirmedAt
    self.pairingStartedAt = pairingStartedAt
    self.failure = failure
    self.failedOperation = failedOperation
    self.connectionGeneration = connectionGeneration
    self.capability = capability
  }

  public static let initial = PairingStatus()

  public var isPairingActive: Bool { stage == .pairing }
  public var isBusy: Bool { stage.isBusy }
  public var isFailed: Bool { stage.isFailed }
  public var isUnsupported: Bool {
    stage == .unsupported || capability == .unsupported
  }
  public var isRetryableFailure: Bool {
    guard case .failed(let failure) = stage else { return false }
    return failure.isRetryable
  }

  func with(stage: PairingStage) -> PairingStatus {
    PairingStatus(
      stage: stage,
      confirmedPhase: confirmedPhase,
      lastUpdated: lastUpdated,
      lastConfirmedAt: lastConfirmedAt,
      pairingStartedAt: pairingStartedAt,
      failure: failure,
      failedOperation: failedOperation,
      connectionGeneration: connectionGeneration,
      capability: capability
    )
  }
}

/// Confirmation path that established a pairing transition.
public enum PairingConfirmation: Equatable, Sendable {
  case result
  case status
  case readback
  case alreadyPairing
  case notPairing
}

public enum PairingOutcome: Equatable, Sendable {
  case pairingStarted
  case pairingStopped
  case alreadyPairing
  case notPairing
}

public struct PairingOperationResult: Equatable, Sendable {
  public let operation: PairingOperation
  public let outcome: PairingOutcome
  public let phase: PairingPhase
  public let confirmation: PairingConfirmation?
  public let connectionGeneration: UInt64
  public let status: PairingStatus

  public init(
    operation: PairingOperation,
    outcome: PairingOutcome,
    phase: PairingPhase,
    confirmation: PairingConfirmation?,
    connectionGeneration: UInt64,
    status: PairingStatus
  ) {
    self.operation = operation
    self.outcome = outcome
    self.phase = phase
    self.confirmation = confirmation
    self.connectionGeneration = connectionGeneration
    self.status = status
  }
}

public struct PairingReadResult: Equatable, Sendable {
  public let phase: PairingPhase
  public let confirmationByte: UInt8?
  public let rawPayload: [UInt8]
  public let connectionGeneration: UInt64
  public let status: PairingStatus

  public init(
    phase: PairingPhase,
    confirmationByte: UInt8?,
    rawPayload: [UInt8],
    connectionGeneration: UInt64,
    status: PairingStatus
  ) {
    self.phase = phase
    self.confirmationByte = confirmationByte
    self.rawPayload = rawPayload
    self.connectionGeneration = connectionGeneration
    self.status = status
  }
}

/// Hook emitted when pairing may have changed the remembered/active source
/// set. The app runs its existing read-only Audio Sources refresh in response;
/// it never writes to routing/connect/pairing as a side effect.
public enum PairingSourceRefreshTrigger: Equatable, Sendable {
  case pairingModeStarted
  case pairingModeEnded
}

/// Pairing state/progress events for the app and future automation hooks.
public struct PairingEvent: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case statusChanged(PairingStatus)
    case phaseChanged(from: PairingPhase?, to: PairingPhase)
    case confirmed(operation: PairingOperation, phase: PairingPhase, confirmation: PairingConfirmation)
    case failed(operation: PairingOperation?, failure: PairingFailure)
    case cancelled(operation: PairingOperation)
    case sourcesMayHaveChanged(PairingSourceRefreshTrigger)
  }

  public let connectionGeneration: UInt64
  public let kind: Kind

  public init(connectionGeneration: UInt64, kind: Kind) {
    self.connectionGeneration = connectionGeneration
    self.kind = kind
  }
}

/// Thread-safe cancellation/lifecycle marker for one in-flight pairing
/// operation. Session teardown sets it so polling stops at the next check
/// without sending any additional `4.8` START.
final class PairingOperationHandle: @unchecked Sendable {
  let id: UUID
  let operation: PairingOperation
  private let lock = NSLock()
  private var cancelled = false

  init(operation: PairingOperation) {
    self.id = UUID()
    self.operation = operation
  }

  func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
  }

  var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }
}

enum PairingOperationBegin: Sendable {
  case proceed(PairingOperationHandle)
  case completed(PairingOperationResult)
}

/// Foundation-only pairing state machine (QC-18) over `BmapLink`.
///
/// Writes are limited to `4.8` START `[0x01]` (enter pairing) and `[0x00]`
/// (cancel). Reads are `4.8` GET expecting STATUS `[state]`. A START RESULT
/// `[state, 1]` confirms immediately; a timeout/PROCESSING-only reply is
/// followed by bounded read-only `4.8` GET polling. No other register,
/// plain SET/SETGET, or `4.1`/`4.2`/`4.12` command is ever sent here.
actor PairingController {
  private let configuration: SessionConfiguration
  private let clock: any BmapClock
  private let now: @Sendable () -> Date
  private let eventContinuation: AsyncStream<PairingEvent>.Continuation
  nonisolated let events: AsyncStream<PairingEvent>

  private var status: PairingStatus = .initial
  private var activeHandle: PairingOperationHandle?
  private var priorStatus: PairingStatus?
  private var streamFinished = false

  init(
    configuration: SessionConfiguration = SessionConfiguration(),
    clock: any BmapClock = BmapSystemClock(),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.configuration = configuration
    self.clock = clock
    self.now = now
    let (stream, continuation) = AsyncStream<PairingEvent>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.events = stream
    self.eventContinuation = continuation
  }

  deinit {
    eventContinuation.finish()
  }

  func finish() {
    guard !streamFinished else { return }
    streamFinished = true
    eventContinuation.finish()
  }

  func currentStatus() -> PairingStatus {
    status
  }

  // MARK: - Lifecycle

  /// Resets pairing state for a fresh connection generation. Pairing is a
  /// transient mode; reconnect does not inherit an old confirmed phase.
  func resetForReady(generation: UInt64, pairingSupported: Bool) -> PairingStatus {
    activeHandle?.cancel()
    activeHandle = nil
    priorStatus = nil
    let capability: PairingCapability = pairingSupported ? .supported : .unsupported
    let newStatus = PairingStatus(
      stage: pairingSupported ? .idle : .unsupported,
      confirmedPhase: nil,
      lastUpdated: now(),
      lastConfirmedAt: nil,
      pairingStartedAt: nil,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: capability
    )
    status = newStatus
    emit(.statusChanged(newStatus))
    return newStatus
  }

  /// Stops any active pairing state on disconnect/deactivate/shutdown. A
  /// pairing/starting/canceling state becomes a distinct `.failed(disconnected)`
  /// so the UI never pretends pairing is still active; idle stays idle and
  /// unsupported stays unsupported with a cleared confirmed phase.
  func markUnavailable(reason: PairingFailure = .disconnected) -> PairingStatus {
    let hadActiveState = activeHandle != nil || status.stage.isActive
    let hadPairingPhase = status.confirmedPhase == .pairing
    activeHandle?.cancel()
    activeHandle = nil
    priorStatus = nil
    let newStage: PairingStage
    let newFailure: PairingFailure?
    let newFailedOperation: PairingOperation?
    if status.stage == .unsupported {
      newStage = .unsupported
      newFailure = nil
      newFailedOperation = nil
    } else if hadActiveState || hadPairingPhase {
      newStage = .failed(reason)
      newFailure = reason
      newFailedOperation = nil
    } else if status.stage.isFailed {
      newStage = .failed(reason)
      newFailure = reason
      newFailedOperation = nil
    } else {
      newStage = .idle
      newFailure = nil
      newFailedOperation = nil
    }
    let newStatus = PairingStatus(
      stage: newStage,
      confirmedPhase: nil,
      lastUpdated: now(),
      lastConfirmedAt: nil,
      pairingStartedAt: nil,
      failure: newFailure,
      failedOperation: newFailedOperation,
      connectionGeneration: status.connectionGeneration,
      capability: status.capability == .unsupported ? .unsupported : status.capability
    )
    let changed = newStatus != status
    status = newStatus
    if changed {
      emit(.statusChanged(newStatus))
      if let newFailure {
        emit(.failed(operation: nil, failure: newFailure))
      }
    }
    return newStatus
  }

  /// Applies a validated unsolicited `4.8` STATUS push when no operation owns
  /// the state machine. Used for live pairing state transitions.
  func applyObservedPhase(_ phase: PairingPhase, generation: UInt64) -> PairingStatus {
    guard activeHandle == nil else { return status }
    guard status.capability != .unsupported, status.stage != .unsupported else {
      return status
    }
    guard status.connectionGeneration == generation else { return status }
    guard phase == .idle || phase == .pairing else { return status }
    let previous = status.confirmedPhase
    let timestamp = now()
    let newStage: PairingStage = phase == .pairing ? .pairing : .idle
    let newStartedAt: Date? =
      phase == .pairing ? (previous == .pairing ? status.pairingStartedAt ?? timestamp : timestamp) : nil
    let newStatus = PairingStatus(
      stage: newStage,
      confirmedPhase: phase,
      lastUpdated: timestamp,
      lastConfirmedAt: timestamp,
      pairingStartedAt: newStartedAt,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: status.connectionGeneration,
      capability: status.capability == .unknown ? .supported : status.capability
    )
    guard newStatus != status else { return status }
    status = newStatus
    emit(.statusChanged(newStatus))
    publishPhaseChange(from: previous, to: phase, generation: newStatus.connectionGeneration)
    return newStatus
  }

  /// Clears an inline pairing failure while preserving confirmed phase truth:
  /// a failure that confirmed the headphones are still pairing returns to the
  /// active pairing stage; otherwise it returns to idle.
  func dismissFailure() -> PairingStatus {
    guard activeHandle == nil, case .failed = status.stage else { return status }
    let timestamp = now()
    let newStage: PairingStage = status.confirmedPhase == .pairing ? .pairing : .idle
    let newStatus = PairingStatus(
      stage: newStage,
      confirmedPhase: status.confirmedPhase,
      lastUpdated: timestamp,
      lastConfirmedAt: status.lastConfirmedAt,
      pairingStartedAt: status.confirmedPhase == .pairing ? status.pairingStartedAt : nil,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: status.connectionGeneration,
      capability: status.capability
    )
    status = newStatus
    emit(.statusChanged(newStatus))
    return newStatus
  }

  // MARK: - Begin operations

  func beginStart(generation: UInt64, pairingSupported: Bool) throws -> PairingOperationBegin {
    guard activeHandle == nil else { throw PairingFailure.busy }
    if !pairingSupported || status.capability == .unsupported || status.stage == .unsupported {
      if status.capability != .unsupported || status.stage != .unsupported
        || status.connectionGeneration != generation
      {
        let timestamp = now()
        let newStatus = PairingStatus(
          stage: .unsupported,
          confirmedPhase: status.confirmedPhase == .pairing ? .pairing : status.confirmedPhase,
          lastUpdated: timestamp,
          lastConfirmedAt: status.lastConfirmedAt,
          pairingStartedAt: status.confirmedPhase == .pairing ? status.pairingStartedAt : nil,
          failure: nil,
          failedOperation: nil,
          connectionGeneration: generation,
          capability: .unsupported
        )
        status = newStatus
        emit(.statusChanged(newStatus))
      }
      throw PairingFailure.unsupported
    }
    if status.stage == .pairing
      || (status.stage.isFailed && status.confirmedPhase == .pairing
        && status.failedOperation == .cancel)
    {
      let noop = PairingOperationResult(
        operation: .start,
        outcome: .alreadyPairing,
        phase: .pairing,
        confirmation: .alreadyPairing,
        connectionGeneration: status.connectionGeneration,
        status: status
      )
      return .completed(noop)
    }
    guard !status.stage.isBusy else { throw PairingFailure.busy }
    let handle = PairingOperationHandle(operation: .start)
    priorStatus = status
    activeHandle = handle
    let timestamp = now()
    let newStatus = PairingStatus(
      stage: .starting,
      confirmedPhase: status.confirmedPhase,
      lastUpdated: timestamp,
      lastConfirmedAt: status.lastConfirmedAt,
      pairingStartedAt: status.pairingStartedAt,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: .supported
    )
    status = newStatus
    emit(.statusChanged(newStatus))
    return .proceed(handle)
  }

  func beginCancel(generation: UInt64) throws -> PairingOperationBegin {
    guard activeHandle == nil else { throw PairingFailure.busy }
    if status.capability == .unsupported || status.stage == .unsupported {
      let noop = PairingOperationResult(
        operation: .cancel,
        outcome: .notPairing,
        phase: status.confirmedPhase ?? .idle,
        confirmation: .notPairing,
        connectionGeneration: status.connectionGeneration,
        status: status
      )
      return .completed(noop)
    }
    guard !status.stage.isBusy else { throw PairingFailure.busy }
    switch status.stage {
    case .pairing:
      break
    case .failed:
      guard status.confirmedPhase == .pairing else {
        let noop = PairingOperationResult(
          operation: .cancel,
          outcome: .notPairing,
          phase: status.confirmedPhase ?? .idle,
          confirmation: .notPairing,
          connectionGeneration: status.connectionGeneration,
          status: status
        )
        return .completed(noop)
      }
    case .idle:
      let noop = PairingOperationResult(
        operation: .cancel,
        outcome: .notPairing,
        phase: status.confirmedPhase ?? .idle,
        confirmation: .notPairing,
        connectionGeneration: status.connectionGeneration,
        status: status
      )
      return .completed(noop)
    case .starting, .canceling:
      throw PairingFailure.busy
    case .unsupported:
      let noop = PairingOperationResult(
        operation: .cancel,
        outcome: .notPairing,
        phase: status.confirmedPhase ?? .idle,
        confirmation: .notPairing,
        connectionGeneration: status.connectionGeneration,
        status: status
      )
      return .completed(noop)
    }
    let handle = PairingOperationHandle(operation: .cancel)
    priorStatus = status
    activeHandle = handle
    let timestamp = now()
    let newStatus = PairingStatus(
      stage: .canceling,
      confirmedPhase: status.confirmedPhase,
      lastUpdated: timestamp,
      lastConfirmedAt: status.lastConfirmedAt,
      pairingStartedAt: status.pairingStartedAt,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: generation,
      capability: status.capability == .unknown ? .supported : status.capability
    )
    status = newStatus
    emit(.statusChanged(newStatus))
    return .proceed(handle)
  }

  func beginRefresh(generation: UInt64, pairingSupported: Bool) throws -> PairingOperationBegin {
    guard activeHandle == nil else { throw PairingFailure.busy }
    if !pairingSupported || status.capability == .unsupported || status.stage == .unsupported {
      if status.capability != .unsupported || status.stage != .unsupported {
        let timestamp = now()
        let newStatus = PairingStatus(
          stage: .unsupported,
          confirmedPhase: status.confirmedPhase,
          lastUpdated: timestamp,
          lastConfirmedAt: status.lastConfirmedAt,
          pairingStartedAt: status.confirmedPhase == .pairing ? status.pairingStartedAt : nil,
          failure: nil,
          failedOperation: nil,
          connectionGeneration: generation,
          capability: .unsupported
        )
        status = newStatus
        emit(.statusChanged(newStatus))
      }
      throw PairingFailure.unsupported
    }
    guard !status.stage.isBusy else { throw PairingFailure.busy }
    let handle = PairingOperationHandle(operation: .refresh)
    priorStatus = status
    activeHandle = handle
    return .proceed(handle)
  }

  // MARK: - Execute operations

  func executeStart(
    handle: PairingOperationHandle,
    using link: BmapLink
  ) async throws -> PairingOperationResult {
    do {
      try checkCancelled(handle)
      let confirmation = try await sendStartAndConfirm(
        handle: handle,
        packet: BmapRequests.startPairing(),
        expectedPhase: .pairing,
        operation: .start,
        using: link
      )
      try ensureActive(handle)
      return finishStartSuccess(handle: handle, confirmation: confirmation)
    } catch {
      throw finalizeFailure(error, handle: handle, operation: .start)
    }
  }

  func executeCancel(
    handle: PairingOperationHandle,
    using link: BmapLink
  ) async throws -> PairingOperationResult {
    do {
      try checkCancelled(handle)
      let confirmation = try await sendStartAndConfirm(
        handle: handle,
        packet: BmapRequests.cancelPairing(),
        expectedPhase: .idle,
        operation: .cancel,
        using: link
      )
      try ensureActive(handle)
      return finishCancelSuccess(handle: handle, confirmation: confirmation)
    } catch {
      throw finalizeFailure(error, handle: handle, operation: .cancel)
    }
  }

  func executeRefresh(
    handle: PairingOperationHandle,
    using link: BmapLink
  ) async throws -> PairingReadResult {
    do {
      try checkCancelled(handle)
      let response = try await link.request(
        BmapRequests.getPairingState(),
        expecting: .status,
        timeout: configuration.pairingReadTimeout,
        tag: "pairing.refresh"
      )
      try checkCancelled(handle)
      let decoded = try decodeReadResponse(response)
      try ensureActive(handle)
      return finishRefreshSuccess(handle: handle, decoded: decoded)
    } catch {
      throw finalizeFailure(error, handle: handle, operation: .refresh)
    }
  }

  /// Cleans up an operation that failed before/inside `execute*` (including
  /// `withLink` cancellation/notReady) and returns the mapped failure. Safe to
  /// call more than once: it is a no-op if the handle is no longer active.
  func abandon(
    handle: PairingOperationHandle,
    operation: PairingOperation,
    error: Error
  ) -> PairingFailure {
    finalizeFailure(error, handle: handle, operation: operation)
  }

  // MARK: - Protocol steps

  private func sendStartAndConfirm(
    handle: PairingOperationHandle,
    packet: BmapPacket,
    expectedPhase: PairingPhase,
    operation: PairingOperation,
    using link: BmapLink
  ) async throws -> PairingConfirmation {
    do {
      let response = try await link.request(
        packet,
        expecting: .result,
        timeout: configuration.pairingCommandTimeout,
        tag: "pairing.\(operation.rawValue)"
      )
      try checkCancelled(handle)
      let disposition = try validateStartResult(
        response, expectedPhase: expectedPhase)
      switch disposition {
      case .confirmed:
        return .result
      case .needsReadback:
        // Real Gen 1 hardware returns vendor-specific non-zero confirmation
        // bytes on some START transitions (for example `4.8` cancel while
        // pairing answers RESULT `[00 07]`). The phase byte already matches;
        // do not guess what the second byte means or report success from it
        // alone — confirm through bounded read-only `4.8` GET polling.
        _ = try await confirmPhase(
          desired: expectedPhase,
          operation: operation,
          handle: handle,
          using: link
        )
        return .readback
      }
    } catch {
      let mapped = PairingFailure.map(error, operation: operation)
      if mapped == .cancelled { throw PairingFailure.cancelled }
      guard case .timeout = mapped else { throw mapped }
      // START may legitimately answer PROCESSING-only (or its RESULT may be
      // delayed/lost). Confirm through bounded read-only `4.8` GET polling.
      _ = try await confirmPhase(
        desired: expectedPhase,
        operation: operation,
        handle: handle,
        using: link
      )
      return .readback
    }
  }

  private enum StartResultDisposition {
    case confirmed
    case needsReadback
  }

  private func validateStartResult(
    _ response: BmapResponse,
    expectedPhase: PairingPhase
  ) throws -> StartResultDisposition {
    let decoded: PairingState
    do {
      decoded = try PairingState(payload: response.payload)
    } catch {
      throw PairingFailure.malformedResponse
    }
    guard decoded.phase == .idle || decoded.phase == .pairing else {
      throw PairingFailure.unexpectedResponse(
        "unknown pairing phase \(decoded.phase.rawValue)")
    }
    if let confirmation = decoded.confirmation {
      if confirmation == 0 {
        throw PairingFailure.unconfirmed(
          .unexpectedConfirmation(expected: 1, observed: confirmation))
      }
      if confirmation != 1 {
        // Non-zero vendor-specific confirmation byte: only accept after the
        // phase matches and a bounded GET read-back confirms it.
        guard decoded.phase == expectedPhase else {
          throw PairingFailure.unconfirmed(
            .unexpectedPhase(expected: expectedPhase, observed: decoded.phase))
        }
        return .needsReadback
      }
    }
    guard decoded.phase == expectedPhase else {
      throw PairingFailure.unconfirmed(
        .unexpectedPhase(expected: expectedPhase, observed: decoded.phase))
    }
    return .confirmed
  }

  private func decodeReadResponse(
    _ response: BmapResponse
  ) throws -> PairingState {
    let decoded: PairingState
    do {
      decoded = try PairingState(payload: response.payload)
    } catch {
      throw PairingFailure.malformedResponse
    }
    guard decoded.phase == .idle || decoded.phase == .pairing else {
      throw PairingFailure.unexpectedResponse(
        "unknown pairing phase \(decoded.phase.rawValue)")
    }
    return decoded
  }

  private func confirmPhase(
    desired: PairingPhase,
    operation: PairingOperation,
    handle: PairingOperationHandle,
    using link: BmapLink
  ) async throws -> PairingPhase {
    let start = clock.now()
    let deadline = Self.saturatingAdd(
      start, Self.nanoseconds(configuration.pairingConfirmTimeout))
    var attempt = 0
    var lastObserved: PairingPhase?
    var sawMalformed = false

    while true {
      let nowNanos = clock.now()
      if attempt > 0 && nowNanos >= deadline {
        break
      }
      attempt += 1
      try checkCancelled(handle)
      let remaining = deadline > nowNanos ? deadline - nowNanos : Self.nanoseconds(configuration.pairingReadTimeout)
      let requestTimeout = Self.minDuration(
        configuration.pairingReadTimeout, remaining)
      do {
        let response = try await link.request(
          BmapRequests.getPairingState(),
          expecting: .status,
          timeout: requestTimeout,
          tag: "pairing.confirm"
        )
        try checkCancelled(handle)
        let decoded = try decodeReadResponse(response)
        lastObserved = decoded.phase
        if decoded.phase == desired {
          return decoded.phase
        }
      } catch {
        try checkCancelled(handle)
        let mapped = PairingFailure.map(error, operation: operation)
        switch mapped {
        case .cancelled:
          throw PairingFailure.cancelled
        case .unsupported, .disconnected, .notReady:
          throw mapped
        case .malformedResponse, .unexpectedResponse:
          sawMalformed = true
        case .rejected, .protocolError, .deviceError:
          throw mapped
        case .timeout, .busy, .unconfirmed, .failed:
          break
        }
      }
      let after = clock.now()
      if after >= deadline { break }
      try checkCancelled(handle)
      let sleepNanos = min(
        Self.nanoseconds(configuration.pairingPollInterval), deadline - after)
      do {
        try await clock.sleep(for: Self.durationFromNanoseconds(sleepNanos))
      } catch {
        throw PairingFailure.cancelled
      }
    }

    if let lastObserved {
      switch desired {
      case .pairing:
        throw PairingFailure.unconfirmed(.startNotConfirmed(lastObserved: lastObserved))
      case .idle:
        throw PairingFailure.unconfirmed(.cancelNotConfirmed(lastObserved: lastObserved))
      default:
        throw PairingFailure.unexpectedResponse(
          "unknown pairing phase \(lastObserved.rawValue)")
      }
    }
    if sawMalformed {
      throw PairingFailure.malformedResponse
    }
    throw PairingFailure.timeout(operation)
  }

  // MARK: - Success finalizers

  private func finishStartSuccess(
    handle: PairingOperationHandle,
    confirmation: PairingConfirmation
  ) -> PairingOperationResult {
    let previousPhase = status.confirmedPhase
    let timestamp = now()
    let newStatus = PairingStatus(
      stage: .pairing,
      confirmedPhase: .pairing,
      lastUpdated: timestamp,
      lastConfirmedAt: timestamp,
      pairingStartedAt: previousPhase == .pairing
        ? status.pairingStartedAt ?? timestamp : timestamp,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: status.connectionGeneration,
      capability: .supported
    )
    activeHandle = nil
    priorStatus = nil
    status = newStatus
    emit(.statusChanged(newStatus))
    publishPhaseChange(
      from: previousPhase, to: .pairing, generation: newStatus.connectionGeneration)
    emit(
      .confirmed(
        operation: .start, phase: .pairing, confirmation: confirmation))
    return PairingOperationResult(
      operation: .start,
      outcome: .pairingStarted,
      phase: .pairing,
      confirmation: confirmation,
      connectionGeneration: newStatus.connectionGeneration,
      status: newStatus
    )
  }

  private func finishCancelSuccess(
    handle: PairingOperationHandle,
    confirmation: PairingConfirmation
  ) -> PairingOperationResult {
    let previousPhase = status.confirmedPhase
    let timestamp = now()
    let newStatus = PairingStatus(
      stage: .idle,
      confirmedPhase: .idle,
      lastUpdated: timestamp,
      lastConfirmedAt: timestamp,
      pairingStartedAt: nil,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: status.connectionGeneration,
      capability: status.capability == .unknown ? .supported : status.capability
    )
    activeHandle = nil
    priorStatus = nil
    status = newStatus
    emit(.statusChanged(newStatus))
    publishPhaseChange(
      from: previousPhase, to: .idle, generation: newStatus.connectionGeneration)
    emit(
      .confirmed(
        operation: .cancel, phase: .idle, confirmation: confirmation))
    return PairingOperationResult(
      operation: .cancel,
      outcome: .pairingStopped,
      phase: .idle,
      confirmation: confirmation,
      connectionGeneration: newStatus.connectionGeneration,
      status: newStatus
    )
  }

  private func finishRefreshSuccess(
    handle: PairingOperationHandle,
    decoded: PairingState
  ) -> PairingReadResult {
    let previousPhase = status.confirmedPhase
    let timestamp = now()
    let phase = decoded.phase
    let newStage: PairingStage = phase == .pairing ? .pairing : .idle
    let newStartedAt: Date? =
      phase == .pairing
      ? (previousPhase == .pairing ? status.pairingStartedAt ?? timestamp : timestamp)
      : nil
    let newStatus = PairingStatus(
      stage: newStage,
      confirmedPhase: phase,
      lastUpdated: timestamp,
      lastConfirmedAt: timestamp,
      pairingStartedAt: newStartedAt,
      failure: nil,
      failedOperation: nil,
      connectionGeneration: status.connectionGeneration,
      capability: .supported
    )
    activeHandle = nil
    priorStatus = nil
    status = newStatus
    emit(.statusChanged(newStatus))
    publishPhaseChange(
      from: previousPhase, to: phase, generation: newStatus.connectionGeneration)
    return PairingReadResult(
      phase: phase,
      confirmationByte: decoded.confirmation,
      rawPayload: decoded.rawPayload,
      connectionGeneration: newStatus.connectionGeneration,
      status: newStatus
    )
  }

  // MARK: - Failure finalizer

  @discardableResult
  private func finalizeFailure(
    _ error: Error,
    handle: PairingOperationHandle,
    operation: PairingOperation
  ) -> PairingFailure {
    let mapped = PairingFailure.map(error, operation: operation)
    guard activeHandle?.id == handle.id else {
      return mapped
    }
    activeHandle = nil
    let prior = priorStatus
    priorStatus = nil

    if mapped == .cancelled {
      let timestamp = now()
      let base = prior ?? status
      let restoredStage: PairingStage
      switch base.stage {
      case .starting, .canceling:
        restoredStage = base.confirmedPhase == .pairing ? .pairing : .idle
      case .failed, .pairing, .idle, .unsupported:
        restoredStage = base.stage
      }
      let restored = PairingStatus(
        stage: restoredStage,
        confirmedPhase: base.confirmedPhase,
        lastUpdated: timestamp,
        lastConfirmedAt: base.lastConfirmedAt,
        pairingStartedAt: restoredStage == .pairing ? base.pairingStartedAt : nil,
        failure: restoredStage.isFailed ? base.failure : nil,
        failedOperation: restoredStage.isFailed ? base.failedOperation : nil,
        connectionGeneration: base.connectionGeneration,
        capability: base.capability
      )
      if restored != status {
        status = restored
        emit(.statusChanged(restored))
      }
      emit(.cancelled(operation: operation))
      return mapped
    }

    if mapped == .unsupported {
      let timestamp = now()
      let newStatus = PairingStatus(
        stage: .unsupported,
        confirmedPhase: status.confirmedPhase,
        lastUpdated: timestamp,
        lastConfirmedAt: status.lastConfirmedAt,
        pairingStartedAt: status.confirmedPhase == .pairing ? status.pairingStartedAt : nil,
        failure: nil,
        failedOperation: nil,
        connectionGeneration: status.connectionGeneration,
        capability: .unsupported
      )
      status = newStatus
      emit(.statusChanged(newStatus))
      emit(.failed(operation: operation, failure: mapped))
      return mapped
    }

    let previousPhase = status.confirmedPhase
    var confirmed = previousPhase
    if case .unconfirmed(let reason) = mapped {
      switch reason {
      case .startNotConfirmed(let lastObserved):
        if let lastObserved { confirmed = lastObserved }
      case .cancelNotConfirmed(let lastObserved):
        if let lastObserved { confirmed = lastObserved }
      case .unexpectedPhase(_, let observed):
        confirmed = observed
      case .unexpectedConfirmation:
        break
      }
    }
    if mapped == .disconnected {
      confirmed = nil
    }
    let timestamp = now()
    let newStatus = PairingStatus(
      stage: .failed(mapped),
      confirmedPhase: confirmed,
      lastUpdated: timestamp,
      lastConfirmedAt: mapped == .disconnected ? nil : status.lastConfirmedAt,
      pairingStartedAt: confirmed == .pairing
        ? (previousPhase == .pairing ? status.pairingStartedAt ?? timestamp : timestamp)
        : nil,
      failure: mapped,
      failedOperation: mapped == .disconnected ? nil : operation,
      connectionGeneration: status.connectionGeneration,
      capability: status.capability
    )
    status = newStatus
    emit(.statusChanged(newStatus))
    if previousPhase != confirmed, let confirmed {
      publishPhaseChange(
        from: previousPhase, to: confirmed, generation: newStatus.connectionGeneration)
    }
    emit(.failed(operation: operation, failure: mapped))
    return mapped
  }

  // MARK: - Events / helpers

  private func emit(_ kind: PairingEvent.Kind) {
    guard !streamFinished else { return }
    eventContinuation.yield(
      PairingEvent(connectionGeneration: status.connectionGeneration, kind: kind))
  }

  private func publishPhaseChange(
    from previous: PairingPhase?,
    to phase: PairingPhase,
    generation: UInt64
  ) {
    if previous != phase {
      emit(.phaseChanged(from: previous, to: phase))
    }
    if previous != .pairing && phase == .pairing {
      emit(.sourcesMayHaveChanged(.pairingModeStarted))
    } else if previous == .pairing && phase == .idle {
      emit(.sourcesMayHaveChanged(.pairingModeEnded))
    }
  }

  private func checkCancelled(_ handle: PairingOperationHandle) throws {
    if Task.isCancelled || handle.isCancelled {
      throw PairingFailure.cancelled
    }
  }

  private func ensureActive(_ handle: PairingOperationHandle) throws {
    guard activeHandle?.id == handle.id else {
      throw PairingFailure.disconnected
    }
  }

  private static func nanoseconds(_ duration: Duration) -> UInt64 {
    let components = duration.components
    let seconds = max(Int64(0), components.seconds)
    let attoseconds = max(Int64(0), components.attoseconds)
    let secondsPart = UInt64(seconds).multipliedReportingOverflow(by: 1_000_000_000)
    if secondsPart.overflow { return UInt64.max }
    let fractionPart = UInt64(attoseconds / 1_000_000_000)
    let sum = secondsPart.partialValue.addingReportingOverflow(fractionPart)
    return sum.overflow ? UInt64.max : sum.partialValue
  }

  private static func durationFromNanoseconds(_ nanos: UInt64) -> Duration {
    let seconds = min(nanos / 1_000_000_000, UInt64(Int64.max))
    let remainder = nanos % 1_000_000_000
    let attoseconds = Int64(remainder) * 1_000_000_000
    return Duration(secondsComponent: Int64(seconds), attosecondsComponent: attoseconds)
  }

  private static func minDuration(_ lhs: Duration, _ rhsNanos: UInt64) -> Duration {
    let lhsNanos = nanoseconds(lhs)
    let chosen = min(lhsNanos, rhsNanos)
    return durationFromNanoseconds(max(1, chosen))
  }

  private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
    let (sum, overflow) = lhs.addingReportingOverflow(rhs)
    return overflow ? UInt64.max : sum
  }
}
