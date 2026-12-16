import Foundation
import Testing

/// `BmapLink` is the transport-agnostic request broker: it must stay
/// Foundation + BmapCore only, with no Bluetooth framework imports.
@Test func bmapLinkSourcesImportNoBluetoothFrameworks() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()  // BmapLinkTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root

  let linkSources = repositoryRoot.appending(path: "Sources/BmapLink")
  let fileManager = FileManager.default

  guard let enumerator = fileManager.enumerator(
    at: linkSources,
    includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles]
  ) else {
    Issue.record("Could not enumerate \(linkSources.path())")
    return
  }

  var scanned = 0
  for case let file as URL in enumerator where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    let source = contents.lowercased()

    for framework in ["corebluetooth", "iobluetooth"] {
      #expect(
        !source.contains("import \(framework)"),
        "BmapLink file \(file.lastPathComponent) must not import \(framework)"
      )
    }

    scanned += 1
  }

  #expect(scanned > 0, "Expected at least one Swift file under Sources/BmapLink")
}
