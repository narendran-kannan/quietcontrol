import Foundation
import IOBluetooth

/// Production `IOBluetooth` paired-device catalog and SDP serial-port lookup.
///
/// Constructing this type does not query Bluetooth; `pairedDevices()` performs
/// the read-only paired-device/SDP query only when an RFCOMM connect is
/// explicitly initiated.
public struct IOBluetoothRFCOMMDeviceCatalog: RFCOMMDeviceCatalog {
  public init() {}

  public func pairedDevices() throws -> [RFCOMMDeviceInfo] {
    try Self.requireBluetoothPoweredOn()
    let rawDevices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
    return rawDevices.compactMap { device in
      guard let address = device.addressString, !address.isEmpty else { return nil }
      let sppRecord = device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1101))
      let servicesSPP =
        (device.services as? [IOBluetoothSDPServiceRecord])?.contains {
          $0.matchesUUID16(0x1101)
        } ?? false
      return RFCOMMDeviceInfo(
        address: address,
        name: device.name,
        isPaired: device.isPaired(),
        hasSerialPortService: sppRecord != nil || servicesSPP
      )
    }
  }

  public func serialPortChannel(for device: RFCOMMDeviceInfo) -> UInt8? {
    let raw = Self.findDevice(address: device.address)
    guard let raw else { return nil }
    let record =
      raw.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1101))
      ?? (raw.services as? [IOBluetoothSDPServiceRecord])?.first {
        $0.matchesUUID16(0x1101)
      }
    guard let record else { return nil }
    var channelID: BluetoothRFCOMMChannelID = 0
    guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess,
      (1...30).contains(channelID)
    else {
      return nil
    }
    return channelID
  }

  static func requireBluetoothPoweredOn() throws {
    guard let controller = IOBluetoothHostController.default() else {
      throw RFCOMMError.bluetoothUnavailable("no Bluetooth host controller")
    }
    switch controller.powerState {
    case kBluetoothHCIPowerStateON:
      return
    case kBluetoothHCIPowerStateOFF:
      throw RFCOMMError.poweredOff
    default:
      throw RFCOMMError.bluetoothUnavailable("Bluetooth power state \(controller.powerState)")
    }
  }

  static func findDevice(address: String) -> IOBluetoothDevice? {
    let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
    let wanted = StandardRFCOMMChannelResolver.normalizeAddress(address)
    if let match = paired.first(where: {
      StandardRFCOMMChannelResolver.normalizeAddress($0.addressString) == wanted
    }) {
      return match
    }
    if let device = IOBluetoothDevice(addressString: address), device.isPaired() {
      return device
    }
    return nil
  }
}

/// Production RFCOMM channel opener built on `IOBluetoothDevice` async open.
///
/// Opening RFCOMM can bring up the Classic baseband link and wake the
/// headphones. The open timeout is explicit and cancellation closes the
/// channel after a late completion; no open happens at init/launch.
public final class IOBluetoothRFCOMMChannelOpener: RFCOMMChannelOpening, @unchecked Sendable {
  public init() {}

  public func open(
    address: String,
    channel: UInt8,
    timeout: Duration
  ) async throws -> any RFCOMMChannel {
    try IOBluetoothRFCOMMDeviceCatalog.requireBluetoothPoweredOn()
    guard let device = IOBluetoothRFCOMMDeviceCatalog.findDevice(address: address) else {
      throw RFCOMMError.deviceNotFound
    }
    return try await IOBluetoothChannel.open(
      device: device,
      channelID: channel,
      timeout: timeout
    )
  }
}

