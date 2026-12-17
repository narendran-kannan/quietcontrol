import BmapCore
import BmapLink
import Foundation

/// Capability-gated read/write outcome model for audio-source switching
/// (QC-17). Only three START commands are ever constructed here: `4.12` route
/// `[0x82, addr×6]`, `4.1` connect `[0x00, addr×6]`, and `4.2` disconnect
/// `[addr×6]`. Confirmation always comes from a read-only `5.1` active-source
/// poll (or `4.5` linked-bit poll for connect). Plain SET/SETGET, pairing
/// (`4.8`), and `4.14` are never sent.
public enum AudioSourceSwitchFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case busy
  case cancelled
  case disconnected
  case timeout
  /// No response to the `4.12` route START within the bounded command wait.
  case routeTimeout
  /// No confirmed link after `4.1` (START ack or bounded poll timeout).
  case connectTimeout
  /// No response to `4.2` or the disconnect could not be confirmed.
  case disconnectTimeout
  case hostListUnavailable(AudioSourcesFailure)
  case activeSourceUnavailable(AudioSourcesFailure)
  case targetNotRemembered
  /// `4.5` could not report linked state and routing is not available, so the
  /// app cannot safely choose connect vs disconnect fallback.
  case connectionStateUnknown
  /// Firmware cannot move playback directly and there is no safe fallback.
  case routingUnsupported
  /// Device rejected `4.1`/`4.2`/other START as unsupported.
  case unsupported
  /// A command was accepted but its read-only confirmation did not match.
  case unconfirmed(AudioSourceSwitchUnconfirmed)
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
      "Another audio-source switch is already in progress"
    case .cancelled:
      "Audio-source switch was cancelled"
    case .disconnected:
      "Connection closed before the audio-source switch completed"
    case .timeout:
      "Audio-source request timed out"
    case .routeTimeout:
      "Route command timed out"
    case .connectTimeout:
      "Connect command timed out"
    case .disconnectTimeout:
      "Disconnect command timed out"
    case .hostListUnavailable(let failure):
      "Remembered host list unavailable: \(failure)"
    case .activeSourceUnavailable(let failure):
      "Active source unavailable: \(failure)"
    case .targetNotRemembered:
      "Target is not in the remembered host list"
    case .connectionStateUnknown:
      "Host connection state is unknown"
    case .routingUnsupported:
      "Source switching is not supported by this firmware"
    case .unsupported:
      "Source switching is not supported on this device"
    case .unconfirmed(let reason):
      reason.description
    case .malformedResponse:
      "Invalid audio-source switch response"
    case .deviceError(let detail):
      "Device error: \(detail)"
    case .protocolError(let detail):
      "Protocol error: \(detail)"
    case .unexpectedResponse(let detail):
      "Unexpected audio-source switch response: \(detail)"
    case .failed(let detail):
      "Audio-source switch failed: \(detail)"
    }
  }

  public var isRetryable: Bool {
    switch self {
    case .notReady, .cancelled, .disconnected, .busy, .unsupported,
      .targetNotRemembered, .connectionStateUnknown:
      false
    case .hostListUnavailable(let failure), .activeSourceUnavailable(let failure):
      failure.isRetryable
    case .timeout, .routeTimeout, .connectTimeout, .disconnectTimeout,
      .routingUnsupported, .unconfirmed, .malformedResponse, .deviceError,
      .protocolError, .unexpectedResponse, .failed:
      true
    }
  }

  public static func map(_ error: Error) -> AudioSourceSwitchFailure {
    if let failure = error as? AudioSourceSwitchFailure {
      return failure
    }
    if error is CancellationError {
      return .cancelled
    }
    if let failure = error as? AudioSourcesFailure {
      switch failure {
      case .notReady: return .notReady
      case .cancelled: return .cancelled
      case .disconnected: return .disconnected
      case .timeout: return .timeout
      case .unsupported: return .unsupported
      case .malformedResponse: return .malformedResponse
      case .deviceError(let detail): return .deviceError(detail)
      case .protocolError(let detail): return .protocolError(detail)
      case .unexpectedResponse(let detail): return .unexpectedResponse(detail)
      case .failed(let detail): return .failed(detail)
      }
    }
    if error is BmapDecodeError || error is BmapValidationError {
      return .malformedResponse
    }
    if let sessionError = error as? SessionError {
      switch sessionError {
      case .notReady: return .notReady
      case .cancelled: return .cancelled
      case .transportClosed, .transportFailure: return .disconnected
      case .timeout: return .timeout
      case .protocolError(let detail):
        switch detail.code.protocolErrorKind {
        case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
          return .unsupported
        default:
          return .deviceError(detail.description)
        }
      default:
        return .failed(sessionError.description)
      }
    }
    if let linkError = error as? BmapLinkError {
      switch linkError {
      case .timeout: return .timeout
      case .cancelled: return .cancelled
      case .notConnected, .transportClosed: return .disconnected
      case .protocolError(let detail):
        switch detail.code.protocolErrorKind {
        case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
          return .unsupported
        default:
          return .deviceError(detail.description)
        }
      case .transportFailure(let detail): return .failed(detail)
      case .malformedResponse: return .malformedResponse
      case .unconfirmed: return .unexpectedResponse("confirmation mismatch")
      case .unexpectedResponse: return .unexpectedResponse("unexpected operator")
      case .invalidRequest(let detail): return .failed(detail)
      }
    }
    return .failed(String(describing: error))
  }
}

