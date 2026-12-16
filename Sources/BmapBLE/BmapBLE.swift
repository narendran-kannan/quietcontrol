import BmapCore
import Foundation

/// CoreBluetooth transport layer for BMAP over the `FEBE` GATT service.
///
/// This module owns the Bluetooth-facing constants, central manager, discovery,
/// characteristic selection, notification stream and write path. It deliberately
/// does not know about BMAP request matching or decoders; those live above the
/// `BmapTransport` boundary in `BmapCore`/broker layers.
///
/// Creating `BmapBLECentral` does not itself instantiate `CBCentralManager`; the
/// central manager is created lazily on the first `connect(...)` call, so
/// building or launching the app does not trigger a Bluetooth permission prompt.
public enum BmapBLE {
  /// Module version marker.
  public static let version = "0.1.0"

  /// BMAP GATT service UUID.
  public static let bmapServiceUUID = "0000FEBE-0000-1000-8000-00805F9B34FB"

  /// Preferred secure BMAP characteristic (requires an encrypted/bonded link).
  public static let secureCharacteristicUUID = "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8"

  /// Fallback unsecure BMAP characteristic, used only when secure is missing or
  /// unusable.
  public static let unsecureCharacteristicUUID = "D417C028-9818-4354-99D1-2AC09D074591"
}
