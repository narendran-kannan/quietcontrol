import Foundation

/// Validated BMAP request builders.
///
/// Callers pass typed values (mode indices, `EQBand`, `DeviceAddress`,
/// `SpatialAudioSetting`) so raw byte layout never leaks into UI code. Invalid
/// user/device values throw `BmapValidationError` (or a guard error) instead of
/// trapping.
public enum BmapRequests {
  // MARK: - Addresses

  public static let productIDAddress = BmapAddress(block: 0, function: 3)
  public static let firmwareAddress = BmapAddress(block: 0, function: 5)
  public static let eqAddress = BmapAddress(block: 1, function: 7)
  public static let batteryAddress = BmapAddress(block: 2, function: 2)
  public static let chargingAddress = BmapAddress(block: 2, function: 5)
  public static let hostConnectAddress = BmapAddress(block: 4, function: 1)
  public static let hostDisconnectAddress = BmapAddress(block: 4, function: 2)
  public static let hostListAddress = BmapAddress(block: 4, function: 4)
  public static let hostInfoAddress = BmapAddress(block: 4, function: 5)
  public static let pairingAddress = BmapAddress(block: 4, function: 8)
  public static let localAddressAddress = BmapAddress(block: 4, function: 9)
  public static let routeSourceAddress = BmapAddress(block: 4, function: 12)
  /// `4.14` is referenced by community/third-party logs as "Audio Sources
  /// Metadata" but its payload/role is undocumented/unverified. It is exposed
  /// only for explicit read-only hardware probing; the app does not depend on
  /// it or send it.
  public static let audioSourcesMetadataAddress = BmapAddress(block: 4, function: 14)
  public static let activeSourceAddress = BmapAddress(block: 5, function: 1)
  /// AudioManagement `5.6` now-playing metadata (QC-23; wire layout is an
  /// unverified simulator approximation — see `docs/SMART_EQ.md`).
  public static let nowPlayingAddress = BmapAddress(block: 5, function: 6)
  public static let spatialGen1Address = BmapAddress(block: 5, function: 15)
  public static let currentModeAddress = BmapAddress(block: 31, function: 3)
  public static let modeConfigAddress = BmapAddress(block: 31, function: 6)
  public static let liveSettingsAddress = BmapAddress(block: 31, function: 10)

  private static func get(_ address: BmapAddress, payload: [UInt8] = []) -> BmapPacket {
    BmapPacket(
      block: address.block,
      function: address.function,
      operator: .get,
      payload: payload
    )
  }

  // MARK: - GET requests

  public static func getProductID() -> BmapPacket {
    get(productIDAddress)
  }

  public static func getFirmware() -> BmapPacket {
    get(firmwareAddress)
  }

  public static func getFirmwareVersion() -> BmapPacket {
    getFirmware()
  }

  public static func getBattery() -> BmapPacket {
    get(batteryAddress)
  }

  public static func getCurrentMode() -> BmapPacket {
    get(currentModeAddress)
  }

  public static func getListeningMode() -> BmapPacket {
    getCurrentMode()
  }

  /// `31.6` GET with a validated saved mode index (`0...10`).
  public static func getModeConfig(index: UInt8) throws -> BmapPacket {
    let validated = try BmapValidation.validateModeIndex(index)
    return get(modeConfigAddress, payload: [validated])
  }

  /// `31.10` live-settings GET. Writes are only available through
  /// `AudioModesSettingsWriteGuard` or the explicitly unsafe builder below.
  public static func getLiveSettings() -> BmapPacket {
    get(liveSettingsAddress)
  }

  public static func getAudioModesSettings() -> BmapPacket {
    getLiveSettings()
  }

  /// `5.15` Gen 1 spatial-audio GET.
  public static func getSpatialGen1() -> BmapPacket {
    get(spatialGen1Address)
  }

  public static func getEQ() -> BmapPacket {
    get(eqAddress)
  }

  public static func getHosts() -> BmapPacket {
    get(hostListAddress)
  }

