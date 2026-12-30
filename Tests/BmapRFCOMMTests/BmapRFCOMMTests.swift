import BmapCore
@testable import BmapLink
import BmapSession
import Foundation
import IOBluetooth
import Testing
import VirtualHeadphone

@testable import BmapRFCOMM

private struct RFCOMMTestTimeout: Error, CustomStringConvertible {
  let message: String
  var description: String { "Timed out waiting for \(message)" }
}

private func waitUntil(
  _ description: String,
  // Generous wall-clock budget: CI runners can be heavily loaded while Swift
  // Testing runs the full suite in parallel. Passing tests return immediately.
  timeout: Duration = .seconds(30),
  condition: @Sendable () async -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await condition() { return }
    try await Task.sleep(for: .milliseconds(5))
  }
  throw RFCOMMTestTimeout(message: description)
}

private final class LockedRFCOMMCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0

  func increment() {
    lock.lock()
    value += 1
    lock.unlock()
  }

  var current: Int {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
}

/// Fake RFCOMM channel with scripted write errors and manual byte/close
/// injection. Never touches IOBluetooth.
private final class FakeRFCOMMChannel: RFCOMMChannel, @unchecked Sendable {
  private let lock = NSLock()
  private var writeErrors: [RFCOMMError]
  private var writtenStorage: [[UInt8]] = []
  private var writeAttemptsStorage = 0
  private var closeCallsStorage = 0
  private var byteHandler: (@Sendable ([UInt8]) -> Void)?
  private var closeHandler: (@Sendable (String?) -> Void)?
  private var buffered: [[UInt8]] = []
  private var closed = false
  private let writeObserver: (@Sendable ([UInt8]) -> Void)?

  init(
    writeErrors: [RFCOMMError] = [],
    writeObserver: (@Sendable ([UInt8]) -> Void)? = nil
  ) {
    self.writeErrors = writeErrors
    self.writeObserver = writeObserver
  }

  var written: [[UInt8]] {
    lock.lock()
    defer { lock.unlock() }
    return writtenStorage
  }

  var writeAttempts: Int {
    lock.lock()
    defer { lock.unlock() }
    return writeAttemptsStorage
  }

  var closeCalls: Int {
    lock.lock()
    defer { lock.unlock() }
    return closeCallsStorage
  }

  func enqueueWriteError(_ error: RFCOMMError) {
    lock.lock()
    writeErrors.append(error)
    lock.unlock()
  }

  func startReceiving(
    onBytes: @escaping @Sendable ([UInt8]) -> Void,
    onClosed: @escaping @Sendable (String?) -> Void
  ) {
    lock.lock()
    byteHandler = onBytes
    closeHandler = onClosed
    let pending = buffered
    buffered.removeAll()
    lock.unlock()
    for bytes in pending {
      onBytes(bytes)
    }
  }

  func write(_ bytes: [UInt8]) throws {
    lock.lock()
    writeAttemptsStorage += 1
    if !writeErrors.isEmpty {
      let error = writeErrors.removeFirst()
      lock.unlock()
      throw error
    }
    writtenStorage.append(bytes)
    let observer = writeObserver
    lock.unlock()
    observer?(bytes)
  }

  func emit(_ bytes: [UInt8]) {
    lock.lock()
    if let byteHandler {
      lock.unlock()
      byteHandler(bytes)
    } else {
      buffered.append(bytes)
      lock.unlock()
    }
  }

  func simulateRemoteClose(reason: String? = "remote closed") {
    lock.lock()
    closed = true
    let handler = closeHandler
    closeHandler = nil
    lock.unlock()
    handler?(reason)
  }

  func close() {
    lock.lock()
    closeCallsStorage += 1
    closed = true
    lock.unlock()
  }
}

private final class RecordingSleeper: RFCOOMSleeper, @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [Duration] = []

  var sleeps: [Duration] {
    lock.lock()
    defer { lock.unlock() }
    return recorded
  }

  func sleep(for duration: Duration) async throws {
    record(duration)
    await Task.yield()
  }

  private func record(_ duration: Duration) {
    lock.lock()
    recorded.append(duration)
    lock.unlock()
  }
}

private struct FakeRFCOMMCatalog: RFCOMMDeviceCatalog {
  let devices: [RFCOMMDeviceInfo]
  let channels: [String: UInt8]
  let error: RFCOMMError?

