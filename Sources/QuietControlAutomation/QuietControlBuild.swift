import Foundation

/// Stable bundle identity shared by the app, the CLI, the bundle script and the tests.
///
/// Lives in the Foundation-only `QuietControlAutomation` module so the app and
/// the `quietcontrol` CLI report exactly the same version/build and URL scheme.
public enum QuietControlBuild {
  /// Static bundle identifier (docs/IMPLEMENTATION_PLAN.md §10).
  public static let bundleIdentifier = "io.github.narendran-kannan.quietcontrol"

  /// Custom URL scheme reserved for the app.
  public static let urlScheme = "quietcontrol"

  /// Minimum supported macOS version, mirrored in `LSMinimumSystemVersion`.
  public static let minimumMacOSVersion = "14.0"

  /// Marketing version reported by `CFBundleShortVersionString`.
  public static let version = "1.0.0-rc.1"

  /// Fallback build number reported by `CFBundleVersion` when unbundled.
  public static let buildNumber = "1"
}