/// Why an accepted switch command could not be confirmed by read-only state.
public enum AudioSourceSwitchUnconfirmed: Equatable, Sendable, CustomStringConvertible {
  /// `4.12` returned a matching RESULT/STATUS, but `5.1` never reported the
  /// target as the deterministic active address before the bounded window.
  case activeSourceNotTarget(lastObserved: DeviceAddress?)
  /// `4.1` was acknowledged (or timed out) but neither `4.5` linked nor `5.1`
  /// active ever confirmed the target.
  case hostNotLinked

  public var description: String {
    switch self {
    case .activeSourceNotTarget:
      "Streaming may have changed, but the headphones did not confirm the active source"
    case .hostNotLinked:
      "The headphones did not confirm the source connection"
    }
  }
}

/// Explicit user consent required before any `4.1` (two-host replacement
/// warning) or `4.2` (disconnect fallback). Callers must pass the matching
/// consent back to the switcher; without it no START is sent.
public enum AudioSourceSwitchConsent: Equatable, Sendable {
  /// User acknowledged that connecting a third host may replace one of two
  /// currently linked hosts.
  case connectWithTwoHosts
  /// User explicitly approved disconnecting this exact host (for example the
  /// currently playing host when `4.12` routing is unsupported).
  case disconnectHost(DeviceAddress)
}

/// Prompt the UI shows for explicit consent. Never auto-confirmed.
public enum AudioSourceSwitchPrompt: Equatable, Sendable {
  /// Two other hosts are linked and the target is not linked; Bose may replace
  /// one of them when connecting the target.
  case twoHostsWarning(target: DeviceAddress, linkedHosts: [DeviceAddress])
  /// `4.12` routing is unsupported and the target is already linked; the only
  /// safe fallback is disconnecting `host` (currently playing) after explicit
  /// consent.
  case disconnectFallback(host: DeviceAddress, target: DeviceAddress)
}

/// Progress stages emitted for pending UI/guidance and future rules hooks.
public enum AudioSourceSwitchProgress: Equatable, Sendable {
  case preparing
  case routing(target: DeviceAddress)
  case connecting(target: DeviceAddress)
  case disconnecting(host: DeviceAddress)
  case waitingForLink(target: DeviceAddress, attempt: Int)
  case waitingForActiveSource(target: DeviceAddress, attempt: Int)
  case confirming
}

public enum AudioSourceSwitchConfirmation: Equatable, Sendable {
  case alreadyActive
  case routingCommandAndActiveSourceReadback
  case activeSourceReadback
  case hostLinkedReadback
}

public enum AudioSourceSwitchOutcome: Equatable, Sendable {
  case alreadyActive
  case routed
  case connected
  case disconnectedAndSwitched(disconnectedHost: DeviceAddress)
}

public struct AudioSourceSwitchCompletion: Equatable, Sendable {
  public let target: DeviceAddress
  public let outcome: AudioSourceSwitchOutcome
  public let confirmation: AudioSourceSwitchConfirmation
  public let routingCapability: RoutingCapability
  public let connectionGeneration: UInt64
  /// Reconciled snapshot assembled from the operation's read-only traffic. The
  /// app still runs a fresh read-only reconciliation pass after completion.
  public let snapshot: AudioSourcesSnapshot

  public init(
    target: DeviceAddress,
    outcome: AudioSourceSwitchOutcome,
    confirmation: AudioSourceSwitchConfirmation,
    routingCapability: RoutingCapability,
    connectionGeneration: UInt64,
    snapshot: AudioSourcesSnapshot
  ) {
    self.target = target
    self.outcome = outcome
    self.confirmation = confirmation
    self.routingCapability = routingCapability
    self.connectionGeneration = connectionGeneration
    self.snapshot = snapshot
  }
}

public enum AudioSourceSwitchUnsupportedReason: Equatable, Sendable {
  /// Firmware rejected or pre-marked `4.12` as unsupported and the target is
  /// already linked with no safe other host to disconnect.
  case firmwareCannotRoute
}

public enum AudioSourceSwitchResult: Equatable, Sendable {
  case completed(AudioSourceSwitchCompletion)
  case requiresConsent(
    prompt: AudioSourceSwitchPrompt,
    routingCapability: RoutingCapability,
    connectionGeneration: UInt64
  )
  case unsupported(
    reason: AudioSourceSwitchUnsupportedReason,
    target: DeviceAddress,
    routingCapability: RoutingCapability,
    connectionGeneration: UInt64
  )
}

public struct AudioSourceSwitchOptions: Equatable, Sendable {
  public var consent: AudioSourceSwitchConsent?
  /// Optional reconciled snapshot from the caller. Only per-host metadata
  /// (name/linked flags) is reused to avoid redundant `4.5` reads; the host
  /// list, active source, and local address always come from a fresh fast pass.
  public var knownSnapshot: AudioSourcesSnapshot?

