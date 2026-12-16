import BmapBLE
import BmapSession
import Foundation
import Testing

@testable import QuietControl

@Test func bleErrorMapsToHeadphoneConnectionErrorForEveryCase() {
  let cases: [(BLEError, HeadphoneConnectionError)] = [
    (.poweredOff, .bluetoothOff),
    (.unauthorized, .bluetoothUnauthorized),
    (.unsupported, .bluetoothUnsupported),
    (.bluetoothUnavailable("adapter resetting"), .bluetoothUnavailable("adapter resetting")),
    (.peripheralNotFound(serviceUUID: BmapBLE.bmapServiceUUID), .headphonesNotFound),
    (.timeout(operation: "connect", seconds: 10), .timeout(operation: "connect (10s)")),
    (.timeout(operation: "connect", seconds: 2.5), .timeout(operation: "connect (2.5s)")),
    (.cancelled, .cancelled),
    (
      .connectionInProgress,
      .connectionFailed("another connection attempt is already in progress")
    ),
    (.connectionFailed("unknown error"), .connectionFailed("unknown error")),
    (.disconnected(reason: "peer gone"), .connectionFailed("disconnected: peer gone")),
    (.disconnected(reason: nil), .transportClosed),
    (.disconnected(reason: ""), .transportClosed),
    (.serviceDiscoveryFailed("timeout"), .connectionFailed("service discovery failed: timeout")),
    (.serviceNotFound(uuid: "FEBE"), .connectionFailed("BMAP service FEBE not found")),
    (
      .characteristicDiscoveryFailed("timeout"),
      .connectionFailed("characteristic discovery failed: timeout")
    ),
    (
      .characteristicUnavailable("missing secure"),
      .connectionFailed("no usable BMAP characteristic: missing secure")
    ),
    (
      .notificationsFailed(uuid: "C65B", reason: "denied"),
      .connectionFailed("enabling notifications on C65B failed: denied")
    ),
    (.writeFailed("att error"), .connectionFailed("write failed: att error")),
    (.notReady, .connectionFailed("Bluetooth link was not ready")),
    (
      .oversizedData(actual: 30, maximum: 20),
      .connectionFailed("cannot send 30 bytes; the BLE framing limit is 20 bytes per packet")
    ),
    (.malformedData("bad header"), .connectionFailed("malformed data: bad header")),
    (.closed, .transportClosed),
  ]

  for (bleError, expected) in cases {
    let mapped = BLEConnectionMapping.map(bleError)
    #expect(mapped == expected, "mapping \(bleError)")
    #expect(!mapped.description.isEmpty)
  }
}

@Test func bleFactoryDoesNotCreateCentralUntilConnectIsRequested() {
  let counter = LockedCounter()
  let lazyFactory = BLEHeadphoneConnectionFactory(makeCentral: {
    counter.increment()
    return BmapBLECentral()
  })
  #expect(lazyFactory.hasCreatedCentral == false)
  #expect(counter.current == 0)

  // Default initializer is lazy too: no CBCentralManager/TCC prompt at launch.
  let defaultFactory = BLEHeadphoneConnectionFactory()
  #expect(defaultFactory.hasCreatedCentral == false)
}

@Test func bleLinkInfoMapsEveryRoleAndDiscoveryPathToLinkDiagnostics() {
  let peripheralID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
  let secureUUID = "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8"
  let unsecureUUID = "D417C028-9818-4354-99D1-2AC09D074591"

  for role in [BLECharacteristicRole.secure, .unsecure] {
    let uuid = role == .secure ? secureUUID : unsecureUUID
    for path in [
      BLEDiscoveryPath.cachedIdentifier,
      .connectedPeripheral,
      .serviceScan,
      .broadScan,
    ] {
      let info = BmapBLELinkInfo(
        peripheralIdentifier: peripheralID,
        advertisedName: "QC Ultra",
        characteristicRole: role,
        characteristicUUID: uuid,
        usesWriteWithoutResponse: true,
        rssi: -55,
        discoveryPath: path
      )
      let diagnostics = BLEConnectionMapping.diagnostics(from: info)
      #expect(diagnostics.transport == "ble")
      #expect(diagnostics.characteristicRole == role.rawValue)
      #expect(diagnostics.characteristicUUID == uuid)
      #expect(diagnostics.discoveryPath == path.rawValue)
      #expect(diagnostics.rssi == -55)
      #expect(diagnostics.peripheralIdentifier == peripheralID)
      #expect(diagnostics.advertisedName == "QC Ultra")
      #expect(diagnostics.characteristic == role.rawValue)
      // Diagnostics description stays identifier-free.
      #expect(!diagnostics.redactedDescription.contains(peripheralID.uuidString))
      #expect(!diagnostics.redactedDescription.contains("QC Ultra"))
    }
  }
}
