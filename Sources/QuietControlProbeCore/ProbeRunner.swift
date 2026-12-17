import Foundation
import BmapCore

public struct ProbeRead: Equatable, Sendable {
  public let block: UInt8
  public let function: UInt8
  public let name: String

  public var address: BmapAddress {
    BmapAddress(block: block, function: function)
  }

  public init(block: UInt8, function: UInt8, name: String) {
    self.block = block
    self.function = function
    self.name = name
  }

  public static let productID = ProbeRead(block: 0, function: 3, name: "product ID")
  public static let firmware = ProbeRead(block: 0, function: 5, name: "firmware")
  public static let battery = ProbeRead(block: 2, function: 2, name: "battery")
  public static let listeningMode = ProbeRead(block: 31, function: 3, name: "listening mode")
  /// Undocumented community-logged "Audio Sources Metadata" address;
  /// probe-only, raw payload output with no assumed semantics.
  public static let audioSourcesMetadata = ProbeRead(
    block: 4, function: 14, name: "audio sources metadata (undocumented probe)")

  public static let all: [ProbeRead] = [.productID, .firmware, .battery, .listeningMode]
  public static let allWithAudioSourcesMetadataProbe: [ProbeRead] = all + [.audioSourcesMetadata]
}

public enum ProbeRequestError: Error, Equatable, Sendable, CustomStringConvertible {
  case timeout(address: BmapAddress, seconds: TimeInterval)
  case transport(String)

  public var description: String {
    switch self {
    case .timeout(let address, let seconds):
      "timed out waiting for \(address) response after \(seconds)s"
    case .transport(let message):
      message
    }
  }
}

/// Thread-safe adapter that drains a `BmapTransport.notifications` stream into
/// an inspectable buffer with optional per-wait deadlines. This keeps the
/// probe's read loop free of polling and lets stale notifications be drained
/// without blocking.
final class ProbeNotificationInbox: @unchecked Sendable {
  enum NextResult: Sendable {
    case packet([UInt8])
    case timeout
    case finished
  }

  private let lock = NSLock()
  private let timerQueue = DispatchQueue(
    label: "io.github.narendran-kannan.quietcontrol.probe.inbox"
  )
  private let stream: AsyncStream<[UInt8]>
  private var buffer: [[UInt8]] = []
  private var finished = false
  private var waiter: (id: UUID, continuation: CheckedContinuation<NextResult, Never>)?
  private var readerTask: Task<Void, Never>?

  init(stream: AsyncStream<[UInt8]>) {
    self.stream = stream
    self.readerTask = Task { [weak self] in
      var iterator = stream.makeAsyncIterator()
      while let element = await iterator.next() {
        guard let self else { return }
        self.deliver(element)
      }
      self?.finish()
    }
  }

  deinit {
    readerTask?.cancel()
  }

  private func deliver(_ element: [UInt8]) {
    var continuation: CheckedContinuation<NextResult, Never>?
    lock.lock()
    if finished {
      lock.unlock()
      return
    }
    if let current = waiter {
      waiter = nil
      continuation = current.continuation
    } else {
      buffer.append(element)
    }
    lock.unlock()
    continuation?.resume(returning: .packet(element))
  }

  private func finish() {
    var continuation: CheckedContinuation<NextResult, Never>?
    lock.lock()
    finished = true
    if let current = waiter {
      waiter = nil
      continuation = current.continuation
    }
    lock.unlock()
    continuation?.resume(returning: .finished)
  }

  private func timeoutWaiter(_ id: UUID) {
    var continuation: CheckedContinuation<NextResult, Never>?
    lock.lock()
    if let current = waiter, current.id == id {
      waiter = nil
      continuation = current.continuation
    }
    lock.unlock()
    continuation?.resume(returning: .timeout)
  }

  func next(timeout: TimeInterval) async -> NextResult {
    await withCheckedContinuation { (continuation: CheckedContinuation<NextResult, Never>) in
      lock.lock()
      if !buffer.isEmpty {
        let element = buffer.removeFirst()
        lock.unlock()
        continuation.resume(returning: .packet(element))
        return
      }
      if finished {
        lock.unlock()
        continuation.resume(returning: .finished)
        return
      }
      let id = UUID()
      waiter = (id, continuation)
      lock.unlock()

      let delay =
        timeout.isFinite && timeout > 0 ? min(timeout, Double(Int64.max) / 2000.0) : 0
      timerQueue.asyncAfter(
        deadline: .now() + .milliseconds(Int(delay * 1000))
      ) { [weak self] in
        self?.timeoutWaiter(id)
      }
    }
  }

}

/// Runs the read-only GET sequence over a `BmapTransport`.
///
/// The transport delivers complete reassembled BMAP packet bytes. The request
/// loop tolerates unrelated packets and notifications, drains stale
/// notifications before each request, and bounds every wait with the configured
/// timeout.
public final class ProbeRunner {
  private let transport: any BmapTransport
  private let timeout: TimeInterval
  private let traceEnabled: Bool
  private let output: (String) -> Void
  private let reads: [ProbeRead]
  private let inbox: ProbeNotificationInbox

  public init(
    transport: any BmapTransport,
    timeout: TimeInterval,
    traceEnabled: Bool,
    reads: [ProbeRead] = ProbeRead.all,
    output: @escaping (String) -> Void
  ) {
    self.transport = transport
    self.timeout = timeout
    self.traceEnabled = traceEnabled
    self.reads = reads
    self.output = output
    self.inbox = ProbeNotificationInbox(stream: transport.notifications)
  }