  public init(
    consent: AudioSourceSwitchConsent? = nil,
    knownSnapshot: AudioSourcesSnapshot? = nil
  ) {
    self.consent = consent
    self.knownSnapshot = knownSnapshot
  }
}

/// Session-scoped switch control: single-flight cancellation flag plus the
/// connection-generation routing capability observed during the operation.
/// Mutated thread-safely by the switcher and read by `HeadphoneSession`.
public final class AudioSourceSwitchControl: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false
  private var capability: RoutingCapability

  public init(routingCapability: RoutingCapability) {
    self.capability = routingCapability
  }

  public func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
  }

  public var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  public var routingCapability: RoutingCapability {
    lock.lock()
    defer { lock.unlock() }
    return capability
  }

  func recordSupported() {
    lock.lock()
    capability = .supported
    lock.unlock()
  }

  func recordUnsupported() {
    lock.lock()
    capability = .unsupported
    lock.unlock()
  }
}

/// Operation event published by `HeadphoneSession.audioSourceSwitchEvents` for
/// the app and future automation rules.
public struct AudioSourceSwitchEvent: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case progress(AudioSourceSwitchProgress)
    case promptRequired(AudioSourceSwitchPrompt)
    case completed(
      outcome: AudioSourceSwitchOutcome,
      confirmation: AudioSourceSwitchConfirmation,
      routingCapability: RoutingCapability
    )
    case unsupported(reason: AudioSourceSwitchUnsupportedReason)
    case failed(AudioSourceSwitchFailure)
    case cancelled
  }

  public let operationID: UUID
  public let target: DeviceAddress
  public let connectionGeneration: UInt64
  public let kind: Kind

  public init(
    operationID: UUID,
    target: DeviceAddress,
    connectionGeneration: UInt64,
    kind: Kind
  ) {
    self.operationID = operationID
    self.target = target
    self.connectionGeneration = connectionGeneration
    self.kind = kind
  }
}

/// Internal result carrying the reconciled snapshot and local-address cache
/// update back to `HeadphoneSession`.
struct AudioSourceSwitchExecution: Sendable {
  let result: AudioSourceSwitchResult
  let snapshot: AudioSourcesSnapshot?
  let localAddressCache: AudioSourcesLocalAddressCache?
}

/// State machine for audio-source switching (QC-17) over a `BmapLink`.
///
/// Transitions:
/// 1. Fresh read-only fast pass (`4.4` + `5.1` + `4.9`) and fresh `4.5` target
///    check. Already-active target is a zero-write no-op.
/// 2. Target linked: attempt `4.12` unless the capability is already
///    `.unsupported` for this connection generation. `RESULT` (7 bytes ending
///    in target) or `STATUS` (8 bytes ending in target) must be followed by a
///    read-only `5.1` confirmation (`activeAddress == target`); otherwise the
///    operation fails as unconfirmed without highlighting the target.
///    Firmware `ERROR 4/5/3` marks `4.12` unsupported for the session and falls
///    back (explicit disconnect consent if the target is linked, or the
///    connect flow if it is not).
/// 3. Target not linked: optional two-host consent, then `4.1` START and
///    bounded read-only `4.5` linked / `5.1` active polling (`connectTimeout`).
/// 4. Disconnect consent fallback: send `4.2` only for the exact consented
///    currently playing host, then confirm `5.1 activeAddress == target`.
///
/// Cancellation stops polling/retries and suppresses any further requests;
/// an already-sent START cannot be undone on the headphones and it may still
/// finish in the background.
struct AudioSourceSwitcher: Sendable {
  let connectionGeneration: UInt64
  let routeCommandTimeout: Duration
  let commandTimeout: Duration
  let connectTimeout: Duration
  let confirmTimeout: Duration
  let pollInterval: Duration
  let listTimeout: Duration
  let metadataTimeout: Duration
  let clock: any BmapClock

  init(
    connectionGeneration: UInt64,
    routeCommandTimeout: Duration = .seconds(4),
    commandTimeout: Duration = .seconds(4),
    connectTimeout: Duration = .seconds(15),
    confirmTimeout: Duration = .seconds(5),
    pollInterval: Duration = .milliseconds(500),
    listTimeout: Duration = .seconds(4),
    metadataTimeout: Duration = .seconds(3),
    clock: any BmapClock = BmapSystemClock()
  ) {
    self.connectionGeneration = connectionGeneration
    self.routeCommandTimeout = routeCommandTimeout
    self.commandTimeout = commandTimeout
    self.connectTimeout = connectTimeout
    self.confirmTimeout = confirmTimeout
    self.pollInterval = pollInterval
    self.listTimeout = listTimeout
    self.metadataTimeout = metadataTimeout
    self.clock = clock
  }

