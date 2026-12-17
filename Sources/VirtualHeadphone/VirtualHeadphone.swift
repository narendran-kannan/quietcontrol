import BmapCore
import BmapLink
import Foundation

/// In-memory BMAP headphone simulator implementing `BmapTransport`.
///
/// `VirtualHeadphone` speaks the raw packet byte contract: `send(_:)` accepts
/// complete raw BMAP packet bytes (one packet or a concatenated run) and
/// `notifications` yields raw BMAP packet bytes for STATUS/RESULT/PROCESSING/
/// ERROR replies and unsolicited pushes. It never imports CoreBluetooth or
/// IOBluetooth.
///
/// The simulator is deterministic: all delays, scheduled pushes, and delayed
/// host-state updates use the injected `BmapClock` (usually `VirtualClock`),
/// never wall-clock sleeps.
///
/// ## Responders
///
/// Default responders implement documented operations from
/// `docs/ANALYSIS_AND_PLAN.md` §3.3–§3.4:
///
/// | Address | Operations |
/// |---|---|
/// | `0.3`, `0.5` | GET product ID (`[hi, lo, variant]`) / firmware string |
/// | `1.7` | GET 12-byte EQ profile; SETGET `[signed, band]` apply+echo |
/// | `2.2`, `2.5` | GET multi-component battery / charging byte |
/// | `4.1`, `4.2` | START connect/disconnect → PROCESSING only; host linked state updates after configurable delay |
/// | `4.4`, `4.5`, `4.9` | GET remembered host list / host info / local address |
/// | `4.8` | GET pairing state; START `[1]`/`[0]` → optional PROCESSING then RESULT `[state, 1]` |
/// | `4.12` | START route → RESULT/STATUS or ERROR FuncNotSupported by configuration |
/// | `5.1` | GET active source payload |
/// | `5.6` | GET title attribute; START enumerates documented *approximate* attribute STATUS stream |
/// | `5.15` | Gen 1 GET/SETGET spatial audio with safety configuration |
/// | `31.3` | GET current mode (incl. `0xFF`); START `[index, announce]` → optional PROCESSING then RESULT `[index]` |
/// | `31.6` | GET `[index]` → 48-byte mode record |
/// | `31.10` | Gen 2 GET/SETGET five-byte live settings with safety configuration |
///
/// Unknown blocks return ERROR `FBlockNotSupported`; unknown functions in known
/// blocks return ERROR `FuncNotSupported`; unsupported operators return
/// `OpNotSupported`. See `VirtualNowPlayingRecord` and `docs/ARCHITECTURE.md`
/// for wire-layout approximations (`5.6`, `4.12`, `4.9` six-byte address).
///
/// ## Fault injection and scripts
///
/// Faults can be queued per address/operator or globally, one-shot or
/// persistent. Scripts enqueue custom packet/raw responses per address/operator.
/// Scripts take precedence over faults and default responders; faults wrap or
/// replace default responders (`delay`, `unsolicitedPush`, `duplicateResponse`,
/// `ignoreWrite` compose; `error`, `dropConnection`, `silence`,
/// `malformedPayload`, `malformedBytes` are terminal).
///
/// ## Reset semantics
///
/// `reset()` restores the state passed at initialization and clears the wire
/// log, scripts, faults, scheduled tasks, and pushes. A closed/dropped
/// notification stream cannot be re-opened; create a new `VirtualHeadphone` for
/// a fresh connection.
public actor VirtualHeadphone: BmapTransport {
  private struct ResolvedFaultPlan: Sendable {
    var delay: Duration = .zero
    var ignoreWrite = false
    var duplicate = false
    var prePushPackets: [BmapPacket] = []
    var terminal: Terminal?
  }

  private enum Terminal: Sendable {
    case error(BmapErrorCode, [UInt8])
    case silence
    case drop
    case malformedPayload([UInt8])
    case malformedBytes([UInt8])
  }

  public nonisolated let notifications: AsyncStream<[UInt8]>
  private let continuation: AsyncStream<[UInt8]>.Continuation
  private let clock: any BmapClock
  private let initialState: VirtualHeadphoneState
  private var state: VirtualHeadphoneState
  private var wireEvents: [VirtualWireEvent] = []
  private var scripts: [VirtualOperationKey: [[VirtualScriptStep]]] = [:]
  private var faultQueues: [VirtualOperationKey: [VirtualFault]] = [:]
  private var persistentFaults: [VirtualOperationKey: VirtualFault] = [:]
  private var globalFaults: [VirtualFault] = []
  private var globalPersistentFault: VirtualFault?
  private var scheduledTasks: [UUID: Task<Void, Never>] = [:]
  private var closed = false
  private var closeCallCount = 0

  // MARK: - Init

  public init(
    clock: any BmapClock = BmapSystemClock(),
    state: VirtualHeadphoneState = .qcUltraGen1
  ) {
    self.clock = clock
    self.initialState = state
    self.state = state
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.notifications = stream
    self.continuation = continuation
  }

  public init(
    clock: any BmapClock = BmapSystemClock(),
    productID: UInt16,
    variant: UInt8 = 1,
    firmware: String? = nil
  ) {
    self.init(
      clock: clock,
      state: VirtualHeadphoneState.preset(
        productID: productID, variant: variant, firmware: firmware)
    )
  }

  // MARK: - BmapTransport

  public func send(_ bytes: [UInt8]) async throws {
    guard !closed else {
      throw VirtualHeadphoneError.closed
    }

    var parser = PacketStreamParser()
    let parserEvents = parser.append(bytes)
    var packets: [BmapPacket] = []
    for event in parserEvents {
      switch event {
      case .packet(let packet):
        packets.append(packet)
      case .error(let error):
        recordSent(bytes: bytes, packets: packets)
        throw VirtualHeadphoneError.malformedRequest(error.description)
      }
    }
    guard !packets.isEmpty else {
      recordSent(bytes: bytes, packets: [])
      throw VirtualHeadphoneError.malformedRequest("no complete BMAP packet in \(bytes.count) byte(s)")
    }

    recordSent(bytes: bytes, packets: packets)
    for packet in packets {
      handleIncoming(packet)
    }
  }

  public func close() async {
    closeCallCount += 1
    performDrop()
  }

  // MARK: - State access

  public var isClosed: Bool { closed }
  public var closeCount: Int { closeCallCount }

  public func currentState() -> VirtualHeadphoneState {
    state
  }

  public func setState(_ newState: VirtualHeadphoneState) {
    state = newState
  }

  public func updateState(_ transform: @Sendable (inout VirtualHeadphoneState) -> Void) {
    transform(&state)
  }

  public func setImmersiveConfiguration(_ configuration: VirtualImmersiveConfiguration) {
    state.immersive = configuration
  }

  public func setResponderBehavior(_ behavior: VirtualResponderBehavior) {
    state.behavior = behavior
  }

  public func setCapabilities(_ capabilities: VirtualCapabilities) {
    state.capabilities = capabilities
  }

  // MARK: - Wire traffic log

  public func wireLog() -> [VirtualWireEvent] {
    wireEvents
  }

  public func sentEvents() -> [VirtualWireEvent] {
    wireEvents.filter { $0.direction == .sent }
  }

  public func emittedEvents() -> [VirtualWireEvent] {
    wireEvents.filter { $0.direction == .emitted }
  }

  public func sentPackets() -> [BmapPacket] {
    sentEvents().flatMap(\.packets)
  }

  public func sentBytes() -> [[UInt8]] {
    sentEvents().map(\.bytes)
  }

  public func emittedBytes() -> [[UInt8]] {
    emittedEvents().map(\.bytes)
  }

  public func emittedPackets() -> [[BmapPacket]] {
    emittedEvents().map(\.packets)
  }

  public func clearWireLog() {
    wireEvents.removeAll()
  }

  // MARK: - Fault injection

  public func injectFault(
    _ fault: VirtualFault,
    for address: BmapAddress,
    op: BmapOperator? = nil
  ) {
    injectFault(fault, for: VirtualOperationKey(address: address, op: op))
  }

  public func injectFault(_ fault: VirtualFault, for key: VirtualOperationKey) {
    faultQueues[key, default: []].append(fault)
  }

  public func injectGlobalFault(_ fault: VirtualFault) {
    globalFaults.append(fault)
  }

  public func setPersistentFault(
    _ fault: VirtualFault?,
    for address: BmapAddress,
    op: BmapOperator? = nil
  ) {
    setPersistentFault(fault, for: VirtualOperationKey(address: address, op: op))
  }

  public func setPersistentFault(_ fault: VirtualFault?, for key: VirtualOperationKey) {
    if let fault {
      persistentFaults[key] = fault
    } else {
      persistentFaults.removeValue(forKey: key)
    }
  }

  public func setGlobalPersistentFault(_ fault: VirtualFault?) {
    globalPersistentFault = fault
  }

  public func clearFaults() {
    faultQueues.removeAll()
    persistentFaults.removeAll()
    globalFaults.removeAll()
    globalPersistentFault = nil
  }

  // MARK: - Scripted custom responses

  public func enqueueScript(
    _ steps: [VirtualScriptStep],
    for address: BmapAddress,
    op: BmapOperator? = nil
  ) {
    enqueueScript(steps, for: VirtualOperationKey(address: address, op: op))
  }

  public func enqueueScript(_ steps: [VirtualScriptStep], for key: VirtualOperationKey) {
    scripts[key, default: []].append(steps)
  }

  public func enqueueCustomResponse(
    for address: BmapAddress,
    op: BmapOperator? = nil,
    packet: BmapPacket,
    delay: Duration = .zero
  ) {
    enqueueCustomResponse(
      for: address, op: op, packets: [packet], delay: delay)
  }

  public func enqueueCustomResponse(
    for address: BmapAddress,
    op: BmapOperator? = nil,
    packets: [BmapPacket],
    delay: Duration = .zero
  ) {
    var steps: [VirtualScriptStep] = []
    if delay > .zero {
      steps.append(.delay(delay))
    }
    steps.append(contentsOf: packets.map { VirtualScriptStep.packet($0) })
    enqueueScript(steps, for: address, op: op)
  }

  public func enqueueCustomRawResponse(
    for address: BmapAddress,
    op: BmapOperator? = nil,
    byteRuns: [[UInt8]],
    delay: Duration = .zero
  ) {
    var steps: [VirtualScriptStep] = []
    if delay > .zero {
      steps.append(.delay(delay))
    }
    steps.append(contentsOf: byteRuns.map { VirtualScriptStep.rawBytes($0) })
    enqueueScript(steps, for: address, op: op)
  }

  public func clearScripts() {
    scripts.removeAll()
  }

  // MARK: - Unsolicited pushes

  public func push(_ packet: BmapPacket) {
    guard !closed else { return }
    emitPacket(packet)
  }

  public func push(_ packets: [BmapPacket]) {
    guard !closed else { return }
    for packet in packets {
      emitPacket(packet)
    }
  }

  public func pushRaw(_ bytes: [UInt8]) {
    guard !closed else { return }
    emitNotification(bytes)
  }

  public func pushStatus(for address: BmapAddress, payload: [UInt8]) {
    push(
      BmapPacket(
        block: address.block,
        function: address.function,
        operator: .status,
        payload: payload
      ))
  }

  /// Updates `31.3` state and emits an unsolicited `STATUS 31.3 [index]`
  /// push, optionally after a delay on the injected clock.
  public func pushModeChange(_ index: UInt8, after delay: Duration = .zero) {
    guard !closed else { return }
    state.currentMode = index
    let packet = BmapPacket(
      block: BmapRequests.currentModeAddress.block,
      function: BmapRequests.currentModeAddress.function,
      operator: .status,
      payload: [index]
    )
    if delay > .zero {
      scheduleUnsolicitedPush(packet, after: delay)
    } else {
      emitPacket(packet)
    }
  }

  /// Updates `2.5` cable state (`isCharging` is true = cable connected) and
  /// emits an unsolicited `STATUS 2.5 [0/1]` push, optionally after a delay.
  public func pushChargingChange(_ isCharging: Bool, after delay: Duration = .zero) {
    guard !closed else { return }
    state.isCharging = isCharging
    let packet = BmapPacket(
      block: BmapRequests.chargingAddress.block,
      function: BmapRequests.chargingAddress.function,
      operator: .status,
      payload: [isCharging ? 1 : 0]
    )
    if delay > .zero {
      scheduleUnsolicitedPush(packet, after: delay)
    } else {
      emitPacket(packet)
    }
  }

  /// Updates `4.8` pairing state and emits an unsolicited `STATUS 4.8 [state]`
  /// push, optionally after a delay on the injected clock.
  public func pushPairingChange(_ pairingState: UInt8, after delay: Duration = .zero) {
    guard !closed else { return }
    state.pairingState = pairingState
    let packet = BmapPacket(
      block: BmapRequests.pairingAddress.block,
      function: BmapRequests.pairingAddress.function,
      operator: .status,
      payload: [pairingState]
    )
    if delay > .zero {
      scheduleUnsolicitedPush(packet, after: delay)
    } else {
      emitPacket(packet)
    }
  }

  public func scheduleUnsolicitedPush(_ packet: BmapPacket, after delay: Duration) {
    scheduleUnsolicitedPush([packet], after: delay)
  }

  public func scheduleUnsolicitedPush(_ packets: [BmapPacket], after delay: Duration) {
    guard !closed else { return }
    schedule(after: delay) { [weak self] in
      await self?.emitScheduledPackets(packets)
    }
  }

  public func scheduleUnsolicitedRawPush(_ bytes: [UInt8], after delay: Duration) {
    guard !closed else { return }
    schedule(after: delay) { [weak self] in
      await self?.emitScheduledRaw(bytes)
    }
  }

  public func dropConnection() {
    performDrop()
  }

  // MARK: - Reset

  /// Restores the initial state and clears wire log, scripts, faults, scheduled
  /// pushes, and pending delayed work. A closed stream stays closed.
  public func reset() {
    state = initialState
    wireEvents.removeAll()
    scripts.removeAll()
    faultQueues.removeAll()
    persistentFaults.removeAll()
    globalFaults.removeAll()
    globalPersistentFault = nil
    cancelScheduledTasks()
  }

  // MARK: - Incoming dispatch

  private func handleIncoming(_ packet: BmapPacket) {
    if let script = popScript(for: packet) {
      executeScript(script)
      return
    }

    let plan = resolveFaultPlan(for: packet)
    if plan.delay > .zero {
      schedulePlan(plan, for: packet)
    } else {
      execute(plan, for: packet)
    }
  }

  private func keyCandidates(for packet: BmapPacket) -> [VirtualOperationKey] {
    [
      VirtualOperationKey(address: packet.address, op: packet.operator),
      VirtualOperationKey(address: packet.address, op: nil),
    ]
  }

  private func popScript(for packet: BmapPacket) -> [VirtualScriptStep]? {
    for key in keyCandidates(for: packet) {
      guard var queue = scripts[key], !queue.isEmpty else { continue }
      let first = queue.removeFirst()
      if queue.isEmpty {
        scripts.removeValue(forKey: key)
      } else {
        scripts[key] = queue
      }
      return first
    }
    return nil
  }

  private func popQueuedFault(for keys: [VirtualOperationKey]) -> VirtualFault? {
    for key in keys {
      guard var queue = faultQueues[key], !queue.isEmpty else { continue }
      let first = queue.removeFirst()
      if queue.isEmpty {
        faultQueues.removeValue(forKey: key)
      } else {
        faultQueues[key] = queue
      }
      return first
    }
    return nil
  }

  private func persistentFault(for keys: [VirtualOperationKey]) -> VirtualFault? {
    for key in keys {
      if let fault = persistentFaults[key] {
        return fault
      }
    }
    return nil
  }

  private func resolveFaultPlan(for packet: BmapPacket) -> ResolvedFaultPlan {
    var plan = ResolvedFaultPlan()
    let keys = keyCandidates(for: packet)

    while let fault = popQueuedFault(for: keys) {
      if apply(fault, to: &plan) {
        return plan
      }
    }

    if let fault = persistentFault(for: keys) {
      if apply(fault, to: &plan) {
        return plan
      }
    }

    while !globalFaults.isEmpty {
      let fault = globalFaults.removeFirst()
      if apply(fault, to: &plan) {
        return plan
      }
    }

    if let fault = globalPersistentFault {
      _ = apply(fault, to: &plan)
    }
    return plan
  }

  /// Returns true when the fault terminates the plan.
  private func apply(_ fault: VirtualFault, to plan: inout ResolvedFaultPlan) -> Bool {
    switch fault {
    case .delay(let duration):
      plan.delay += duration
      return false
    case .errorCode(let code, let extraBytes):
      plan.terminal = .error(code, extraBytes)
      return true
    case .dropConnection:
      plan.terminal = .drop
      return true
    case .unsolicitedPush(let packets):
      plan.prePushPackets.append(contentsOf: packets)
      return false
    case .duplicateResponse:
      plan.duplicate = true
      return false
    case .malformedPayload(let payload):
      plan.terminal = .malformedPayload(payload)
      return true
    case .malformedBytes(let bytes):
      plan.terminal = .malformedBytes(bytes)
      return true
    case .silence:
      plan.terminal = .silence
      return true
    case .ignoreWrite:
      plan.ignoreWrite = true
      return false
    }
  }

  // MARK: - Plan / script execution

  private func execute(_ plan: ResolvedFaultPlan, for packet: BmapPacket) {
    guard !closed else { return }
    for push in plan.prePushPackets {
      emitPacket(push)
    }

    if let terminal = plan.terminal {
      switch terminal {
      case .error(let code, let extraBytes):
        emitPacket(errorPacket(for: packet, code: code, extraBytes: extraBytes))
      case .silence:
        break
      case .drop:
        performDrop()
      case .malformedPayload(let payload):
        let op: BmapOperator = packet.operator == .start ? .result : .status
        emitPacket(
          BmapPacket(
            block: packet.block,
            function: packet.function,
            operator: op,
            payload: payload
          ))
      case .malformedBytes(let bytes):
        emitNotification(bytes)
      }
      return
    }

    let responses = defaultResponsePackets(for: packet, ignoreWrite: plan.ignoreWrite)
    for response in responses {
      emitPacket(response)
    }
    if plan.duplicate {
      for response in responses {
        emitPacket(response)
      }
    }
  }

  private func executeScript(_ steps: [VirtualScriptStep]) {
    let hasDelay = steps.contains { step in
      if case .delay = step { return true }
      return false
    }
    if hasDelay {
      schedule(after: .zero) { [weak self] in
        await self?.runScriptSteps(steps)
      }
    } else {
      for step in steps {
        guard !closed else { return }
        switch step {
        case .packet(let packet):
          emitPacket(packet)
        case .packetBatch(let packets):
          emitBatch(packets)
        case .rawBytes(let bytes):
          emitNotification(bytes)
        case .delay:
          break
        }
      }
    }
  }

  private func runScriptSteps(_ steps: [VirtualScriptStep]) async {
    for step in steps {
      guard !closed else { return }
      switch step {
      case .delay(let duration):
        do {
          try await clock.sleep(for: duration)
        } catch {
          return
        }
        guard !closed else { return }
      case .packet(let packet):
        emitPacket(packet)
      case .packetBatch(let packets):
        emitBatch(packets)
      case .rawBytes(let bytes):
        emitNotification(bytes)
      }
    }
  }

  // MARK: - Scheduling

  private func schedule(after delay: Duration, _ operation: @escaping @Sendable () async -> Void) {
    let id = UUID()
    let clock = self.clock
    let task = Task.detached { [weak self] in
      if delay > .zero {
        do {
          try await clock.sleep(for: delay)
        } catch {
          return
        }
      }
      guard !Task.isCancelled else { return }
      await operation()
      await self?.removeScheduledTask(id)
    }
    scheduledTasks[id] = task
  }

  private func schedulePlan(_ plan: ResolvedFaultPlan, for packet: BmapPacket) {
    schedule(after: plan.delay) { [weak self] in
      await self?.executeScheduledPlan(plan, for: packet)
    }
  }

  private func executeScheduledPlan(_ plan: ResolvedFaultPlan, for packet: BmapPacket) {
    guard !closed else { return }
    execute(plan, for: packet)
  }

  private func emitScheduledPackets(_ packets: [BmapPacket]) {
    guard !closed else { return }
    for packet in packets {
      emitPacket(packet)
    }
  }

  private func emitScheduledRaw(_ bytes: [UInt8]) {
    guard !closed else { return }
    emitNotification(bytes)
  }

  private func emitScheduledPacket(_ packet: BmapPacket) {
    guard !closed else { return }
    emitPacket(packet)
  }

  private func removeScheduledTask(_ id: UUID) {
    scheduledTasks.removeValue(forKey: id)
  }

  private func cancelScheduledTasks() {
    let tasks = Array(scheduledTasks.values)
    scheduledTasks.removeAll()
    for task in tasks {
      task.cancel()
    }
  }

  private func performDrop() {
    guard !closed else { return }
    closed = true
    cancelScheduledTasks()
    continuation.finish()
  }

  // MARK: - Wire log / emission

  private func recordSent(bytes: [UInt8], packets: [BmapPacket]) {
    wireEvents.append(
      VirtualWireEvent(
        direction: .sent,
        bytes: bytes,
        packets: packets,
        timestampNanos: clock.now()
      ))
  }

  private func emitNotification(_ bytes: [UInt8]) {
    guard !closed else { return }
    continuation.yield(bytes)
    var parser = PacketStreamParser()
    var packets: [BmapPacket] = []
    for event in parser.append(bytes) {
      if case .packet(let packet) = event {
        packets.append(packet)
      }
    }
    wireEvents.append(
      VirtualWireEvent(
        direction: .emitted,
        bytes: bytes,
        packets: packets,
        timestampNanos: clock.now()
      ))
  }

  private func emitPacket(_ packet: BmapPacket) {
    guard !closed, let bytes = try? packet.encoded() else { return }
    emitNotification(bytes)
  }

  private func emitBatch(_ packets: [BmapPacket]) {
    var bytes: [UInt8] = []
    for packet in packets {
      if let encoded = try? packet.encoded() {
        bytes.append(contentsOf: encoded)
      }
    }
    guard !bytes.isEmpty else { return }
    emitNotification(bytes)
  }

  // MARK: - Default responders

  private func statusPacket(_ request: BmapPacket, _ payload: [UInt8]) -> BmapPacket {
    BmapPacket(
      block: request.block,
      function: request.function,
      operator: .status,
      payload: payload
    )
  }

  private func processingPacket(_ request: BmapPacket, _ payload: [UInt8] = []) -> BmapPacket {
    BmapPacket(
      block: request.block,
      function: request.function,
      operator: .processing,
      payload: payload
    )
  }

  private func resultPacket(_ request: BmapPacket, _ payload: [UInt8]) -> BmapPacket {
    BmapPacket(
      block: request.block,
      function: request.function,
      operator: .result,
      payload: payload
    )
  }

  private func errorPacket(
    for request: BmapPacket,
    code: BmapErrorCode,
    extraBytes: [UInt8] = []
  ) -> BmapPacket {
    BmapPacket(
      block: request.block,
      function: request.function,
      operator: .error,
      payload: [code.rawValue] + extraBytes
    )
  }

  private func unknownAddressError(for packet: BmapPacket) -> BmapPacket {
    let knownBlocks: Set<UInt8> = [0, 1, 2, 4, 5, 31]
    let code: BmapErrorCode = knownBlocks.contains(packet.block) ? .funcNotSupported : .fblockNotSupported
    return errorPacket(for: packet, code: code)
  }

  private func defaultResponsePackets(for packet: BmapPacket, ignoreWrite: Bool) -> [BmapPacket] {
    switch packet.address {
    case BmapRequests.productIDAddress:
      return respondProductID(packet)
    case BmapRequests.firmwareAddress:
      return respondFirmware(packet)
    case BmapRequests.eqAddress:
      return respondEQ(packet, ignoreWrite: ignoreWrite)
    case BmapRequests.batteryAddress:
      return respondBattery(packet)
    case BmapRequests.chargingAddress:
      return respondCharging(packet)
    case BmapRequests.hostConnectAddress:
      return respondHostConnect(packet)
    case BmapRequests.hostDisconnectAddress:
      return respondHostDisconnect(packet)
    case BmapRequests.hostListAddress:
      return respondHostList(packet)
    case BmapRequests.hostInfoAddress:
      return respondHostInfo(packet)
    case BmapRequests.pairingAddress:
      return respondPairing(packet)
    case BmapRequests.localAddressAddress:
      return respondLocalAddress(packet)
    case BmapRequests.routeSourceAddress:
      return respondRouteSource(packet)
    case BmapRequests.activeSourceAddress:
      return respondActiveSource(packet)
    case BmapAddress(block: 5, function: 6):
      return respondNowPlaying(packet)
    case BmapRequests.spatialGen1Address:
      return respondSpatialGen1(packet, ignoreWrite: ignoreWrite)
    case BmapRequests.currentModeAddress:
      return respondCurrentMode(packet)
    case BmapRequests.modeConfigAddress:
      return respondModeConfig(packet)
    case BmapRequests.liveSettingsAddress:
      return respondLiveSettings(packet, ignoreWrite: ignoreWrite)
    default:
      return [unknownAddressError(for: packet)]
    }
  }

  private func respondProductID(_ packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    let value = state.productID
    return [
      statusPacket(packet, [UInt8(value >> 8), UInt8(value & 0xFF), state.variant])
    ]
  }

  private func respondFirmware(_ packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    return [statusPacket(packet, Array(state.firmware.utf8))]
  }

  private func respondEQ(_ packet: BmapPacket, ignoreWrite: Bool) -> [BmapPacket] {
    switch packet.operator {
    case .get:
      var payload: [UInt8] = []
      payload.reserveCapacity(12)
      for band in 0..<3 {
        let current: Int8 = band < state.eqLevels.count ? state.eqLevels[band] : 0
        payload.append(UInt8(bitPattern: state.eqMin))
        payload.append(UInt8(bitPattern: state.eqMax))
        payload.append(UInt8(bitPattern: current))
        payload.append(UInt8(band))
      }
      return [statusPacket(packet, payload)]

    case .setGet:
      guard packet.payload.count == 2 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      let signed = Int8(bitPattern: packet.payload[0])
      let band = packet.payload[1]
      guard band <= 2 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      let bandIndex = Int(band)
      let intValue = Int(signed)
      guard BmapValidation.validEQRange.contains(intValue),
        intValue >= Int(state.eqMin),
        intValue <= Int(state.eqMax)
      else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      let oldValue: Int8 = bandIndex < state.eqLevels.count ? state.eqLevels[bandIndex] : 0
      if ignoreWrite || state.behavior.ignoredWriteAddresses.contains(packet.address) {
        return [statusPacket(packet, [UInt8(bitPattern: oldValue), band])]
      }
      while state.eqLevels.count < 3 {
        state.eqLevels.append(0)
      }
      state.eqLevels[bandIndex] = signed
      return [statusPacket(packet, [packet.payload[0], band])]

    default:
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
  }

  private func respondBattery(_ packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    var payload: [UInt8] = []
    payload.reserveCapacity(state.batteryRecords.count * 4)
    for record in state.batteryRecords {
      let minutes = record.minutesRemaining ?? 0xFFFF
      payload.append(record.percent)
      payload.append(UInt8(minutes >> 8))
      payload.append(UInt8(minutes & 0xFF))
      payload.append(record.component)
    }
    return [statusPacket(packet, payload)]
  }

  private func respondCharging(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.chargingSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    return [statusPacket(packet, [state.isCharging ? 1 : 0])]
  }

  private func respondHostList(_ packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    guard state.capabilities.audioSourcesSupported, state.capabilities.hostListSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    var payload: [UInt8] = [state.behavior.hostListHeaderByte]
    for host in state.hosts {
      payload.append(contentsOf: host.address.bytes)
    }
    return [statusPacket(packet, payload)]
  }

  private func respondHostInfo(_ packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    guard state.capabilities.audioSourcesSupported, state.capabilities.hostInfoSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    guard packet.payload.count == DeviceAddress.byteCount,
      let address = try? DeviceAddress(bytes: packet.payload)
    else {
      return [errorPacket(for: packet, code: .invalidData)]
    }
    guard let host = state.hosts.first(where: { $0.address == address }) else {
      return [errorPacket(for: packet, code: .deviceNotFound)]
    }
    return [statusPacket(packet, host.infoPayload())]
  }

  private func respondLocalAddress(_ packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    guard state.capabilities.audioSourcesSupported, state.capabilities.localAddressSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    return [statusPacket(packet, state.localAddress.bytes)]
  }

  private func respondHostConnect(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.audioSourcesSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    guard packet.operator == .start else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    guard packet.payload.count == 7, packet.payload[0] == 0x00,
      let address = try? DeviceAddress(bytes: Array(packet.payload[1...6]))
    else {
      return [errorPacket(for: packet, code: .invalidData)]
    }
    guard state.hosts.contains(where: { $0.address == address }) else {
      return [errorPacket(for: packet, code: .deviceNotFound)]
    }

    let delay = state.behavior.hostConnectDisconnectDelay
    if delay > .zero {
      scheduleHostStateUpdate(addressBytes: address.bytes, linked: true, delay: delay)
    } else {
      applyHostLinked(address.bytes, linked: true)
    }
    if state.behavior.hostConnectDisconnectSendsProcessing {
      return [processingPacket(packet)]
    }
    return []
  }

  private func respondHostDisconnect(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.audioSourcesSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    guard packet.operator == .start else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    guard packet.payload.count == DeviceAddress.byteCount,
      let address = try? DeviceAddress(bytes: packet.payload)
    else {
      return [errorPacket(for: packet, code: .invalidData)]
    }
    guard state.hosts.contains(where: { $0.address == address }) else {
      return [errorPacket(for: packet, code: .deviceNotFound)]
    }

    let delay = state.behavior.hostConnectDisconnectDelay
    if delay > .zero {
      scheduleHostStateUpdate(addressBytes: address.bytes, linked: false, delay: delay)
    } else {
      applyHostLinked(address.bytes, linked: false)
    }
    if state.behavior.hostConnectDisconnectSendsProcessing {
      return [processingPacket(packet)]
    }
    return []
  }

  private func scheduleHostStateUpdate(addressBytes: [UInt8], linked: Bool, delay: Duration) {
    schedule(after: delay) { [weak self] in
      await self?.applyScheduledHostLinked(addressBytes, linked: linked)
    }
  }

  private func applyScheduledHostLinked(_ addressBytes: [UInt8], linked: Bool) {
    guard !closed else { return }
    applyHostLinked(addressBytes, linked: linked)
  }

  private func applyHostLinked(_ addressBytes: [UInt8], linked: Bool) {
    guard let address = try? DeviceAddress(bytes: addressBytes),
      let index = state.hosts.firstIndex(where: { $0.address == address })
    else {
      return
    }
    state.hosts[index].linked = linked
    if !linked {
      state.hosts[index].playing = false
      if state.activeSourceAddresses.contains(address) {
        state.activeSourceAddresses.removeAll { $0 == address }
        if state.activeSourceAddresses.isEmpty, state.activeSourceType == .bluetooth {
          if state.behavior.autoActivateRemainingLinkedHostOnDisconnect,
            let replacement = state.hosts.first(where: {
              $0.linked && $0.address != address
            })
          {
            for hostIndex in state.hosts.indices {
              state.hosts[hostIndex].playing = state.hosts[hostIndex].address == replacement.address
            }
            state.activeSourceType = .bluetooth
            state.activeSourceAddresses = [replacement.address]
          } else {
            state.activeSourceType = .none
          }
        }
      }
    }
  }

  private func respondPairing(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.pairingSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    switch packet.operator {
    case .get:
      return [statusPacket(packet, [state.pairingState])]

    case .start:
      guard packet.payload.count == 1 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      let requested = packet.payload[0]
      guard requested == 0 || requested == 1 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      if state.behavior.pairingUpdatesState {
        state.pairingState = requested
      }
      var responses: [BmapPacket] = []
      if state.behavior.pairingSendsProcessing {
        responses.append(processingPacket(packet))
      }
      if state.behavior.pairingSendsResult {
        let result = resultPacket(packet, [requested, 0x01])
        let delay = state.behavior.pairingResultDelay
        if delay > .zero {
          schedule(after: delay) { [weak self] in
            await self?.emitScheduledPacket(result)
          }
        } else {
          responses.append(result)
        }
      }
      return responses

    default:
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
  }

  private func respondRouteSource(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.audioSourcesSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    guard packet.operator == .start else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    if let errorCode = state.capabilities.routing4_12.errorCode {
      return [errorPacket(for: packet, code: errorCode)]
    }
    guard packet.payload.count == 7, packet.payload[0] == 0x82,
      let address = try? DeviceAddress(bytes: Array(packet.payload[1...6]))
    else {
      return [errorPacket(for: packet, code: .invalidData)]
    }
    guard let targetIndex = state.hosts.firstIndex(where: { $0.address == address }) else {
      return [errorPacket(for: packet, code: .deviceNotFound)]
    }

    state.hosts[targetIndex].linked = true
    for index in state.hosts.indices {
      state.hosts[index].playing = index == targetIndex
    }
    state.activeSourceType = .bluetooth
    state.activeSourceAddresses = [address]

    switch state.capabilities.routing4_12 {
    case .result:
      // Approximate 7-byte RESULT ending in the routed address (QC-17 notes);
      // leading byte 0x00 is a synthetic status placeholder.
      return [resultPacket(packet, [0x00] + address.bytes)]
    case .status:
      // Approximate 8-byte STATUS whose last six bytes are the routed address
      // (QC-17 notes); first two bytes are synthetic status placeholders.
      return [statusPacket(packet, [0x00, 0x01] + address.bytes)]
    case .funcNotSupported:
      return [errorPacket(for: packet, code: .funcNotSupported)]
    case .opNotSupported:
      return [errorPacket(for: packet, code: .opNotSupported)]
    case .fblockNotSupported:
      return [errorPacket(for: packet, code: .fblockNotSupported)]
    }
  }

  private func respondActiveSource(_ packet: BmapPacket) -> [BmapPacket] {
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    guard state.capabilities.audioSourcesSupported, state.capabilities.activeSourceSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    let mask = state.activeSourceSupportedMask
    var payload: [UInt8] = [
      UInt8(mask >> 8),
      UInt8(mask & 0xFF),
      state.activeSourceType.rawValue,
    ]
    if state.activeSourceType != .none {
      for address in state.activeSourceAddresses {
        payload.append(contentsOf: address.bytes)
      }
    }
    return [statusPacket(packet, payload)]
  }

  private func respondNowPlaying(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.nowPlayingSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    switch packet.operator {
    case .get:
      let titleID = VirtualNowPlayingRecord.Attribute.title.rawValue
      if let record = state.nowPlayingRecords.first {
        return [statusPacket(packet, [titleID] + Array(record.title.utf8))]
      }
      return [statusPacket(packet, [titleID])]

    case .start:
      guard packet.payload.count <= 1 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      if state.nowPlayingRecords.isEmpty {
        if state.behavior.emptyNowPlayingReturnsRuntimeError {
          return [errorPacket(for: packet, code: .runtime)]
        }
        return []
      }
      var responses: [BmapPacket] = []
      for record in state.nowPlayingRecords {
        for attribute in record.attributePayloads() {
          responses.append(
            statusPacket(packet, [attribute.id] + Array(attribute.value.utf8)))
        }
      }
      return responses

    default:
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
  }

  private func respondSpatialGen1(_ packet: BmapPacket, ignoreWrite: Bool) -> [BmapPacket] {
    guard state.capabilities.immersivePaths.contains(.spatial5_15) else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    switch packet.operator {
    case .get:
      return [statusPacket(packet, [state.immersive.gen1Spatial.rawValue])]

    case .setGet:
      guard packet.payload.count == 1 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      let raw = packet.payload[0]
      let setting = SpatialAudioSetting(rawValue: raw)
      guard setting.isSupported else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      if let code = state.immersive.gen1SpatialWriteError {
        return [errorPacket(for: packet, code: code)]
      }
      if ignoreWrite || state.immersive.ignoreGen1SpatialWrites {
        return [statusPacket(packet, [state.immersive.gen1Spatial.rawValue])]
      }
      state.immersive.gen1Spatial = setting
      let echo = state.immersive.gen1EchoOverride ?? raw
      return [statusPacket(packet, [echo])]

    default:
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
  }

  private func respondCurrentMode(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.listeningModesSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    switch packet.operator {
    case .get:
      return [statusPacket(packet, [state.currentMode])]

    case .start:
      guard packet.payload.count == 2 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      let index = packet.payload[0]
      let announce = packet.payload[1]
      guard BmapValidation.validModeIndices.contains(index), announce == 0 || announce == 1 else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      state.currentMode = index
      var responses: [BmapPacket] = []
      if state.behavior.modeSwitchSendsProcessing {
        responses.append(processingPacket(packet, [index]))
      }
      responses.append(resultPacket(packet, [index]))
      return responses

    default:
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
  }

  private func respondModeConfig(_ packet: BmapPacket) -> [BmapPacket] {
    guard state.capabilities.modeConfigSupported else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    guard packet.operator == .get else {
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
    guard packet.payload.count == 1 else {
      return [errorPacket(for: packet, code: .invalidData)]
    }
    let index = packet.payload[0]
    guard BmapValidation.validModeIndices.contains(index) else {
      return [errorPacket(for: packet, code: .invalidData)]
    }
    guard Int(index) < state.modeConfigs.count else {
      return [errorPacket(for: packet, code: .dataUnavailable)]
    }
    let payload = state.modeConfigs[Int(index)].encodedPayload(index: index)
    return [statusPacket(packet, payload)]
  }

  private func respondLiveSettings(_ packet: BmapPacket, ignoreWrite: Bool) -> [BmapPacket] {
    guard state.capabilities.immersivePaths.contains(.liveSettings31_10) else {
      return [errorPacket(for: packet, code: .funcNotSupported)]
    }
    switch packet.operator {
    case .get:
      return [statusPacket(packet, state.immersive.liveSettings.payload)]

    case .setGet:
      guard packet.payload.count == AudioModesSettings.payloadLength else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      let spatial = SpatialAudioSetting(rawValue: packet.payload[2])
      guard spatial.isSupported else {
        return [errorPacket(for: packet, code: .invalidData)]
      }
      if let code = state.immersive.liveSettingsWriteError {
        return [errorPacket(for: packet, code: code)]
      }
      if ignoreWrite || state.immersive.ignoreLiveSettingsWrites {
        return [statusPacket(packet, state.immersive.liveSettings.payload)]
      }
      var payload = packet.payload
      for (index, value) in state.immersive.liveSettingsProtectedFieldMutationOnWrite
      where payload.indices.contains(index) {
        payload[index] = value
      }
      if let updated = try? AudioModesSettings(payload: payload) {
        state.immersive.liveSettings = updated
      }
      if state.immersive.liveSettingsWriteSetsLiveModifiedMode {
        state.currentMode = 0xFF
      }
      let echo = state.immersive.liveSettingsEchoOverride ?? state.immersive.liveSettings.payload
      return [statusPacket(packet, echo)]

    default:
      return [errorPacket(for: packet, code: .opNotSupported)]
    }
  }
}