  init(
    devices: [RFCOMMDeviceInfo],
    channels: [String: UInt8] = [:],
    error: RFCOMMError? = nil
  ) {
    self.devices = devices
    self.channels = channels
    self.error = error
  }

  func pairedDevices() throws -> [RFCOMMDeviceInfo] {
    if let error { throw error }
    return devices
  }

  func serialPortChannel(for device: RFCOMMDeviceInfo) -> UInt8? {
    channels[device.address]
  }
}

private final class FakeRFCOMMOpener: RFCOMMChannelOpening, @unchecked Sendable {
  enum Outcome {
    case success(any RFCOMMChannel)
    case failure(RFCOMMError)
  }

  struct Call: Sendable, Equatable {
    let address: String
    let channel: UInt8
    let timeout: Duration
  }

  private let lock = NSLock()
  private var outcomes: [Outcome]
  private var callsStorage: [Call] = []

  init(outcomes: [Outcome]) {
    self.outcomes = outcomes
  }

  var calls: [Call] {
    lock.lock()
    defer { lock.unlock() }
    return callsStorage
  }

  func open(
    address: String,
    channel: UInt8,
    timeout: Duration
  ) async throws -> any RFCOMMChannel {
    let outcome: Outcome = lock.withLock {
      callsStorage.append(Call(address: address, channel: channel, timeout: timeout))
      if outcomes.isEmpty {
        return .failure(.channelUnavailable("no scripted open outcome"))
      }
      return outcomes.removeFirst()
    }
    switch outcome {
    case .success(let channel):
      return channel
    case .failure(let error):
      throw error
    }
  }
}

private actor ByteCollector {
  private(set) var chunks: [[UInt8]] = []
  private(set) var finished = false

  func run(_ stream: AsyncStream<[UInt8]>) async {
    for await chunk in stream {
      chunks.append(chunk)
    }
    finished = true
  }

  var count: Int { chunks.count }
}

// MARK: - Write retry policy

@Test func writePolicyRetriesUnderrunWithBoundedDelaysAndNoRetryForOtherErrors() async throws {
  let policy = RFCOMMWritePolicy(
    retryDelays: [.milliseconds(50), .milliseconds(100), .milliseconds(200)]
  )
  #expect(policy.maxAttempts == 4)
  #expect(policy.delayAfterFailure(0) == nil)
  #expect(policy.delayAfterFailure(1) == .milliseconds(50))
  #expect(policy.delayAfterFailure(3) == .milliseconds(200))
  #expect(policy.delayAfterFailure(4) == nil)
  #expect(policy.shouldRetry(failureCount: 1, error: .underrun))
  #expect(!policy.shouldRetry(failureCount: 4, error: .underrun))
  #expect(!policy.shouldRetry(failureCount: 1, error: .channelBusy))

  // Two underruns then success: three attempts, two delays.
  let sleeper = RecordingSleeper()
  let channel = FakeRFCOMMChannel(writeErrors: [.underrun, .underrun])
  let retrier = RFCOMMWriteRetrier(policy: policy, sleeper: sleeper)
  let bytes: [UInt8] = [0x02, 0x02, 0x01, 0x00]
  try await retrier.write(bytes, to: channel)
  #expect(channel.writeAttempts == 3)
  #expect(channel.written == [bytes])
  #expect(sleeper.sleeps == [.milliseconds(50), .milliseconds(100)])

  // Non-underrun errors never retry or sleep.
  let busySleeper = RecordingSleeper()
  let busyChannel = FakeRFCOMMChannel(writeErrors: [.channelBusy])
  let busyRetrier = RFCOMMWriteRetrier(policy: policy, sleeper: busySleeper)
  await #expect(throws: RFCOMMError.channelBusy) {
    try await busyRetrier.write(bytes, to: busyChannel)
  }
  #expect(busyChannel.writeAttempts == 1)
  #expect(busySleeper.sleeps.isEmpty)

  // Persistent underrun is bounded: 1 initial + 3 retries, then error.
  let exhaustedSleeper = RecordingSleeper()
  let exhaustedChannel = FakeRFCOMMChannel(
    writeErrors: [.underrun, .underrun, .underrun, .underrun, .underrun])
  let exhaustedRetrier = RFCOMMWriteRetrier(policy: policy, sleeper: exhaustedSleeper)
  await #expect(throws: RFCOMMError.underrunExhausted(attempts: 4)) {
    try await exhaustedRetrier.write(bytes, to: exhaustedChannel)
  }
  #expect(exhaustedChannel.writeAttempts == 4)
  #expect(exhaustedSleeper.sleeps == [
    .milliseconds(50), .milliseconds(100), .milliseconds(200),
  ])
}

