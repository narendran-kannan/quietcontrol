import Foundation

/// Transport-level Bluetooth states, independent of CoreBluetooth so state
/// reduction and error mapping can be unit-tested without a central manager.
public enum BLEAdapterState: Equatable, Sendable {
  case unknown
  case resetting
  case unsupported
  case unauthorized
  case poweredOff
  case poweredOn
}

/// What the connect flow should do for a given adapter state.
public enum BLEAdapterDecision: Equatable, Sendable {
  /// Keep waiting (state has not settled yet); the operation timeout bounds it.
  case wait
  /// Adapter is ready for discovery.
  case ready
  /// Fail the operation with this actionable error.
  case fail(BLEError)

  public static func decision(for state: BLEAdapterState) -> BLEAdapterDecision {
    switch state {
    case .poweredOn:
      return .ready
    case .unknown, .resetting:
      return .wait
    case .poweredOff:
      return .fail(.poweredOff)
    case .unauthorized:
      return .fail(.unauthorized)
    case .unsupported:
      return .fail(.unsupported)
    }
  }
}

/// Typed transport errors with user-facing descriptions and recovery hints.
public enum BLEError: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
  case poweredOff
  case unauthorized
  case unsupported
  case bluetoothUnavailable(String)
  case peripheralNotFound(serviceUUID: String)
  case timeout(operation: String, seconds: Double)
  case cancelled
  case connectionInProgress
  case connectionFailed(String)
  case disconnected(reason: String?)
  case serviceDiscoveryFailed(String)
  case serviceNotFound(uuid: String)
  case characteristicDiscoveryFailed(String)
  case characteristicUnavailable(String)
  case notificationsFailed(uuid: String, reason: String)
  case writeFailed(String)
  case notReady
  case closed
  case oversizedData(actual: Int, maximum: Int)
  case malformedData(String)

  public var errorDescription: String? {
    switch self {
    case .poweredOff:
      return "Bluetooth is powered off."
    case .unauthorized:
      return "Bluetooth access is not authorized for this app."
    case .unsupported:
      return "Bluetooth Low Energy is not supported on this Mac."
    case .bluetoothUnavailable(let detail):
      return "Bluetooth is temporarily unavailable: \(detail)."
    case .peripheralNotFound(let serviceUUID):
      return "No compatible headphones advertising service \(serviceUUID) were found."
    case .timeout(let operation, let seconds):
      return "Timed out during \(operation) after \(seconds)s."
    case .cancelled:
      return "The Bluetooth operation was cancelled."
    case .connectionInProgress:
      return "Another Bluetooth connection attempt is already in progress."
    case .connectionFailed(let detail):
      return "Connecting to the headphones failed: \(detail)."
    case .disconnected(let reason):
      if let reason, !reason.isEmpty {
        return "The headphones disconnected: \(reason)."
      }
      return "The headphones disconnected."
    case .serviceDiscoveryFailed(let detail):
      return "Discovering the BMAP service failed: \(detail)."
    case .serviceNotFound(let uuid):
      return "The BMAP service \(uuid) was not found on the headphones."
    case .characteristicDiscoveryFailed(let detail):
      return "Discovering the BMAP characteristic failed: \(detail)."
    case .characteristicUnavailable(let detail):
      return "No usable BMAP characteristic was found: \(detail)."
    case .notificationsFailed(let uuid, let reason):
      return "Enabling notifications on characteristic \(uuid) failed: \(reason)."
    case .writeFailed(let detail):
      return "Writing to the headphones failed: \(detail)."
    case .notReady:
      return "The Bluetooth link is not ready."
    case .closed:
      return "The Bluetooth link is closed."
    case .oversizedData(let actual, let maximum):
      return "Cannot send \(actual) bytes: the BLE framing limit is \(maximum) bytes per packet."
    case .malformedData(let detail):
      return "The headphones sent malformed data: \(detail)."
    }
  }

  public var recoverySuggestion: String? {
    switch self {
    case .poweredOff:
      return "Turn Bluetooth on in System Settings > Bluetooth (or the menu bar), then try again."
    case .unauthorized:
      return "Grant Bluetooth permission in System Settings > Privacy & Security > Bluetooth, then relaunch the app (for an unbundled CLI run, allow the terminal app)."
    case .unsupported:
      return "Use a Mac with Bluetooth Low Energy support; this transport requires BLE."
    case .bluetoothUnavailable:
      return "Wait a moment for Bluetooth to finish resetting, then try again."
    case .peripheralNotFound:
      return "Make sure the headphones are powered on, awake, and nearby, and not exclusively connected to another host; then try again."
    case .timeout:
      return "Make sure the headphones are powered on, awake, and nearby, and that Bluetooth is enabled; then retry or increase the timeout."
    case .cancelled:
      return "Start the connection attempt again when ready."
    case .connectionInProgress:
      return "Wait for the current connection attempt to finish or cancel it, then try again."
    case .connectionFailed:
      return "Move closer to the headphones, make sure they are powered on and not connected to too many hosts, then try again."
    case .disconnected:
      return "Bring the headphones back in range and powered on, then reconnect."
    case .serviceDiscoveryFailed:
      return "Bring the headphones closer and try connecting again."
    case .serviceNotFound:
      return "Make sure this is a supported Bose QuietComfort device with the BMAP FEBE service available, then try again."
    case .characteristicDiscoveryFailed:
      return "Bring the headphones closer and try connecting again."
    case .characteristicUnavailable:
      return "Make sure the headphones are paired/bonded with this Mac if the secure characteristic is required, then try again."
    case .notificationsFailed:
      return "Make sure the headphones are bonded with this Mac for the secure characteristic, or let the probe fall back to the unsecure characteristic in auto mode."
    case .writeFailed:
      return "Make sure the headphones are still connected and awake, then try again."
    case .notReady:
      return "Wait for the link to become ready, then retry."
    case .closed:
      return "Reconnect to create a new link before sending requests."
    case .oversizedData:
      return "Send a valid BMAP packet within the LE framing limit."
    case .malformedData:
      return "Retry the request; if the problem persists, reconnect the headphones."
    }
  }

  public var description: String {
    let base = errorDescription ?? "Bluetooth error"
    if let suggestion = recoverySuggestion, !suggestion.isEmpty {
      return "\(base) \(suggestion)"
    }
    return base
  }
}
