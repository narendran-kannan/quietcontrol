import Foundation

/// RFCOMM connect coordinator: resolves a paired target/channel, opens one
/// channel (bounded by the timeout), wraps it in `BmapRFCOMMLink`, and enforces
/// the single-client gate until the link closes.
///
/// Constructing the central is inert and performs no IOBluetooth work; nothing
/// opens until `connect(...)` is called by the fallback selection layer.
public final class BmapRFCOMMCentral: @unchecked Sendable {
  private let resolver: any RFCOMMChannelResolving
  private let opener: any RFCOMMChannelOpening
  private let gate: RFCOMMClientGate
  private let writePolicy: RFCOMMWritePolicy
  private let sleeper: any RFCOOMSleeper
  private let openTimeout: Duration
  private let trace: (@Sendable (String) -> Void)?

  public init(
    catalog: any RFCOMMDeviceCatalog = IOBluetoothRFCOMMDeviceCatalog(),
    opener: any RFCOMMChannelOpening = IOBluetoothRFCOMMChannelOpener(),
    gate: RFCOMMClientGate = .shared,
    fallbackChannel: UInt8 = BmapRFCOMM.defaultFallbackChannel,
    writePolicy: RFCOMMWritePolicy = .default,
    sleeper: any RFCOOMSleeper = SystemRFCOOMSleeper(),
    openTimeout: Duration = BmapRFCOMM.defaultOpenTimeout,
    trace: (@Sendable (String) -> Void)? = nil
  ) {
    self.resolver = StandardRFCOMMChannelResolver(
      catalog: catalog, fallbackChannel: fallbackChannel)
    self.opener = opener
    self.gate = gate
    self.writePolicy = writePolicy
    self.sleeper = sleeper
    self.openTimeout = openTimeout
    self.trace = trace
  }

  /// Connects over Classic RFCOMM. `timeout` is capped by the central's
  /// configured open timeout when shorter; nil uses `openTimeout`. Opens at
  /// most one channel and releases the client gate on failure or link close.
  public func connect(
    hint: RFCOMTargetHint = .none,
    timeout: Duration? = nil
  ) async throws -> BmapRFCOMMLink {
    let token = try gate.acquire()
    var transferredGate = false
    defer {
      if !transferredGate {
        gate.release(token)
      }
    }

    let target: RFCOMMResolvedTarget
    do {
      target = try resolver.resolve(hint: hint)
    } catch let error as RFCOMMError {
      trace?("RFCOMM resolve failed: \(error)")
      throw error
    } catch {
      throw RFCOMMError.channelUnavailable(String(describing: error))
    }

    trace?(
      "RFCOMM target resolved path=\(target.discoveryPath) source=\(target.channelSource) channel=\(target.channel)"
    )

    let effectiveTimeout: Duration
    if let timeout {
      effectiveTimeout = min(timeout, openTimeout)
    } else {
      effectiveTimeout = openTimeout
    }

    let channel: any RFCOMMChannel
    do {
      channel = try await opener.open(
        address: target.device.address,
        channel: target.channel,
        timeout: effectiveTimeout
      )
    } catch let error as RFCOMMError {
      trace?("RFCOMM open failed: \(error)")
      throw error
    } catch is CancellationError {
      throw RFCOMMError.cancelled
    } catch {
      throw RFCOMMError.connectionRefused(String(describing: error))
    }

    if Task.isCancelled {
      channel.close()
      throw RFCOMMError.cancelled
    }

    let info = RFCOMMLinkInfo(
      deviceAddress: target.device.address,
      deviceName: target.device.name,
      channel: target.channel,
      discoveryPath: target.discoveryPath,
      channelSource: target.channelSource
    )
    let link = BmapRFCOMMLink(
      channel: channel,
      info: info,
      writePolicy: writePolicy,
      sleeper: sleeper,
      trace: trace,
      closeHandler: { [gate] in
        gate.release(token)
      }
    )
    transferredGate = true
    return link
  }
}