  func run(
    target: DeviceAddress,
    options: AudioSourceSwitchOptions,
    control: AudioSourceSwitchControl,
    cachedLocalAddress: AudioSourcesLocalAddressCache?,
    using link: BmapLink,
    onProgress: @Sendable (AudioSourceSwitchProgress) async -> Void
  ) async throws -> AudioSourceSwitchExecution {
    try checkCancellation(control)
    await onProgress(.preparing)

    let reader = AudioSourcesReader(
      listTimeout: listTimeout,
      metadataTimeout: metadataTimeout
    )
    let pass: AudioSourcesFastPass
    do {
      pass = try await reader.readFast(
        using: link,
        cachedLocalAddress: cachedLocalAddress,
        connectionGeneration: connectionGeneration,
        now: Date()
      )
    } catch {
      throw AudioSourceSwitchFailure.map(error)
    }
    var snapshot = pass.snapshot.mergingKnownMetadata(from: options.knownSnapshot)
    let cacheUpdate = pass.localAddressCache

    // Already active: no writes, no extra reads.
    if snapshot.activeAddress == target {
      let completion = AudioSourceSwitchCompletion(
        target: target,
        outcome: .alreadyActive,
        confirmation: .alreadyActive,
        routingCapability: control.routingCapability,
        connectionGeneration: connectionGeneration,
        snapshot: snapshot
      )
      return AudioSourceSwitchExecution(
        result: .completed(completion),
        snapshot: snapshot,
        localAddressCache: cacheUpdate
      )
    }

    if let failure = snapshot.activeSourceFailure {
      throw AudioSourceSwitchFailure.activeSourceUnavailable(failure)
    }
    guard snapshot.activeReported else {
      throw AudioSourceSwitchFailure.activeSourceUnavailable(
        .unexpectedResponse("active source not reported"))
    }
    if let failure = snapshot.hostListFailure {
      throw AudioSourceSwitchFailure.hostListUnavailable(failure)
    }
    guard snapshot.remembered.contains(where: { $0.address == target }) else {
      throw AudioSourceSwitchFailure.targetNotRemembered
    }

    // Fresh `4.5` check for the target's linked state.
    var targetInfo: HostInfo?
    do {
      let info = try await reader.readHostMetadata(address: target, using: link)
      try checkCancellation(control)
      targetInfo = info
      snapshot = snapshot.updatingHostMetadata(address: target, info: info)
    } catch {
      try checkCancellation(control)
      let failure = AudioSourcesFailure.map(error)
      if failure == .cancelled { throw AudioSourceSwitchFailure.cancelled }
      if failure == .disconnected { throw AudioSourceSwitchFailure.disconnected }
      snapshot = snapshot.markingHostMetadataFailed(address: target, failure: failure)
    }

    let targetLinked = targetInfo?.isLinked

    if targetLinked == false {
      return try await performConnectFlow(
        target: target,
        options: options,
        control: control,
        snapshot: &snapshot,
        reader: reader,
        cacheUpdate: cacheUpdate,
        using: link,
        onProgress: onProgress
      )
    }

    // Target is linked, or its linked state is unknown and routing can be
    // probed via `4.12`.
    var routeUnsupported = control.routingCapability == .unsupported
    if !routeUnsupported {
      try checkCancellation(control)
      await onProgress(.routing(target: target))
      let routePacket = BmapRequests.startRouteSource(address: target)
      do {
        let response = try await link.request(
          routePacket,
          expecting: .resultOrStatus,
          timeout: routeCommandTimeout,
          tag: "sources.switch.route"
        )
        try checkCancellation(control)
        guard Self.isAcceptedRouteResponse(response, target: target) else {
          throw AudioSourceSwitchFailure.unexpectedResponse(
            "4.12 \(response.operator) payload length \(response.payload.count)")
        }
        control.recordSupported()
      } catch {
        try checkCancellation(control)
        if let failure = error as? AudioSourceSwitchFailure {
          throw failure
        }
        if let linkError = error as? BmapLinkError {
          switch linkError {
          case .protocolError(let detail):
            switch detail.code.protocolErrorKind {
            case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
              control.recordUnsupported()
              routeUnsupported = true
            default:
              throw AudioSourceSwitchFailure.deviceError(detail.description)
            }
          case .timeout:
            throw AudioSourceSwitchFailure.routeTimeout
          case .cancelled:
            throw AudioSourceSwitchFailure.cancelled
          case .notConnected, .transportClosed:
            throw AudioSourceSwitchFailure.disconnected
          default:
            throw AudioSourceSwitchFailure.map(error)
          }
        } else if error is CancellationError {
          throw AudioSourceSwitchFailure.cancelled
        } else {
          throw AudioSourceSwitchFailure.map(error)
        }
      }
    }

    if !routeUnsupported {
      await onProgress(.confirming)
      let confirmedSource = try await confirmActiveSource(
        target: target,
        timeout: confirmTimeout,
        control: control,
        using: link,
        onProgress: onProgress
      )
      snapshot = snapshot.updatingActiveSource(confirmedSource)
      let completion = AudioSourceSwitchCompletion(
        target: target,
        outcome: .routed,
        confirmation: .routingCommandAndActiveSourceReadback,
        routingCapability: control.routingCapability,
        connectionGeneration: connectionGeneration,
        snapshot: snapshot
      )
      return AudioSourceSwitchExecution(
        result: .completed(completion),
        snapshot: snapshot,
        localAddressCache: cacheUpdate
      )
    }

    // `4.12` unsupported:
    // - target not linked/unknown -> connect flow (or explicit unknown state)
    // - target linked but not active -> explicit disconnect fallback consent
    if targetLinked == false {
      // Unreachable (handled above) but kept defensive.
      return try await performConnectFlow(
        target: target,
        options: options,
        control: control,
        snapshot: &snapshot,
        reader: reader,
        cacheUpdate: cacheUpdate,
        using: link,
        onProgress: onProgress
      )
    }
    guard targetLinked == true else {
      throw AudioSourceSwitchFailure.connectionStateUnknown
    }
    guard let activeHost = snapshot.activeAddress, activeHost != target else {
      let result = AudioSourceSwitchResult.unsupported(
        reason: .firmwareCannotRoute,
        target: target,
        routingCapability: control.routingCapability,
        connectionGeneration: connectionGeneration
      )
      return AudioSourceSwitchExecution(
        result: result,
        snapshot: snapshot,
        localAddressCache: cacheUpdate
      )
    }

    let prompt = AudioSourceSwitchPrompt.disconnectFallback(host: activeHost, target: target)
    guard case .disconnectHost(let consentedHost)? = options.consent,
      consentedHost == activeHost
    else {
      let result = AudioSourceSwitchResult.requiresConsent(
        prompt: prompt,
        routingCapability: control.routingCapability,
        connectionGeneration: connectionGeneration
      )
      return AudioSourceSwitchExecution(
        result: result,
        snapshot: snapshot,
        localAddressCache: cacheUpdate
      )
    }

    // Explicit consent matches the exact currently active host: send `4.2`
    // disconnect for that host only, then confirm target active via `5.1`.
    try checkCancellation(control)
    await onProgress(.disconnecting(host: activeHost))
    do {
      _ = try await link.request(
        BmapRequests.startHostDisconnect(address: activeHost),
        expecting: .processingOrResult,
        timeout: commandTimeout,
        tag: "sources.switch.disconnect"
      )
    } catch {
      try checkCancellation(control)
      if let failure = error as? AudioSourceSwitchFailure { throw failure }
      if let linkError = error as? BmapLinkError {
        switch linkError {
        case .timeout:
          throw AudioSourceSwitchFailure.disconnectTimeout
        case .cancelled:
          throw AudioSourceSwitchFailure.cancelled
        case .notConnected, .transportClosed:
          throw AudioSourceSwitchFailure.disconnected
        default:
          throw AudioSourceSwitchFailure.map(error)
        }
      } else if error is CancellationError {
        throw AudioSourceSwitchFailure.cancelled
      } else {
        throw AudioSourceSwitchFailure.map(error)
      }
    }
    try checkCancellation(control)

    // After disconnect, wait for the remaining linked target to become the
    // active source (playback takeover on this Mac or multipoint selection).
    // No additional START is sent: routing is unsupported and the target is
    // already linked. If the target is not linked anymore, connect it first.
    var postDisconnectLinked = targetLinked
    do {
      let info = try await reader.readHostMetadata(address: target, using: link)
      try checkCancellation(control)
      snapshot = snapshot.updatingHostMetadata(address: target, info: info)
      postDisconnectLinked = info.isLinked
      snapshot = snapshot.updatingHostLinked(address: activeHost, linked: false)
    } catch {
      try checkCancellation(control)
      let failure = AudioSourcesFailure.map(error)
      if failure == .cancelled { throw AudioSourceSwitchFailure.cancelled }
      if failure == .disconnected { throw AudioSourceSwitchFailure.disconnected }
      // Keep the known linked state; final 5.1 confirmation is still required.
    }
    try checkCancellation(control)
    if postDisconnectLinked == false {
      await onProgress(.connecting(target: target))
      do {
        _ = try await link.request(
          BmapRequests.startHostConnect(address: target),
          expecting: .processingOrResult,
          timeout: commandTimeout,
          tag: "sources.switch.connect"
        )
      } catch {
        try checkCancellation(control)
        if let linkError = error as? BmapLinkError, case .timeout = linkError {
          throw AudioSourceSwitchFailure.connectTimeout
        }
        throw AudioSourceSwitchFailure.map(error)
      }
    }

    await onProgress(.confirming)
    let confirmedSource = try await confirmActiveSource(
      target: target,
      timeout: connectTimeout,
      control: control,
      using: link,
      onProgress: onProgress
    )
    snapshot = snapshot.updatingActiveSource(confirmedSource)
    let completion = AudioSourceSwitchCompletion(
      target: target,
      outcome: .disconnectedAndSwitched(disconnectedHost: activeHost),
      confirmation: .activeSourceReadback,
      routingCapability: control.routingCapability,
      connectionGeneration: connectionGeneration,
      snapshot: snapshot
    )
    return AudioSourceSwitchExecution(
      result: .completed(completion),
      snapshot: snapshot,
      localAddressCache: cacheUpdate
    )
  }

