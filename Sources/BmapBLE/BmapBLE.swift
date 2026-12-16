#if canImport(CoreBluetooth)
import CoreBluetooth
#endif

/// CoreBluetooth transport layer for BMAP over the `FEBE` GATT service.
///
/// Scaffold only: the central manager, discovery, characteristic selection and the
/// notify/write paths arrive in QC-06. Nothing in this module touches Bluetooth at
/// launch today, so building the app does not trigger a TCC prompt.
public enum BmapBLE {
  /// Scaffold version. Replaced by the real central manager in QC-06.
  public static let version = "0.1.0"

  /// BMAP GATT service UUID, recorded here so the transport module owns the
  /// Bluetooth-facing constants (used from QC-06 onward).
  public static let bmapServiceUUID = "0000FEBE-0000-1000-8000-00805F9B34FB"
}