  /// Executes all probe reads and returns a process-style exit code.
  /// Firmware `0.5` being absent/unsupported is treated as informational.
  public func run() async -> Int {
    var failures = 0
    for read in reads {
      let isOptional = read == .firmware || read == .audioSourcesMetadata
      switch await perform(read) {
      case .success(let packet):
        let failure = report(packet: packet, for: read)
        if failure && !isOptional {
          failures += 1
        }
      case .failure(let error):
        output("[\(read.address)] error: \(error)")
        if !isOptional {
          failures += 1
        }
      }
    }
    return failures == 0 ? 0 : 1
  }

  private func trace(_ message: String) {
    guard traceEnabled else { return }
    output("trace: \(message)")
  }

  private func perform(_ read: ProbeRead) async -> Result<BmapPacket, ProbeRequestError> {
    do {
      await drainStaleNotifications()
      let packet = BmapPacket(
        block: read.block,
        function: read.function,
        operator: .get,
        payload: []
      )
      let packetBytes = try packet.encoded()
      let segments = LESegmenter.split(packetBytes)
      output("[\(read.address)] GET request: \(hexString(packetBytes))")
      trace("[\(read.address)] \(read.name) packet bytes: \(hexString(packetBytes))")
      for segment in segments {
        trace("[\(read.address)] write segment: \(hexString(segment))")
      }
      try await transport.send(packetBytes)

      let deadline = Date().addingTimeInterval(timeout)
      while true {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else {
          return .failure(.timeout(address: read.address, seconds: timeout))
        }
        switch await inbox.next(timeout: remaining) {
        case .timeout:
          return .failure(.timeout(address: read.address, seconds: timeout))
        case .finished:
          return .failure(
            .transport("BLE notification stream ended (peripheral disconnected or link closed)")
          )
        case .packet(let bytes):
          trace("[\(read.address)] reassembled packet bytes: \(hexString(bytes))")
          if let reply = matchingReply(in: bytes, for: read) {
            return .success(reply)
          }
          // Unrelated packet or partial trailing bytes: keep waiting until
          // the deadline for the matching reply.
          continue
        }
      }
    } catch let error as BmapPacketError {
      return .failure(.transport("failed to encode request: \(error)"))
    } catch {
      return .failure(.transport("\(error)"))
    }
  }

  private func drainStaleNotifications() async {
    var drained = 0
    while drained < 128 {
      // A short bounded grace window lets the stream reader forward any stale
      // notifications already queued by the transport without blocking for the
      // full request timeout.
      switch await inbox.next(timeout: 0.005) {
      case .packet(let stale):
        drained += 1
        trace("drained stale notification: \(hexString(stale))")
      case .timeout, .finished:
        return
      }
    }
  }

  private func matchingReply(in bytes: [UInt8], for read: ProbeRead) -> BmapPacket? {
    var offset = 0
    while offset < bytes.count {
      guard let (packet, consumed) = BmapPacket.decodePrefix(Array(bytes[offset...])) else {
        trace(
          "[\(read.address)] ignoring trailing/incomplete bytes: \(hexString(Array(bytes[offset...])))"
        )
        return nil
      }
      offset += consumed
      guard packet.block == read.block, packet.function == read.function else {
        trace(
          "[\(read.address)] ignoring unrelated \(packet.address) \(packet.operator): \(hexString(bytes))"
        )
        continue
      }
      if packet.operator == .status || packet.operator == .error {
        return packet
      }
      trace("[\(read.address)] ignoring non-reply \(packet.address) \(packet.operator)")
    }
    return nil
  }

  /// Prints raw bytes plus decoded fields. Returns true on a decode/report
  /// failure for a matching response.
  private func report(packet: BmapPacket, for read: ProbeRead) -> Bool {
    let raw = (try? packet.encoded()) ?? []
    output("[\(read.address)] response \(packet.operator): \(hexString(raw))")
    output("[\(read.address)] payload: \(hexString(packet.payload))")

    if packet.operator == .error {
      if let code = BmapResponse(packet: packet).errorCode {
        output("[\(read.address)] error: \(code)")
      } else {
        output("[\(read.address)] error: empty error payload")
      }
      if read == .firmware {
        output("[0.5] firmware: unavailable")
      }
      return true
    }

    guard packet.operator == .status else {
      output("[\(read.address)] unexpected reply operator \(packet.operator)")
      return true
    }

    do {
      switch read {
      case .productID:
        let product = try ProductID(payload: packet.payload)
        output("[0.3] product_id: \(product.hex) (\(product.value))")
        output("[0.3] variant: \(String(format: "0x%02X", product.variant))")
      case .firmware:
        let firmware = try FirmwareVersion(payload: packet.payload)
        output("[0.5] firmware: \"\(firmware.string)\"")
      case .battery:
        let records = try BatteryRecord.decode(packet.payload)
        for (index, record) in records.enumerated() {
          let remaining = record.minutesRemaining.map { "\($0) min" } ?? "unknown"
          output(
            "[2.2] battery[\(index)]: \(record.percent)% "
              + "(component \(record.component): \(record.componentName)), remaining: \(remaining)"
          )
        }
      case .listeningMode:
        let mode = try ListeningMode.decode(packet.payload)
        output("[31.3] mode: \(String(format: "0x%02X", mode.rawValue)) (\(mode.label))")
      default:
        output("[\(read.address)] raw payload only")
      }
      return false
    } catch {
      output("[\(read.address)] decode error: \(error)")
      return true
    }
  }
}