  // MARK: - Branch helpers

  private func performConnectFlow(
    target: DeviceAddress,
    options: AudioSourceSwitchOptions,
    control: AudioSourceSwitchControl,
    snapshot: inout AudioSourcesSnapshot,
    reader: AudioSourcesReader,
    cacheUpdate: AudioSourcesLocalAddressCache?,
    using link: BmapLink,
    onProgress: @Sendable (AudioSourceSwitchProgress) async -> Void
  ) async throws -> AudioSourceSwitchExecution {
    // Determine which other remembered hosts are currently linked so the UI
    // can warn before connecting a third device when two are already linked.
    var otherLinked: [DeviceAddress] = []
    for host in snapshot.remembered where host.address != target {
      if host.isConnectionKnown {
        if host.isConnected { otherLinked.append(host.address) }
        continue
      }
      try checkCancellation(control)
      do {
        let info = try await reader.readHostMetadata(address: host.address, using: link)
        try checkCancellation(control)
        snapshot = snapshot.updatingHostMetadata(address: host.address, info: info)
        if info.isLinked { otherLinked.append(host.address) }
      } catch {
        try checkCancellation(control)
        let failure = AudioSourcesFailure.map(error)
        if failure == .cancelled { throw AudioSourceSwitchFailure.cancelled }
        if failure == .disconnected { throw AudioSourceSwitchFailure.disconnected }
        snapshot = snapshot.markingHostMetadataFailed(address: host.address, failure: failure)
      }
    }

    if otherLinked.count >= 2,
      options.consent != .connectWithTwoHosts
    {
      let result = AudioSourceSwitchResult.requiresConsent(
        prompt: .twoHostsWarning(target: target, linkedHosts: otherLinked),
        routingCapability: control.routingCapability,
        connectionGeneration: connectionGeneration
      )
      return AudioSourceSwitchExecution(
        result: result,
        snapshot: snapshot,
        localAddressCache: cacheUpdate
      )
    }

    try checkCancellation(control)
    await onProgress(.connecting(target: target))
    do {
      _ = try await link.request(
        BmapRequests.startHostConnect(address: target),
        expecting: .processingOrResult,
        timeout: commandTimeout,
        tag: "sources.switch.connect"
      )
    } catch {
      try checkCancellation(control)
      if let linkError = error as? BmapLinkError {
        switch linkError {
        case .timeout:
          throw AudioSourceSwitchFailure.connectTimeout
        case .cancelled:
          throw AudioSourceSwitchFailure.cancelled
        case .notConnected, .transportClosed:
          throw AudioSourceSwitchFailure.disconnected
        default:
          throw AudioSourceSwitchFailure.map(error)
        }
      } else if error is CancellationError {
        throw AudioSourceSwitchFailure.cancelled
      } else {
        throw AudioSourceSwitchFailure.map(error)
      }
    }
    try checkCancellation(control)

    // Bounded polling: confirm either `4.5` linked or `5.1` active target.
    let start = clock.now()
    let deadline = Self.saturatingAdd(start, Self.nanoseconds(connectTimeout))
    var attempt = 0
    while true {
      let now = clock.now()
      if attempt > 0 && now >= deadline {
        throw AudioSourceSwitchFailure.connectTimeout
      }
      attempt += 1
      try checkCancellation(control)
      await onProgress(.waitingForLink(target: target, attempt: attempt))

      let remaining = deadline > now ? deadline - now : Self.nanoseconds(metadataTimeout)
      let metadataRequestTimeout = Self.minDuration(metadataTimeout, remaining)
      do {
        let response = try await link.request(
          BmapRequests.getHostInfo(address: target),
          expecting: .status,
          timeout: metadataRequestTimeout,
          tag: "sources.switch.connect.link"
        )
        try checkCancellation(control)
        let info = try HostInfo(payload: response.payload)
        guard info.address == target else {
          throw AudioSourceSwitchFailure.malformedResponse
        }
        snapshot = snapshot.updatingHostMetadata(address: target, info: info)
        if info.isLinked {
          let completion = AudioSourceSwitchCompletion(
            target: target,
            outcome: .connected,
            confirmation: .hostLinkedReadback,
            routingCapability: control.routingCapability,
            connectionGeneration: connectionGeneration,
            snapshot: snapshot
          )
          return AudioSourceSwitchExecution(
            result: .completed(completion),
            snapshot: snapshot,
            localAddressCache: cacheUpdate
          )
        }
      } catch {
        try checkCancellation(control)
        if let failure = error as? AudioSourceSwitchFailure {
          if failure == .malformedResponse { throw failure }
        }
        if let linkError = error as? BmapLinkError {
          switch linkError {
          case .cancelled:
            throw AudioSourceSwitchFailure.cancelled
          case .notConnected, .transportClosed:
            throw AudioSourceSwitchFailure.disconnected
          case .timeout:
            break
          case .protocolError(let detail):
            switch detail.code.protocolErrorKind {
            case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
              throw AudioSourceSwitchFailure.unsupported
            default:
              break
            }
          default:
            break
          }
        } else if error is CancellationError {
          throw AudioSourceSwitchFailure.cancelled
        } else if error is BmapDecodeError {
          throw AudioSourceSwitchFailure.malformedResponse
        }
      }

      // Also watch `5.1`: some firmware makes the target active directly.
      let activeRemaining = deadline > clock.now() ? deadline - clock.now() : Self.nanoseconds(listTimeout)
      do {
        let source = try await readActiveSource(
          using: link,
          timeout: Self.minDuration(listTimeout, activeRemaining)
        )
        try checkCancellation(control)
        if source.type == .bluetooth, source.activeAddress == target {
          snapshot = snapshot.updatingActiveSource(source)
          let completion = AudioSourceSwitchCompletion(
            target: target,
            outcome: .connected,
            confirmation: .activeSourceReadback,
            routingCapability: control.routingCapability,
            connectionGeneration: connectionGeneration,
            snapshot: snapshot
          )
          return AudioSourceSwitchExecution(
            result: .completed(completion),
            snapshot: snapshot,
            localAddressCache: cacheUpdate
          )
        }
      } catch {
        try checkCancellation(control)
        if let linkError = error as? BmapLinkError {
          switch linkError {
          case .cancelled:
            throw AudioSourceSwitchFailure.cancelled
          case .notConnected, .transportClosed:
            throw AudioSourceSwitchFailure.disconnected
          default:
            break
          }
        } else if error is CancellationError {
          throw AudioSourceSwitchFailure.cancelled
        }
      }

      let after = clock.now()
      if after >= deadline {
        throw AudioSourceSwitchFailure.connectTimeout
      }
      try checkCancellation(control)
      let sleepNanos = min(Self.nanoseconds(pollInterval), deadline - after)
      do {
        try await clock.sleep(for: Self.durationFromNanoseconds(sleepNanos))
      } catch {
        throw AudioSourceSwitchFailure.cancelled
      }
    }
  }

