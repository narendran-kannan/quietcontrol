import Foundation
import Testing
import BmapCore

@testable import BmapBLE

private let secureUUID = BmapBLE.secureCharacteristicUUID
private let unsecureUUID = BmapBLE.unsecureCharacteristicUUID

@Test func bmapBLERecordsServiceAndCharacteristicUUIDs() {
  #expect(BmapBLE.version == "0.1.0")
  #expect(BmapBLE.bmapServiceUUID == "0000FEBE-0000-1000-8000-00805F9B34FB")
  #expect(BmapBLE.secureCharacteristicUUID == "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8")
  #expect(BmapBLE.unsecureCharacteristicUUID == "D417C028-9818-4354-99D1-2AC09D074591")
}

// MARK: - Characteristic selection

@Test func characteristicSelectionPrefersSecureOverListedUnsecure() {
  let descriptors = [
    BLECharacteristicDescriptor(
      uuid: unsecureUUID, hasNotify: true, hasWriteWithoutResponse: true),
    BLECharacteristicDescriptor(
      uuid: secureUUID, hasNotify: true, hasWriteWithoutResponse: true),
  ]
  let candidates = BLECharacteristicSelector.rankedCandidates(
    from: descriptors, preference: .auto)
  #expect(
    candidates == [
      BLECharacteristicCandidate(
        role: .secure, uuid: secureUUID, usesWriteWithoutResponse: true),
      BLECharacteristicCandidate(
        role: .unsecure, uuid: unsecureUUID, usesWriteWithoutResponse: true),
    ])
}

@Test func characteristicSelectionFallsBackToUnsecureWhenSecureMissingOrUnusable() {
  let missingSecure = [
    BLECharacteristicDescriptor(
      uuid: unsecureUUID, hasNotify: true, hasWriteWithoutResponse: true)
  ]
  #expect(
    BLECharacteristicSelector.rankedCandidates(from: missingSecure, preference: .auto)
      == [
        BLECharacteristicCandidate(
          role: .unsecure, uuid: unsecureUUID, usesWriteWithoutResponse: true)
      ])

  let unusableSecureCases = [
    BLECharacteristicDescriptor(
      uuid: secureUUID, hasNotify: false, hasWriteWithoutResponse: true),
    BLECharacteristicDescriptor(
      uuid: secureUUID, hasNotify: true, hasWriteWithoutResponse: false),
    BLECharacteristicDescriptor(
      uuid: secureUUID, hasNotify: false, hasWriteWithoutResponse: false, hasWrite: true),
  ]
  for secureDescriptor in unusableSecureCases {
    #expect(!secureDescriptor.isUsable)
    let descriptors = [
      secureDescriptor,
      BLECharacteristicDescriptor(
        uuid: unsecureUUID, hasNotify: true, hasWriteWithoutResponse: true),
    ]
    let roles = BLECharacteristicSelector.rankedCandidates(
      from: descriptors, preference: .auto
    ).map(\.role)
    #expect(roles == [.unsecure])
  }
}

@Test func characteristicSelectionHonorsExplicitPreferenceAndReportsNone() {
  let both = [
    BLECharacteristicDescriptor(
      uuid: secureUUID, hasNotify: true, hasWriteWithoutResponse: true),
    BLECharacteristicDescriptor(
      uuid: unsecureUUID, hasNotify: true, hasWriteWithoutResponse: true),
  ]
  #expect(
    BLECharacteristicSelector.rankedCandidates(from: both, preference: .secure).map(\.role)
      == [.secure])
  #expect(
    BLECharacteristicSelector.rankedCandidates(from: both, preference: .unsecure).map(\.role)
      == [.unsecure])

  let onlyUnsecure = [
    BLECharacteristicDescriptor(
      uuid: unsecureUUID, hasNotify: true, hasWriteWithoutResponse: true)
  ]
  #expect(
    BLECharacteristicSelector.rankedCandidates(from: onlyUnsecure, preference: .secure)
      .isEmpty)
  #expect(
    BLECharacteristicSelector.rankedCandidates(from: [], preference: .auto).isEmpty)

  // Matching is case-insensitive for UUID strings.
  let lowercase = [
    BLECharacteristicDescriptor(
      uuid: secureUUID.lowercased(), hasNotify: true, hasWriteWithoutResponse: true)
  ]
  #expect(
    BLECharacteristicSelector.rankedCandidates(from: lowercase, preference: .auto).map(\.role)
      == [.secure])
}

// MARK: - Errors and adapter state reduction