// MARK: - Error mapping

@Test func errorMappingDistinguishesBusyRefusedTimeoutUnderrunAndUnavailable() {
  #expect(
    RFCOMMErrorMapping.map(ioReturn: kIOReturnBusy, operation: .open) == .channelBusy)
  // Community observation: open held by another client fails after ~5 s with
  // kIOReturnError/similar.
  #expect(
    RFCOMMErrorMapping.map(
      ioReturn: kIOReturnError, operation: .open, elapsedSeconds: 5.0) == .channelBusy)
  guard
    case .connectionRefused = RFCOMMErrorMapping.map(
      ioReturn: kIOReturnError, operation: .open, elapsedSeconds: 0.2)
  else {
    Issue.record("short-open kIOReturnError should map to connectionRefused")
    return
  }
  guard case .timeout = RFCOMMErrorMapping.map(ioReturn: kIOReturnTimeout, operation: .open)
  else {
    Issue.record("timeout not mapped")
    return
  }
  #expect(RFCOMMErrorMapping.map(ioReturn: kIOReturnUnderrun, operation: .write) == .underrun)
  #expect(RFCOMMErrorMapping.map(ioReturn: kIOReturnNotOpen, operation: .write) == .closed)
  guard
    case .channelUnavailable = RFCOMMErrorMapping.map(
      ioReturn: kIOReturnNotPermitted, operation: .open)
  else {
    Issue.record("not permitted should map to channelUnavailable")
    return
  }
}

// MARK: - Device/channel resolution

@Test func resolverPrefersPersistedAddressOrNameAndFallsBackToChannelTwo() throws {
  let bose = RFCOMMDeviceInfo(
    address: "AA-BB-CC-DD-EE-01",
    name: "QuietComfort Ultra",
    hasSerialPortService: true
  )
  let other = RFCOMMDeviceInfo(
    address: "AA-BB-CC-DD-EE-02",
    name: "Phone",
    hasSerialPortService: true
  )
  let catalog = FakeRFCOMMCatalog(
    devices: [other, bose],
    channels: [bose.address: 3, other.address: 7]
  )

  // No hint: picks the Bose-like device with SPP first and its SDP channel.
  let defaultResolver = StandardRFCOMMChannelResolver(catalog: catalog)
  let defaultTarget = try defaultResolver.resolve(hint: .none)
  #expect(defaultTarget.device.address == bose.address)
  #expect(defaultTarget.channel == 3)
  #expect(defaultTarget.discoveryPath == "pairedSPP")
  #expect(defaultTarget.channelSource == "sdp")

  // Persisted address (case/separator-insensitive) wins even for non-Bose.
  let addressTarget = try defaultResolver.resolve(
    hint: RFCOMTargetHint(preferredAddress: "aa:bb:cc:dd:ee:02"))
  #expect(addressTarget.device.address == other.address)
  #expect(addressTarget.channel == 7)
  #expect(addressTarget.discoveryPath == "persistedAddress")

  // Persisted name match wins.
  let nameTarget = try defaultResolver.resolve(
    hint: RFCOMTargetHint(preferredName: "  quietcomfort   ultra "))
  #expect(nameTarget.device.address == bose.address)
  #expect(nameTarget.discoveryPath == "persistedName")

  // SDP missing → documented fallback channel 2.
  let noSDPCatalog = FakeRFCOMMCatalog(devices: [bose], channels: [:])
  let fallbackTarget = try StandardRFCOMMChannelResolver(catalog: noSDPCatalog)
    .resolve(hint: .none)
  #expect(fallbackTarget.channel == 2)
  #expect(fallbackTarget.channelSource == "fallback-2")

  // SDP returns out-of-range channel → fallback channel 2.
  let badSDPCatalog = FakeRFCOMMCatalog(devices: [bose], channels: [bose.address: 0])
  let badTarget = try StandardRFCOMMChannelResolver(catalog: badSDPCatalog).resolve(hint: .none)
  #expect(badTarget.channel == 2)
  #expect(badTarget.channelSource == "fallback-2")
}