  // MARK: - Read-only confirmation polling

  private func confirmActiveSource(
    target: DeviceAddress,
    timeout: Duration,
    control: AudioSourceSwitchControl,
    using link: BmapLink,
    onProgress: @Sendable (AudioSourceSwitchProgress) async -> Void
  ) async throws -> AudioSource {
    let start = clock.now()
    let deadline = Self.saturatingAdd(start, Self.nanoseconds(timeout))
    var attempt = 0
    var lastObserved: DeviceAddress?
    while true {
      let now = clock.now()
      if attempt > 0 && now >= deadline {
        throw AudioSourceSwitchFailure.unconfirmed(
          .activeSourceNotTarget(lastObserved: lastObserved))
      }
      attempt += 1
      try checkCancellation(control)
      await onProgress(.waitingForActiveSource(target: target, attempt: attempt))

      let remaining = deadline > now ? deadline - now : Self.nanoseconds(listTimeout)
      do {
        let source = try await readActiveSource(
          using: link,
          timeout: Self.minDuration(listTimeout, remaining)
        )
        try checkCancellation(control)
        lastObserved = source.activeAddress
        if source.type == .bluetooth, source.activeAddress == target {
          return source
        }
      } catch {
        try checkCancellation(control)
        if let linkError = error as? BmapLinkError {
          switch linkError {
          case .cancelled:
            throw AudioSourceSwitchFailure.cancelled
          case .notConnected, .transportClosed:
            throw AudioSourceSwitchFailure.disconnected
          case .protocolError(let detail):
            switch detail.code.protocolErrorKind {
            case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
              throw AudioSourceSwitchFailure.unconfirmed(
                .activeSourceNotTarget(lastObserved: lastObserved))
            default:
              break
            }
          default:
            break
          }
        } else if error is CancellationError {
          throw AudioSourceSwitchFailure.cancelled
        } else if error is BmapDecodeError {
          // Malformed active-source readback is never confirmation; a single
          // reconciliation pass may still recover, but wait bounded.
          lastObserved = nil
        }
      }

      let after = clock.now()
      if after >= deadline {
        throw AudioSourceSwitchFailure.unconfirmed(
          .activeSourceNotTarget(lastObserved: lastObserved))
      }
      try checkCancellation(control)
      let sleepNanos = min(Self.nanoseconds(pollInterval), deadline - after)
      do {
        try await clock.sleep(for: Self.durationFromNanoseconds(sleepNanos))
      } catch {
        throw AudioSourceSwitchFailure.cancelled
      }
    }
  }