/// `RFCOMMChannel` wrapper around `IOBluetoothRFCOMMChannel` and its delegate
/// callbacks. Bytes that arrive before `startReceiving` are buffered so no
/// early status packet is lost. `write` maps `IOReturnUnderrun` to
/// `RFCOMMError.underrun` for safe retry; `close` is idempotent.
private final class IOBluetoothChannel: NSObject, RFCOMMChannel, IOBluetoothRFCOMMChannelDelegate,
  @unchecked Sendable
{
  private let lock = NSLock()
  private var channel: IOBluetoothRFCOMMChannel?
  private var onBytes: (@Sendable ([UInt8]) -> Void)?
  private var onClosed: (@Sendable (String?) -> Void)?
  private var bufferedBytes: [[UInt8]] = []
  private var closed = false
  private var closeNotified = false
  private var pendingCloseReason: String?
  private var shouldNotifyPendingClose = false

  private var openContinuation: CheckedContinuation<Void, Error>?
  private var openFinished = false
  private var openStartedAt = Date()
  private var openTimeoutTask: Task<Void, Never>?

  static func open(
    device: IOBluetoothDevice,
    channelID: UInt8,
    timeout: Duration
  ) async throws -> IOBluetoothChannel {
    let channel = IOBluetoothChannel()
    do {
      try await channel.beginOpen(device: device, channelID: channelID, timeout: timeout)
      return channel
    } catch {
      channel.close()
      throw error
    }
  }

  private func beginOpen(
    device: IOBluetoothDevice,
    channelID: UInt8,
    timeout: Duration
  ) async throws {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        lock.lock()
        self.openStartedAt = Date()
        self.openContinuation = continuation
        lock.unlock()

        var raw: IOBluetoothRFCOMMChannel?
        let started = Date()
        let status = device.openRFCOMMChannelAsync(
          &raw,
          withChannelID: BluetoothRFCOMMChannelID(channelID),
          delegate: self
        )
        guard status == kIOReturnSuccess else {
          let mapped = RFCOMMErrorMapping.map(
            ioReturn: status,
            operation: .open,
            elapsedSeconds: Date().timeIntervalSince(started)
          )
          _ = finishOpen(.failure(mapped))
          return
        }

        lock.lock()
        if self.channel == nil, let raw {
          self.channel = raw
        }
        let alreadyFinished = self.openFinished
        lock.unlock()
        if alreadyFinished { return }

        let timeoutSeconds = Self.seconds(from: timeout)
        let timeoutTask = Task { [weak self] in
          do {
            try await Task.sleep(for: timeout)
          } catch {
            return
          }
          guard let self else { return }
          self.openTimedOut(seconds: timeoutSeconds)
        }
        lock.lock()
        if self.openFinished {
          lock.unlock()
          timeoutTask.cancel()
          return
        }
        self.openTimeoutTask?.cancel()
        self.openTimeoutTask = timeoutTask
        lock.unlock()
      }
    } onCancel: {
      self.openCancelled()
    }
  }

  private func finishOpen(_ result: Result<Void, Error>) -> Bool {
    lock.lock()
    if openFinished {
      lock.unlock()
      return false
    }
    openFinished = true
    let continuation = openContinuation
    openContinuation = nil
    let timeoutTask = openTimeoutTask
    openTimeoutTask = nil
    if case .failure = result {
      closed = true
    }
    lock.unlock()
    timeoutTask?.cancel()
    continuation?.resume(with: result)
    return true
  }

  private func openTimedOut(seconds: Double) {
    let elapsed = Date().timeIntervalSince(openStartedDate())
    let error: RFCOMMError = .timeout(
      operation: "open RFCOMM",
      seconds: seconds > 0 ? seconds : elapsed
    )
    let won = finishOpen(.failure(error))
    if won {
      closeRawChannelAfterFailedOpen()
    }
  }

  private func openCancelled() {
    let won = finishOpen(.failure(RFCOMMError.cancelled))
    if won {
      closeRawChannelAfterFailedOpen()
    }
  }

  private func openStartedDate() -> Date {
    lock.lock()
    defer { lock.unlock() }
    return openStartedAt
  }

  private func closeRawChannelAfterFailedOpen() {
    lock.lock()
    let raw = channel
    channel = nil
    closed = true
    lock.unlock()
    if let raw {
      _ = raw.setDelegate(nil)
      _ = raw.close()
    }
  }

  // MARK: FORK - RFCOMMChannel

  func startReceiving(
    onBytes: @escaping @Sendable ([UInt8]) -> Void,
    onClosed: @escaping @Sendable (String?) -> Void
  ) {
    lock.lock()
    self.onBytes = onBytes
    self.onClosed = onClosed
    let pending = bufferedBytes
    bufferedBytes.removeAll()
    let notifyClose = shouldNotifyPendingClose
    let pendingReason = pendingCloseReason
    shouldNotifyPendingClose = false
    pendingCloseReason = nil
    if notifyClose {
      self.onClosed = nil
    }
    lock.unlock()
    for bytes in pending {
      onBytes(bytes)
    }
    if notifyClose {
      onClosed(pendingReason)
    }
  }

  func write(_ bytes: [UInt8]) throws {
    guard !bytes.isEmpty else { return }
    lock.lock()
    guard !closed, !closeNotified, let raw = channel else {
      lock.unlock()
      throw RFCOMMError.closed
    }
    lock.unlock()
    guard bytes.count <= Int(UInt16.max) else {
      throw RFCOMMError.malformedData(
        "RFCOMM write of \(bytes.count) bytes exceeds the UInt16 length field")
    }
    let status: IOReturn = bytes.withUnsafeBytes { buffer in
      raw.writeSync(
        UnsafeMutableRawPointer(mutating: buffer.baseAddress),
        length: UInt16(buffer.count)
      )
    }
    guard status == kIOReturnSuccess else {
      throw RFCOMMErrorMapping.map(ioReturn: status, operation: .write)
    }
  }

  func close() {
    lock.lock()
    let raw = channel
    channel = nil
    let wasClosed = closed
    closed = true
    if !openFinished {
      // A close during open cancels the waiters.
      let continuation = openContinuation
      openContinuation = nil
      openFinished = true
      let timeoutTask = openTimeoutTask
      openTimeoutTask = nil
      lock.unlock()
      timeoutTask?.cancel()
      continuation?.resume(throwing: RFCOMMError.cancelled)
      if let raw {
        _ = raw.setDelegate(nil)
        _ = raw.close()
      }
      return
    }
    lock.unlock()
    _ = wasClosed
    if let raw {
      _ = raw.setDelegate(nil)
      _ = raw.close()
    }
  }

  // MARK: IOBluetoothRFCOMMChannelDelegate

  func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
    let elapsed = Date().timeIntervalSince(openStartedDate())
    if error == kIOReturnSuccess {
      // The channel was opened with `delegate: self`, so it already points at
      // this object. Do NOT call `setDelegate(self)` here: IOBluetooth treats
      // a delegate assignment on an open RFCOMM channel as a new open
      // completion and re-enters this callback recursively, which floods the
      // run loop and closes the channel from the re-entrant callbacks (QC-24
      // live Gen 1 finding). Only adopt the channel object.
      if let rfcommChannel {
        lock.lock()
        if channel == nil {
          channel = rfcommChannel
        }
        lock.unlock()
      }
      let won = finishOpen(.success(()))
      if !won {
        _ = rfcommChannel?.setDelegate(nil)
        _ = rfcommChannel?.close()
      }
    } else {
      let mapped = RFCOMMErrorMapping.map(
        ioReturn: error,
        operation: .open,
        elapsedSeconds: elapsed
      )
      let won = finishOpen(.failure(mapped))
      _ = rfcommChannel?.setDelegate(nil)
      _ = rfcommChannel?.close()
      if won {
        lock.lock()
        channel = nil
        closed = true
        lock.unlock()
      }
    }
  }

  func rfcommChannelData(
    _ rfcommChannel: IOBluetoothRFCOMMChannel!,
    data dataPointer: UnsafeMutableRawPointer!,
    length dataLength: Int
  ) {
    guard let dataPointer, dataLength > 0 else { return }
    let bytes = Array(
      UnsafeRawBufferPointer(start: UnsafeRawPointer(dataPointer), count: dataLength)
    )
    deliver(bytes)
  }

  func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
    deliverClosed(reason: "Classic RFCOMM channel closed")
  }

  private func deliver(_ bytes: [UInt8]) {
    lock.lock()
    if closed || closeNotified {
      lock.unlock()
      return
    }
    let handler = onBytes
    if handler == nil {
      bufferedBytes.append(bytes)
      lock.unlock()
      return
    }
    lock.unlock()
    handler?(bytes)
  }

  private func deliverClosed(reason: String?) {
    lock.lock()
    if closeNotified {
      lock.unlock()
      return
    }
    closeNotified = true
    closed = true
    channel = nil
    let handler = onClosed
    if handler == nil {
      pendingCloseReason = reason
      shouldNotifyPendingClose = true
    }
    onClosed = nil
    lock.unlock()
    handler?(reason)
  }

  private static func seconds(from duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds)
      + Double(components.attoseconds) / 1_000_000_000_000_000_000
  }
}
