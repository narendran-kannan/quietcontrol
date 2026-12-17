import Foundation
import QuietControlAutomation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Injectable timeline reload boundary so AppModel tests never touch the real
/// WidgetKit daemon.
protocol WidgetReloading: AnyObject {
  func reloadWidget()
}

final class NoopWidgetReloader: WidgetReloading {
  func reloadWidget() {}
}

/// Test-safe default snapshot store for explicit `AppModel` initializers.
final class NoopWidgetSnapshotStore: WidgetSnapshotStoring {
  func load() -> WidgetSnapshot? { nil }
  func save(_ snapshot: WidgetSnapshot) throws {}
  func clear() {}
}

/// Production reloader: asks WidgetKit to reload the QuietControl widget's
/// timeline after a confirmed snapshot write. Guarded by `canImport(WidgetKit)`
/// so Foundation-only build environments still compile the app target.
final class WidgetKitWidgetReloader: WidgetReloading {
  static let widgetKind = "QuietControlWidget"

  func reloadWidget() {
    #if canImport(WidgetKit)
    if #available(macOS 14.0, *) {
      WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }
    #endif
  }
}