  private func readActiveSource(using link: BmapLink, timeout: Duration) async throws -> AudioSource {
    let response = try await link.request(
      BmapRequests.getActiveSource(),
      expecting: .status,
      timeout: timeout,
      tag: "sources.switch.active"
    )
    return try AudioSource(payload: response.payload)
  }

  // MARK: - Validation/utilities

  private func checkCancellation(_ control: AudioSourceSwitchControl) throws {
    if Task.isCancelled || control.isCancelled {
      throw AudioSourceSwitchFailure.cancelled
    }
  }

  /// Validates the two documented `4.12` response shapes defensively: a
  /// 7-byte RESULT ending in the target address, or an 8-byte STATUS whose
  /// last six bytes are the target address. Leading placeholder bytes are not
  /// interpreted.
  static func isAcceptedRouteResponse(_ response: BmapResponse, target: DeviceAddress) -> Bool {
    switch response.operator {
    case .result:
      return response.payload.count == 7
        && Array(response.payload.suffix(6)) == target.bytes
    case .status:
      return response.payload.count == 8
        && Array(response.payload.suffix(6)) == target.bytes
    default:
      return false
    }
  }

  static func nanoseconds(_ duration: Duration) -> UInt64 {
    let components = duration.components
    let seconds = max(Int64(0), components.seconds)
    let attoseconds = max(Int64(0), components.attoseconds)
    let secondsPart = UInt64(seconds).multipliedReportingOverflow(by: 1_000_000_000)
    if secondsPart.overflow { return UInt64.max }
    let fractionPart = UInt64(attoseconds / 1_000_000_000)
    let sum = secondsPart.partialValue.addingReportingOverflow(fractionPart)
    return sum.overflow ? UInt64.max : sum.partialValue
  }

