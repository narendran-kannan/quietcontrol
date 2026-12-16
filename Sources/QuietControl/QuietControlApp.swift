import SwiftUI

/// Menu-bar entry point for QuietControl.
///
/// Scope for QC-01 is deliberately inert: a `MenuBarExtra` labelled with the
/// headphones SF Symbol and an empty popover stub. There is no dock icon because
/// `LSUIElement` is set in the bundle's Info.plist, and no Bluetooth (or audio)
/// object is created at launch, so macOS shows no TCC permission prompt.
///
/// The panel chrome, onboarding and live status arrive with QC-10 … QC-12.
@main
struct QuietControlApp: App {
  var body: some Scene {
    MenuBarExtra("QuietControl", systemImage: "headphones") {
      StatusStubView()
    }
    .menuBarExtraStyle(.window)
  }
}

/// Empty popover stub. Kept as its own view so QC-10 can replace it with real
/// panel chrome without touching the app entry point.
struct StatusStubView: View {
  var body: some View {
    VStack(spacing: 6) {
      Text("QuietControl")
        .font(.headline)
      Text("Setup pending")
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
    .padding(16)
    .frame(width: 240)
  }
}
