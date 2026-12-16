import Testing

@testable import BmapBLE

@Test func bmapBLERecordsTheBMAPServiceUUID() {
  #expect(BmapBLE.version == "0.1.0")
  #expect(BmapBLE.bmapServiceUUID == "0000FEBE-0000-1000-8000-00805F9B34FB")
}