@Test func resolverSurfacesNotPairedPoweredOffAndMissingSavedDevice() throws {
  let empty = StandardRFCOMMChannelResolver(catalog: FakeRFCOMMCatalog(devices: []))
  #expect(throws: RFCOMMError.notPaired(nil)) {
    _ = try empty.resolve(hint: .none)
  }

  let phoneOnly = StandardRFCOMMChannelResolver(
    catalog: FakeRFCOMMCatalog(devices: [
      RFCOMMDeviceInfo(address: "AA-BB-CC-DD-EE-02", name: "Phone", hasSerialPortService: false)
    ]))
  #expect(throws: RFCOMMError.notPaired(nil)) {
    _ = try phoneOnly.resolve(hint: .none)
  }

  let poweredOff = StandardRFCOMMChannelResolver(
    catalog: FakeRFCOMMCatalog(devices: [], error: .poweredOff))
  #expect(throws: RFCOMMError.poweredOff) {
    _ = try poweredOff.resolve(hint: .none)
  }

  let bose = RFCOMMDeviceInfo(
    address: "AA-BB-CC-DD-EE-01", name: "QuietComfort Ultra", hasSerialPortService: true)
  let resolver = StandardRFCOMMChannelResolver(catalog: FakeRFCOMMCatalog(devices: [bose]))
  do {
    _ = try resolver.resolve(hint: RFCOMTargetHint(preferredAddress: "11-11-11-11-11-11"))
    Issue.record("missing persisted address should fail")
  } catch let error as RFCOMMError {
    guard case .notPaired = error else {
      Issue.record("expected notPaired, got \(error)")
      return
    }
  } catch {
    Issue.record("unexpected error \(error)")
  }
}

// MARK: - Framing / link contract

@Test func rfcommLinkWritesRawPacketBytesWithoutBLESegmentationAndParsesPartialMultipleChunks()
  async throws
{
  let channel = FakeRFCOMMChannel()
  let info = RFCOMMLinkInfo(
    deviceAddress: "AA-BB-CC-DD-EE-01",
    deviceName: "QuietComfort Ultra",
    channel: 2,
    discoveryPath: "pairedSPP",
    channelSource: "fallback-2"
  )
  let closeCount = LockedRFCOMMCounter()
  let link = BmapRFCOMMLink(
    channel: channel,
    info: info,
    closeHandler: { closeCount.increment() }
  )
  let collector = ByteCollector()
  let collectTask = Task { await collector.run(link.notifications) }

  let first = BmapPacket(block: 2, function: 2, operator: .status, payload: [80, 0, 120, 0])
  let second = BmapPacket(block: 31, function: 3, operator: .status, payload: [2])
  let firstBytes = try first.encoded()
  let secondBytes = try second.encoded()
  let outbound = try BmapPacket(block: 1, function: 7, operator: .get).encoded()
  // Larger than a single BLE segment (19 bytes) to prove no LE header/segmentation.
  let largePayload = Array(repeating: UInt8(0x5A), count: 40)
  let largePacket = BmapPacket(block: 9, function: 9, operator: .status, payload: largePayload)
  let largeBytes = try largePacket.encoded()

  try await link.send(outbound)
  try await link.send(largeBytes.flatMap { [$0] })
  #expect(channel.written == [outbound, largeBytes])
  #expect(channel.written.allSatisfy { $0.first != 0x00 || $0.count == 1 })

  // Partial first packet, then multiple packets concatenated with a split tail.
  let combined = firstBytes + secondBytes
  channel.emit(Array(combined.prefix(2)))
  channel.emit(Array(combined.dropFirst(2)))
  try await waitUntil("two packets yielded") { await collector.count == 2 }
  #expect(await collector.chunks == [firstBytes, secondBytes])

  // Close finishes the stream exactly once and is idempotent.
  await link.close()
  await link.close()
  await collectTask.value
  #expect(await collector.finished)
  #expect(channel.closeCalls == 1)
  #expect(closeCount.current == 1)

  await #expect(throws: RFCOMMError.closed) {
    try await link.send(outbound)
  }
}

