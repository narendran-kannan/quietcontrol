import Foundation
import BmapCore

public enum ProbeTransportError: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady(String)
  case timeout(String)
  case bluetooth(String)
  case writeFailed(String)

  public var description: String {
    switch self {
    case .notReady(let message): message
    case .timeout(let message): message
    case .bluetooth(let message): message
    case .writeFailed(let message): message
    }
  }
}

/// Minimal transport surface used by the probe. A future `BmapBLE` link and a
/// fake/simulator can both implement this without pulling CoreBluetooth into
/// the request/response logic.
public protocol ProbeTransport: AnyObject {
  /// Sends one already-framed BLE segment (`header + <=19 packet bytes`).
  func send(_ segment: [UInt8]) throws
  /// Waits up to `timeout` seconds for the next raw BLE notification segment.
  /// Returns nil when no notification arrived before the deadline.
  func receive(timeout: TimeInterval) throws -> [UInt8]?
}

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

  public static let all: [ProbeRead] = [.productID, .firmware, .battery, .listeningMode]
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

/// Runs the read-only GET sequence over a `ProbeTransport`.
///
/// The request loop tolerates unrelated packets and notifications, reassembles
/// multi-segment notifications, drains stale notifications before each request,
/// and bounds every wait with the configured timeout.
public final class ProbeRunner {
  private let transport: ProbeTransport
  private let timeout: TimeInterval
  private let traceEnabled: Bool
  private let output: (String) -> Void
  private var reassembler = LESegmentReassembler()

  public init(
    transport: ProbeTransport,
    timeout: TimeInterval,
    traceEnabled: Bool,
    output: @escaping (String) -> Void
  ) {
    self.transport = transport
    self.timeout = timeout
    self.traceEnabled = traceEnabled
    self.output = output
  }

  /// Executes all probe reads and returns a process-style exit code.
  /// Firmware `0.5` being absent/unsupported is treated as informational.
  public func run() -> Int {
    var failures = 0
    for read in ProbeRead.all {
      let isOptional = read == .firmware
      switch perform(read) {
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

  private func perform(_ read: ProbeRead) -> Result<BmapPacket, ProbeRequestError> {
    reassembler.reset()
    do {
      try drainStaleNotifications()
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
        try transport.send(segment)
      }

      let deadline = Date().addingTimeInterval(timeout)
      while true {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else {
          reassembler.reset()
          return .failure(.timeout(address: read.address, seconds: timeout))
        }
        guard let segment = try transport.receive(timeout: remaining) else {
          reassembler.reset()
          return .failure(.timeout(address: read.address, seconds: timeout))
        }
        trace("[\(read.address)] notification segment: \(hexString(segment))")
        switch reassembler.feed(segment) {
        case .needMore:
          continue
        case .error(let error):
          trace("[\(read.address)] reassembly error: \(error); ignoring")
          continue
        case .complete(let bytes):
          trace("[\(read.address)] reassembled packet bytes: \(hexString(bytes))")
          if let reply = matchingReply(in: bytes, for: read) {
            return .success(reply)
          }
          // Unrelated packet or partial trailing bytes: keep waiting until
          // the deadline for the matching reply.
          continue
        }
      }
    } catch let error as ProbeTransportError {
      reassembler.reset()
      return .failure(.transport(error.description))
    } catch let error as BmapPacketError {
      reassembler.reset()
      return .failure(.transport("failed to encode request: \(error)"))
    } catch {
      reassembler.reset()
      return .failure(.transport("\(error)"))
    }
  }

  private func drainStaleNotifications() throws {
    var drained = 0
    while drained < 128 {
      guard let stale = try transport.receive(timeout: 0) else { return }
      drained += 1
      trace("drained stale notification: \(hexString(stale))")
    }
  }

  private func matchingReply(in bytes: [UInt8], for read: ProbeRead) -> BmapPacket? {
    var offset = 0
    while offset < bytes.count {
      guard let (packet, consumed) = BmapPacket.decodePrefix(Array(bytes[offset...])) else {
        trace("[\(read.address)] ignoring trailing/incomplete bytes: \(hexString(Array(bytes[offset...])))")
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
