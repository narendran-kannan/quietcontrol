import Foundation
import Testing

/// `VirtualHeadphone` is a Foundation-only test simulator: it must stay free of
/// CoreBluetooth/IOBluetooth imports (CI repeats this grep).
@Test func virtualHeadphoneSourcesImportNoBluetoothFrameworks() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()  // VirtualHeadphoneTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root

  let simulatorSources = repositoryRoot.appending(path: "Sources/VirtualHeadphone")
  let fileManager = FileManager.default

  guard let enumerator = fileManager.enumerator(
    at: simulatorSources,
    includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles]
  ) else {
    Issue.record("Could not enumerate \(simulatorSources.path())")
    return
  }

  var scanned = 0
  for case let file as URL in enumerator where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    let source = contents.lowercased()

    for framework in ["corebluetooth", "iobluetooth"] {
      #expect(
        !source.contains("import \(framework)"),
        "VirtualHeadphone file \(file.lastPathComponent) must not import \(framework)"
      )
    }

    scanned += 1
  }

  #expect(scanned > 0, "Expected at least one Swift file under Sources/VirtualHeadphone")
}
