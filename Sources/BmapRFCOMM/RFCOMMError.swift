import Foundation
import IOBluetooth

/// Typed errors for the Classic RFCOMM transport.
public enum RFCOMMError: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
  case poweredOff
  case bluetoothUnavailable(String)
  case deviceNotFound
  case notPaired(String?)
  case channelUnavailable(String)
  case channelBusy
  case connectionRefused(String)
  case timeout(operation: String, seconds: Double)
  case cancelled
  case connectionInProgress
  case disconnected(reason: String?)
  case writeFailed(String)
  case underrun
  case underrunExhausted(attempts: Int)
  case closed
  case malformedData(String)

  public var errorDescription: String? { description }

  /// True only for the safe first-write underrun condition that may be retried
  /// (nothing was sent on the wire per IOBluetooth `writeSync` semantics).
  public var isUnderrun: Bool {
    self == .underrun
  }

  public var description: String {
    switch self {
    case .poweredOff:
      "Bluetooth is powered off"
    case .bluetoothUnavailable(let detail):
      "Classic Bluetooth is unavailable: \(detail)"
    case .deviceNotFound:
      "Paired Classic Bluetooth headphones were not found"
    case .notPaired(let detail):
      if let detail, !detail.isEmpty {
        "Headphones are not paired for Classic Bluetooth (\(detail))"
      } else {
        "Headphones are not paired for Classic Bluetooth"
      }
    case .channelUnavailable(let detail):
      "Classic RFCOMM channel unavailable: \(detail)"
    case .channelBusy:
      "Classic RFCOMM channel is busy"
    case .connectionRefused(let detail):
      "Classic RFCOMM connection refused: \(detail)"
    case .timeout(let operation, let seconds):
      "Timed out during \(operation) after \(seconds)s"
    case .cancelled:
      "Classic RFCOMM connection was cancelled"
    case .connectionInProgress:
      "Another Classic RFCOMM client is already active"
    case .disconnected(let reason):
      if let reason, !reason.isEmpty {
        "Classic RFCOMM link disconnected: \(reason)"
      } else {
        "Classic RFCOMM link disconnected"
      }
    case .writeFailed(let detail):
      "Classic RFCOMM write failed: \(detail)"
    case .underrun:
      "Classic RFCOMM write underrun (nothing sent)"
    case .underrunExhausted(let attempts):
      "Classic RFCOMM write underrun persisted after \(attempts) attempts"
    case .closed:
      "Classic RFCOMM link is closed"
    case .malformedData(let detail):
      "Malformed Classic RFCOMM data: \(detail)"
    }
  }
}

/// Which IOBluetooth operation produced an `IOReturn`.
public enum RFCOMMOperation: String, Equatable, Sendable {
  case open
  case write
  case sdp
  case read
}

/// Pure `IOReturn` → `RFCOMMError` mapping so busy/refused/timeout/underrun
/// classification is testable without touching live Bluetooth.
public enum RFCOMMErrorMapping {
  /// Maps an `IOReturn` status from `IOBluetooth`.
  ///
  /// Open failures after ~5 s are commonly reported as generic
  /// `kIOReturnError` when another host/app holds the RFCOMM channel; an open
  /// operation that took at least `busyErrorElapsedThreshold` seconds is mapped
  /// to `.channelBusy` so the UI can show actionable "channel busy" copy.
  public static func map(
    ioReturn: IOReturn,
    operation: RFCOMMOperation,
    elapsedSeconds: TimeInterval = 0,
    busyErrorElapsedThreshold: TimeInterval = 3.0
  ) -> RFCOMMError {
    let code = Int32(ioReturn)
    switch ioReturn {
    case kIOReturnTimeout:
      return .timeout(operation: operation.rawValue, seconds: max(0, elapsedSeconds))
    case kIOReturnBusy, kIOReturnExclusiveAccess:
      if operation == .open {
        return .channelBusy
      }
      return .writeFailed("I/O busy (\(code))")
    case kIOReturnUnderrun:
      return .underrun
    case kIOReturnNotOpen, kIOReturnNotReady, kIOReturnNoDevice:
      if operation == .open {
        return .channelUnavailable("I/O error \(code)")
      }
      return .closed
    case kIOReturnNotPermitted:
      return .channelUnavailable("Bluetooth permission not granted or channel unavailable (I/O error \(code))")
    case kIOReturnError:
      if operation == .open {
        if elapsedSeconds >= busyErrorElapsedThreshold {
          return .channelBusy
        }
        return .connectionRefused("I/O error \(code)")
      }
      return .writeFailed("I/O error \(code)")
    default:
      switch operation {
      case .open:
        return .connectionRefused("I/O error \(code)")
      case .write:
        return .writeFailed("I/O error \(code)")
      case .sdp:
        return .channelUnavailable("SDP query failed (I/O error \(code))")
      case .read:
        return .disconnected(reason: "I/O error \(code)")
      }
    }
  }
}
