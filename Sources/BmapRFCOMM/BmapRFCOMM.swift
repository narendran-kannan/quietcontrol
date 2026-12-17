import Foundation

/// Classic Bluetooth SPP/RFCOMM transport layer for BMAP (QC-24).
///
/// This module owns `IOBluetooth` access. It deliberately does **not** import
/// CoreBluetooth or `BmapBLE`: RFCOMM is an optional, opt-in fallback behind
/// `BmapTransport`, used only after a BLE connection failure or an explicit
/// user request. The same raw BMAP packet bytes flow in both directions with
/// no BLE LE-segment header; inbound RFCOMM byte chunks are parsed with
/// `PacketStreamParser` so partial/multiple packets are handled identically to
/// the BLE link.
///
/// Trade-offs (documented in README/ARCHITECTURE):
/// - Opening RFCOMM can bring up the Classic baseband link, wake the
///   headphones, and hand them the Mac's audio link.
/// - Only one RFCOMM client can hold the control channel at a time across
///   hosts; while the Bose app or another tool holds it, open fails after
///   roughly 5 s (often `kIOReturnError`/busy).
/// - The first write after open may fail safely with `kIOReturnUnderrun`
///   before anything is sent; `RFCOMMWritePolicy` retries a bounded number of
///   times with small delays.
public enum BmapRFCOMM {
  /// Module version marker.
  public static let version = "0.1.0"

  /// Bluetooth SPP service class UUID (`0x1101`), used for SDP lookup.
  public static let serialPortServiceUUID16: UInt16 = 0x1101

  /// Known QuietComfort Ultra control channel fallback when SDP does not
  /// return a usable RFCOMM channel ID.
  public static let defaultFallbackChannel: UInt8 = 2

  /// Default open timeout. Slightly longer than the ~5 s failure community
  /// reports when another host holds the RFCOMM channel, so that failure can
  /// surface as `.channelBusy` rather than our own timeout.
  public static let defaultOpenTimeout: Duration = .seconds(6)
}

/// Alias matching the issue wording (`RFCOMMTransport`) for the concrete
/// `BmapTransport` implementation.
public typealias RFCOMMTransport = BmapRFCOMMLink