@Test func rfcommLinkUnexpectedCloseFinishesStreamAndSurfacesErrorOnSend() async throws {
  let channel = FakeRFCOMMChannel()
  let link = BmapRFCOMMLink(
    channel: channel,
    info: RFCOMMLinkInfo(channel: 2)
  )
  let collector = ByteCollector()
  let task = Task { await collector.run(link.notifications) }
  channel.simulateRemoteClose(reason: "headphones powered off")
  await task.value
  #expect(await collector.finished)
  await #expect(throws: RFCOMMError.disconnected(reason: "headphones powered off")) {
    try await link.send([0x02, 0x02, 0x01, 0x00])
  }
  await link.close()
}

@Test func rfcommLinkRetriesFirstWriteUnderrunThroughFakeSleeper() async throws {
  let sleeper = RecordingSleeper()
  let channel = FakeRFCOMMChannel(writeErrors: [.underrun])
  let link = BmapRFCOMMLink(
    channel: channel,
    info: RFCOMMLinkInfo(channel: 2),
    sleeper: sleeper
  )
  let packet = try BmapRequests.getBattery().encoded()
  try await link.send(packet)
  #expect(channel.writeAttempts == 2)
  #expect(channel.written == [packet])
  #expect(sleeper.sleeps == [.milliseconds(50)])
  await link.close()
}

// MARK: - Central gate / no hardware

@Test func rfcommCentralEnforcesSingleClientGateAndReleasesOnClose() async throws {
  let gate = RFCOMMClientGate()
  let bose = RFCOMMDeviceInfo(
    address: "AA-BB-CC-DD-EE-01", name: "QuietComfort Ultra", hasSerialPortService: true)
  let catalog = FakeRFCOMMCatalog(devices: [bose], channels: [bose.address: 3])
  let firstChannel = FakeRFCOMMChannel()
  let secondChannel = FakeRFCOMMChannel()
  let opener = FakeRFCOMMOpener(outcomes: [
    .success(firstChannel),
    .success(secondChannel),
  ])
  let central = BmapRFCOMMCentral(
    catalog: catalog,
    opener: opener,
    gate: gate,
    openTimeout: .seconds(5)
  )
  #expect(opener.calls.isEmpty)
  #expect(!gate.isInUse)

  let link = try await central.connect(hint: .none, timeout: .seconds(10))
  #expect(opener.calls.count == 1)
  #expect(opener.calls[0].channel == 3)
  #expect(opener.calls[0].timeout == .seconds(5))  // capped by configured openTimeout
  #expect(gate.isInUse)
  #expect(link.info.channel == 3)
  #expect(link.info.discoveryPath == "pairedSPP")
  #expect(link.info.channelSource == "sdp")

  await #expect(throws: RFCOMMError.connectionInProgress) {
    _ = try await central.connect(hint: .none)
  }
  #expect(opener.calls.count == 1)

  await link.close()
  #expect(!gate.isInUse)

  let secondLink = try await central.connect(hint: .none)
  #expect(opener.calls.count == 2)
  #expect(gate.isInUse)
  await secondLink.close()
  #expect(!gate.isInUse)
}

@Test func rfcommCentralReleasesGateAndMapsResolutionOpenErrors() async throws {
  let gate = RFCOMMClientGate()
  let bose = RFCOMMDeviceInfo(
    address: "AA-BB-CC-DD-EE-01", name: "QuietComfort Ultra", hasSerialPortService: true)
  let busyCentral = BmapRFCOMMCentral(
    catalog: FakeRFCOMMCatalog(devices: [bose], channels: [bose.address: 3]),
    opener: FakeRFCOMMOpener(outcomes: [.failure(.channelBusy)]),
    gate: gate
  )
  await #expect(throws: RFCOMMError.channelBusy) {
    _ = try await busyCentral.connect(hint: .none)
  }
  #expect(!gate.isInUse)

  let notPairedCentral = BmapRFCOMMCentral(
    catalog: FakeRFCOMMCatalog(devices: []),
    opener: FakeRFCOMMOpener(outcomes: []),
    gate: gate
  )
  await #expect(throws: RFCOMMError.notPaired(nil)) {
    _ = try await notPairedCentral.connect(hint: .none)
  }
  #expect(!gate.isInUse)
}

// MARK: - Round-trip through BmapLink / HeadphoneSession over RFCOMM framing

