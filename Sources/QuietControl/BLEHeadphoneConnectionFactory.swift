import BmapBLE
import BmapSession
import Foundation

/// Pure mapping between the `BmapBLE` transport vocabulary and the
/// transport-agnostic `BmapSession` boundary (QC-10/M3).
///
/// `HeadphoneSession` never imports CoreBluetooth; this file is the only place
/// in the app that turns `BLEError` into `HeadphoneConnectionError` and
/// `BmapBLELinkInfo` into `LinkDiagnostics`.
enum BLEConnectionMapping {
  /// Maps a transport error to the typed session error while preserving useful
  /// UI detail in associated strings:
  ///
  /// | BLEError | HeadphoneConnectionError |
  /// |---|---|
  /// | `poweredOff` | `bluetoothOff` |
  /// | `unauthorized` | `bluetoothUnauthorized` |
  /// | `unsupported` | `bluetoothUnsupported` |
  /// | `bluetoothUnavailable(detail)` | `bluetoothUnavailable(detail)` |
  /// | `peripheralNotFound` | `headphonesNotFound` |
  /// | `timeout(op, seconds)` | `timeout(operation: "op (Ns)")` |
  /// | `cancelled` | `cancelled` |
  /// | `connectionInProgress` | `connectionFailed("another connection attempt is already in progress")` |
  /// | `connectionFailed(detail)` | `connectionFailed(detail)` |
  /// | `disconnected(reason)` | `connectionFailed("disconnected: reason")`, or `transportClosed` when no reason |
  /// | `closed` | `transportClosed` |
  /// | service/characteristic/notification/write/framing errors | `connectionFailed(detailed description)` |
  static func map(_ error: BLEError) -> HeadphoneConnectionError {
    switch error {
    case .poweredOff:
      return .bluetoothOff
    case .unauthorized:
      return .bluetoothUnauthorized
    case .unsupported:
      return .bluetoothUnsupported
    case .bluetoothUnavailable(let detail):
      return .bluetoothUnavailable(detail)
    case .peripheralNotFound:
      return .headphonesNotFound
    case .timeout(let operation, let seconds):
      return .timeout(operation: "\(operation) (\(formatSeconds(seconds))s)")
    case .cancelled:
      return .cancelled
    case .connectionInProgress:
      return .connectionFailed("another connection attempt is already in progress")
    case .connectionFailed(let detail):
      return .connectionFailed(detail)
    case .disconnected(let reason):
      if let reason, !reason.isEmpty {
        return .connectionFailed("disconnected: \(reason)")
      }
      return .transportClosed
    case .closed:
      return .transportClosed
    case .serviceDiscoveryFailed(let detail):
      return .connectionFailed("service discovery failed: \(detail)")
    case .serviceNotFound(let uuid):
      return .connectionFailed("BMAP service \(uuid) not found")
    case .characteristicDiscoveryFailed(let detail):
      return .connectionFailed("characteristic discovery failed: \(detail)")
    case .characteristicUnavailable(let detail):
      return .connectionFailed("no usable BMAP characteristic: \(detail)")
    case .notificationsFailed(let uuid, let reason):
      return .connectionFailed("enabling notifications on \(uuid) failed: \(reason)")
    case .writeFailed(let detail):
      return .connectionFailed("write failed: \(detail)")
    case .notReady:
      return .connectionFailed("Bluetooth link was not ready")
    case .oversizedData(let actual, let maximum):
      return .connectionFailed(
        "cannot send \(actual) bytes; the BLE framing limit is \(maximum) bytes per packet"
      )
    case .malformedData(let detail):
      return .connectionFailed("malformed data: \(detail)")
    }
  }

  /// Maps BLE link metadata into the session's redacted-safe diagnostics value.
  /// `advertisedName` and `peripheralIdentifier` are display/diagnostic fields
  /// and remain redacted from log descriptions by `LinkDiagnostics`.
  static func diagnostics(from info: BmapBLELinkInfo) -> LinkDiagnostics {
    LinkDiagnostics(
      transport: "ble",
      characteristicRole: info.characteristicRole.rawValue,
      characteristicUUID: info.characteristicUUID,
      discoveryPath: info.discoveryPath.rawValue,
      rssi: info.rssi,
      peripheralIdentifier: info.peripheralIdentifier,
      advertisedName: info.advertisedName
    )
  }

  /// Deterministic seconds formatting for timeout details (e.g. `10`, `2.5`).
  static func formatSeconds(_ seconds: Double) -> String {
    guard seconds.isFinite else { return String(describing: seconds) }
    if seconds == seconds.rounded() {
      return String(Int(seconds))
    }
    return String(format: "%.1f", seconds)
  }
}

/// Production `HeadphoneConnectionFactory` backed by `BmapBLECentral`.
///
/// The central manager itself is created lazily inside `BmapBLECentral.connect`,
/// and this factory additionally defers constructing the wrapper until the
/// first connect call. Launching the app or rendering the menu-bar label
/// therefore never creates a `CBCentralManager` or triggers a TCC prompt.
final class BLEHeadphoneConnectionFactory: HeadphoneConnectionFactory, @unchecked Sendable {
  private let lock = NSLock()
  private var central: BmapBLECentral?
  private let makeCentral: @Sendable () -> BmapBLECentral
  private let characteristicPreference: BLECharacteristicPreference
  private let preferredIdentifier: UUID?

  init(
    makeCentral: @escaping @Sendable () -> BmapBLECentral = { BmapBLECentral() },
    characteristicPreference: BLECharacteristicPreference = .auto,
    preferredIdentifier: UUID? = nil
  ) {
    self.makeCentral = makeCentral
    self.characteristicPreference = characteristicPreference
    self.preferredIdentifier = preferredIdentifier
  }

  /// Test hook: true only after a connect call has lazily created the central.
  var hasCreatedCentral: Bool {
    lock.lock()
    defer { lock.unlock() }
    return central != nil
  }

  private func currentCentral() -> BmapBLECentral {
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
      let link = try await central.connect(
        prefer: preferredIdentifier,
        timeout: timeout,
        characteristicPreference: characteristicPreference
      )
      return TransportConnection(
        transport: link,
        diagnostics: BLEConnectionMapping.diagnostics(from: link.info)
      )
    } catch let error as BLEError {
      throw BLEConnectionMapping.map(error)
    } catch {
      throw HeadphoneConnectionError.connectionFailed(error.localizedDescription)
    }
  }
}
