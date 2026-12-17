import BmapCore
import Foundation

private struct RequestSpec {
  let id: UUID
  let packet: BmapPacket
  let encodedBytes: [UInt8]
  let expectation: ResponseExpectation
  let timeout: Duration
  let drainBefore: Bool
  let payloadMatches: (@Sendable (BmapResponse) -> Bool)?
  let tag: String?
}

private struct QueuedRequest {
  let spec: RequestSpec
  let continuation: CheckedContinuation<[BmapResponse], Error>
}

private struct ActiveRequest {
  enum Phase {
    case draining
    case sending
    case awaitingResponse
  }

  let spec: RequestSpec
  var continuation: CheckedContinuation<[BmapResponse], Error>?
  let startedAtNanos: UInt64
  var phase: Phase
  var sendInFlight = false
  var cancelled = false
  var deferredPackets: [BmapPacket] = []
  var collected: [BmapResponse] = []
  var quietGeneration: UInt64 = 0
  var deadlineTask: Task<Void, Never>?
  var quietTask: Task<Void, Never>?
  var workTask: Task<Void, Never>?
}

/// Single-flight BMAP request broker and notification dispatcher above
/// `BmapTransport`.
///
/// `BmapLink` is transport-agnostic (Foundation + `BmapCore` only, no
/// CoreBluetooth/IOBluetooth imports) and is intended to sit between a
/// transport such as `BmapBLELink` and `HeadphoneSession`/`VirtualHeadphone`.
///
/// ## Serialization and cancellation
///
/// One request is written to the transport at a time. Concurrent callers are
/// queued in arrival order and each receives only its own response. Cancelling
/// a calling task cancels either its queued slot or the active request and
/// clears all timers/state for that request so later requests are unaffected.
/// A timed-out or cancelled request forwards any late packets to `events`.
///
/// ## Events and buffering
///
/// `events` is a single-consumer `AsyncStream<BmapEvent>` with `.unbounded`
/// buffering: unsolicited/unmatched packets and recoverable parser errors are
/// never dropped because a listener was briefly slow. The stream is finished
/// after `.closed` or `.transportClosed` is delivered, and is also finished on
/// deinit. Attach a listener early (for example when creating the session).
///
/// ## Drain semantics
///
/// `drainBefore: true` waits for the link's configured `drainWindow` before
/// sending. Any packet received during that window is forwarded to `events`
/// rather than treated as a reply. Packets arriving during `transport.send`
/// are buffered and evaluated after the send completes, so a fast reply is
/// never lost. Limits: BMAP has no transaction IDs, so a stale packet arriving
/// *after* the drain window and *after* this request's send (for the same
/// address/operator) is indistinguishable from the new reply; use
/// `payloadMatches` or separate addresses when that is a risk. `drainBefore`
/// delays the request by `drainWindow` even on a quiet link.
///
/// ## Tracing
///
/// Passing a `trace` closure enables structured `BmapTraceEvent` callbacks for
/// outgoing and incoming packets (raw hex, address, operator, tag, elapsed ms).
/// No tracing or file logging occurs when `trace` is nil. Payload redaction is
/// left to the closure; `BmapTraceEvent.redactingPayload()` is provided as a
/// helper.
public actor BmapLink {
  /// Unbounded, single-consumer stream of unsolicited packets and link events.
  public nonisolated let events: AsyncStream<BmapEvent>

  private let eventContinuation: AsyncStream<BmapEvent>.Continuation
  private let transport: any BmapTransport
  private let clock: any BmapClock
  private let drainWindow: Duration
  private let trace: (@Sendable (BmapTraceEvent) -> Void)?
  private let linkStartedAtNanos: UInt64

  private var pending: [QueuedRequest] = []
  private var active: ActiveRequest?
  private var isClosed = false
  private var streamFinished = false
  // Assigned once at the end of the nonisolated initializer; afterwards only
  // touched by actor-isolated code and deinit, so no concurrent access occurs.
  private nonisolated(unsafe) var pumpTask: Task<Void, Never>?

  /// Number of requests waiting behind the active one (internal diagnostic used
  /// by deterministic queueing tests).
  internal var pendingRequestCount: Int { pending.count }

  /// Creates a broker over `transport`.
  ///
  /// - Parameters:
  ///   - transport: Transport implementing the raw-BMAP-packet byte contract.
  ///   - clock: Injectable clock/sleeper for deterministic timeout and
  ///     quiet-window scheduling. Defaults to the system clock.
  ///   - drainWindow: Quiet period used by `drainBefore: true`. Negative values
  ///     are clamped to zero.
  ///   - maximumPayloadLength: Optional inbound payload cap passed to
  ///     `PacketStreamParser` for hardening/tests. Defaults to the protocol max.
  ///   - trace: Optional structured trace hook; nil disables all tracing work.
  public init(
    transport: any BmapTransport,
    clock: any BmapClock = BmapSystemClock(),
    drainWindow: Duration = .milliseconds(50),
    maximumPayloadLength: Int = BmapPacket.maximumPayloadLength,
    trace: (@Sendable (BmapTraceEvent) -> Void)? = nil
  ) {
    self.transport = transport
    self.clock = clock
    self.drainWindow = drainWindow < .zero ? .zero : drainWindow
    self.trace = trace
    self.linkStartedAtNanos = clock.now()
    let clampedPayload = max(0, min(maximumPayloadLength, BmapPacket.maximumPayloadLength))
    let (stream, continuation) = AsyncStream<BmapEvent>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.events = stream
    self.eventContinuation = continuation

    let pump = Task { [weak self, transport, clampedPayload] in
      var parser = PacketStreamParser(maximumPayloadLength: clampedPayload)
      for await bytes in transport.notifications {
        if Task.isCancelled { break }
        let parserEvents = parser.append(bytes)
        if !parserEvents.isEmpty {
          await self?.handleParserEvents(parserEvents)
        }
      }
      if !Task.isCancelled {
        await self?.handleStreamFinished()
      }
    }
    self.pumpTask = pump
  }

  deinit {
    pumpTask?.cancel()
    eventContinuation.finish()
  }

  // MARK: - Public request API

  /// Sends one BMAP request and waits for its single terminal response.
  ///
  /// Use this for `.status`, `.setGet`, `.result` and `.processingOrResult`.
  /// For `.statusStream` use `collect(_:expecting:...)`, which returns all
  /// collected records. Outgoing packets and expectation combinations are
  /// validated before queueing; plain `SET` and non-request operators are
  /// rejected with `BmapLinkError.invalidRequest`.
  ///
  /// - Parameters:
  ///   - packet: Complete outgoing BMAP packet (typically logged `GET`,
  ///     `SETGET` or `START`).
  ///   - expectation: Expected reply operator/collection mode.
  ///   - timeout: Overall deadline for queueing-independent operation; defaults
  ///     to 4 seconds. Timers use the injected `clock`.
  ///   - drainBefore: When true, waits `drainWindow` before sending and routes
  ///     packets received during that window to `events`.
  ///   - tag: Optional caller label copied into `BmapTraceEvent`s.
  ///   - payloadMatches: Optional filter for candidate final responses; rejected
  ///     packets are forwarded to `events` and do not complete the request.
  /// - Returns: The matched `BmapResponse`.
  public func request(
    _ packet: BmapPacket,
    expecting expectation: ResponseExpectation,
    timeout: Duration = .seconds(4),
    drainBefore: Bool = false,
    tag: String? = nil,
    payloadMatches: (@Sendable (BmapResponse) -> Bool)? = nil
  ) async throws -> BmapResponse {
    if case .statusStream = expectation {
      throw BmapLinkError.invalidRequest(
        "statusStream expectations must use collect(_:expecting:timeout:...)"
      )
    }
    let responses = try await enqueue(
      packet: packet,
      expectation: expectation,
      timeout: timeout,
      drainBefore: drainBefore,
      tag: tag,
      payloadMatches: payloadMatches
    )
    guard let response = responses.last else {
      throw BmapLinkError.malformedResponse("request completed without a response")
    }
    return response
  }

  /// Sends one BMAP request and returns the accepted response record(s).
  ///
  /// For `.statusStream(quietWindow:stopAfter:)` this returns every collected
  /// `STATUS` record in arrival order once the quiet window elapses or
  /// `stopAfter` records have arrived. For all other expectations it returns a
  /// single-element array containing the same response `request(...)` returns.
  public func collect(
    _ packet: BmapPacket,
    expecting expectation: ResponseExpectation,
    timeout: Duration = .seconds(4),
    drainBefore: Bool = false,
    tag: String? = nil,
    payloadMatches: (@Sendable (BmapResponse) -> Bool)? = nil
  ) async throws -> [BmapResponse] {
    try await enqueue(
      packet: packet,
      expectation: expectation,
      timeout: timeout,
      drainBefore: drainBefore,
      tag: tag,
      payloadMatches: payloadMatches
    )
  }

  /// Closes the link: fails queued/active requests with `.notConnected`, emits
  /// `.closed` and finishes `events`, cancels internal work, and closes the
  /// underlying transport. Idempotent.
  public func close() async {
    if !isClosed {
      isClosed = true
      pumpTask?.cancel()
      pumpTask = nil
      if let active {
        finishActive(id: active.spec.id, result: .failure(.notConnected))
      }
      let queued = pending
      pending.removeAll()
      for job in queued {
        job.continuation.resume(throwing: BmapLinkError.notConnected)
      }
      emitEvent(.closed)
      eventContinuation.finish()
    }
    await transport.close()
  }

  // MARK: - Enqueue and validation

  private func enqueue(
    packet: BmapPacket,
    expectation: ResponseExpectation,
    timeout: Duration,
    drainBefore: Bool,
    tag: String?,
    payloadMatches: (@Sendable (BmapResponse) -> Bool)?
  ) async throws -> [BmapResponse] {
    if Task.isCancelled {
      throw BmapLinkError.cancelled
    }
    if isClosed {
      throw BmapLinkError.notConnected
    }
    if streamFinished {
      throw BmapLinkError.transportClosed
    }
    let encoded = try Self.validate(
      packet: packet,
      expectation: expectation,
      timeout: timeout
    )
    let id = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<[BmapResponse], Error>) in
        let spec = RequestSpec(
          id: id,
          packet: packet,
          encodedBytes: encoded,
          expectation: expectation,
          timeout: timeout,
          drainBefore: drainBefore,
          payloadMatches: payloadMatches,
          tag: tag
        )
        pending.append(QueuedRequest(spec: spec, continuation: continuation))
        startNextIfIdle()
      }
    } onCancel: {
      Task { [weak self] in
        await self?.cancelJob(id: id)
      }
    }
  }

  private static func validate(
    packet: BmapPacket,
    expectation: ResponseExpectation,
    timeout: Duration
  ) throws -> [UInt8] {
    guard timeout >= .zero else {
      throw BmapLinkError.invalidRequest("timeout must be non-negative (got \(timeout))")
    }
    let encoded: [UInt8]
    do {
      encoded = try packet.encoded()
    } catch {
      throw BmapLinkError.invalidRequest("outgoing packet cannot be encoded: \(error)")
    }

    if packet.operator == .get {
      switch expectation {
      case .status, .statusStream:
        break
      default:
        throw BmapLinkError.invalidRequest(
          "GET requires .status or .statusStream expectation (got \(expectation))"
        )
      }
    } else if packet.operator == .setGet {
      switch expectation {
      case .setGet(let echo):
        guard echo == packet.payload else {
          throw BmapLinkError.invalidRequest(
            "SETGET echo [\(hexString(echo))] must exactly equal request payload [\(hexString(packet.payload))]"
          )
        }
      case .setGetStatus:
        break
      default:
        throw BmapLinkError.invalidRequest(
          "SETGET requires .setGet(echo:) or .setGetStatus expectation (got \(expectation))"
        )
      }
    } else if packet.operator == .start {
      switch expectation {
      case .result, .resultOrStatus, .processingOrResult, .statusStream:
        break
      default:
        throw BmapLinkError.invalidRequest(
          "START requires .result, .processingOrResult, or .statusStream expectation (got \(expectation))"
        )
      }
    } else if packet.operator == .set {
      throw BmapLinkError.invalidRequest(
        "plain SET is auth-gated and not permitted; use GET, SETGET or START"
      )
    } else {
      throw BmapLinkError.invalidRequest(
        "operator \(packet.operator) is not an outgoing request operator"
      )
    }

    if case .statusStream(let quietWindow, let stopAfter) = expectation {
      guard quietWindow >= .zero else {
        throw BmapLinkError.invalidRequest(
          "statusStream quietWindow must be non-negative (got \(quietWindow))"
        )
      }
      if let stopAfter, stopAfter <= 0 {
        throw BmapLinkError.invalidRequest(
          "statusStream stopAfter must be positive (got \(stopAfter))"
        )
      }
    }
    return encoded
  }

  // MARK: - Queue / active lifecycle

  private func startNextIfIdle() {
    guard active == nil, !isClosed, !streamFinished, !pending.isEmpty else {
      return
    }
    let queued = pending.removeFirst()
    let spec = queued.spec
    let startedAt = clock.now()
    var newActive = ActiveRequest(
      spec: spec,
      continuation: queued.continuation,
      startedAtNanos: startedAt,
      phase: spec.drainBefore ? .draining : .sending
    )
    active = newActive

    let clock = self.clock
    let deadlineTask = Task { [weak self, clock] in
      do {
        try await clock.sleep(for: spec.timeout)
        await self?.timeoutFired(id: spec.id)
      } catch {}
    }
    newActive.deadlineTask = deadlineTask
    active = newActive

    let drainWindow = self.drainWindow
    let drainBefore = spec.drainBefore
    let workTask = Task { [weak self, clock, drainWindow, drainBefore] in
      do {
        if drainBefore {
          try await clock.sleep(for: drainWindow)
        }
        await self?.beginSend(id: spec.id)
      } catch is CancellationError {
        await self?.workTaskCancelled(id: spec.id)
      } catch {
        await self?.workTaskInterrupted(id: spec.id, error: error)
      }
    }
    if var current = active, current.spec.id == spec.id {
      current.workTask = workTask
      active = current
    } else {
      workTask.cancel()
      deadlineTask.cancel()
    }
  }

  private func beginSend(id: UUID) async {
    guard let current = active, current.spec.id == id, !current.cancelled,
      current.continuation != nil, !isClosed, !streamFinished
    else {
      return
    }
    var sending = current
    sending.phase = .sending
    sending.sendInFlight = true
    active = sending
    emitOutgoingTrace(spec: sending.spec, startedAtNanos: sending.startedAtNanos)
    do {
      try await transport.send(sending.spec.encodedBytes)
    } catch {
      handleSendFailure(id: id, error: error)
      return
    }
    handleSendSuccess(id: id)
  }

  private func handleSendSuccess(id: UUID) {
    guard var current = active, current.spec.id == id else { return }
    current.sendInFlight = false
    current.workTask = nil
    if current.cancelled || current.continuation == nil || isClosed || streamFinished {
      let deferred = current.deferredPackets
      current.deferredPackets = []
      active = nil
      for packet in deferred {
        emitEvent(.unsolicited(packet))
      }
      startNextIfIdle()
      return
    }
    current.phase = .awaitingResponse
    let deferred = current.deferredPackets
    current.deferredPackets = []
    active = current
    processDeferred(deferred, for: id)
  }

  private func handleSendFailure(id: UUID, error: Error) {
    guard var current = active, current.spec.id == id else { return }
    current.sendInFlight = false
    current.workTask = nil
    let deferred = current.deferredPackets
    current.deferredPackets = []
    if current.cancelled || current.continuation == nil {
      active = nil
      for packet in deferred {
        emitEvent(.unsolicited(packet))
      }
      startNextIfIdle()
      return
    }
    active = current
    for packet in deferred {
      emitEvent(.unsolicited(packet))
    }
    let mapped: BmapLinkError
    if error is CancellationError {
      mapped = .cancelled
    } else if isClosed {
      mapped = .notConnected
    } else if streamFinished {
      mapped = .transportClosed
    } else {
      mapped = .transportFailure(String(describing: error))
    }
    finishActive(id: id, result: .failure(mapped))
  }

  private func workTaskCancelled(id: UUID) {
    guard let current = active, current.spec.id == id, current.continuation != nil else {
      return
    }
    finishActive(id: id, result: .failure(.cancelled))
  }

  private func workTaskInterrupted(id: UUID, error: Error) {
    guard let current = active, current.spec.id == id, current.continuation != nil else {
      return
    }
    finishActive(
      id: id,
      result: .failure(.transportFailure(String(describing: error)))
    )
  }

  private func finishActive(
    id: UUID,
    result: Result<[BmapResponse], BmapLinkError>
  ) {
    guard var current = active, current.spec.id == id,
      let continuation = current.continuation
    else {
      return
    }
    current.continuation = nil
    current.deadlineTask?.cancel()
    current.quietTask?.cancel()
    if current.sendInFlight {
      // Keep the single-flight slot reserved until the in-flight send returns
      // or throws; the caller is released immediately with the result.
      current.cancelled = true
      current.workTask?.cancel()
      active = current
      resume(continuation, result)
      return
    }
    let deferred = current.deferredPackets
    current.deferredPackets = []
    current.workTask?.cancel()
    current.workTask = nil
    active = nil
    for packet in deferred {
      emitEvent(.unsolicited(packet))
    }
    resume(continuation, result)
    startNextIfIdle()
  }

  private func resume(
    _ continuation: CheckedContinuation<[BmapResponse], Error>,
    _ result: Result<[BmapResponse], BmapLinkError>
  ) {
    switch result {
    case .success(let responses):
      continuation.resume(returning: responses)
    case .failure(let error):
      continuation.resume(throwing: error)
    }
  }

  private func cancelJob(id: UUID) {
    if let index = pending.firstIndex(where: { $0.spec.id == id }) {
      let queued = pending.remove(at: index)
      queued.continuation.resume(throwing: BmapLinkError.cancelled)
      return
    }
    guard let current = active, current.spec.id == id else { return }
    finishActive(id: id, result: .failure(.cancelled))
  }

  private func timeoutFired(id: UUID) {
    guard let current = active, current.spec.id == id,
      current.continuation != nil
    else {
      return
    }
    let error = BmapLinkError.timeout(
      address: current.spec.packet.address,
      expectation: current.spec.expectation,
      duration: current.spec.timeout
    )
    finishActive(id: id, result: .failure(error))
  }

  private func quietExpired(id: UUID, generation: UInt64) {
    guard let current = active, current.spec.id == id,
      current.phase == .awaitingResponse, !current.cancelled,
      current.continuation != nil, current.quietGeneration == generation
    else {
      return
    }
    finishActive(id: id, result: .success(current.collected))
  }

  // MARK: - Inbound packet handling

  private func handleParserEvents(_ parserEvents: [PacketStreamEvent]) {
    for event in parserEvents {
      switch event {
      case .packet(let packet):
        handleInboundPacket(packet)
      case .error(let error):
        emitEvent(.malformedStream(error))
      }
    }
  }

  private func handleInboundPacket(_ packet: BmapPacket) {
    traceIncoming(packet)
    guard var current = active, current.continuation != nil, !current.cancelled else {
      emitEvent(.unsolicited(packet))
      return
    }
    switch current.phase {
    case .draining:
      emitEvent(.unsolicited(packet))
    case .sending:
      // A reply can race the write completion; evaluate it only after send
      // returns successfully so a failed send does not consume it as a reply.
      current.deferredPackets.append(packet)
      active = current
    case .awaitingResponse:
      evaluatePacket(packet)
    }
  }

  private func processDeferred(_ deferred: [BmapPacket], for id: UUID) {
    for packet in deferred {
      if let current = active, current.spec.id == id,
        current.phase == .awaitingResponse, !current.cancelled,
        current.continuation != nil
      {
        evaluatePacket(packet)
      } else {
        emitEvent(.unsolicited(packet))
      }
    }
  }

  private func evaluatePacket(_ packet: BmapPacket) {
    guard let current = active, current.continuation != nil,
      current.phase == .awaitingResponse, !current.cancelled
    else {
      emitEvent(.unsolicited(packet))
      return
    }
    let spec = current.spec
    let response = BmapResponse(packet: packet)
    guard packet.address == spec.packet.address else {
      emitEvent(.unsolicited(packet))
      return
    }

    if packet.operator == .error {
      if let detail = response.error {
        finishActive(id: spec.id, result: .failure(.protocolError(detail)))
      } else {
        finishActive(
          id: spec.id,
          result: .failure(
            .malformedResponse("ERROR response from \(spec.packet.address) had empty payload")
          )
        )
      }
      return
    }

    switch spec.expectation {
    case .status:
      guard packet.operator == .status else {
        finishActive(id: spec.id, result: .failure(.unexpectedResponse(response)))
        return
      }
      if let filter = spec.payloadMatches, !filter(response) {
        emitEvent(.unsolicited(packet))
        return
      }
      finishActive(id: spec.id, result: .success([response]))

    case .setGet(let echo):
      guard packet.operator == .status else {
        finishActive(id: spec.id, result: .failure(.unexpectedResponse(response)))
        return
      }
      guard response.payload == echo else {
        finishActive(
          id: spec.id,
          result: .failure(
            .unconfirmed(
              address: spec.packet.address,
              expectedPayload: echo,
              actualPayload: response.payload
            )
          )
        )
        return
      }
      finishActive(id: spec.id, result: .success([response]))

    case .setGetStatus:
      guard packet.operator == .status else {
        finishActive(id: spec.id, result: .failure(.unexpectedResponse(response)))
        return
      }
      finishActive(id: spec.id, result: .success([response]))

    case .result:
      if packet.operator == .status {
        // Unsolicited push for the same function: forward, never confirm.
        emitEvent(.unsolicited(packet))
      } else if packet.operator == .processing {
        // Valid interim packet; keep waiting for the final RESULT.
      } else if packet.operator == .result {
        if let filter = spec.payloadMatches, !filter(response) {
          emitEvent(.unsolicited(packet))
          return
        }
        finishActive(id: spec.id, result: .success([response]))
      } else {
        finishActive(id: spec.id, result: .failure(.unexpectedResponse(response)))
      }

    case .resultOrStatus:
      if packet.operator == .processing {
        // Interim packet; keep waiting for RESULT or STATUS.
      } else if packet.operator == .result || packet.operator == .status {
        if let filter = spec.payloadMatches, !filter(response) {
          emitEvent(.unsolicited(packet))
          return
        }
        finishActive(id: spec.id, result: .success([response]))
      } else {
        finishActive(id: spec.id, result: .failure(.unexpectedResponse(response)))
      }

    case .processingOrResult:
      if packet.operator == .status {
        emitEvent(.unsolicited(packet))
      } else if packet.operator == .processing || packet.operator == .result {
        if let filter = spec.payloadMatches, !filter(response) {
          emitEvent(.unsolicited(packet))
          return
        }
        finishActive(id: spec.id, result: .success([response]))
      } else {
        finishActive(id: spec.id, result: .failure(.unexpectedResponse(response)))
      }

    case .statusStream(let quietWindow, let stopAfter):
      // Real devices may acknowledge a START-based enumeration with an
      // interim PROCESSING before the STATUS records or a terminal ERROR.
      // Tolerate it without arming/resetting the quiet window or counting it
      // as a record.
      if packet.operator == .processing {
        return
      }
      guard packet.operator == .status else {
        finishActive(id: spec.id, result: .failure(.unexpectedResponse(response)))
        return
      }
      if let filter = spec.payloadMatches, !filter(response) {
        emitEvent(.unsolicited(packet))
        return
      }
      var updated = current
      updated.collected.append(response)
      updated.quietTask?.cancel()
      updated.quietTask = nil
      updated.quietGeneration &+= 1
      let generation = updated.quietGeneration
      active = updated
      if let stopAfter, updated.collected.count >= stopAfter {
        finishActive(id: spec.id, result: .success(updated.collected))
        return
      }
      let clock = self.clock
      let quietTask = Task { [weak self, clock, quietWindow] in
        do {
          try await clock.sleep(for: quietWindow)
          await self?.quietExpired(id: spec.id, generation: generation)
        } catch {}
      }
      if var latest = active, latest.spec.id == spec.id,
        latest.quietGeneration == generation
      {
        latest.quietTask = quietTask
        active = latest
      } else {
        quietTask.cancel()
      }
    }
  }

  // MARK: - Transport stream finish

  private func handleStreamFinished() {
    guard !isClosed, !streamFinished else { return }
    streamFinished = true
    pumpTask = nil
    if let current = active {
      finishActive(id: current.spec.id, result: .failure(.transportClosed))
    }
    let queued = pending
    pending.removeAll()
    for job in queued {
      job.continuation.resume(throwing: BmapLinkError.transportClosed)
    }
    emitEvent(.transportClosed)
    eventContinuation.finish()
  }

  private func emitEvent(_ event: BmapEvent) {
    eventContinuation.yield(event)
  }

  // MARK: - Tracing

  private func traceIncoming(_ packet: BmapPacket) {
    guard let trace else { return }
    let current = active
    let startNanos = current?.startedAtNanos ?? linkStartedAtNanos
    let tag = current?.spec.tag
    let encoded = (try? packet.encoded()) ?? []
    let now = clock.now()
    let elapsed = now >= startNanos ? Double(now - startNanos) / 1_000_000.0 : 0
    let event = BmapTraceEvent(
      direction: .incoming,
      packetHex: hexString(encoded),
      headerHex: hexString(Array(encoded.prefix(BmapPacket.headerLength))),
      payloadHex: hexString(packet.payload),
      address: packet.address,
      operator: packet.operator,
      tag: tag,
      elapsedMilliseconds: elapsed
    )
    trace(event)
  }

  private func emitOutgoingTrace(spec: RequestSpec, startedAtNanos: UInt64) {
    guard let trace else { return }
    let now = clock.now()
    let elapsed =
      now >= startedAtNanos ? Double(now - startedAtNanos) / 1_000_000.0 : 0
    let event = BmapTraceEvent(
      direction: .outgoing,
      packetHex: hexString(spec.encodedBytes),
      headerHex: hexString(Array(spec.encodedBytes.prefix(BmapPacket.headerLength))),
      payloadHex: hexString(spec.packet.payload),
      address: spec.packet.address,
      operator: spec.packet.operator,
      tag: spec.tag,
      elapsedMilliseconds: elapsed
    )
    trace(event)
  }
}
