import BmapCore
import BmapLink
import Foundation

/// Transport-agnostic headphone session/lifecycle owner above `BmapLink`.
///
/// `HeadphoneSession` owns connection/reconnection, idle release, clean
/// shutdown, the read-only capability snapshot, the typed `2.2` battery
/// read/push hook (QC-11), and the typed `31.3` listening-mode read/switch/push
/// hook (QC-12). Other typed operations (EQ, audio sources) stay layered on
/// `withLink(_:)` so the lifecycle state machine stays small.
///
/// Module boundary: Foundation + `os` logging + `BmapCore`/`BmapLink` only. It
/// never imports CoreBluetooth or IOBluetooth; a transport adapter supplies a
/// `HeadphoneConnectionFactory` that returns a `BmapTransport` plus redacted
/// diagnostics.
///
/// Lifecycle summary:
/// - `activate()` / `panelDidOpen()` connect with a timeout, attach a
///   `BmapLink` and start its event listener immediately, then read `0.3`
///   (product ID) and `0.5` (firmware) using GET-only traffic.
/// - An unexpected drop gets one immediate fresh retry, then exponential
///   backoff 1 s, 2 s, 4 s, 8 s, 16 s, 30 s (capped) while activated. Retries
///   stop on deactivate/disconnect/shutdown, permanent Bluetooth
///   off/unauthorized/unsupported, or when the idle timer releases the session.
/// - The idle timer defaults to 45 s. Panel open, `recordActivity()`, and
///   `withLink(_:)` operations reset/pause it. `deactivate()` /
///   `disconnectNow()` close the link and cancel discovery/connect/backoff;
///   `disconnectNow()` guarantees no further attempts until explicitly
///   re-activated or `retryNow()` is called.
/// - `shutdown()` additionally finishes `stateUpdates`, for clean app quit.
public actor HeadphoneSession {
  private struct AttemptDescriptor: Sendable {
    let number: Int
    let isReconnect: Bool
  }

  private struct PendingAttempt: Sendable {
    let descriptor: AttemptDescriptor
    let delay: Duration
  }

  private enum FailureClassification {
    case permanent(UnavailableReason, SessionError)
    case transient(SessionError)
    case failed(SessionFailureReason, SessionError)
  }

  private enum ProbeAbort: Error {
    case stale
  }

  // MARK: - Public read model

  /// Every state transition, in order. The stream is unbounded and finishes on
  /// `shutdown()`/deinit. Read the current snapshot with `state`/`snapshot()`.
  public nonisolated let stateUpdates: AsyncStream<SessionState>
  /// Validated unsolicited `2.2` STATUS battery pushes from the current ready
  /// link, tagged with the connection generation. Finishes on `shutdown()`.
  public nonisolated let batteryUpdates: AsyncStream<BatteryPush>
  /// Validated unsolicited `31.3` STATUS listening-mode pushes from the
  /// current ready link, tagged with the connection generation. Finishes on
  /// `shutdown()`.
  public nonisolated let modeUpdates: AsyncStream<ModePush>
  /// Audio-source switch progress/prompt/completion/failure events (QC-17)
  /// for pending UI, automation hooks, and future rules. Finishes on
  /// `shutdown()`.
  public nonisolated let audioSourceSwitchEvents: AsyncStream<AudioSourceSwitchEvent>
  /// Pairing stage/failure/phase/source-refresh events (QC-18) for the panel
  /// and future automation hooks. Finishes on `shutdown()`.
  public nonisolated let pairingEvents: AsyncStream<PairingEvent>
  private let stateContinuation: AsyncStream<SessionState>.Continuation
  private let batteryContinuation: AsyncStream<BatteryPush>.Continuation
  private let modeContinuation: AsyncStream<ModePush>.Continuation
  private let audioSourceSwitchContinuation: AsyncStream<AudioSourceSwitchEvent>.Continuation
  private var stateStreamFinished = false

  private var _state: SessionState = .idle
  private var _deviceInfo: DeviceInfo?
  private var _capabilities: DeviceCapabilities?
  private var _lastError: SessionError?
  private var _lastFallbackFailure: ClassicFallbackFailure?
  private var _audioSourceRoutingCapability: RoutingCapability = .unknown
  private var _pairingStatus: PairingStatus = .initial
  private var currentLinkGeneration: UInt64 = 0

  public var state: SessionState { _state }
  public var deviceInfo: DeviceInfo? { _deviceInfo }
  public var capabilities: DeviceCapabilities? { _capabilities }
  public var lastError: SessionError? { _lastError }
  public var lastFallbackFailure: ClassicFallbackFailure? { _lastFallbackFailure }
  public var pairingStatus: PairingStatus { _pairingStatus }
  /// Generation of the currently attached link, or `0` when none is attached.
  public var connectionGeneration: UInt64 {
    currentLinkID == nil ? 0 : currentLinkGeneration
  }

  public func snapshot() -> SessionSnapshot {
    SessionSnapshot(
      state: _state,
      deviceInfo: _deviceInfo,
      capabilities: _capabilities,
      lastError: _lastError,
      connectionGeneration: connectionGeneration,
      audioSourceRoutingCapability: _audioSourceRoutingCapability,
      pairingStatus: _pairingStatus,
      lastFallbackFailure: _lastFallbackFailure
    )
  }

  // MARK: - Dependencies

  private let connectionFactory: any HeadphoneConnectionFactory
  private let classicConnectionFactory: (any HeadphoneConnectionFactory)?
  private var classicFallbackEnabled: Bool
  private var explicitClassicNextAttempt = false
  private let clock: any BmapClock
  private let configuration: SessionConfiguration
  private let capabilityOverrides: [UInt16: DeviceCapabilityOverride]
  private let logger: any SessionLogger
  private let trace: (@Sendable (BmapTraceEvent) -> Void)?
  private let pairingController: PairingController

  // MARK: - Lifecycle state

  private var isActivated = false
  private var isShutDown = false
  private var isPanelOpen = false
  private var activeOperationIDs: Set<UUID> = []

  private var idleTask: Task<Void, Never>?
  private var idleTimerGeneration: UInt64 = 0

  private var attemptEpoch: UInt64 = 0
  private var connectionTask: Task<Void, Never>?
  private var connectionTaskEpoch: UInt64 = 0
  private var activeAttemptToken: UUID?
  private var pendingAttempt: PendingAttempt?

  private var currentLink: BmapLink?
  private var currentLinkID: UUID?
  private var currentLinkAttemptNumber: Int = 0
  private var linkEventsTask: Task<Void, Never>?
  /// Single-flight token for `selectMode`: concurrent switches are rejected
  /// with `.modeSwitchInProgress` instead of sending overlapping STARTs.
  private var activeModeSwitchToken: UUID?
  /// Single-flight token for guarded Immersive writes: concurrent `set` calls
  /// are rejected with `.busy` so at most one write sequence can be active.
  private var activeImmersiveSetToken: UUID?
  /// Single-flight token for EQ writes (single band or preset apply):
  /// concurrent set/apply calls are rejected with `.busy` so overlapping
  /// SETGET sequences can never be active at once.
  private var activeEQWriteToken: UUID?
  /// Per-connection cache for `4.9` local address (QC-16). Only deterministic
  /// results (success/unsupported/malformed) are stored; transient failures
  /// are retried on the next fast pass.
  private var audioSourcesLocalAddressCache: AudioSourcesLocalAddressCache?
  /// Single-flight token for audio-source switching (QC-17). Concurrent switch
  /// calls fail with `.busy` before any traffic.
  private var activeAudioSourceSwitchToken: UUID?
  private var activeAudioSourceSwitchControl: AudioSourceSwitchControl?

  // MARK: - Serialized withLink gate (QC-14)
  //
  // `BmapLink` serializes individual requests, but a multi-request guarded
  // sequence must not have another broker request interleave between its mode
  // check, Immersive read, SETGET, read-back, and post-write mode check. This
  // FIFO gate serializes whole `withLink` closures so those sequences are
  // atomic with respect to other session operations.
  private struct LinkOperationWaiter {
    let id: UUID
    let continuation: CheckedContinuation<Void, Error>
  }
  private var linkOperationActive = false
  private var linkOperationWaiters: [LinkOperationWaiter] = []
  private var cancelledLinkWaiterIDs: Set<UUID> = []

  public init(
    connectionFactory: any HeadphoneConnectionFactory,
    classicConnectionFactory: (any HeadphoneConnectionFactory)? = nil,
    classicFallbackEnabled: Bool = false,
    clock: any BmapClock = BmapSystemClock(),
    configuration: SessionConfiguration = SessionConfiguration(),
    capabilityOverrides: [UInt16: DeviceCapabilityOverride] = [:],
    logger: any SessionLogger = OSLogSessionLogger(),
    trace: (@Sendable (BmapTraceEvent) -> Void)? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.connectionFactory = connectionFactory
    self.classicConnectionFactory = classicConnectionFactory
    self.classicFallbackEnabled = classicFallbackEnabled && classicConnectionFactory != nil
    self.clock = clock
    self.configuration = configuration
    self.capabilityOverrides = capabilityOverrides
    self.logger = logger
    self.trace = trace
    let pairingController = PairingController(
      configuration: configuration, clock: clock, now: now)
    self.pairingController = pairingController
    self.pairingEvents = pairingController.events
    let (stream, continuation) = AsyncStream<SessionState>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.stateUpdates = stream
    self.stateContinuation = continuation
    let (batteryStream, batteryCont) = AsyncStream<BatteryPush>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.batteryUpdates = batteryStream
    self.batteryContinuation = batteryCont
    let (modeStream, modeCont) = AsyncStream<ModePush>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.modeUpdates = modeStream
    self.modeContinuation = modeCont
    let (switchStream, switchCont) = AsyncStream<AudioSourceSwitchEvent>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.audioSourceSwitchEvents = switchStream
    self.audioSourceSwitchContinuation = switchCont
  }

  deinit {
    stateContinuation.finish()
    batteryContinuation.finish()
    modeContinuation.finish()
    audioSourceSwitchContinuation.finish()
  }

  // MARK: - Public lifecycle API

  /// Activates the session and connects if idle/unavailable/failed. If already
  /// connecting/reconnecting this refreshes activity without restarting the
  /// current attempt; if ready it resets the idle timer.
  public func activate() {
    guard !isShutDown else { return }
    log(.info, "activate requested")
    switch _state {
    case .ready:
      recordActivity()
    case .connecting, .reconnecting:
      isActivated = true
      scheduleIdleTimer()
    case .idle, .unavailable, .failed:
      beginFreshActivation()
    }
  }

  /// Deactivates the session: cancels discovery/connect/backoff, closes the
  /// current link and stops all retries. The state stream stays open so the
  /// session can be activated again later.
  public func deactivate() async {
    guard !isShutDown else { return }
    log(.info, "deactivate requested")
    await stopLifecycle(clearLastError: true, reason: "deactivated")
  }

  /// Cancels discovery/connect/backoff and closes the current link, and
  /// guarantees no further automatic connection attempts (including stale
  /// in-flight factory results that race this call). Re-activate explicitly
  /// with `activate()` or `retryNow()`.
  public func disconnectNow() async {
    guard !isShutDown else { return }
    log(.info, "disconnectNow requested")
    await stopLifecycle(clearLastError: true, reason: "disconnected")
  }

  /// Resets backoff and performs an immediate fresh attempt. If already ready,
  /// this only records activity/resets the idle timer.
  public func retryNow() {
    guard !isShutDown else { return }
    if case .ready = _state {
      recordActivity()
      return
    }
    log(.info, "retryNow requested")
    beginFreshActivation()
  }

  /// Updates the opt-in Classic RFCOMM fallback preference (QC-24). The new
  /// preference is evaluated when the next connection attempt starts: it
  /// never tears down an active link and never opens RFCOMM when disabled.
  public func setClassicFallbackEnabled(_ enabled: Bool) {
    let effective = enabled && classicConnectionFactory != nil
    classicFallbackEnabled = effective
    if !effective {
      explicitClassicNextAttempt = false
    }
    log(
      .info,
      "Classic RFCOMM fallback \(effective ? "enabled (next activation/reconnect)" : "disabled")")
  }

  /// Explicit "Connect via Classic" action from diagnostics. Requires the
  /// fallback setting to be enabled; attempts RFCOMM only (no BLE attempt)
  /// and tears down an existing link if needed. Applies to this activation
  /// only; later reconnects return to the configured BLE-first policy.
  public func connectViaClassic() async {
    guard !isShutDown, classicFallbackEnabled, classicConnectionFactory != nil else {
      log(.debug, "explicit Classic RFCOMM connect ignored (fallback disabled/unavailable)")
      return
    }
    let panelWasOpen = isPanelOpen
    log(.info, "explicit Classic RFCOMM connect requested")
    if case .idle = _state {
      explicitClassicNextAttempt = true
      beginFreshActivation()
      return
    }
    await stopLifecycle(clearLastError: true, reason: "switching to Classic RFCOMM")
    guard !isShutDown else { return }
    isPanelOpen = panelWasOpen
    explicitClassicNextAttempt = true
    beginFreshActivation()
  }

  /// Quits the session cleanly: closes the link, stops retries, and finishes
  /// `stateUpdates` so no listener task or stream is left stuck.
  public func shutdown() async {
    if isShutDown {
      finishStateStream()
      return
    }
    isShutDown = true
    log(.info, "shutdown requested")
    await stopLifecycle(clearLastError: true, reason: "shut down")
    await pairingController.finish()
    finishStateStream()
  }

  /// Panel-open hook: keeps the session active and pauses the idle timer.
  /// Opening the panel while idle/unavailable/failed starts a fresh connection.
  public func panelDidOpen() {
    guard !isShutDown else { return }
    isPanelOpen = true
    log(.debug, "panel opened")
    switch _state {
    case .idle, .unavailable, .failed:
      beginFreshActivation()
    case .connecting, .reconnecting, .ready:
      isActivated = true
      cancelIdleTimer()
    }
  }

  /// Panel-close hook: activity stops; the idle timer starts/resets and will
  /// release the link (or cancel an in-flight reconnect) after `idleTimeout`.
  public func panelDidClose() {
    guard !isShutDown else { return }
    isPanelOpen = false
    log(.debug, "panel closed")
    if isActivated {
      scheduleIdleTimer()
    }
  }

  /// Records user/request activity and resets the idle timer (unless the panel
  /// is open or an operation is pending, in which case the timer is paused).
  public func recordActivity() {
    guard !isShutDown else { return }
    guard isActivated else { return }
    if isPanelOpen || !activeOperationIDs.isEmpty {
      cancelIdleTimer()
    } else {
      scheduleIdleTimer()
    }
  }

  /// Runs a typed operation against the ready `BmapLink` while holding the idle
  /// timer off and marking the session active. Whole `withLink` closures are
  /// serialized FIFO so multi-request guarded sequences (Immersive resolution/
  /// writes, mode switches) cannot interleave with other broker requests.
  /// Typed conveniences (battery, mode, EQ, …) are intentionally layered on
  /// this hook by future `HeadphoneClient` code rather than added to the state
  /// machine.
  public func withLink<T: Sendable>(
    _ operation: @Sendable (BmapLink) async throws -> T
  ) async throws -> T {
    guard !isShutDown, case .ready = _state, currentLink != nil else {
      throw SessionError.notReady
    }
    let operationID = UUID()
    activeOperationIDs.insert(operationID)
    cancelIdleTimer()
    do {
      try await acquireLinkOperationSlot()
    } catch {
      finishOperation(operationID)
      throw error
    }
    defer {
      releaseLinkOperationSlot()
      finishOperation(operationID)
    }
    guard !isShutDown, case .ready = _state, let link = currentLink else {
      throw SessionError.notReady
    }
    log(.debug, "operation started (pending \(activeOperationIDs.count))")
    return try await operation(link)
  }

  private func acquireLinkOperationSlot() async throws {
    guard !Task.isCancelled else { throw CancellationError() }
    if !linkOperationActive {
      linkOperationActive = true
      return
    }
    let waiterID = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, Error>) in
        if cancelledLinkWaiterIDs.remove(waiterID) != nil {
          continuation.resume(throwing: CancellationError())
          return
        }
        linkOperationWaiters.append(
          LinkOperationWaiter(id: waiterID, continuation: continuation))
      }
    } onCancel: {
      Task { [weak self] in
        await self?.cancelLinkOperationWaiter(id: waiterID)
      }
    }
  }

  private func cancelLinkOperationWaiter(id: UUID) {
    if let index = linkOperationWaiters.firstIndex(where: { $0.id == id }) {
      let waiter = linkOperationWaiters.remove(at: index)
      waiter.continuation.resume(throwing: CancellationError())
    } else if linkOperationActive {
      cancelledLinkWaiterIDs.insert(id)
    }
  }

  private func releaseLinkOperationSlot() {
    if !linkOperationWaiters.isEmpty {
      let next = linkOperationWaiters.removeFirst()
      next.continuation.resume(returning: ())
    } else {
      linkOperationActive = false
      cancelledLinkWaiterIDs.removeAll()
    }
  }

  private func failAllLinkOperationWaiters(_ error: Error) {
    let waiters = linkOperationWaiters
    linkOperationWaiters.removeAll()
    for waiter in waiters {
      waiter.continuation.resume(throwing: error)
    }
  }

  /// Reads `2.2` battery records on the ready link with a bounded timeout
  /// (QC-11). Read-only GET expecting STATUS; the session stays ready on
  /// timeout/error so the app can keep the last known battery marked stale.
  public func readBattery(timeout: Duration? = nil) async throws -> BatteryReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw SessionError.notReady
    }
    let generation = currentLinkGeneration
    let effectiveTimeout = timeout ?? configuration.batteryTimeout
    let records = try await withLink { link in
      let response = try await link.request(
        BmapRequests.getBattery(),
        expecting: .status,
        timeout: effectiveTimeout,
        tag: "session.battery"
      )
      return try BatteryRecord.decode(response.payload)
    }
    guard !isShutDown, case .ready = _state, currentLinkID == linkID,
      currentLinkGeneration == generation
    else {
      throw SessionError.notReady
    }
    return BatteryReadResult(records: records, connectionGeneration: generation)
  }

  /// Reads the `2.5` charging/cable state on the ready link with a bounded
  /// timeout (`chargingReadTimeout`, default 4 s; QC-20). Read-only GET
  /// expecting STATUS `[0/1]`: `1` = cable connected, `0` = on battery.
  ///
  /// Unsupported firmware (ERROR codes 3/4/5) and malformed/timeout/fault
  /// outcomes return `ChargingReadResult` with `state == nil` (and
  /// `isUnsupported`/`failure` set) so the UI can silently omit the indicator
  /// while the session stays ready. Only a not-ready/stale session throws
  /// `SessionError.notReady`; every result is guarded against shutdown,
  /// disconnect, link replacement, and connection-generation changes.
  public func readChargingState(timeout: Duration? = nil) async throws -> ChargingReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw SessionError.notReady
    }
    let generation = currentLinkGeneration
    let effectiveTimeout = timeout ?? configuration.chargingReadTimeout
    do {
      let state = try await withLink { link -> ChargingState in
        let response = try await link.request(
          BmapRequests.getCharging(),
          expecting: .status,
          timeout: effectiveTimeout,
          tag: "session.charging.read"
        )
        return try ChargingState(payload: response.payload)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw SessionError.notReady
      }
      return ChargingReadResult(
        state: state,
        connectionGeneration: generation,
        isUnsupported: false,
        failure: nil
      )
    } catch let error as SessionError {
      throw error
    } catch {
      // Stale/shut-down reads must never report a current-generation result.
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw SessionError.notReady
      }
      if let linkError = error as? BmapLinkError,
        let kind = linkError.protocolErrorKind
      {
        switch kind {
        case .blockNotSupported, .functionNotSupported, .operationNotSupportedOrAuthRequired:
          log(.debug, "charging state unsupported on this device")
          return ChargingReadResult(
            state: nil,
            connectionGeneration: generation,
            isUnsupported: true,
            failure: nil
          )
        default:
          break
        }
      }
      let failure = BatteryFailure.map(error)
      log(.warning, "charging state read failed: \(failure)")
      return ChargingReadResult(
        state: nil,
        connectionGeneration: generation,
        isUnsupported: false,
        failure: failure
      )
    }
  }

  // MARK: - Listening mode (QC-12)

  /// Reads `31.3` current listening mode on the ready link with a bounded
  /// timeout (`modeReadTimeout`, default 4 s). Read-only GET expecting STATUS;
  /// unknown/non-preset indices are preserved honestly. The session stays
  /// ready on timeout/error and all failures are mapped to
  /// `ListeningModeFailure` so transport errors do not leak into the app.
  public func readMode(timeout: Duration? = nil) async throws -> ModeReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw ListeningModeFailure.notReady
    }
    let generation = currentLinkGeneration
    let effectiveTimeout = timeout ?? configuration.modeReadTimeout
    do {
      let mode = try await withLink { link -> ListeningMode in
        let response = try await link.request(
          BmapRequests.getCurrentMode(),
          expecting: .status,
          timeout: effectiveTimeout,
          tag: "session.mode.read"
        )
        return try ListeningMode.decode(response.payload)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw ListeningModeFailure.notReady
      }
      return ModeReadResult(mode: mode, connectionGeneration: generation)
    } catch {
      throw ListeningModeFailure.map(error)
    }
  }

  /// Switches to a Quiet/Aware/Immersion preset (`0/1/2`) with honest
  /// confirmation.
  ///
  /// Flow:
  /// 1. Validate that `index` is one of the three UI presets before anything is
  ///    sent; reject `3+`, custom slots, and `0xFF`.
  /// 2. Reject concurrent calls with `.modeSwitchInProgress` (single-flight;
  ///    only one START may be outstanding per session).
  /// 3. Send `31.3` START `[index, announce]` (announce defaults to silent `0`)
  ///    and wait up to `modeSwitchTimeout` (default 4 s) for a `RESULT` whose
  ///    one-byte payload equals the requested index. Optional `PROCESSING`
  ///    packets are tolerated; unrelated/same-address `STATUS` pushes are
  ///    routed to `events` by `BmapLink` and never confirm the request; a
  ///    mismatched `RESULT` is rejected by the payload filter and treated as
  ///    unconfirmed.
  /// 4. On timeout (including after a mismatched RESULT) perform exactly one
  ///    read-only `31.3` GET bounded by `modeConfirmReadTimeout` (default 1 s).
  ///    If that fresh GET returns the requested index, the switch is confirmed
  ///    (`confirmedByFreshRead == true`); otherwise it fails with
  ///    `.mismatchedMode` or the GET failure. Device ERROR replies fail
  ///    immediately with `.deviceError` and never trigger a read-back or retry.
  ///
  /// Results are guarded against shutdown, state change, link replacement, and
  /// connection-generation changes.
  public func selectMode(
    index: UInt8,
    announce: Bool = false,
    timeout: Duration? = nil
  ) async throws -> ModeSwitchResult {
    guard let preset = ListeningModePreset(index: index) else {
      throw ListeningModeFailure.invalidMode(index)
    }
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw ListeningModeFailure.notReady
    }
    guard activeModeSwitchToken == nil else {
      throw ListeningModeFailure.modeSwitchInProgress
    }
    let token = UUID()
    activeModeSwitchToken = token
    defer {
      if activeModeSwitchToken == token {
        activeModeSwitchToken = nil
      }
    }

    let generation = currentLinkGeneration
    let effectiveTimeout = timeout ?? configuration.modeSwitchTimeout
    let confirmTimeout = configuration.modeConfirmReadTimeout
    let startPacket: BmapPacket
    do {
      startPacket = try BmapRequests.startMode(index: preset.index, announce: announce)
    } catch {
      throw ListeningModeFailure.map(error)
    }

    do {
      let result = try await withLink { link -> ModeSwitchResult in
        do {
          let response = try await link.request(
            startPacket,
            expecting: .result,
            timeout: effectiveTimeout,
            tag: "session.mode.switch",
            payloadMatches: { response in
              response.payload.count == 1 && response.payload[0] == preset.index
            }
          )
          guard response.payload.count == 1, response.payload[0] == preset.index else {
            throw ListeningModeFailure.unexpectedResponse(
              "RESULT payload [\(hexString(response.payload))]")
          }
          return ModeSwitchResult(
            requestedIndex: preset.index,
            mode: preset.listeningMode,
            connectionGeneration: generation,
            confirmedByFreshRead: false
          )
        } catch let error as BmapLinkError {
          guard case .timeout = error else { throw error }
          // Exactly one read-only GET confirmation inside a bounded window.
          let confirmResponse = try await link.request(
            BmapRequests.getCurrentMode(),
            expecting: .status,
            timeout: confirmTimeout,
            tag: "session.mode.confirm"
          )
          let confirmedMode = try ListeningMode.decode(confirmResponse.payload)
          guard confirmedMode.rawValue == preset.index else {
            throw ListeningModeFailure.mismatchedMode(
              requested: preset.index,
              actual: confirmedMode.rawValue
            )
          }
          return ModeSwitchResult(
            requestedIndex: preset.index,
            mode: confirmedMode,
            connectionGeneration: generation,
            confirmedByFreshRead: true
          )
        }
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation, activeModeSwitchToken == token
      else {
        throw ListeningModeFailure.notReady
      }
      return result
    } catch {
      throw ListeningModeFailure.map(error)
    }
  }

  // MARK: - Immersive Audio (QC-14)

  /// Read-only Immersive Audio GET on the device's resolved capability path.
  /// Strictly validates the payload; `5.15` requires one byte 0/1/2 and
  /// `31.10` requires the exact five-byte tuple with supported spatial.
  public func readImmersive(timeout: Duration? = nil) async throws -> ImmersiveAudioReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID,
      let capabilities = _capabilities
    else {
      throw ImmersiveAudioFailure.notReady
    }
    let path = capabilities.immersivePath
    guard path != .none else {
      throw ImmersiveAudioFailure.unsupportedPath
    }
    let generation = currentLinkGeneration
    let controller = ImmersiveAudioController(
      path: path,
      writesEnabled: capabilities.supportsImmersiveWrites,
      connectionGeneration: generation,
      readTimeout: timeout ?? configuration.immersiveReadTimeout,
      writeTimeout: configuration.immersiveWriteTimeout
    )
    do {
      let result = try await withLink { link in
        try await controller.read(using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw ImmersiveAudioFailure.notReady
      }
      return result
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }
  }

  /// Read-only `31.3` + Immersive resolution (`0xFF` merge) inside one
  /// serialized `withLink` closure. Sends only GET requests; never SETGET or
  /// START. A `0xFF` state that reads Off/unknown/unsupported or fails stays
  /// unresolved rather than becoming a confirmed Immersion preset.
  public func resolveImmersiveMode(timeout: Duration? = nil)
    async throws -> ImmersiveModeResolution
  {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID,
      let capabilities = _capabilities
    else {
      throw ImmersiveAudioFailure.notReady
    }
    let path = capabilities.immersivePath
    let generation = currentLinkGeneration
    let controller = ImmersiveAudioController(
      path: path,
      writesEnabled: capabilities.supportsImmersiveWrites,
      connectionGeneration: generation,
      readTimeout: timeout ?? configuration.immersiveReadTimeout,
      writeTimeout: configuration.immersiveWriteTimeout
    )
    do {
      let result = try await withLink { link in
        try await controller.resolveCurrentMode(using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw ImmersiveAudioFailure.notReady
      }
      return result
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }
  }

  /// Guarded Still/Motion write (QC-14). The entire mode check, read-only
  /// `0xFF` resolution, guarded read-modify-write, echo/read-back verification,
  /// and post-write mode check run in a single serialized `withLink` closure.
  /// Concurrent calls are rejected with `.busy`; no fallback write is ever
  /// attempted.
  public func setImmersive(
    _ target: ImmersiveSpatialTarget,
    timeout: Duration? = nil
  ) async throws -> ImmersiveAudioSetResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID,
      let capabilities = _capabilities
    else {
      throw ImmersiveAudioFailure.notReady
    }
    guard capabilities.immersivePath != .none else {
      throw ImmersiveAudioFailure.unsupportedPath
    }
    guard capabilities.supportsImmersiveWrites else {
      throw ImmersiveAudioFailure.writesDisabled
    }
    guard activeImmersiveSetToken == nil else {
      throw ImmersiveAudioFailure.busy
    }
    let token = UUID()
    activeImmersiveSetToken = token
    defer {
      if activeImmersiveSetToken == token {
        activeImmersiveSetToken = nil
      }
    }

    let generation = currentLinkGeneration
    let controller = ImmersiveAudioController(
      path: capabilities.immersivePath,
      writesEnabled: true,
      connectionGeneration: generation,
      readTimeout: timeout ?? configuration.immersiveReadTimeout,
      writeTimeout: timeout ?? configuration.immersiveWriteTimeout
    )
    do {
      let result = try await withLink { link in
        try await controller.set(target, using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation, activeImmersiveSetToken == token
      else {
        throw ImmersiveAudioFailure.notReady
      }
      return result
    } catch {
      throw ImmersiveAudioFailure.map(error)
    }
  }

  // MARK: - Manual 3-band EQ (QC-15)

  /// Read-only `1.7` GET expecting STATUS with a strict 12-byte EQ profile
  /// decode (`EQProfile(payload:)`), preserving device-reported signed
  /// min/max/current values. Bounded by `eqReadTimeout` (default 4 s); the
  /// session stays ready on timeout/error. All failures map to `EQFailure`.
  public func readEQ(timeout: Duration? = nil) async throws -> EQReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw EQFailure.notReady
    }
    let generation = currentLinkGeneration
    let controller = EQController(
      connectionGeneration: generation,
      readTimeout: timeout ?? configuration.eqReadTimeout,
      writeTimeout: configuration.eqWriteTimeout
    )
    do {
      let result = try await withLink { link in
        try await controller.read(using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw EQFailure.notReady
      }
      return result
    } catch {
      throw EQFailure.map(error)
    }
  }

  /// Verified single-band EQ write: fresh read, device-range validation,
  /// exact SETGET echo, and read-back verification of target + siblings, all
  /// inside one serialized `withLink` closure. Validates protocol range before
  /// any request; concurrent writes are rejected with `.busy`.
  public func setEQBand(
    _ band: EQBand,
    value: Int,
    timeout: Duration? = nil
  ) async throws -> EQBandWriteResult {
    guard BmapValidation.validEQRange.contains(value) else {
      throw EQFailure.invalidValue(value)
    }
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw EQFailure.notReady
    }
    guard activeEQWriteToken == nil else {
      throw EQFailure.busy
    }
    let token = UUID()
    activeEQWriteToken = token
    defer {
      if activeEQWriteToken == token {
        activeEQWriteToken = nil
      }
    }
    let generation = currentLinkGeneration
    let controller = EQController(
      connectionGeneration: generation,
      readTimeout: configuration.eqReadTimeout,
      writeTimeout: timeout ?? configuration.eqWriteTimeout
    )
    do {
      let result = try await withLink { link in
        try await controller.setBand(band, to: value, using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation, activeEQWriteToken == token
      else {
        throw EQFailure.notReady
      }
      return result
    } catch {
      throw EQFailure.map(error)
    }
  }

  /// Verified preset/multi-band apply inside one serialized `withLink` closure:
  /// fresh read, upfront device-range validation, diffing only non-matching
  /// bands, sequential verified writes Bass → Mid → Treble, and stop-on-first-
  /// failure with `.partialApply` context. No retry/fallback writes.
  public func applyEQ(
    _ targets: [EQBand: Int],
    timeout: Duration? = nil
  ) async throws -> EQApplyResult {
    for band in EQBand.allCases {
      if let value = targets[band], !BmapValidation.validEQRange.contains(value) {
        throw EQFailure.invalidValue(value)
      }
    }
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw EQFailure.notReady
    }
    guard activeEQWriteToken == nil else {
      throw EQFailure.busy
    }
    let token = UUID()
    activeEQWriteToken = token
    defer {
      if activeEQWriteToken == token {
        activeEQWriteToken = nil
      }
    }
    let generation = currentLinkGeneration
    let controller = EQController(
      connectionGeneration: generation,
      readTimeout: configuration.eqReadTimeout,
      writeTimeout: timeout ?? configuration.eqWriteTimeout
    )
    do {
      let result = try await withLink { link in
        try await controller.apply(targets, using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation, activeEQWriteToken == token
      else {
        throw EQFailure.notReady
      }
      return result
    } catch {
      throw EQFailure.map(error)
    }
  }

  // MARK: - Now-playing metadata (QC-23)

  /// Read-only `5.6` START enumeration collecting `STATUS` attribute records
  /// with a quiet window and bounded timeout. No writes other than the `5.6`
  /// START enumeration are sent; the session stays ready on timeout/error and
  /// failures map to `NowPlayingFailure`. Results are guarded against shutdown,
  /// link replacement, and generation changes.
  public func readNowPlaying(timeout: Duration? = nil) async throws -> NowPlayingReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw NowPlayingFailure.notReady
    }
    let generation = currentLinkGeneration
    let reader = NowPlayingReader(
      connectionGeneration: generation,
      timeout: timeout ?? configuration.nowPlayingReadTimeout,
      quietWindow: configuration.nowPlayingQuietWindow,
      stopAfter: configuration.nowPlayingMaxAttributes
    )
    do {
      let result = try await withLink { link in
        try await reader.read(using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw NowPlayingFailure.notReady
      }
      return result
    } catch {
      throw NowPlayingFailure.map(error)
    }
  }

  // MARK: - Audio Sources read model (QC-16)

  /// Fast audio-sources pass: `4.4` GET + `5.1` GET (+ cached/one-time `4.9`
  /// GET) over one serialized `withLink` closure with bounded per-request
  /// timeouts. Partial failures are preserved in the snapshot; no writes are
  /// ever sent. The session stays ready on timeout/error; all failures map to
  /// `AudioSourcesFailure`.
  public func readAudioSourcesFast(timeout: Duration? = nil) async throws -> AudioSourcesFastResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw AudioSourcesFailure.notReady
    }
    let generation = currentLinkGeneration
    let cached = audioSourcesLocalAddressCache
    let reader = AudioSourcesReader(
      listTimeout: timeout ?? configuration.audioSourcesListTimeout,
      metadataTimeout: configuration.audioSourcesMetadataTimeout
    )
    do {
      let pass = try await withLink { link in
        try await reader.readFast(
          using: link,
          cachedLocalAddress: cached,
          connectionGeneration: generation,
          now: Date()
        )
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw AudioSourcesFailure.notReady
      }
      if let cacheUpdate = pass.localAddressCache, cacheUpdate.isSticky,
        cacheUpdate.connectionGeneration == generation
      {
        audioSourcesLocalAddressCache = cacheUpdate
      }
      return AudioSourcesFastResult(
        snapshot: pass.snapshot,
        connectionGeneration: generation
      )
    } catch {
      throw AudioSourcesFailure.map(error)
    }
  }

  /// Sequential single-host metadata GET (`4.5`) bounded by
  /// `audioSourcesMetadataTimeout`. Read-only; the session stays ready on
  /// error/timeout and failures map to `AudioSourcesFailure`.
  public func readHostMetadata(
    address: DeviceAddress,
    timeout: Duration? = nil
  ) async throws -> HostMetadataReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw AudioSourcesFailure.notReady
    }
    let generation = currentLinkGeneration
    let reader = AudioSourcesReader(
      listTimeout: configuration.audioSourcesListTimeout,
      metadataTimeout: timeout ?? configuration.audioSourcesMetadataTimeout
    )
    do {
      let info = try await withLink { link in
        try await reader.readHostMetadata(address: address, using: link)
      }
      guard !isShutDown, case .ready = _state, currentLinkID == linkID,
        currentLinkGeneration == generation
      else {
        throw AudioSourcesFailure.notReady
      }
      return HostMetadataReadResult(
        address: address,
        info: info,
        rawPayload: info.rawPayload,
        connectionGeneration: generation
      )
    } catch {
      throw AudioSourcesFailure.map(error)
    }
  }

  // MARK: - Audio source switching (QC-17)

  /// Moves playback/connect state to a remembered host with safe fallbacks and
  /// read-only confirmation.
  ///
  /// The operation runs in one serialized `withLink` closure (FIFO with other
  /// session operations) and is single-flight: concurrent calls fail with
  /// `.busy` before any traffic. It first performs a fresh read-only fast pass
  /// (`4.4`/`5.1`/`4.9`) and `4.5` target check. An already-active target is a
  /// zero-write `.completed(... outcome: .alreadyActive)`.
  ///
  /// - Linked target: tries `4.12` START `[0x82, addr×6]` when capability is
  ///   unknown/supported and requires a matching RESULT/STATUS plus a fresh
  ///   `5.1` active-source confirmation. Unsupported ERROR codes 4/5/3 mark
  ///   `4.12` unsupported for this connection generation and fall back: while
  ///   the target is linked, no `4.2` is sent unless the caller passes explicit
  ///   `.disconnectHost(exactHost)` consent after a `.requiresConsent` prompt.
  /// - Unlinked target: if two other hosts are linked and `.connectWithTwoHosts`
  ///   consent is absent, returns `.requiresConsent` with zero STARTs. Otherwise
  ///   sends `4.1` START `[0x00, addr×6]` and polls `4.5`/`5.1` up to
  ///   `audioSourceConnectTimeout` (default 15 s).
  ///
  /// Cancellation stops polling and prevents further requests; a START already
  /// on the wire cannot be undone and may still finish on the headphones.
  /// All results/errors carry the connection generation and are guarded
  /// against shutdown, disconnect, product/link changes, and generation reuse.
  public func switchAudioSource(
    to target: DeviceAddress,
    consent: AudioSourceSwitchConsent? = nil,
    knownSnapshot: AudioSourcesSnapshot? = nil
  ) async throws -> AudioSourceSwitchResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw AudioSourceSwitchFailure.notReady
    }
    if let capabilities = _capabilities, !capabilities.audioSourcesSupported {
      throw AudioSourceSwitchFailure.unsupported
    }
    guard activeAudioSourceSwitchToken == nil else {
      throw AudioSourceSwitchFailure.busy
    }
    let token = UUID()
    activeAudioSourceSwitchToken = token
    let control = AudioSourceSwitchControl(routingCapability: _audioSourceRoutingCapability)
    activeAudioSourceSwitchControl = control
    defer {
      if activeAudioSourceSwitchToken == token {
        activeAudioSourceSwitchToken = nil
      }
      if activeAudioSourceSwitchControl === control {
        activeAudioSourceSwitchControl = nil
      }
    }

    let generation = currentLinkGeneration
    let cached = audioSourcesLocalAddressCache
    let switcher = AudioSourceSwitcher(
      connectionGeneration: generation,
      routeCommandTimeout: configuration.audioSourceRouteCommandTimeout,
      commandTimeout: configuration.audioSourceCommandTimeout,
      connectTimeout: configuration.audioSourceConnectTimeout,
      confirmTimeout: configuration.audioSourceConfirmTimeout,
      pollInterval: configuration.audioSourceSwitchPollInterval,
      listTimeout: configuration.audioSourcesListTimeout,
      metadataTimeout: configuration.audioSourcesMetadataTimeout,
      clock: clock
    )
    let continuation = audioSourceSwitchContinuation
    let onProgress: @Sendable (AudioSourceSwitchProgress) async -> Void = { progress in
      continuation.yield(
        AudioSourceSwitchEvent(
          operationID: token,
          target: target,
          connectionGeneration: generation,
          kind: .progress(progress)
        ))
    }
    let options = AudioSourceSwitchOptions(consent: consent, knownSnapshot: knownSnapshot)
    do {
      let execution = try await withLink { link in
        try await switcher.run(
          target: target,
          options: options,
          control: control,
          cachedLocalAddress: cached,
          using: link,
          onProgress: onProgress
        )
      }
      let isReadyNow: Bool
      if case .ready = _state { isReadyNow = true } else { isReadyNow = false }
      let stillCurrent =
        !isShutDown && isReadyNow && currentLinkID == linkID
        && currentLinkGeneration == generation && activeAudioSourceSwitchToken == token
      guard stillCurrent else {
        throw AudioSourceSwitchFailure.notReady
      }
      _audioSourceRoutingCapability = control.routingCapability
      if let cacheUpdate = execution.localAddressCache, cacheUpdate.isSticky,
        cacheUpdate.connectionGeneration == generation
      {
        audioSourcesLocalAddressCache = cacheUpdate
      }
      switch execution.result {
      case .completed(let completion):
        continuation.yield(
          AudioSourceSwitchEvent(
            operationID: token,
            target: target,
            connectionGeneration: generation,
            kind: .completed(
              outcome: completion.outcome,
              confirmation: completion.confirmation,
              routingCapability: completion.routingCapability
            )
          ))
      case .requiresConsent(let prompt, let capability, _):
        _ = capability
        continuation.yield(
          AudioSourceSwitchEvent(
            operationID: token,
            target: target,
            connectionGeneration: generation,
            kind: .promptRequired(prompt)
          ))
      case .unsupported(let reason, _, _, _):
        continuation.yield(
          AudioSourceSwitchEvent(
            operationID: token,
            target: target,
            connectionGeneration: generation,
            kind: .unsupported(reason: reason)
          ))
      }
      return execution.result
    } catch {
      let mapped = AudioSourceSwitchFailure.map(error)
      let isReadyNow: Bool
      if case .ready = _state { isReadyNow = true } else { isReadyNow = false }
      let stillCurrent =
        !isShutDown && isReadyNow && currentLinkID == linkID
        && currentLinkGeneration == generation && activeAudioSourceSwitchToken == token
      if stillCurrent {
        _audioSourceRoutingCapability = control.routingCapability
      }
      let final: AudioSourceSwitchFailure
      if mapped == .cancelled {
        if stillCurrent {
          final = .cancelled
        } else if isShutDown {
          final = .notReady
        } else {
          final = .disconnected
        }
      } else if mapped == .disconnected {
        final = .disconnected
      } else if !stillCurrent {
        final = .notReady
      } else {
        final = mapped
      }
      continuation.yield(
        AudioSourceSwitchEvent(
          operationID: token,
          target: target,
          connectionGeneration: generation,
          kind: final == .cancelled ? .cancelled : .failed(final)
        ))
      throw final
    }
  }

  /// Alias for `switchAudioSource(to:consent:knownSnapshot:)` matching the
  /// documented future rules/Mac-audio hook name.
  public func switchSource(
    to target: DeviceAddress,
    consent: AudioSourceSwitchConsent? = nil,
    knownSnapshot: AudioSourcesSnapshot? = nil
  ) async throws -> AudioSourceSwitchResult {
    try await switchAudioSource(
      to: target, consent: consent, knownSnapshot: knownSnapshot)
  }

  /// Marks the active audio-source switch as cancelled. Polling stops at the
  /// next cancellation check (or immediately if the caller also cancels its
  /// task, which cancels an in-flight `BmapLink` request). Already-sent STARTs
  /// cannot be undone on the headphones. Returns whether a switch was active.
  @discardableResult
  public func cancelAudioSourceSwitch() -> Bool {
    guard let control = activeAudioSourceSwitchControl else { return false }
    control.cancel()
    log(.debug, "audio-source switch cancellation requested")
    return true
  }

  // MARK: - Pairing (QC-18)

  /// Enters Bluetooth pairing mode on the headphones via `4.8` START `[0x01]`
  /// and confirms the pairing phase through a matching RESULT `[state, 1]` or
  /// bounded read-only `4.8` GET read-back. A double start while pairing is a
  /// zero-write `.alreadyPairing` no-op; overlapping start/cancel/refresh is
  /// rejected with `.busy` before any traffic. Unsupported capability or
  /// device `FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported` marks the
  /// generation unsupported with no repeated writes.
  public func startPairing() async throws -> PairingOperationResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw PairingFailure.notReady
    }
    let generation = currentLinkGeneration
    let supported = pairingSupportedForCurrentLink()
    let begin: PairingOperationBegin
    do {
      begin = try await pairingController.beginStart(
        generation: generation, pairingSupported: supported)
    } catch {
      _pairingStatus = await pairingController.currentStatus()
      throw PairingFailure.map(error, operation: .start)
    }
    switch begin {
    case .completed(let result):
      _pairingStatus = await pairingController.currentStatus()
      return result
    case .proceed(let handle):
      _pairingStatus = await pairingController.currentStatus()
      do {
        let result = try await withLink { link in
          try await pairingController.executeStart(handle: handle, using: link)
        }
        _pairingStatus = await pairingController.currentStatus()
        guard isPairingCurrent(linkID: linkID, generation: generation) else {
          _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
          throw pairingSessionLostFailure()
        }
        return result
      } catch {
        let mapped = await pairingController.abandon(
          handle: handle, operation: .start, error: error)
        _pairingStatus = await pairingController.currentStatus()
        guard isPairingCurrent(linkID: linkID, generation: generation) else {
          _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
          throw pairingSessionLostFailure()
        }
        throw mapped
      }
    }
  }

  /// Leaves pairing mode via `4.8` START `[0x00]` with RESULT or bounded
  /// read-only GET read-back confirmation. Cancel while idle or unsupported is
  /// a zero-write no-op; overlapping operations fail `.busy` without traffic.
  public func cancelPairing() async throws -> PairingOperationResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw PairingFailure.notReady
    }
    let generation = currentLinkGeneration
    let begin: PairingOperationBegin
    do {
      begin = try await pairingController.beginCancel(generation: generation)
    } catch {
      _pairingStatus = await pairingController.currentStatus()
      throw PairingFailure.map(error, operation: .cancel)
    }
    switch begin {
    case .completed(let result):
      _pairingStatus = await pairingController.currentStatus()
      return result
    case .proceed(let handle):
      _pairingStatus = await pairingController.currentStatus()
      do {
        let result = try await withLink { link in
          try await pairingController.executeCancel(handle: handle, using: link)
        }
        _pairingStatus = await pairingController.currentStatus()
        guard isPairingCurrent(linkID: linkID, generation: generation) else {
          _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
          throw pairingSessionLostFailure()
        }
        return result
      } catch {
        let mapped = await pairingController.abandon(
          handle: handle, operation: .cancel, error: error)
        _pairingStatus = await pairingController.currentStatus()
        guard isPairingCurrent(linkID: linkID, generation: generation) else {
          _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
          throw pairingSessionLostFailure()
        }
        throw mapped
      }
    }
  }

  /// Read-only `4.8` GET pairing state read-back. Updates the confirmed pairing
  /// phase and stage truthfully; no writes are ever sent.
  public func readPairingState() async throws -> PairingReadResult {
    guard !isShutDown, case .ready = _state, let linkID = currentLinkID else {
      throw PairingFailure.notReady
    }
    let generation = currentLinkGeneration
    let supported = pairingSupportedForCurrentLink()
    let begin: PairingOperationBegin
    do {
      begin = try await pairingController.beginRefresh(
        generation: generation, pairingSupported: supported)
    } catch {
      _pairingStatus = await pairingController.currentStatus()
      throw PairingFailure.map(error, operation: .refresh)
    }
    switch begin {
    case .completed:
      _pairingStatus = await pairingController.currentStatus()
      throw PairingFailure.busy
    case .proceed(let handle):
      do {
        let result = try await withLink { link in
          try await pairingController.executeRefresh(handle: handle, using: link)
        }
        _pairingStatus = await pairingController.currentStatus()
        guard isPairingCurrent(linkID: linkID, generation: generation) else {
          _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
          throw pairingSessionLostFailure()
        }
        return result
      } catch {
        let mapped = await pairingController.abandon(
          handle: handle, operation: .refresh, error: error)
        _pairingStatus = await pairingController.currentStatus()
        guard isPairingCurrent(linkID: linkID, generation: generation) else {
          _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
          throw pairingSessionLostFailure()
        }
        throw mapped
      }
    }
  }

  /// Alias for the pairing refresh hook name used by the AppModel/UI.
  public func refreshPairingState() async throws -> PairingReadResult {
    try await readPairingState()
  }

  /// Clears an inline pairing failure in the state machine without sending any
  /// traffic. If the failure confirmed the headphones are still pairing, the
  /// stage returns to `.pairing`; otherwise it returns to `.idle`.
  @discardableResult
  public func dismissPairingFailure() async -> PairingStatus {
    let status = await pairingController.dismissFailure()
    _pairingStatus = status
    return status
  }

  private func pairingSupportedForCurrentLink() -> Bool {
    (_capabilities?.pairingSupported ?? false)
      && _pairingStatus.capability != .unsupported
  }

  private func isPairingCurrent(linkID: UUID, generation: UInt64) -> Bool {
    guard !isShutDown else { return false }
    guard case .ready = _state else { return false }
    return currentLinkID == linkID && currentLinkGeneration == generation
  }

  private func pairingSessionLostFailure() -> PairingFailure {
    isShutDown ? .notReady : .disconnected
  }

  // MARK: - State helpers

  private func setState(_ newState: SessionState) {
    guard _state != newState else { return }
    _state = newState
    log(.info, "state -> \(newState)")
    if !stateStreamFinished {
      stateContinuation.yield(newState)
    }
  }

  private func finishOperation(_ id: UUID) {
    guard activeOperationIDs.remove(id) != nil else { return }
    log(.debug, "operation finished (pending \(activeOperationIDs.count))")
    if activeOperationIDs.isEmpty {
      scheduleIdleTimer()
    }
  }

  private func log(_ level: SessionLogLevel, _ message: String) {
    logger.log(
      SessionLogEntry(
        level: level,
        subsystem: OSLogSessionLogger.defaultSubsystem,
        category: OSLogSessionLogger.defaultCategory,
        message: message
      )
    )
  }

  private func finishStateStream() {
    guard !stateStreamFinished else { return }
    stateStreamFinished = true
    stateContinuation.finish()
    batteryContinuation.finish()
    modeContinuation.finish()
    audioSourceSwitchContinuation.finish()
  }

  // MARK: - Activation / stop

  private func beginFreshActivation() {
    isActivated = true
    _lastError = nil
    _lastFallbackFailure = nil
    _deviceInfo = nil
    _capabilities = nil
    _audioSourceRoutingCapability = .unknown
    cancelConnectionWork()
    setState(.connecting)
    scheduleIdleTimer()
    scheduleAttempt(
      AttemptDescriptor(number: 0, isReconnect: false),
      delay: .zero
    )
  }

  private func stopLifecycle(clearLastError: Bool, reason: String) async {
    isActivated = false
    isPanelOpen = false
    activeOperationIDs.removeAll()
    activeModeSwitchToken = nil
    activeImmersiveSetToken = nil
    activeEQWriteToken = nil
    activeAudioSourceSwitchToken = nil
    activeAudioSourceSwitchControl?.cancel()
    activeAudioSourceSwitchControl = nil
    explicitClassicNextAttempt = false
    _audioSourceRoutingCapability = .unknown
    _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
    failAllLinkOperationWaiters(SessionError.notReady)
    cancelIdleTimer()
    cancelConnectionWork()
    let link = detachCurrentLink()
    _deviceInfo = nil
    _capabilities = nil
    if clearLastError {
      _lastError = nil
      _lastFallbackFailure = nil
    }
    setState(.idle)
    log(.info, "session \(reason)")
    if let link {
      await link.close()
    }
  }

  // MARK: - Idle timer

  private func scheduleIdleTimer() {
    cancelIdleTimer()
    guard isActivated, !isShutDown, !isPanelOpen, activeOperationIDs.isEmpty else {
      return
    }
    switch _state {
    case .unavailable, .failed, .idle:
      return
    case .connecting, .ready, .reconnecting:
      break
    }
    idleTimerGeneration &+= 1
    let generation = idleTimerGeneration
    let delay = configuration.idleTimeout
    let clock = self.clock
    idleTask = Task { [weak self, clock] in
      do {
        try await clock.sleep(for: delay)
      } catch {
        return
      }
      await self?.idleTimerFired(generation: generation)
    }
  }

  private func cancelIdleTimer() {
    idleTimerGeneration &+= 1
    idleTask?.cancel()
    idleTask = nil
  }

  private func idleTimerFired(generation: UInt64) async {
    guard generation == idleTimerGeneration else { return }
    guard isActivated, !isShutDown, !isPanelOpen, activeOperationIDs.isEmpty else {
      return
    }
    guard _state != .idle else { return }
    idleTask = nil
    log(.info, "idle timeout released session")
    await stopLifecycle(clearLastError: true, reason: "idle released")
  }

  // MARK: - Attempt scheduling

  private func cancelConnectionWork() {
    attemptEpoch &+= 1
    connectionTask?.cancel()
    connectionTask = nil
    pendingAttempt = nil
  }

  private func scheduleAttempt(_ descriptor: AttemptDescriptor, delay: Duration) {
    guard isActivated, !isShutDown else { return }
    guard activeAttemptToken == nil else {
      pendingAttempt = PendingAttempt(descriptor: descriptor, delay: delay)
      return
    }
    spawnAttemptTask(descriptor: descriptor, delay: delay)
  }

  private func spawnAttemptTask(descriptor: AttemptDescriptor, delay: Duration) {
    guard isActivated, !isShutDown, activeAttemptToken == nil else { return }
    let epoch = attemptEpoch
    connectionTaskEpoch = epoch
    let clock = self.clock
    let task = Task { [weak self, clock] in
      if delay > .zero {
        do {
          try await clock.sleep(for: delay)
        } catch {
          return
        }
      }
      guard !Task.isCancelled else { return }
      await self?.performConnect(descriptor: descriptor, epoch: epoch)
    }
    connectionTask = task
  }

  private func startPendingAttemptIfAny() {
    guard activeAttemptToken == nil, isActivated, !isShutDown, let pending = pendingAttempt else {
      if !isActivated || isShutDown {
        pendingAttempt = nil
      }
      return
    }
    pendingAttempt = nil
    spawnAttemptTask(descriptor: pending.descriptor, delay: pending.delay)
  }

  private func performConnect(descriptor: AttemptDescriptor, epoch: UInt64) async {
    let stillCurrent = epoch == attemptEpoch && isActivated && !isShutDown && !Task.isCancelled
    guard stillCurrent else {
      if connectionTaskEpoch == epoch {
        connectionTask = nil
      }
      startPendingAttemptIfAny()
      return
    }
    guard activeAttemptToken == nil else {
      if connectionTaskEpoch == epoch {
        connectionTask = nil
      }
      pendingAttempt = PendingAttempt(descriptor: descriptor, delay: .zero)
      return
    }

    let token = UUID()
    activeAttemptToken = token
    let policy = TransportSelectionPolicy(
      allowClassicFallback: classicFallbackEnabled && classicConnectionFactory != nil,
      explicitClassicOnly: explicitClassicNextAttempt
    )
    explicitClassicNextAttempt = false
    log(
      .debug,
      "connect attempt \(descriptor.number) starting (\(policy.attempts.map(\.description).joined(separator: " -> ")))")

    let result = await connectWithSelection(policy: policy)

    let stale =
      epoch != attemptEpoch || !isActivated || isShutDown || Task.isCancelled
      || activeAttemptToken != token
    if stale {
      if activeAttemptToken == token {
        activeAttemptToken = nil
      }
      if connectionTaskEpoch == epoch {
        connectionTask = nil
      }
      if case .success(let connection) = result {
        log(.debug, "discarding stale connection result")
        await connection.transport.close()
      }
      startPendingAttemptIfAny()
      return
    }

    switch result {
    case .failure(let error):
      if activeAttemptToken == token {
        activeAttemptToken = nil
      }
      if connectionTaskEpoch == epoch {
        connectionTask = nil
      }
      handleConnectionFailure(error, descriptor: descriptor)
    case .success(let connection):
      await handleConnected(
        connection,
        descriptor: descriptor,
        epoch: epoch,
        token: token
      )
    }
  }

  /// Runs the pure selection policy's attempts in order. BLE is primary;
  /// Classic RFCOMM is attempted at most once, only after a non-cancellation
  /// BLE failure (or as the explicit single attempt). Classic failures are
  /// recorded for diagnostics and returned as typed errors so the session maps
  /// them to terminal `.failed` state without automatic retry loops.
  private func connectWithSelection(
    policy: TransportSelectionPolicy
  ) async -> Result<TransportConnection, Error> {
    var lastPrimaryError: HeadphoneConnectionError?
    for attempt in policy.attempts {
      let factory: any HeadphoneConnectionFactory
      switch attempt {
      case .bluetoothLE:
        factory = connectionFactory
      case .classicRFCOMM:
        guard let classicConnectionFactory else {
          return .failure(HeadphoneConnectionError.classicUnavailable("Classic fallback is not configured"))
        }
        factory = classicConnectionFactory
      }
      do {
        let connection = try await factory.connect(timeout: configuration.connectTimeout)
        _lastFallbackFailure = nil
        return .success(connection)
      } catch {
        if Task.isCancelled || error is CancellationError {
          return .failure(HeadphoneConnectionError.cancelled)
        }
        let mapped = Self.mapConnectionFactoryError(error)
        let preservedPrimaryError: Error? =
          (error is HeadphoneConnectionError) ? nil : error
        switch attempt {
        case .bluetoothLE:
          if policy.shouldTryClassicAfter(mapped) {
            lastPrimaryError = mapped
            log(
              .info,
              "Bluetooth LE connect failed (\(mapped.description)); trying Classic RFCOMM fallback")
            continue
          }
          return .failure(preservedPrimaryError ?? mapped)
        case .classicRFCOMM:
          let classicError: HeadphoneConnectionError
          if mapped.classicFailure != nil {
            classicError = mapped
          } else {
            classicError = .classicChannelUnavailable(mapped.description)
          }
          let failure =
            classicError.classicFailure
            ?? .channelUnavailable(classicError.description)
          _lastFallbackFailure = failure
          log(
            .warning,
            "Classic RFCOMM fallback failed: \(failure) (primary: \(lastPrimaryError?.description ?? "none"))")
          return .failure(classicError)
        }
      }
    }
    if let lastPrimaryError {
      return .failure(lastPrimaryError)
    }
    return .failure(
      HeadphoneConnectionError.connectionFailed("no transport attempt was selected"))
  }

  private static func mapConnectionFactoryError(_ error: Error) -> HeadphoneConnectionError {
    if let error = error as? HeadphoneConnectionError {
      return error
    }
    if error is CancellationError {
      return .cancelled
    }
    return .connectionFailed(String(describing: error))
  }

  // MARK: - Connection setup / read-only capability probing

  private func handleConnected(
    _ connection: TransportConnection,
    descriptor: AttemptDescriptor,
    epoch: UInt64,
    token: UUID
  ) async {
    guard epoch == attemptEpoch, isActivated, !isShutDown, !Task.isCancelled,
      activeAttemptToken == token
    else {
      if activeAttemptToken == token {
        activeAttemptToken = nil
      }
      if connectionTaskEpoch == epoch {
        connectionTask = nil
      }
      await connection.transport.close()
      startPendingAttemptIfAny()
      return
    }

    let link = BmapLink(
      transport: connection.transport,
      clock: clock,
      drainWindow: configuration.drainWindow,
      trace: trace
    )
    let linkID = UUID()
    currentLink = link
    currentLinkID = linkID
    currentLinkGeneration &+= 1
    audioSourcesLocalAddressCache = nil
    currentLinkAttemptNumber = descriptor.number
    linkEventsTask = makeLinkEventsTask(link: link, linkID: linkID)
    log(.debug, "link attached; reading identity (GET-only)")

    do {
      let productResponse = try await link.request(
        BmapRequests.getProductID(),
        expecting: .status,
        timeout: configuration.probeTimeout,
        tag: "session.capability.productID"
      )
      try checkAttemptCurrent(epoch: epoch, token: token, linkID: linkID)
      let product = try ProductID(payload: productResponse.payload)

      let firmwareResponse = try await link.request(
        BmapRequests.getFirmware(),
        expecting: .status,
        timeout: configuration.probeTimeout,
        tag: "session.capability.firmware"
      )
      try checkAttemptCurrent(epoch: epoch, token: token, linkID: linkID)
      let firmware = try FirmwareVersion(payload: firmwareResponse.payload)

      try checkAttemptCurrent(epoch: epoch, token: token, linkID: linkID)

      let info = DeviceInfo(
        productID: product.value,
        variant: product.variant,
        firmware: firmware.string,
        diagnostics: connection.diagnostics
      )
      let capabilities = DeviceCapabilityResolver.resolve(
        productID: product.value,
        firmware: firmware.string,
        override: capabilityOverrides[product.value]
      )

      if activeAttemptToken == token {
        activeAttemptToken = nil
      }
      if connectionTaskEpoch == epoch {
        connectionTask = nil
      }
      currentLinkAttemptNumber = 0
      _deviceInfo = info
      _capabilities = capabilities
      _audioSourceRoutingCapability = capabilities.routing4_12
      _pairingStatus = await pairingController.resetForReady(
        generation: currentLinkGeneration,
        pairingSupported: capabilities.pairingSupported)
      _lastError = nil
      setState(.ready(info))
      scheduleIdleTimer()
      startPendingAttemptIfAny()
    } catch {
      let stale =
        epoch != attemptEpoch || !isActivated || isShutDown || Task.isCancelled
        || currentLinkID != linkID || activeAttemptToken != token
      await detachLinkIfCurrent(linkID: linkID)
      if activeAttemptToken == token {
        activeAttemptToken = nil
      }
      if connectionTaskEpoch == epoch {
        connectionTask = nil
      }
      if stale {
        startPendingAttemptIfAny()
        return
      }
      guard epoch == attemptEpoch, isActivated, !isShutDown else {
        startPendingAttemptIfAny()
        return
      }
      handleProbeFailure(error, descriptor: descriptor)
    }
  }

  private func checkAttemptCurrent(epoch: UInt64, token: UUID, linkID: UUID) throws {
    guard epoch == attemptEpoch, isActivated, !isShutDown, !Task.isCancelled,
      activeAttemptToken == token, currentLinkID == linkID
    else {
      throw ProbeAbort.stale
    }
  }

  private func makeLinkEventsTask(link: BmapLink, linkID: UUID) -> Task<Void, Never> {
    let events = link.events
    return Task { [weak self] in
      for await event in events {
        if Task.isCancelled { break }
        await self?.handleLinkEvent(event, linkID: linkID)
      }
    }
  }

  private func handleLinkEvent(_ event: BmapEvent, linkID: UUID) async {
    switch event {
    case .unsolicited(let packet):
      log(.debug, "unsolicited packet \(packet.address) \(packet.operator)")
      handleUnsolicitedBatteryPush(packet, linkID: linkID)
      handleUnsolicitedModePush(packet, linkID: linkID)
      await handleUnsolicitedPairingPush(packet, linkID: linkID)
    case .malformedStream(let error):
      log(.warning, "malformed stream event: \(error)")
    case .transportClosed, .closed:
      await handleLinkClosedUnexpectedly(linkID: linkID)
    }
  }

  /// Surfaces only valid `2.2` STATUS battery pushes from the current ready
  /// link. Unrelated addresses/operators, malformed payloads, and events from
  /// an old link generation are ignored.
  private func handleUnsolicitedBatteryPush(_ packet: BmapPacket, linkID: UUID) {
    guard packet.address == BmapRequests.batteryAddress,
      packet.operator == .status,
      !isShutDown,
      currentLinkID == linkID,
      case .ready = _state
    else {
      return
    }
    do {
      let records = try BatteryRecord.decode(packet.payload)
      guard !records.isEmpty else { return }
      batteryContinuation.yield(
        BatteryPush(records: records, connectionGeneration: currentLinkGeneration)
      )
      log(.debug, "battery push (\(records.count) record(s))")
    } catch {
      log(.warning, "ignored malformed battery push: \(error)")
    }
  }

  /// Surfaces only valid `31.3` STATUS listening-mode pushes from the current
  /// ready link. Unrelated addresses/operators, malformed payloads, and events
  /// from an old link/generation are ignored.
  private func handleUnsolicitedModePush(_ packet: BmapPacket, linkID: UUID) {
    guard packet.address == BmapRequests.currentModeAddress,
      packet.operator == .status,
      !isShutDown,
      currentLinkID == linkID,
      case .ready = _state
    else {
      return
    }
    do {
      let mode = try ListeningMode.decode(packet.payload)
      modeContinuation.yield(
        ModePush(mode: mode, connectionGeneration: currentLinkGeneration)
      )
      log(.debug, "mode push \(mode.label)")
    } catch {
      log(.warning, "ignored malformed mode push: \(error)")
    }
  }

  /// Surfaces validated unsolicited `4.8` STATUS pairing pushes from the
  /// current ready link. Malformed/unknown phases and stale links are ignored.
  private func handleUnsolicitedPairingPush(_ packet: BmapPacket, linkID: UUID) async {
    guard packet.address == BmapRequests.pairingAddress,
      packet.operator == .status,
      !isShutDown,
      currentLinkID == linkID,
      case .ready = _state
    else {
      return
    }
    do {
      let decoded = try PairingState(payload: packet.payload)
      guard decoded.phase == .idle || decoded.phase == .pairing else {
        log(.warning, "ignored pairing push with unknown phase")
        return
      }
      let status = await pairingController.applyObservedPhase(
        decoded.phase, generation: currentLinkGeneration)
      if !isShutDown, currentLinkID == linkID, case .ready = _state {
        _pairingStatus = status
        log(.debug, "pairing push \(decoded.phase)")
      }
    } catch {
      log(.warning, "ignored malformed pairing push: \(error)")
    }
  }

  private func handleLinkClosedUnexpectedly(linkID: UUID) async {
    guard currentLinkID == linkID, !isShutDown else { return }
    let link = currentLink
    let attemptNumber = currentLinkAttemptNumber
    currentLink = nil
    currentLinkID = nil
    currentLinkAttemptNumber = 0
    linkEventsTask = nil
    audioSourcesLocalAddressCache = nil
    _audioSourceRoutingCapability = .unknown
    activeAudioSourceSwitchControl?.cancel()
    _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
    guard isActivated else {
      await link?.close()
      return
    }
    log(.warning, "link closed unexpectedly")
    cancelConnectionWork()
    let epochAfterCancel = attemptEpoch
    if let link {
      await link.close()
    }
    guard isActivated, !isShutDown, attemptEpoch == epochAfterCancel else {
      startPendingAttemptIfAny()
      return
    }
    _deviceInfo = nil
    _capabilities = nil
    _lastError = .transportClosed
    scheduleReconnectAfterFailure(
      descriptor: AttemptDescriptor(number: attemptNumber, isReconnect: attemptNumber > 0),
      error: .transportClosed
    )
  }

  private func detachLinkIfCurrent(linkID: UUID) async {
    guard currentLinkID == linkID else { return }
    let link = detachCurrentLink()
    _pairingStatus = await pairingController.markUnavailable(reason: .disconnected)
    if let link {
      await link.close()
    }
  }

  private func detachCurrentLink() -> BmapLink? {
    let link = currentLink
    currentLink = nil
    currentLinkID = nil
    currentLinkAttemptNumber = 0
    linkEventsTask?.cancel()
    linkEventsTask = nil
    audioSourcesLocalAddressCache = nil
    _audioSourceRoutingCapability = .unknown
    activeAudioSourceSwitchControl?.cancel()
    return link
  }

  // MARK: - Failure mapping

  private func classifyConnectionFailure(_ error: Error) -> FailureClassification {
    if let error = error as? HeadphoneConnectionError {
      switch error {
      case .bluetoothOff:
        return .permanent(.bluetoothOff, .bluetoothOff)
      case .bluetoothUnauthorized:
        return .permanent(.bluetoothUnauthorized, .bluetoothUnauthorized)
      case .bluetoothUnsupported:
        return .permanent(.bluetoothUnsupported, .bluetoothUnsupported)
      case .bluetoothUnavailable(let detail):
        return .permanent(.bluetoothUnavailable(detail), .bluetoothUnavailable(detail))
      case .headphonesNotFound:
        return .transient(.headphonesNotFound)
      case .timeout(let operation):
        return .transient(.timeout(operation: operation))
      case .cancelled:
        return .failed(.connectionFailed("cancelled"), .cancelled)
      case .connectionFailed(let detail):
        return .transient(.connectionFailed(detail))
      case .transportClosed:
        return .transient(.transportClosed)
      case .classicChannelBusy:
        return classicClassified(.channelBusy)
      case .classicConnectionRefused(let detail):
        return classicClassified(.connectionRefused(detail))
      case .classicNotPaired:
        return classicClassified(.notPaired)
      case .classicChannelUnavailable(let detail):
        return classicClassified(.channelUnavailable(detail))
      case .classicTimeout(let operation):
        return classicClassified(.timeout(operation))
      case .classicUnavailable(let detail):
        return classicClassified(.unavailable(detail))
      }
    }
    if let error = error as? BmapLinkError {
      switch error {
      case .transportClosed:
        return .transient(.transportClosed)
      case .transportFailure(let detail):
        return .transient(.transportFailure(detail))
      case .timeout:
        return .transient(.timeout(operation: "BMAP request"))
      case .notConnected:
        return .transient(.transportClosed)
      case .cancelled:
        return .failed(.connectionFailed("cancelled"), .cancelled)
      case .protocolError(let detail):
        return .failed(.protocolViolation(error.description), .protocolError(detail))
      case .malformedResponse, .unexpectedResponse, .unconfirmed, .invalidRequest:
        return .failed(.unexpected(error.description), .unexpected(error.description))
      }
    }
    if error is CancellationError {
      return .failed(.connectionFailed("cancelled"), .cancelled)
    }
    let detail = String(describing: error)
    return .failed(.unexpected(detail), .unexpected(detail))
  }

  private func classicClassified(_ failure: ClassicFallbackFailure) -> FailureClassification {
    .failed(.classicFallback(failure), .classicFallbackFailed(failure))
  }

  private func handleConnectionFailure(_ error: Error, descriptor: AttemptDescriptor) {
    switch classifyConnectionFailure(error) {
    case .permanent(let reason, let sessionError):
      enterUnavailable(reason, error: sessionError)
    case .transient(let sessionError):
      scheduleReconnectAfterFailure(descriptor: descriptor, error: sessionError)
    case .failed(let reason, let sessionError):
      enterFailed(reason, error: sessionError)
    }
  }

  private func handleProbeFailure(_ error: Error, descriptor: AttemptDescriptor) {
    if let linkError = error as? BmapLinkError {
      switch linkError {
      case .transportClosed, .notConnected:
        scheduleReconnectAfterFailure(descriptor: descriptor, error: .transportClosed)
      case .transportFailure(let detail):
        scheduleReconnectAfterFailure(descriptor: descriptor, error: .transportFailure(detail))
      case .timeout:
        enterFailed(
          .capabilityProbeFailed(linkError.description),
          error: .capabilityProbeFailed(linkError.description)
        )
      case .protocolError(let detail):
        enterFailed(
          .capabilityProbeFailed(linkError.description),
          error: .protocolError(detail)
        )
      case .cancelled:
        enterFailed(.capabilityProbeFailed("probe cancelled"), error: .cancelled)
      case .malformedResponse, .unexpectedResponse, .unconfirmed, .invalidRequest:
        enterFailed(
          .capabilityProbeFailed(linkError.description),
          error: .capabilityProbeFailed(linkError.description)
        )
      }
      return
    }
    if let decodeError = error as? BmapDecodeError {
      let detail = "invalid identity payload: \(decodeError)"
      enterFailed(.capabilityProbeFailed(detail), error: .capabilityProbeFailed(detail))
      return
    }
    if error is ProbeAbort {
      // A current-looking abort only occurs if the link was detached by a
      // competing path; do not invent an error state.
      log(.debug, "probe aborted after link teardown")
      return
    }
    if error is CancellationError {
      enterFailed(.capabilityProbeFailed("probe cancelled"), error: .cancelled)
      return
    }
    let detail = String(describing: error)
    enterFailed(.capabilityProbeFailed(detail), error: .capabilityProbeFailed(detail))
  }

  private func scheduleReconnectAfterFailure(
    descriptor: AttemptDescriptor,
    error: SessionError
  ) {
    guard isActivated, !isShutDown else {
      return
    }
    let nextAttempt = descriptor.number == 0 ? 1 : descriptor.number + 1
    let delay: Duration
    if descriptor.number == 0 {
      // One immediate fresh retry after a drop / fresh activation failure.
      delay = .zero
    } else {
      delay = configuration.reconnectDelay(forAttempt: nextAttempt)
    }
    _deviceInfo = nil
    _capabilities = nil
    _lastError = error
    setState(.reconnecting(attempt: nextAttempt))
    log(.warning, "reconnect attempt \(nextAttempt) scheduled after \(error)")
    scheduleAttempt(
      AttemptDescriptor(number: nextAttempt, isReconnect: true),
      delay: delay
    )
  }

  private func enterUnavailable(_ reason: UnavailableReason, error: SessionError) {
    cancelConnectionWork()
    cancelIdleTimer()
    activeOperationIDs.removeAll()
    activeModeSwitchToken = nil
    activeImmersiveSetToken = nil
    activeEQWriteToken = nil
    activeAudioSourceSwitchToken = nil
    activeAudioSourceSwitchControl?.cancel()
    activeAudioSourceSwitchControl = nil
    _audioSourceRoutingCapability = .unknown
    failAllLinkOperationWaiters(SessionError.notReady)
    _deviceInfo = nil
    _capabilities = nil
    _lastError = error
    setState(.unavailable(reason))
    log(.warning, "session unavailable: \(reason) (\(error))")
  }

  private func enterFailed(_ reason: SessionFailureReason, error: SessionError) {
    cancelConnectionWork()
    cancelIdleTimer()
    activeOperationIDs.removeAll()
    activeModeSwitchToken = nil
    activeImmersiveSetToken = nil
    activeEQWriteToken = nil
    activeAudioSourceSwitchToken = nil
    activeAudioSourceSwitchControl?.cancel()
    activeAudioSourceSwitchControl = nil
    _audioSourceRoutingCapability = .unknown
    failAllLinkOperationWaiters(SessionError.notReady)
    _deviceInfo = nil
    _capabilities = nil
    _lastError = error
    setState(.failed(reason))
    log(.error, "session failed: \(reason) (\(error))")
  }
}
