import Foundation

/// Pure BMAP protocol core.
///
/// This module must stay portable and unit-testable: it may import Foundation and
/// nothing else. In particular, no `CoreBluetooth` or `IOBluetooth` imports may
/// appear here — transports live in `BmapBLE` (and later `BmapRFCOMM`). The rule is
/// enforced by `BmapCoreSourceGuardTests` and by a CI grep step.
///
/// The packet codec, stream parser, LE segmentation and typed decoders land in
/// QC-03 … QC-05. Until then this module only carries its identity so every later
/// target has something to link against.
public enum BmapCore {
  /// Scaffold version. Replaced by real protocol types in QC-03.
  public static let version = "0.1.0"
}