  public static func getHostList() -> BmapPacket {
    getHosts()
  }

  /// `4.5` GET host metadata for a validated 6-byte address.
  public static func getHostInfo(address: DeviceAddress) -> BmapPacket {
    get(hostInfoAddress, payload: address.bytes)
  }

  public static func getLocalAddress() -> BmapPacket {
    get(localAddressAddress)
  }

  public static func getActiveSource() -> BmapPacket {
    get(activeSourceAddress)
  }

  /// `5.6` GET fallback title probe (unused by the app by default; the
  /// simulator returns the title attribute for this synthetic layout).
  public static func getNowPlayingTitle() -> BmapPacket {
    get(nowPlayingAddress)
  }

  /// `5.6` START `[0]` read-only enumeration request. The device answers with
  /// a stream of `STATUS` attribute records (or `ERROR Runtime` when nothing is
  /// playing on firmware that models that way).
  public static func startNowPlaying() -> BmapPacket {
    BmapPacket(
      block: nowPlayingAddress.block,
      function: nowPlayingAddress.function,
      operator: .start,
      payload: [0]
    )
  }

  /// Read-only `4.14` probe request for manual hardware investigation only.
  /// No payload semantics are assumed and production code must not depend on
  /// the response.
  public static func getAudioSourcesMetadataReadOnlyProbe() -> BmapPacket {
    get(audioSourcesMetadataAddress)
  }

  public static func getPairingState() -> BmapPacket {
    get(pairingAddress)
  }

  public static func getCharging() -> BmapPacket {
    get(chargingAddress)
  }

  // MARK: - Listening mode START

  /// `31.3` START `[mode_index, announce]`.
  ///
  /// Saved preset indices are `0...10`. `0xFF` means live-modified/unknown and
  /// is deliberately rejected as a writable mode.
  public static func startMode(index: UInt8, announce: UInt8) throws -> BmapPacket {
    let validatedIndex = try BmapValidation.validateModeIndex(index)
    let validatedAnnounce = try BmapValidation.validateAnnounce(announce)
    return BmapPacket(
      block: currentModeAddress.block,
      function: currentModeAddress.function,
      operator: .start,
      payload: [validatedIndex, validatedAnnounce]
    )
  }

  public static func startMode(index: UInt8, announce: Bool = false) throws -> BmapPacket {
    try startMode(index: index, announce: announce ? 1 : 0)
  }

  public static func startListeningMode(index: UInt8, announce: Bool = false) throws -> BmapPacket {
    try startMode(index: index, announce: announce)
  }

  // MARK: - EQ SETGET

  /// `1.7` SETGET `[signed_value, band]` with −10…+10 validation.
  public static func setGetEQ(value: Int, band: EQBand) throws -> BmapPacket {
    let signed = try BmapValidation.validateEQValue(value)
    return BmapPacket(
      block: eqAddress.block,
      function: eqAddress.function,
      operator: .setGet,
      payload: [UInt8(bitPattern: signed), band.rawValue]
    )
  }

  public static func setGetEQ(value: Int, band: UInt8) throws -> BmapPacket {
    let validatedBand = try BmapValidation.validateEQBand(band)
    return try setGetEQ(value: value, band: validatedBand)
  }

  // MARK: - Pairing START

  /// `4.8` START `[1]` to enter pairing, `[0]` to cancel.
  public static func setPairing(_ enabled: Bool) -> BmapPacket {
    BmapPacket(
      block: pairingAddress.block,
      function: pairingAddress.function,
      operator: .start,
      payload: [enabled ? 1 : 0]
    )
  }

  public static func startPairing() -> BmapPacket {
    setPairing(true)
  }

  public static func cancelPairing() -> BmapPacket {
    setPairing(false)
  }

  // MARK: - Host connect / disconnect / route

