import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

// MARK: - Identity, battery, charging

@Test func productIDAndFirmwareRoundTripForModelPresets() async throws {
  let cases: [(VirtualHeadphoneState, UInt16, ProductModel, String)] = [
    (.qcUltraGen1, 0x4066, .qcUltraGen1, "1.6.7+virtual"),
    (.qcUltraGen2, 0x4082, .qcUltraGen2, "2.0.1+virtual"),
    (.qcUltraEarbuds2, 0x4062, .qcUltraEarbuds2, "1.2.0+virtual"),
    (VirtualHeadphoneState.preset(productID: 0x1234), 0x1234, .unknown(0x1234), "0.0.0+virtual"),
  ]

  for (state, expectedID, expectedModel, expectedFirmware) in cases {
    let harness = VirtualHarness.make(state: state)

    let productResponse = try await harness.link.request(
      BmapRequests.getProductID(), expecting: .status)
    let product = try ProductID(payload: productResponse.payload)
    #expect(product.value == expectedID)
    #expect(product.model == expectedModel)
    #expect(product.variant == state.variant)

    let firmwareResponse = try await harness.link.request(
      BmapRequests.getFirmware(), expecting: .status)
    let firmware = try FirmwareVersion(payload: firmwareResponse.payload)
    #expect(firmware.string == expectedFirmware)

    await harness.stop()
  }
}

@Test func wireLogRecordsSentAndEmittedBytesAndResets() async throws {
  let harness = VirtualHarness.make()
  let request = BmapRequests.getBattery()
  let response = try await harness.link.request(request, expecting: .status)
  #expect(response.payload == [80, 0x00, 0x78, 0x00])

  #expect(await harness.headphone.sentBytes() == [[0x02, 0x02, 0x01, 0x00]])
  #expect(await harness.headphone.sentPackets() == [request])
  #expect(
    await harness.headphone.emittedBytes()
      == [[0x02, 0x02, 0x03, 0x04, 0x50, 0x00, 0x78, 0x00]])

  let log = await harness.headphone.wireLog()
  #expect(log.map(\.direction) == [.sent, .emitted])
  #expect(log[0].packets == [request])
  #expect(log[1].packets.first?.operator == .status)
  #expect(log[0].timestampNanos == 0)
  #expect(log[1].timestampNanos == 0)

  await harness.headphone.clearWireLog()
  #expect(await harness.headphone.wireLog().isEmpty)

  await harness.headphone.updateState { $0.isCharging = true }
  let charging = try await harness.link.request(BmapRequests.getCharging(), expecting: .status)
  #expect(charging.payload == [1])

  await harness.headphone.reset()
  #expect(await harness.headphone.wireLog().isEmpty)
  #expect(await harness.headphone.currentState().isCharging == false)
  #expect(await harness.headphone.currentState() == VirtualHeadphoneState.qcUltraGen1)

  await harness.stop()
}

@Test func batteryMultiComponentUnknownsAndChargingRoundTrip() async throws {
  var state = VirtualHeadphoneState.qcUltraEarbuds2
  state.batteryRecords = [
    BatteryRecord(percent: 80, minutesRemaining: 120, component: 1),
    BatteryRecord(percent: 45, minutesRemaining: nil, component: 2),
    BatteryRecord(percent: 0xFF, minutesRemaining: nil, component: 3),
    BatteryRecord(percent: 60, minutesRemaining: 60, component: 4),
  ]
  state.isCharging = true
  let harness = VirtualHarness.make(state: state)

  let batteryResponse = try await harness.link.request(BmapRequests.getBattery(), expecting: .status)
  let records = try BatteryRecord.decode(batteryResponse.payload)
  #expect(records == state.batteryRecords)
  #expect(records[2].isPercentUnknown)
  #expect(records[1].isTimeUnknown)

  let chargingResponse = try await harness.link.request(BmapRequests.getCharging(), expecting: .status)
  let charging = try ChargingState(payload: chargingResponse.payload)
  #expect(charging.isCharging)

  await harness.stop()
}

