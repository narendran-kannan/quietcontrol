import Foundation

/// Opens an RFCOMM channel to a resolved device. `IOBluetooth` implementation
/// in `IOBluetoothRFCOMM.swift`; tests inject fakes.
public protocol RFCOMMChannelOpening: Sendable {
  /// Opens the RFCOMM channel, honouring task cancellation and `timeout`.
  /// Throws `RFCOMMError` (`channelBusy`, `connectionRefused`, `notPaired`,
  /// `channelUnavailable`, `timeout`, `cancelled`, ...).
  func open(address: String, channel: UInt8, timeout: Duration) async throws -> any RFCOMMChannel
}
