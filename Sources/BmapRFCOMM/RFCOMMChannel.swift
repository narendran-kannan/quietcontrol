import BmapCore
import Foundation

/// Abstract open RFCOMM channel. The real implementation wraps
/// `IOBluetoothRFCOMMChannel`; tests inject fakes with no live Bluetooth.
public protocol RFCOMMChannel: AnyObject, Sendable {
  /// Registers byte/close callbacks and starts delivering inbound data. Called
  /// once by `BmapRFCOMMLink`; implementations should buffer bytes that arrive
  /// before registration completes.
  func startReceiving(
    onBytes: @escaping @Sendable ([UInt8]) -> Void,
    onClosed: @escaping @Sendable (String?) -> Void
  )
  /// Writes raw BMAP packet bytes unchanged. Throws `RFCOMMError.underrun` for
  /// the safe retryable first-write condition.
  func write(_ bytes: [UInt8]) throws
  /// Closes the channel. Idempotent.
  func close()
}

/// Presentation/diagnostic metadata for an open RFCOMM link. Device address is
/// redacted from `description`/logs; diagnostics map it into `LinkDiagnostics`.
public struct RFCOMMLinkInfo: Equatable, Sendable, CustomStringConvertible {
  public let deviceAddress: String?
  public let deviceName: String?
  public let channel: UInt8
  public let discoveryPath: String
  public let channelSource: String

  public init(
    deviceAddress: String? = nil,
    deviceName: String? = nil,
    channel: UInt8,
    discoveryPath: String = "paired",
    channelSource: String = "fallback"
  ) {
    self.deviceAddress = deviceAddress
    self.deviceName = deviceName
    self.channel = channel
    self.discoveryPath = discoveryPath
    self.channelSource = channelSource
  }

  public var redactedDescription: String {
    "transport=rfcomm channel=\(channel) discovery=\(discoveryPath) source=\(channelSource)"
  }

  public var description: String { redactedDescription }
}

/// `BmapTransport` over a Classic RFCOMM byte stream. No BLE segmentation is
/// performed: outbound raw BMAP packet bytes are written unchanged, and inbound
/// RFCOMM chunks are fed directly through `PacketStreamParser`; each completed
/// packet's encoded bytes are yielded on `notifications`. This mirrors the BLE
/// link's complete-packet byte contract so `BmapLink`/`HeadphoneSession` work
/// unchanged.
public final class BmapRFCOMMLink: BmapTransport, @unchecked Sendable {
  public let info: RFCOMMLinkInfo
  public let notifications: AsyncStream<[UInt8]>

  private let channel: any RFCOMMChannel
  private let continuation: AsyncStream<[UInt8]>.Continuation
  private let writeRetrier: RFCOMMWriteRetrier
  private let closeHandler: @Sendable () async -> Void
  private let trace: (@Sendable (String) -> Void)?

  private let lock = NSLock()
  private var isClosed = false
  private var terminalError: RFCOMMError?
  private var parser = PacketStreamParser()
  private var closeHandlerInvoked = false

  public init(
    channel: any RFCOMMChannel,
    info: RFCOMMLinkInfo,
    writePolicy: RFCOMMWritePolicy = .default,
    sleeper: any RFCOOMSleeper = SystemRFCOOMSleeper(),
    trace: (@Sendable (String) -> Void)? = nil,
    closeHandler: @escaping @Sendable () async -> Void = {}
  ) {
    self.channel = channel
    self.info = info
    self.trace = trace
    self.closeHandler = closeHandler
    self.writeRetrier = RFCOMMWriteRetrier(policy: writePolicy, sleeper: sleeper)
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.notifications = stream
    self.continuation = continuation
    channel.startReceiving(
      onBytes: { [weak self] bytes in
        self?.receiveBytes(bytes)
      },
      onClosed: { [weak self] reason in
        self?.handleChannelClosed(reason)
      }
    )
  }

  public func send(_ bytes: [UInt8]) async throws {
    if let error = currentTerminalError() {
      throw error
    }
    do {
      try await writeRetrier.write(bytes, to: channel)
    } catch let error as RFCOMMError {
      switch error {
      case .closed, .disconnected:
        finishUnexpected(error)
      default:
        break
      }
      throw error
    } catch {
      throw RFCOMMError.writeFailed(String(describing: error))
    }
  }

  public func close() async {
    let shouldFinish = markClosed(error: .closed)
    if shouldFinish {
      continuation.finish()
      channel.close()
    }
    await invokeCloseHandlerIfNeeded()
  }

  private func receiveBytes(_ bytes: [UInt8]) {
    var events: [PacketStreamEvent] = []
    lock.lock()
    if isClosed {
      lock.unlock()
      return
    }
    events = parser.append(bytes)
    lock.unlock()

    for event in events {
      switch event {
      case .packet(let packet):
        do {
          continuation.yield(try packet.encoded())
        } catch {
          trace?("ignoring unencodable RFCOMM packet: \(error)")
        }
      case .error(let error):
        trace?("ignoring malformed RFCOMM byte chunk: \(error)")
      }
    }
  }

  private func handleChannelClosed(_ reason: String?) {
    finishUnexpected(.disconnected(reason: reason))
  }

  private func finishUnexpected(_ error: RFCOMMError) {
    let shouldFinish = markClosed(error: error)
    if shouldFinish {
      continuation.finish()
    }
    channel.close()
    Task { [weak self] in
      await self?.invokeCloseHandlerIfNeeded()
    }
  }

  private func currentTerminalError() -> RFCOMMError? {
    lock.lock()
    defer { lock.unlock() }
    guard isClosed else { return nil }
    return terminalError ?? .closed
  }

  private func markClosed(error: RFCOMMError) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !isClosed else { return false }
    isClosed = true
    terminalError = error
    parser.reset()
    return true
  }

  private func invokeCloseHandlerIfNeeded() async {
    guard claimCloseHandlerInvocation() else { return }
    await closeHandler()
  }

  private func claimCloseHandlerInvocation() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if closeHandlerInvoked {
      return false
    }
    closeHandlerInvoked = true
    return true
  }
}
