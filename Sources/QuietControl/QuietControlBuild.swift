import Foundation

/// Stable bundle identity shared by the app, the bundle script and the tests.
///
/// The bundle script writes the same values into `Contents/Info.plist`; QC-13 adds
/// the URL/CLI handling that actually consumes `urlScheme`.
public enum QuietControlBuild {
  /// Static bundle identifier (docs/IMPLEMENTATION_PLAN.md §10).
  public static let bundleIdentifier = "io.github.narendran-kannan.quietcontrol"

  /// Custom URL scheme reserved for the app.
  public static let urlScheme = "quietcontrol"

  /// Minimum supported macOS version, mirrored in `LSMinimumSystemVersion`.
  public static let minimumMacOSVersion = "14.0"

  /// Marketing version reported by `CFBundleShortVersionString`.
  public static let version = "0.1.0"

  /// Fallback build number reported by `CFBundleVersion` when unbundled.
  public static let buildNumber = "1"
}