@Test func adapterStateReducesToWaitReadyOrActionableFailure() {
  #expect(BLEAdapterDecision.decision(for: .unknown) == .wait)
  #expect(BLEAdapterDecision.decision(for: .resetting) == .wait)
  #expect(BLEAdapterDecision.decision(for: .poweredOn) == .ready)
  #expect(BLEAdapterDecision.decision(for: .poweredOff) == .fail(.poweredOff))
  #expect(BLEAdapterDecision.decision(for: .unauthorized) == .fail(.unauthorized))
  #expect(BLEAdapterDecision.decision(for: .unsupported) == .fail(.unsupported))
}

@Test func everyBLEErrorHasUserFacingDescriptionAndRecoveryHint() {
  let errors: [BLEError] = [
    .poweredOff,
    .unauthorized,
    .unsupported,
    .bluetoothUnavailable("resetting"),
    .peripheralNotFound(serviceUUID: "FEBE"),
    .timeout(operation: "connect", seconds: 15),
    .cancelled,
    .connectionInProgress,
    .connectionFailed("peer disappeared"),
    .disconnected(reason: nil),
    .disconnected(reason: "signal lost"),
    .serviceDiscoveryFailed("timeout"),
    .serviceNotFound(uuid: "FEBE"),
    .characteristicDiscoveryFailed("timeout"),
    .characteristicUnavailable("secure missing"),
    .notificationsFailed(uuid: secureUUID, reason: "encryption required"),
    .writeFailed("not connected"),
    .notReady,
    .closed,
    .oversizedData(actual: 305, maximum: 304),
    .malformedData("bad segment"),
  ]
  for error in errors {
    #expect(error.errorDescription?.isEmpty == false)
    #expect(error.recoverySuggestion?.isEmpty == false)
    #expect(error.description.contains(error.errorDescription ?? ""))
  }
  #expect(BLEError.poweredOff.recoverySuggestion?.contains("System Settings") == true)
  #expect(BLEError.unauthorized.recoverySuggestion?.contains("Privacy & Security") == true)
  #expect(BLEError.timeout(operation: "connect", seconds: 2).description.contains("2.0s"))
}

// MARK: - Framing integration

@Test func outboundFramerSplitsSegmentsInOrderWithoutExtraFramingByte() throws {
  let packet: [UInt8] = [0x02, 0x02, 0x01, 0x00]
  #expect(try BLEOutboundFramer.segments(for: packet) == [[0x00, 0x02, 0x02, 0x01, 0x00]])
  #expect(try BLEOutboundFramer.segments(for: []) == [[0x00]])

  let payload = Array(repeating: UInt8(0xAA), count: 36)
  let longPacket: [UInt8] = [0x02, 0x02, 0x03, 0x24] + payload
  let segments = try BLEOutboundFramer.segments(for: longPacket)
  #expect(segments.count == 3)
  #expect(segments.map(\.first) == [0x20, 0x21, 0x22])
  #expect(segments[0].count == 20)
  #expect(segments[1].count == 20)
  #expect(segments[2].count == 3)
  #expect(segments.flatMap { Array($0.dropFirst()) } == longPacket)
}

@Test func outboundFramerBubblesOversizedPacketError() throws {
  let oversized = Array(repeating: UInt8(0), count: LESegmenter.maximumPacketBytes + 1)
  #expect(throws: BLEError.oversizedData(actual: 305, maximum: 304)) {
    try BLEOutboundFramer.segments(for: oversized)
  }
  let maximum = try BLEOutboundFramer.segments(
    for: Array(repeating: UInt8(0), count: LESegmenter.maximumPacketBytes))
  #expect(maximum.count == LESegmenter.maxSegments)
}

@Test func inboundFramerReassemblesMultiSegmentAndSequentialPackets() {
  let payload = Array(repeating: UInt8(0x3C), count: 24)
  let packet: [UInt8] = [0x02, 0x02, 0x03, 0x18] + payload
  let segments = LESegmenter.split(packet)
  #expect(segments.count == 2)

  var framer = BLEInboundFramer()
  #expect(framer.feed(segments[0]) == [])
  #expect(framer.feed(segments[1]) == [.packet(packet)])

  let single: [UInt8] = [0x00, 0x03, 0x03, 0x01, 0x01]
  #expect(framer.feed([0x00] + single) == [.packet(single)])
  #expect(framer.feed([0x00]) == [.packet([])])
}