// MARK: - Listening modes and mode configs

@Test func listeningModeGetStartProcessingResultAndLiveModified() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.behavior.modeSwitchSendsProcessing = true
  let harness = VirtualHarness.make(state: state)

  let initial = try ListeningModeState.decode(
    try await harness.link.request(BmapRequests.getCurrentMode(), expecting: .status).payload)
  #expect(initial == .quiet)

  let start = try BmapRequests.startMode(index: 2)
  let result = try await harness.link.request(start, expecting: .result)
  #expect(result.operator == .result)
  #expect(result.payload == [2])

  let after = try ListeningModeState.decode(
    try await harness.link.request(BmapRequests.getCurrentMode(), expecting: .status).payload)
  #expect(after == .immersion)

  let emitted = await harness.headphone.emittedPackets()
  #expect(emitted.contains { packets in
    packets.first?.operator == .processing && packets.first?.address == BmapRequests.currentModeAddress
  })
  #expect(emitted.contains { packets in
    packets.first?.operator == .result && packets.first?.payload == [2]
  })

  await harness.headphone.updateState { $0.currentMode = 0xFF }
  let live = try ListeningModeState.decode(
    try await harness.link.request(BmapRequests.getCurrentMode(), expecting: .status).payload)
  #expect(live == .liveModified)
  #expect(live.isLiveModified)
  #expect(!live.isSavedPreset)

  await harness.headphone.updateState {
    $0.behavior.modeSwitchSendsProcessing = false
    $0.currentMode = 0
  }
  let resultOnly = try await harness.link.request(
    try BmapRequests.startMode(index: 1), expecting: .result)
  #expect(resultOnly.payload == [1])

  let invalid = BmapPacket(
    block: 31, function: 3, operator: .start, payload: [0xFF, 0x00])
  await expectProtocolErrorCode(.invalidData) {
    _ = try await harness.link.request(invalid, expecting: .result)
  }

  await harness.stop()
}

@Test func modeConfigGetDecodes48ByteRecordAndValidatesIndex() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.modeConfigs[4] = VirtualModeConfig(
    name: "Synthetic Commute",
    cnc: 2,
    autoCNC: 0,
    spatial: .still,
    reserved45: 0xAA,
    windBlock: 3,
    anc: 1
  )
  let harness = VirtualHarness.make(state: state)

  let response = try await harness.link.request(
    try BmapRequests.getModeConfig(index: 4), expecting: .status)
  #expect(response.payload.count == 48)
  let config = try ModeConfig(payload: response.payload)
  #expect(config.name == "Synthetic Commute")
  #expect(config.cnc == 2)
  #expect(config.autoCNC == 0)
  #expect(config.spatial == .still)
  #expect(config.windBlock == 3)
  #expect(config.anc == 1)
  #expect(config.reserved45 == 0xAA)

  let outOfRange = BmapPacket(block: 31, function: 6, operator: .get, payload: [0x0B])
  await expectProtocolErrorCode(.invalidData) {
    _ = try await harness.link.request(outOfRange, expecting: .status)
  }

  await harness.headphone.updateState { $0.capabilities.modeConfigSupported = false }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(
      try BmapRequests.getModeConfig(index: 0), expecting: .status)
  }

  await harness.stop()
}

// MARK: - EQ