  /// `4.1` START `[0x00, addr×6]` to connect a remembered host.
  /// The device typically answers PROCESSING; poll `4.5` for the linked bit.
  public static func startHostConnect(address: DeviceAddress) -> BmapPacket {
    BmapPacket(
      block: hostConnectAddress.block,
      function: hostConnectAddress.function,
      operator: .start,
      payload: [0x00] + address.bytes
    )
  }

  /// `4.2` START `[addr×6]` to disconnect a host (PROCESSING-only).
  public static func startHostDisconnect(address: DeviceAddress) -> BmapPacket {
    BmapPacket(
      block: hostDisconnectAddress.block,
      function: hostDisconnectAddress.function,
      operator: .start,
      payload: address.bytes
    )
  }

  /// `4.12` START `[0x82, addr×6]` to route audio to a host.
  ///
  /// Capability-gated: some firmware answers `FuncNotSupported`; callers must
  /// fall back to explicit connect/disconnect flows.
  public static func startRouteSource(address: DeviceAddress) -> BmapPacket {
    BmapPacket(
      block: routeSourceAddress.block,
      function: routeSourceAddress.function,
      operator: .start,
      payload: [0x82] + address.bytes
    )
  }

  public static func connectHost(address: DeviceAddress) -> BmapPacket {
    startHostConnect(address: address)
  }

  public static func disconnectHost(address: DeviceAddress) -> BmapPacket {
    startHostDisconnect(address: address)
  }

  public static func routeSource(address: DeviceAddress) -> BmapPacket {
    startRouteSource(address: address)
  }

  // MARK: - Spatial Gen 1 SETGET

  /// `5.15` SETGET `[spatial]` for Gen 1 devices, validating 0/1/2.
  public static func setGetSpatialGen1(_ setting: SpatialAudioSetting) throws -> BmapPacket {
    let validated = try BmapValidation.validateSpatial(setting)
    let packet = BmapPacket(
      block: spatialGen1Address.block,
      function: spatialGen1Address.function,
      operator: .setGet,
      payload: [validated.rawValue]
    )
    // Sanity-check through the five-byte tuple validator used by the write path.
    _ = try Gen1SpatialValidator.validate(encodedBytes: try packet.encoded())
    return packet
  }

  public static func setGetSpatialGen1(rawValue: UInt8) throws -> BmapPacket {
    let setting = try BmapValidation.validateSpatial(rawValue: rawValue)
    return try setGetSpatialGen1(setting)
  }

  // MARK: - Live settings 31.10

  /// Guarded `31.10` SETGET. Delegates to `AudioModesSettingsWriteGuard`.
  public static func setGetLiveSettings(
    original: AudioModesSettings,
    target: AudioModesSettings,
    immersionActive: Bool
  ) throws -> BmapPacket {
    try AudioModesSettingsWriteGuard.setGetRequest(
      original: original,
      target: target,
      immersionActive: immersionActive
    )
  }

  /// Explicitly **unsafe** `31.10` SETGET builder.
  ///
  /// Hazard: writing `31.10` while a preset is active can detach the mode
  /// (`31.3` becomes `0xFF`) and leave ANC off. Production code must use
  /// `AudioModesSettingsWriteGuard` / `setGetLiveSettings(original:target:immersionActive:)`.
  /// This API exists only for explicit unsafe overrides and tests. It still
  /// rejects unsupported spatial values and non-five-byte tuples via its typed
  /// input model.
  public static func unsafeSetGetLiveSettings(_ settings: AudioModesSettings) throws -> BmapPacket {
    _ = try BmapValidation.validateSpatial(settings.spatial)
    let payload = settings.payload
    guard payload.count == AudioModesSettings.payloadLength else {
      throw BmapValidationError.invalidPayloadLength(
        field: "audio modes settings",
        expected: AudioModesSettings.payloadLength,
        actual: payload.count
      )
    }
    return BmapPacket(
      block: liveSettingsAddress.block,
      function: liveSettingsAddress.function,
      operator: .setGet,
      payload: payload
    )
  }
}

/// Alternative name for callers that prefer builder terminology.
public typealias BmapRequestBuilder = BmapRequests