/// Test channel bridging a `VirtualHeadphone` to the RFCOMM `RFCOMMChannel`
/// abstraction, deliberately delivering emitted packets in tiny/split chunks
/// (including partial/multiple packets) to prove RFCOMM stream framing.
private final class VirtualHeadphoneRFCOMMChannel: RFCOMMChannel, @unchecked Sendable {
  private let virtual: VirtualHeadphone
  private let lock = NSLock()
  private var onBytes: (@Sendable ([UInt8]) -> Void)?
  private var buffered: [[UInt8]] = []
  private var closeHandler: (@Sendable (String?) -> Void)?
  private var closed = false
  private var readTask: Task<Void, Never>?

  init(virtual: VirtualHeadphone) {
    self.virtual = virtual
    let notifications = virtual.notifications
    let task = Task { [weak self] in
      var packetIndex = 0
      for await bytes in notifications {
        guard let self, !Task.isCancelled else { break }
        // Alternate byte-by-byte and combined chunks to exercise partial and
        // multiple packet delivery through PacketStreamParser.
        if packetIndex % 2 == 0 {
          for byte in bytes {
            self.deliver([byte])
            await Task.yield()
          }
        } else {
          self.deliver(bytes)
        }
        packetIndex += 1
      }
    }
    self.readTask = task
  }

  func startReceiving(
    onBytes: @escaping @Sendable ([UInt8]) -> Void,
    onClosed: @escaping @Sendable (String?) -> Void
  ) {
    lock.lock()
    self.onBytes = onBytes
    self.closeHandler = onClosed
    let pending = buffered
    buffered.removeAll()
    lock.unlock()
    for bytes in pending {
      onBytes(bytes)
    }
  }

  func write(_ bytes: [UInt8]) throws {
    lock.lock()
    if closed {
      lock.unlock()
      throw RFCOMMError.closed
    }
    lock.unlock()
    let virtual = self.virtual
    Task {
      try? await virtual.send(bytes)
    }
  }

  func deliver(_ bytes: [UInt8]) {
    lock.lock()
    if closed {
      lock.unlock()
      return
    }
    if let onBytes {
      lock.unlock()
      onBytes(bytes)
    } else {
      buffered.append(bytes)
      lock.unlock()
    }
  }

  func close() {
    lock.lock()
    if closed {
      lock.unlock()
      return
    }
    closed = true
    let handler = closeHandler
    closeHandler = nil
    let task = readTask
    readTask = nil
    lock.unlock()
    task?.cancel()
    handler?("closed")
    Task { await self.virtual.close() }
  }
}

private struct VirtualRFCOMMFactory: HeadphoneConnectionFactory {
  let channel: any RFCOMMChannel
  let info: RFCOMMLinkInfo

  func connect(timeout: Duration) async throws -> TransportConnection {
    let link = BmapRFCOMMLink(channel: channel, info: info)
    let diagnostics = LinkDiagnostics(
      transport: "rfcomm",
      characteristicRole: "rfcomm-channel-\(info.channel)",
      discoveryPath: "\(info.discoveryPath)/\(info.channelSource)",
      advertisedName: info.deviceName
    )
    return TransportConnection(transport: link, diagnostics: diagnostics)
  }
}

@Test func bmapLinkGetSetGetStartAndStatusStreamWorkOverRFCOMMFraming() async throws {
  let clock = VirtualClock()
  let virtual = VirtualHeadphone(clock: clock)
  let channel = VirtualHeadphoneRFCOMMChannel(virtual: virtual)
  let linkTransport = BmapRFCOMMLink(
    channel: channel,
    info: RFCOMMLinkInfo(
      deviceAddress: "AA-BB-CC-DD-EE-01",
      deviceName: "QuietComfort Ultra",
      channel: 2,
      discoveryPath: "pairedSPP",
      channelSource: "fallback-2"
    )
  )
  let link = BmapLink(transport: linkTransport, clock: clock, drainWindow: .zero)

  // GET
  let battery = try await link.request(
    BmapRequests.getBattery(), expecting: .status, timeout: .seconds(1))
  let records = try BatteryRecord.decode(battery.payload)
  #expect(records.first?.percentValue == 80)

  // SETGET (EQ band)
  let eqRequest = try BmapRequests.setGetEQ(value: 3, band: .bass)
  let eq = try await link.request(
    eqRequest,
    expecting: .setGet(echo: eqRequest.payload),
    timeout: .seconds(1)
  )
  #expect(eq.address == BmapRequests.eqAddress)
  #expect(eq.payload == eqRequest.payload)

  // START -> RESULT
  let start = try BmapRequests.startMode(index: 2)
  let started = try await link.request(
    start, expecting: .result, timeout: .seconds(1))
  #expect(started.payload == [2])

  // STATUS stream (multiple packets delivered in split chunks)
  let attributes = try await link.collect(
    BmapRequests.startNowPlaying(),
    expecting: .statusStream(quietWindow: .milliseconds(50), stopAfter: 6),
    timeout: .seconds(1)
  )
  #expect(attributes.count == 6)
  #expect(attributes.allSatisfy { $0.address == BmapRequests.nowPlayingAddress })

  await link.close()
  await linkTransport.close()
}