@Test func eqGetSignedSetGetApplyEchoAndIgnoredWriteMismatch() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.eqLevels = [-3, 0, 7]
  let harness = VirtualHarness.make(state: state)

  let initial = try EQProfile(
    payload: try await harness.link.request(BmapRequests.getEQ(), expecting: .status).payload)
  #expect(initial[.bass]?.current == -3)
  #expect(initial[.bass]?.min == -10)
  #expect(initial[.bass]?.max == 10)
  #expect(initial[.mid]?.current == 0)
  #expect(initial[.treble]?.current == 7)

  let setBass = try BmapRequests.setGetEQ(value: -7, band: .bass)
  let echo = try await harness.link.request(setBass, expecting: .setGet(echo: setBass.payload))
  #expect(echo.payload == [0xF9, 0x00])

  let updated = try EQProfile(
    payload: try await harness.link.request(BmapRequests.getEQ(), expecting: .status).payload)
  #expect(updated[.bass]?.current == -7)

  // One-shot ignore-write fault: echo old value unchanged -> BmapLink unconfirmed.
  await harness.headphone.injectFault(.ignoreWrite, for: BmapRequests.eqAddress, op: .setGet)
  let ignoredMid = try BmapRequests.setGetEQ(value: 5, band: .mid)
  await expectVirtualLinkError({
    _ = try await harness.link.request(ignoredMid, expecting: .setGet(echo: ignoredMid.payload))
  }) { error in
    if case .unconfirmed(_, let expected, let actual) = error {
      return expected == [5, 1] && actual == [0, 1]
    }
    return false
  }

  // Persistent ignored-write configuration: echo old treble value.
  await harness.headphone.updateState { $0.behavior.ignoredWriteAddresses.insert(BmapRequests.eqAddress) }
  let ignoredTreble = try BmapRequests.setGetEQ(value: 4, band: .treble)
  await expectVirtualLinkError({
    _ = try await harness.link.request(
      ignoredTreble, expecting: .setGet(echo: ignoredTreble.payload))
  }) { error in
    if case .unconfirmed(_, let expected, let actual) = error {
      return expected == [4, 2] && actual == [7, 2]
    }
    return false
  }

  let stillOld = try EQProfile(
    payload: try await harness.link.request(BmapRequests.getEQ(), expecting: .status).payload)
  #expect(stillOld[.mid]?.current == 0)
  #expect(stillOld[.treble]?.current == 7)

  await harness.stop()
}

// MARK: - Immersive Audio

@Test func gen1SpatialGetSetGetValidationIgnoredAndUnsupportedPaths() async throws {
  var state = VirtualHeadphoneState.qcUltraGen1
  state.immersive.gen1Spatial = .still
  let harness = VirtualHarness.make(state: state)

  let initial = try SpatialAudioSetting.decode(
    payload: try await harness.link.request(BmapRequests.getSpatialGen1(), expecting: .status).payload)
  #expect(initial == .still)

  let setMotion = try BmapRequests.setGetSpatialGen1(.motion)
  let echo = try await harness.link.request(
    setMotion, expecting: .setGet(echo: setMotion.payload))
  #expect(echo.payload == [2])
  #expect(
    try SpatialAudioSetting.decode(
      payload: try await harness.link.request(BmapRequests.getSpatialGen1(), expecting: .status)
        .payload) == .motion)

  let invalid = BmapPacket(block: 5, function: 15, operator: .setGet, payload: [3])
  await expectProtocolErrorCode(.invalidData) {
    _ = try await harness.link.request(invalid, expecting: .setGet(echo: [3]))
  }

  await harness.headphone.updateState { $0.immersive.ignoreGen1SpatialWrites = true }
  let ignored = try BmapRequests.setGetSpatialGen1(.still)
  await expectVirtualLinkError({
    _ = try await harness.link.request(ignored, expecting: .setGet(echo: ignored.payload))
  }) { error in
    if case .unconfirmed(_, let expected, let actual) = error {
      return expected == [1] && actual == [2]
    }
    return false
  }

  // Remove the 5.15 path -> FuncNotSupported instead of falling back.
  await harness.headphone.updateState {
    $0.immersive.ignoreGen1SpatialWrites = false
    $0.capabilities.immersivePaths = [.liveSettings31_10]
  }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getSpatialGen1(), expecting: .status)
  }

  await harness.stop()
}

