import BmapCore
import Foundation

/// Public async `BmapTransport` link over the `FEBE` GATT service.
///
/// Byte contract (see `BmapTransport`): `send(_:)` accepts raw BMAP packet
/// bytes and splits them with `LESegmenter.split` before issuing one
/// `.withoutResponse` write per segment; `notifications` yields reassembled raw
/// BMAP packet byte runs produced by `LESegmentReassembler`.
///
/// The link is created and activated on the central's CoreBluetooth queue only
/// after notifications have been subscribed and confirmed. The notification
/// stream is created before `setNotifyValue(true)` so early notifications are
/// buffered by the unbounded `AsyncStream` and never lost. All state transitions
/// are serialized:
/// - `send`/`close` hop onto the central's queue via the injected handlers;
/// - inbound segments arrive on that same queue;
/// - the lightweight lock protects the closed flag and framer against explicit
///   `close()` racing with an inbound callback.
public final class BmapBLELink: BmapTransport, @unchecked Sendable {
  public let info: BmapBLELinkInfo
  public let notifications: AsyncStream<[UInt8]>

  private let token: UUID
  private let continuation: AsyncStream<[UInt8]>.Continuation
  private let sendSegmentsHandler: @Sendable ([[UInt8]]) async throws -> Void
  private let closeHandler: @Sendable () async -> Void
  private let trace: (@Sendable (String) -> Void)?

  private let lock = NSLock()
  private var isClosed = false
  private var terminalError: BLEError?
  private var framer = BLEInboundFramer()

  init(
    info: BmapBLELinkInfo,
    token: UUID,
    trace: (@Sendable (String) -> Void)?,
    sendSegments: @escaping @Sendable ([[UInt8]]) async throws -> Void,
    closeHandler: @escaping @Sendable () async -> Void
  ) {
    self.info = info
    self.token = token
    self.trace = trace
    self.sendSegmentsHandler = sendSegments
    self.closeHandler = closeHandler
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.notifications = stream
    self.continuation = continuation
  }

  /// Sends raw BMAP packet bytes: split into LE segments and written in order.
  /// No writes are issued after close or disconnect.
  public func send(_ bytes: [UInt8]) async throws {
    if let error = currentTerminalError() {
      throw error
    }

    let segments = try BLEOutboundFramer.segments(for: bytes)
    do {
      try await sendSegmentsHandler(segments)
    } catch let error as BLEError {
      throw error
    } catch {
      throw BLEError.writeFailed(error.localizedDescription)
    }
  }

  /// Closes the link: finishes the notification stream once, cancels the
  /// peripheral and detaches its delegate on the central queue. Idempotent.
  public func close() async {
    let shouldFinish = markClosedForClose()
    if shouldFinish {
      continuation.finish()
    }
    await closeHandler()
  }

  private func currentTerminalError() -> BLEError? {
    lock.lock()
    defer { lock.unlock() }
    guard isClosed else { return nil }
    return terminalError ?? .closed
  }

  private func markClosedForClose() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !isClosed else { return false }
    isClosed = true
    if terminalError == nil {
      terminalError = .closed
    }
    return true
  }

  /// Internal token used by the central queue to route writes and closes.
  func linkToken() -> UUID {
    token
  }

  /// Called on the central's CoreBluetooth queue for every notification on the
  /// selected characteristic. Reassembles raw segments and yields complete
  /// packet byte runs; malformed segments are ignored without crashing.
  func receiveRawSegment(_ segment: [UInt8]) {
    var events: [BLEInboundFrameEvent] = []
    lock.lock()
    if isClosed {
      lock.unlock()
      return
    }
    events = framer.feed(segment)
    lock.unlock()

    for event in events {
      switch event {
      case .packet(let bytes):
        continuation.yield(bytes)
      case .malformed(let error):
        trace?("ignoring malformed BLE notification segment: \(error)")
      }
    }
  }

  /// Called on the central queue when the peripheral disconnects or Bluetooth
  /// becomes unavailable. Marks the link closed, preserves the disconnect error
  /// for later sends, and finishes the stream exactly once.
  func handleUnexpectedDisconnect(reason: String?) {
    let error = BLEError.disconnected(reason: reason)
    finishFromCentral(error: error)
  }

  /// Finishes a link that never became ready (candidate fallback/abort).
  func abortFromCentral(error: BLEError) {
    finishFromCentral(error: error)
  }

  private func finishFromCentral(error: BLEError) {
    var shouldFinish = false
    lock.lock()
    if !isClosed {
      isClosed = true
      if terminalError == nil {
        terminalError = error
      }
      shouldFinish = true
    }
    lock.unlock()
    if shouldFinish {
      continuation.finish()
    }
  }
}
