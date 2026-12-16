import Foundation

/// Pure BMAP protocol core.
///
/// This module must stay portable and unit-testable: it may import Foundation and
/// nothing else. In particular, no `CoreBluetooth` or `IOBluetooth` imports may
/// appear here — transports live in `BmapBLE` (and later `BmapRFCOMM`). The rule is
/// enforced by `BmapCoreSourceGuardTests` and by a CI grep step.
///
/// The packet codec and stream parser landed in QC-03, with LE segmentation in
/// QC-02/QC-04 and typed decoders in QC-05.
public enum BmapCore {
  /// Scaffold/module version marker.
  public static let version = "0.1.0"
}