@Test func headphoneSessionProbesReadsBatteryModeAndSwitchesModeOverRFCOMM() async throws {
  let clock = VirtualClock()
  let virtual = VirtualHeadphone(clock: clock)
  let channel = VirtualHeadphoneRFCOMMChannel(virtual: virtual)
  let info = RFCOMMLinkInfo(
    deviceAddress: "AA-BB-CC-DD-EE-01",
    deviceName: "QuietComfort Ultra",
    channel: 2,
    discoveryPath: "pairedSPP",
    channelSource: "fallback-2"
  )
  let factory = VirtualRFCOMMFactory(channel: channel, info: info)
  let configuration = SessionConfiguration(
    probeTimeout: .seconds(1),
    batteryTimeout: .seconds(1),
    modeReadTimeout: .seconds(1),
    modeSwitchTimeout: .seconds(1),
    modeConfirmReadTimeout: .seconds(1),
    drainWindow: .zero,
    idleTimeout: .seconds(3600)
  )
  let session = HeadphoneSession(
    connectionFactory: factory,
    clock: clock,
    configuration: configuration,
    logger: NoopSessionLogger()
  )
  await session.activate()
  try await waitUntil("session ready over RFCOMM") {
    if case .ready = await session.state { return true }
    return false
  }
  #expect(await session.deviceInfo?.productID == 0x4066)
  #expect(await session.deviceInfo?.diagnostics.transport == "rfcomm")
  #expect(await session.snapshot().transportKind == .classicRFCOMM)
  #expect(await session.connectionGeneration == 1)

  let battery = try await session.readBattery()
  #expect(battery.records.first?.percentValue == 80)
  let mode = try await session.readMode()
  #expect(mode.mode == .quiet)
  let switched = try await session.selectMode(index: 1)
  #expect(switched.mode == .aware)
  let readBack = try await session.readMode()
  #expect(readBack.mode == .aware)
  await session.shutdown()
}

// MARK: - Production adapter mapping in BmapRFCOMM

@Test func rfcommLinkInfoDescriptionRedactsAddressAndCarriesProvenance() {
  let info = RFCOMMLinkInfo(
    deviceAddress: "AA-BB-CC-DD-EE-01",
    deviceName: "QuietComfort Ultra",
    channel: 2,
    discoveryPath: "pairedSPP",
    channelSource: "fallback-2"
  )
  #expect(!info.description.contains("AA-BB"))
  #expect(info.redactedDescription.contains("transport=rfcomm"))
  #expect(info.redactedDescription.contains("channel=2"))
  #expect(info.description == info.redactedDescription)
}

@Test func ioBluetoothChannelNeverReassignsDelegateToSelfFromOpenCallback() throws {
  // Live Gen 1 finding (QC-24): calling `rfcommChannel.setDelegate(self)`
  // inside `rfcommChannelOpenComplete` makes IOBluetooth treat the assignment
  // as another open completion, recursively re-entering the callback, flooding
  // the run loop, and closing the channel from the re-entrant `won == false`
  // branch. The channel is already opened with `delegate: self`; only teardown
  // paths may clear the delegate. Guard against reintroducing that call.
  let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let sourceURL = repoRoot.appendingPathComponent("Sources/BmapRFCOMM/IOBluetoothRFCOMM.swift")
  let source = try String(contentsOf: sourceURL, encoding: .utf8)
  let codeWithoutLineComments = source
    .split(separator: "\n", omittingEmptySubsequences: false)
    .map { line -> Substring in
      if let range = line.range(of: "//") {
        return line[..<range.lowerBound]
      }
      return line
    }
    .joined(separator: "\n")
  #expect(!codeWithoutLineComments.contains(".setDelegate(self)"))
}
