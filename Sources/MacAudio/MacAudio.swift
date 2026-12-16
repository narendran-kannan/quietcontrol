import CoreAudio

/// macOS audio plumbing: output/input device discovery, default output switching,
/// and mic-in-use detection for the rules engine.
///
/// Scaffold only: the device monitor arrives with QC-19. No audio calls run at
/// launch, so this module stays inert until it is used.
public enum MacAudio {
  /// Scaffold version. Replaced by the device monitor in QC-19.
  public static let version = "0.1.0"
}