@Test func gen2LiveSettingsGetSetGetSafetyMutationsAndModeDetach() async throws {
  var state = VirtualHeadphoneState.qcUltraGen2
  state.currentMode = 2
  state.immersive.liveSettings = try AudioModesSettings(payload: [3, 0, 1, 0, 1])
  let harness = VirtualHarness.make(state: state)

  let getResponse = try await harness.link.request(BmapRequests.getLiveSettings(), expecting: .status)
  let original = try AudioModesSettings(payload: getResponse.payload)
  #expect(original.payload == [3, 0, 1, 0, 1])
  #expect(original.spatial == .still)

  let target = try original.replacingSpatial(.motion)
  let request = try BmapRequests.setGetLiveSettings(
    original: original, target: target, immersionActive: true)
  let echo = try await harness.link.request(request, expecting: .setGet(echo: request.payload))
  #expect(echo.payload == [3, 0, 2, 0, 1])

  let readBack = try AudioModesSettings(
    payload: try await harness.link.request(BmapRequests.getLiveSettings(), expecting: .status).payload)
  #expect(readBack.spatial == .motion)
  #expect(readBack.cnc == 3)
  #expect(readBack.autoCNC == 0)
  #expect(readBack.windBlock == 0)
  #expect(readBack.anc == 1)

  // Ignored write echoes the old tuple unchanged.
  await harness.headphone.updateState { $0.immersive.ignoreLiveSettingsWrites = true }
  let ignoredTarget = try readBack.replacingSpatial(.still)
  let ignoredRequest = try BmapRequests.setGetLiveSettings(
    original: readBack, target: ignoredTarget, immersionActive: true)
  await expectVirtualLinkError({
    _ = try await harness.link.request(
      ignoredRequest, expecting: .setGet(echo: ignoredRequest.payload))
  }) { error in
    if case .unconfirmed(_, let expected, let actual) = error {
      return expected == [3, 0, 1, 0, 1] && actual == [3, 0, 2, 0, 1]
    }
    return false
  }

  // Protected byte mutation on write: firmware changes anc from 1 to 0.
  await harness.headphone.updateState {
    $0.immersive.ignoreLiveSettingsWrites = false
    $0.immersive.liveSettingsProtectedFieldMutationOnWrite = [4: 0]
  }
  let mutationRequest = ignoredRequest
  await expectVirtualLinkError({
    _ = try await harness.link.request(
      mutationRequest, expecting: .setGet(echo: mutationRequest.payload))
  }) { error in
    if case .unconfirmed(_, let expected, let actual) = error {
      return expected == [3, 0, 1, 0, 1] && actual == [3, 0, 1, 0, 0]
    }
    return false
  }
  let mutated = try AudioModesSettings(
    payload: try await harness.link.request(BmapRequests.getLiveSettings(), expecting: .status).payload)
  #expect(mutated.payload == [3, 0, 1, 0, 0])

  // Valid write that detaches the preset -> 31.3 reads 0xFF.
  await harness.headphone.updateState {
    $0.immersive.liveSettingsProtectedFieldMutationOnWrite = [:]
    $0.immersive.liveSettingsWriteSetsLiveModifiedMode = true
  }
  let detachTarget = try mutated.replacingSpatial(.motion)
  let detachRequest = try BmapRequests.setGetLiveSettings(
    original: mutated, target: detachTarget, immersionActive: true)
  _ = try await harness.link.request(detachRequest, expecting: .setGet(echo: detachRequest.payload))
  let modeResponse = try await harness.link.request(BmapRequests.getCurrentMode(), expecting: .status)
  #expect(try ListeningModeState.decode(modeResponse.payload) == .liveModified)

  // Unsupported spatial value rejected with InvalidData.
  let invalid = BmapPacket(
    block: 31, function: 10, operator: .setGet, payload: [3, 0, 3, 0, 1])
  await expectProtocolErrorCode(.invalidData) {
    _ = try await harness.link.request(invalid, expecting: .setGet(echo: invalid.payload))
  }

  // Disable the 31.10 path -> FuncNotSupported; no silent fallback.
  await harness.headphone.updateState { $0.capabilities.immersivePaths = [] }
  await expectProtocolErrorCode(.funcNotSupported) {
    _ = try await harness.link.request(BmapRequests.getLiveSettings(), expecting: .status)
  }

  await harness.stop()
}
