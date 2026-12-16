import Foundation
import Testing

/// `BmapSession` is the transport-agnostic lifecycle layer: it must stay free
/// of CoreBluetooth/IOBluetooth imports (CI repeats this grep).
@Test func bmapSessionSourcesImportNoBluetoothFrameworks() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()  // BmapSessionTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root

  let sessionSources = repositoryRoot.appending(path: "Sources/BmapSession")
  let fileManager = FileManager.default

  guard let enumerator = fileManager.enumerator(
    at: sessionSources,
    includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles]
  ) else {
    Issue.record("Could not enumerate \(sessionSources.path())")
    return
  }

  var scanned = 0
  for case let file as URL in enumerator where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    let source = contents.lowercased()

    for framework in ["corebluetooth", "iobluetooth"] {
      #expect(
        !source.contains("import \(framework)"),
        "BmapSession file \(file.lastPathComponent) must not import \(framework)"
      )
    }

    scanned += 1
  }

  #expect(scanned > 0, "Expected at least one Swift file under Sources/BmapSession")
}