@Test func inboundFramerToleratesMalformedAndHostileSegmentsAndRecovers() {
  var framer = BLEInboundFramer()
  #expect(framer.feed([]) == [.malformed(.emptySegment)])
  #expect(
    framer.feed([0x00] + Array(repeating: UInt8(0), count: 20))
      == [.malformed(.segmentPayloadTooLong(actual: 20, maximum: 19))])
  #expect(
    framer.feed([0x01, 0xAA])
      == [.malformed(.indexOutOfRange(index: 1, lastIndex: 0))])

  // Start a 2-segment packet, then feed an inconsistent last-index.
  #expect(framer.feed([0x10, 0xAA]) == [])
  #expect(
    framer.feed([0x20, 0xBB])
      == [.malformed(.inconsistentLastIndex(expected: 1, got: 2))])

  // Malformed input does not poison subsequent valid packets.
  let valid: [UInt8] = [0x00, 0x03, 0x03, 0x01, 0x02]
  #expect(framer.feed([0x00] + valid) == [.packet(valid)])

  // Arbitrary hostile bytes never trap and bounded state stays bounded.
  var hostile = BLEInboundFramer()
  for value in 0...255 {
    _ = hostile.feed([UInt8(value), 0xFF, 0xFF, 0xFF])
    #expect(hostile.bufferedSegmentCount <= LESegmenter.maxSegments)
  }
  #expect(hostile.feed([0x00] + valid) == [.packet(valid)])
}

// MARK: - Connect lifecycle timeout/cancel semantics

@Test func connectLifecycleTimeoutThenCancelCleansUpExactlyOnce() {
  var scanning = BLEConnectLifecycle()
  #expect(scanning.phase == .waitingForBluetooth)
  #expect(scanning.isActive)
  scanning.setPhase(.scanningService)
  scanning.setScanActive(true)

  // Timeout during scan: stop scanning, nothing to cancel yet.
  let timeoutPlan = scanning.abort()
  #expect(timeoutPlan == BLECleanupActions(stopScan: true))
  #expect(scanning.phase == .finished)
  #expect(!scanning.isActive)

  // A cancellation racing after the timeout must not repeat cleanup.
  #expect(scanning.abort() == nil)
  scanning.setPhase(.ready)
  scanning.setScanActive(true)
  #expect(scanning.phase == .finished)
  #expect(scanning.scanActive == false)

  var connecting = BLEConnectLifecycle()
  connecting.setPhase(.connecting)
  connecting.setPeripheralDelegateAttached(true)
  connecting.setConnectionInUse(true)

  // Cancellation mid-connect: detach delegate and cancel the connection.
  let cancelPlan = connecting.abort()
  #expect(
    cancelPlan
      == BLECleanupActions(removePeripheralDelegate: true, cancelPeripheralConnection: true))
  #expect(connecting.abort() == nil)
}

@Test func connectLifecycleReadyStopsScanButKeepsPeripheral() {
  var lifecycle = BLEConnectLifecycle()
  lifecycle.setPhase(.enablingNotifications)
  lifecycle.setScanActive(true)
  lifecycle.setPeripheralDelegateAttached(true)
  lifecycle.setConnectionInUse(true)

  let readyPlan = lifecycle.finishReady()
  #expect(readyPlan == BLECleanupActions(stopScan: true))
  #expect(readyPlan.cancelPeripheralConnection == false)
  #expect(readyPlan.removePeripheralDelegate == false)
  #expect(!lifecycle.isActive)
  #expect(lifecycle.phase == .ready)
  #expect(lifecycle.abort() == nil)
}

// MARK: - Broad-scan advertisement matching

@Test func advertisementMatcherFindsBoseByCompanyIDOrNameWithoutRelyingOnName() {
  #expect(BLEAdvertisementMatcher.matchesBoseManufacturerData([0x9E, 0x00, 0x01]))
  #expect(!BLEAdvertisementMatcher.matchesBoseManufacturerData([0x00, 0x9E]))
  #expect(!BLEAdvertisementMatcher.matchesBoseManufacturerData([0x9E]))
  #expect(!BLEAdvertisementMatcher.matchesBoseManufacturerData(nil))

  #expect(
    BLEAdvertisementMatcher.matchesBose(
      manufacturerData: [0x9E, 0x00], advertisedName: "Living Room", peripheralName: nil))
  #expect(
    BLEAdvertisementMatcher.matchesBose(
      manufacturerData: nil, advertisedName: "Bose QC Ultra", peripheralName: nil))
  #expect(
    BLEAdvertisementMatcher.matchesBose(
      manufacturerData: nil, advertisedName: nil, peripheralName: "QuietComfort Ultra"))
  #expect(
    BLEAdvertisementMatcher.matchesBose(
      manufacturerData: nil, advertisedName: "My QC Ultra", peripheralName: nil))
  #expect(
    !BLEAdvertisementMatcher.matchesBose(
      manufacturerData: [0x34, 0x12], advertisedName: "Living Room", peripheralName: "Renamed"))
  #expect(
    !BLEAdvertisementMatcher.matchesBose(
      manufacturerData: nil, advertisedName: nil, peripheralName: nil))
}
