import Foundation
import Testing

@testable import BmapCore

@Test func bmapCoreExposesAScaffoldVersion() {
  #expect(!BmapCore.version.isEmpty)
}
