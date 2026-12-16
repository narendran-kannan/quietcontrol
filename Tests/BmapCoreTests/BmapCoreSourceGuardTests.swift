import Foundation
import Testing

/// QC-01 acceptance criterion: `BmapCore` must not import Bluetooth frameworks, so
/// pure protocol code stays portable and testable. This test walks the module's
/// sources and fails on any Bluetooth import; CI repeats the same check with grep.
@Test func bmapCoreSourcesImportNoBluetoothFrameworks() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()  // BmapCoreTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root

  let coreSources = repositoryRoot.appending(path: "Sources/BmapCore")
  let fileManager = FileManager.default

  guard let enumerator = fileManager.enumerator(
    at: coreSources,
    includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles]
  ) else {
    Issue.record("Could not enumerate \(coreSources.path())")
    return
  }

  var scanned = 0
  for case let file as URL in enumerator where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    let source = contents.lowercased()

    for framework in ["corebluetooth", "iobluetooth"] {
      #expect(
        !source.contains("import \(framework)"),
        "BmapCore file \(file.lastPathComponent) must not import \(framework)"
      )
    }

    scanned += 1
  }

  #expect(scanned > 0, "Expected at least one Swift file under Sources/BmapCore")
}
