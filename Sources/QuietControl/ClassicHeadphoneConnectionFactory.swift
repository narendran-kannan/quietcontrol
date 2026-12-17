import BmapCore
import BmapRFCOMM
import BmapSession
import Foundation

/// Pure mapping between the `BmapRFCOMM` transport vocabulary and the
/// transport-agnostic `BmapSession` boundary (QC-24).
enum RFCOMMConnectionMapping {
  static func map(_ error: RFCOMMError) -> HeadphoneConnectionError {
    switch error {
    case .poweredOff:
      return .bluetoothOff
    case .bluetoothUnavailable(let detail):
      return .bluetoothUnavailable(detail)
    case .deviceNotFound:
      return .classicNotPaired
    case .notPaired:
      return .classicNotPaired
    case .channelUnavailable(let detail):
      return .classicChannelUnavailable(detail)
    case .channelBusy, .connectionInProgress:
      return .classicChannelBusy
    case .connectionRefused(let detail):
      return .classicConnectionRefused(detail)
    case .timeout(let operation, let seconds):
      return .classicTimeout(operation: "\(operation) (\(formatSeconds(seconds))s)")
    case .cancelled:
      return .cancelled
    case .disconnected(let reason):
      return .classicChannelUnavailable(reason ?? "Classic RFCOMM link closed")
    case .writeFailed(let detail):
      return .classicChannelUnavailable("write failed: \(detail)")
    case .underrun:
      return .classicChannelUnavailable("write underrun")
    case .underrunExhausted(let attempts):
      return .classicChannelUnavailable(
        "write underrun persisted after \(attempts) attempts")
    case .closed:
      return .classicChannelUnavailable("Classic RFCOMM link is closed")
    case .malformedData(let detail):
      return .classicChannelUnavailable("malformed data: \(detail)")
    }
  }

  static func diagnostics(from info: RFCOMMLinkInfo) -> LinkDiagnostics {
    LinkDiagnostics(
      transport: "rfcomm",
      characteristicRole: "rfcomm-channel-\(info.channel)",
      characteristicUUID: nil,
      discoveryPath: "\(info.discoveryPath)/\(info.channelSource)",
      rssi: nil,
      peripheralIdentifier: nil,
      advertisedName: info.deviceName
    )
  }

  static func formatSeconds(_ seconds: Double) -> String {
    guard seconds.isFinite else { return String(describing: seconds) }
    if seconds == seconds.rounded() {
      return String(Int(seconds))
    }
    return String(format: "%.1f", seconds)
  }
}

/// Production `HeadphoneConnectionFactory` backed by `BmapRFCOMM`.
///
/// Mirroring `BLEHeadphoneConnectionFactory`, construction is inert and the
/// `BmapRFCOMMCentral` is created lazily only on the first `connect` call, so
/// app launch or opening the panel with fallback disabled never touches
/// IOBluetooth. The central is only invoked by `HeadphoneSession` when the
/// fallback selection policy explicitly requests Classic RFCOMM.
final class RFCOMMHeadphoneConnectionFactory: HeadphoneConnectionFactory, @unchecked Sendable {
  private let lock = NSLock()
  private var central: BmapRFCOMMCentral?
  private let makeCentral: @Sendable () -> BmapRFCOMMCentral
  private let targetHint: RFCOMTargetHint

  init(
    makeCentral: @escaping @Sendable () -> BmapRFCOMMCentral = { BmapRFCOMMCentral() },
    targetHint: RFCOMTargetHint = .none
  ) {
    self.makeCentral = makeCentral
    self.targetHint = targetHint
  }

  /// Test hook: true only after a connect call has lazily created the central.
  var hasCreatedCentral: Bool {
    lock.lock()
    defer { lock.unlock() }
    return central != nil
  }

  private func currentCentral() -> BmapRFCOMMCentral {
    lock.lock()
    defer { lock.unlock() }
    if let central {
      return central
    }
    let created = makeCentral()
    central = created
    return created
  }

  func connect(timeout: Duration) async throws -> TransportConnection {
    let central = currentCentral()
    do {
      let link = try await central.connect(hint: targetHint, timeout: timeout)
      return TransportConnection(
        transport: link,
        diagnostics: RFCOMMConnectionMapping.diagnostics(from: link.info)
      )
    } catch let error as RFCOMMError {
      throw RFCOMMConnectionMapping.map(error)
    } catch {
      throw HeadphoneConnectionError.classicChannelUnavailable(
        String(describing: error))
    }
  }
}
