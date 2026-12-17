import BmapCore
import BmapLink
import Foundation

/// Transport-agnostic connection metadata attached to `DeviceInfo`.
///
/// `BmapSession` never imports CoreBluetooth/IOBluetooth. A production adapter
/// (QC-10/M3) can translate `BmapBLELinkInfo` into this value; tests construct
/// it directly. `peripheralIdentifier` and `advertisedName` are retained for
/// diagnostics/UI display but are deliberately **redacted** from `description`
/// and from every session log entry.
public struct LinkDiagnostics: Equatable, Sendable, CustomStringConvertible {
  public let transport: String
  public let characteristicRole: String?
  public let characteristicUUID: String?
  public let discoveryPath: String?
  public let rssi: Int?
  public let peripheralIdentifier: UUID?
  public let advertisedName: String?

  public init(
    transport: String = "ble",
    characteristicRole: String? = nil,
    characteristicUUID: String? = nil,
    discoveryPath: String? = nil,
    rssi: Int? = nil,
    peripheralIdentifier: UUID? = nil,
    advertisedName: String? = nil
  ) {
    self.transport = transport
    self.characteristicRole = characteristicRole
    self.characteristicUUID = characteristicUUID
    self.discoveryPath = discoveryPath
    self.rssi = rssi
    self.peripheralIdentifier = peripheralIdentifier
    self.advertisedName = advertisedName
  }

  /// Short description of the characteristic actually used, if reported.
  public var characteristic: String? {
    characteristicRole ?? characteristicUUID
  }

  /// Identifier-free representation safe for logs and state descriptions.
  public var redactedDescription: String {
    var parts = ["transport=\(transport)"]
    if let characteristic {
      parts.append("characteristic=\(characteristic)")
    }
    if let discoveryPath {
      parts.append("discovery=\(discoveryPath)")
    }
    if let rssi {
      parts.append("rssi=\(rssi)")
    }
    return parts.joined(separator: " ")
  }

  public var description: String { redactedDescription }
}

/// Result of a connection-factory call: the raw transport plus diagnostic
/// metadata captured by the transport adapter.
public struct TransportConnection: Sendable {
  public let transport: any BmapTransport
  public let diagnostics: LinkDiagnostics

  public init(transport: any BmapTransport, diagnostics: LinkDiagnostics = LinkDiagnostics()) {
    self.transport = transport
    self.diagnostics = diagnostics
  }
}

/// Typed errors a transport-specific connection factory should throw so
/// `HeadphoneSession` can map them without depending on a Bluetooth module.
///
/// The production `BmapBLE` adapter (QC-10/M3) translates `BLEError` into these
/// cases. Unrecognized errors are mapped conservatively to `.failed`.
public enum HeadphoneConnectionError: Error, Equatable, Sendable, LocalizedError,
  CustomStringConvertible
{
  case bluetoothOff
  case bluetoothUnauthorized
  case bluetoothUnsupported
  case bluetoothUnavailable(String)
  case headphonesNotFound
  case timeout(operation: String)
  case cancelled
  case connectionFailed(String)
  case transportClosed
  case classicChannelBusy
  case classicConnectionRefused(String)
  case classicNotPaired
  case classicChannelUnavailable(String)
  case classicTimeout(operation: String)
  case classicUnavailable(String)

  public var errorDescription: String? { description }

  public var description: String {
    switch self {
    case .bluetoothOff:
      "Bluetooth is powered off"
    case .bluetoothUnauthorized:
      "Bluetooth access is not authorized"
    case .bluetoothUnsupported:
      "Bluetooth Low Energy is unsupported"
    case .bluetoothUnavailable(let detail):
      "Bluetooth is unavailable: \(detail)"
    case .headphonesNotFound:
      "No compatible headphones were found"
    case .timeout(let operation):
      "Timed out during \(operation)"
    case .cancelled:
      "Connection was cancelled"
    case .connectionFailed(let detail):
      "Connection failed: \(detail)"
    case .transportClosed:
      "Transport closed unexpectedly"
    case .classicChannelBusy:
      "Classic RFCOMM channel is busy"
    case .classicConnectionRefused(let detail):
      "Classic RFCOMM connection refused: \(detail)"
    case .classicNotPaired:
      "Headphones are not paired for Classic Bluetooth"
    case .classicChannelUnavailable(let detail):
      "Classic RFCOMM channel unavailable: \(detail)"
    case .classicTimeout(let operation):
      "Timed out during Classic RFCOMM \(operation)"
    case .classicUnavailable(let detail):
      "Classic Bluetooth unavailable: \(detail)"
    }
  }
}

/// Injectable connection factory. `BmapBLE` will provide a small adapter in
/// M3/QC-10; tests inject `FakeConnectionFactory` without CoreBluetooth.
public protocol HeadphoneConnectionFactory: Sendable {
  /// Connects to a compatible headphone and returns a ready transport. Must
  /// honour task cancellation and the supplied timeout.
  func connect(timeout: Duration) async throws -> TransportConnection
}