  static func durationFromNanoseconds(_ nanos: UInt64) -> Duration {
    let seconds = min(nanos / 1_000_000_000, UInt64(Int64.max))
    let remainder = nanos % 1_000_000_000
    let attoseconds = Int64(remainder) * 1_000_000_000
    return Duration(secondsComponent: Int64(seconds), attosecondsComponent: attoseconds)
  }

  static func minDuration(_ lhs: Duration, _ rhsNanos: UInt64) -> Duration {
    let lhsNanos = nanoseconds(lhs)
    let chosen = min(lhsNanos, rhsNanos)
    // Avoid a zero timeout for requests that still execute at the deadline.
    return durationFromNanoseconds(max(1, chosen))
  }

  static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
    let (sum, overflow) = lhs.addingReportingOverflow(rhs)
    return overflow ? UInt64.max : sum
  }
}

// MARK: - Snapshot reconciliation helpers

extension AudioSourcesSnapshot {
  /// Reuses loaded/failed per-host metadata from a caller-provided snapshot
  /// for hosts present in the fresh fast pass. Host list order, active/This Mac
  /// selection, and partial fast-pass failures stay from the fresh pass.
  func mergingKnownMetadata(from known: AudioSourcesSnapshot?) -> AudioSourcesSnapshot {
    guard let known else { return self }
    let knownByAddress = Dictionary(uniqueKeysWithValues: known.remembered.map { ($0.address, $0) })
    let merged = remembered.map { host -> RememberedHost in
      guard let previous = knownByAddress[host.address],
        previous.metadataState != .loading
      else {
        return host
      }
      return RememberedHost(
        address: host.address,
        name: previous.name,
        isConnected: previous.isConnected,
        isConnectionKnown: previous.isConnectionKnown,
        isActive: host.isActive,
        isThisMac: host.isThisMac,
        flags: previous.flags,
        metadataState: previous.metadataState
      )
    }
    return AudioSourcesSnapshot(
      remembered: merged,
      activeAddress: activeAddress,
      activeAddresses: activeAddresses,
      auxiliaryActive: auxiliaryActive,
      thisMacAddress: thisMacAddress,
      activeReported: activeReported,
      lastUpdated: lastUpdated,
      hostListFailure: hostListFailure,
      activeSourceFailure: activeSourceFailure,
      localAddressFailure: localAddressFailure
    )
  }

  func updatingActiveSource(_ source: AudioSource) -> AudioSourcesSnapshot {
    let newActive = source.type == .bluetooth ? source.activeAddress : nil
    let newActiveAddresses: [DeviceAddress] =
      source.type == .bluetooth ? source.addresses : []
    let updatedHosts = remembered.map { host in
      RememberedHost(
        address: host.address,
        name: host.name,
        isConnected: host.isConnected,
        isConnectionKnown: host.isConnectionKnown,
        isActive: newActive != nil && host.address == newActive,
        isThisMac: host.isThisMac,
        flags: host.flags,
        metadataState: host.metadataState
      )
    }
    return AudioSourcesSnapshot(
      remembered: updatedHosts,
      activeAddress: newActive,
      activeAddresses: newActiveAddresses,
      auxiliaryActive: source.auxiliaryActive,
      thisMacAddress: thisMacAddress,
      activeReported: source.activeReported,
      lastUpdated: lastUpdated,
      hostListFailure: hostListFailure,
      activeSourceFailure: nil,
      localAddressFailure: localAddressFailure
    )
  }

  func updatingHostLinked(address: DeviceAddress, linked: Bool) -> AudioSourcesSnapshot {
    replacingHostForSwitch(address: address) { host in
      RememberedHost(
        address: host.address,
        name: host.name,
        isConnected: linked,
        isConnectionKnown: true,
        isActive: host.isActive,
        isThisMac: host.isThisMac,
        flags: linked ? (host.flags | 0x01) : (host.flags & ~0x01),
        metadataState: host.metadataState
      )
    }
  }

  private func replacingHostForSwitch(
    address: DeviceAddress,
    transform: (RememberedHost) -> RememberedHost
  ) -> AudioSourcesSnapshot {
    guard let index = remembered.firstIndex(where: { $0.address == address }) else {
      return self
    }
    var updated = remembered
    updated[index] = transform(updated[index])
    return AudioSourcesSnapshot(
      remembered: updated,
      activeAddress: activeAddress,
      activeAddresses: activeAddresses,
      auxiliaryActive: auxiliaryActive,
      thisMacAddress: thisMacAddress,
      activeReported: activeReported,
      lastUpdated: lastUpdated,
      hostListFailure: hostListFailure,
      activeSourceFailure: activeSourceFailure,
      localAddressFailure: localAddressFailure
    )
  }
}
