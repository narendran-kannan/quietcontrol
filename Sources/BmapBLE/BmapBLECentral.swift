import CoreBluetooth
import Foundation

/// Small thread-safe flag used to observe task cancellation before a queued
/// connect attempt starts running on the CoreBluetooth queue.
private final class LockedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  func set() {
    lock.lock()
    value = true
    lock.unlock()
  }

  var isSet: Bool {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
}

/// Mutable state for one in-flight connect attempt. Accessed only on the
/// central's dedicated CoreBluetooth queue.
private final class BLEConnectAttempt {
  let token: UUID
  let continuation: CheckedContinuation<BmapBLELink, Error>
  let preferredIdentifier: UUID?
  let timeoutSeconds: Double
  let preference: BLECharacteristicPreference
  var lifecycle = BLEConnectLifecycle()

  var timeoutItem: DispatchWorkItem?
  var fallbackItem: DispatchWorkItem?

  var peripheral: CBPeripheral?
  var advertisedName: String?
  var rssi: Int?
  var discoveryPath: BLEDiscoveryPath = .broadScan

  var service: CBService?
  var characteristics: [CBCharacteristic] = []
  var candidateQueue: [BLECharacteristicCandidate] = []
  var candidateIndex = 0
  var lastCandidateError: BLEError?
  var pendingLink: BmapBLELink?
  var pendingCharacteristic: CBCharacteristic?

  init(
    token: UUID,
    preferredIdentifier: UUID?,
    timeoutSeconds: Double,
    preference: BLECharacteristicPreference,
    continuation: CheckedContinuation<BmapBLELink, Error>
  ) {
    self.token = token
    self.preferredIdentifier = preferredIdentifier
    self.timeoutSeconds = timeoutSeconds
    self.preference = preference
    self.continuation = continuation
  }
}

/// Production CoreBluetooth central manager and link factory.
///
/// `connect` owns a single serialized attempt on a dedicated CoreBluetooth
/// queue. Discovery order:
/// 1. cached/known peripheral by preferred UUID (if provided);
/// 2. already-connected peripherals advertising the FEBE service;
/// 3. scan filtered by the service UUID;
/// 4. broad scan matched by Bose manufacturer data (company ID `0x009E`) or a
///    Bose-like name.
///
/// The filtered scan gets a bounded slice of the overall timeout so the broad
/// fallback still has time to run. All scan/connect cleanup is driven by
/// `BLEConnectLifecycle` and the attempt's token, so timeout, cancellation and
/// failure paths stop scanning and cancel an in-flight connection exactly once.
public final class BmapBLECentral: @unchecked Sendable {
  private let core: CentralCore

  public init(
    serviceUUID: String = BmapBLE.bmapServiceUUID,
    trace: (@Sendable (String) -> Void)? = nil
  ) {
    self.core = CentralCore(serviceUUIDString: serviceUUID, trace: trace)
  }

  /// Connects to a compatible headphone and returns a ready, notification-
  /// enabled `BmapBLELink`. The timeout covers the whole connect operation
  /// (Bluetooth readiness, discovery, connection, GATT setup and notify
  /// confirmation). Cancelling the calling task aborts cleanly.
  public func connect(
    prefer: UUID? = nil,
    timeout: Duration = Duration.seconds(15),
    characteristicPreference: BLECharacteristicPreference = .auto
  ) async throws -> BmapBLELink {
    let seconds = CentralCore.seconds(from: timeout)
    return try await core.connect(
      prefer: prefer,
      timeoutSeconds: seconds,
      preference: characteristicPreference
    )
  }
}

/// Internal implementation; all mutable state is confined to `queue`.
private final class CentralCore: NSObject, @unchecked Sendable {
  private let queue: DispatchQueue
  private let serviceUUID: CBUUID
  private let serviceUUIDString: String
  private let secureCBUUID = CBUUID(string: BmapBLE.secureCharacteristicUUID)
  private let unsecureCBUUID = CBUUID(string: BmapBLE.unsecureCharacteristicUUID)
  private let trace: (@Sendable (String) -> Void)?

  private var central: CBCentralManager?
  private var adapterState: BLEAdapterState = .unknown
  private var attempt: BLEConnectAttempt?

  private var activeLinkToken: UUID?
  private var activeLink: BmapBLELink?
  private var activeLinkPeripheral: CBPeripheral?
  private var activeLinkCharacteristic: CBCharacteristic?
  private var linkTermination: (token: UUID, error: BLEError)?

  init(serviceUUIDString: String, trace: (@Sendable (String) -> Void)?) {
    self.queue = DispatchQueue(
      label: "io.github.narendran-kannan.quietcontrol.ble.central"
    )
    self.serviceUUIDString = serviceUUIDString
    self.serviceUUID = CBUUID(string: serviceUUIDString)
    self.trace = trace
    super.init()
  }

  static func seconds(from duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds)
      + Double(components.attoseconds) / 1_000_000_000_000_000_000
  }

  private func milliseconds(_ seconds: Double) -> Int {
    guard seconds.isFinite, seconds > 0 else { return 0 }
    return Int(min(seconds * 1000.0, Double(Int.max / 2)))
  }

  func connect(
    prefer: UUID?,
    timeoutSeconds: Double,
    preference: BLECharacteristicPreference
  ) async throws -> BmapBLELink {
    let token = UUID()
    let cancelled = LockedFlag()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<BmapBLELink, Error>) in
        queue.async { [self] in
          startConnect(
            token: token,
            prefer: prefer,
            timeoutSeconds: timeoutSeconds,
            preference: preference,
            cancelled: cancelled,
            continuation: continuation
          )
        }
      }
    } onCancel: { [weak self] in
      cancelled.set()
      guard let self else { return }
      queue.async { [weak self] in
        self?.cancelConnect(token: token)
      }
    }
  }

  // MARK: - Connect state machine (all called on queue)

  private func ensureCentral() {
    guard central == nil else { return }
    central = CBCentralManager(
      delegate: self,
      queue: queue,
      options: [CBCentralManagerOptionShowPowerAlertKey: false]
    )
  }

  private func startConnect(
    token: UUID,
    prefer: UUID?,
    timeoutSeconds: Double,
    preference: BLECharacteristicPreference,
    cancelled: LockedFlag,
    continuation: CheckedContinuation<BmapBLELink, Error>
  ) {
    guard attempt == nil else {
      continuation.resume(throwing: BLEError.connectionInProgress)
      return
    }
    guard !cancelled.isSet else {
      continuation.resume(throwing: BLEError.cancelled)
      return
    }

    let newAttempt = BLEConnectAttempt(
      token: token,
      preferredIdentifier: prefer,
      timeoutSeconds: timeoutSeconds,
      preference: preference,
      continuation: continuation
    )
    attempt = newAttempt
    ensureCentral()

    let timeoutItem = DispatchWorkItem { [weak self] in
      self?.attemptTimedOut(token: token)
    }
    newAttempt.timeoutItem = timeoutItem
    queue.asyncAfter(
      deadline: .now() + .milliseconds(milliseconds(timeoutSeconds)),
      execute: timeoutItem
    )
    trace?("connect: starting (timeout \(timeoutSeconds)s)")

    switch BLEAdapterDecision.decision(for: adapterState) {
    case .ready:
      beginDiscovery(newAttempt)
    case .fail(let error):
      failAttempt(newAttempt, error: error)
    case .wait:
      trace?("connect: waiting for Bluetooth state (currently \(adapterState))")
    }
  }

  private func attemptTimedOut(token: UUID) {
    guard let attempt, attempt.token == token, attempt.lifecycle.isActive else { return }
    failAttempt(
      attempt,
      error: .timeout(operation: "connect", seconds: attempt.timeoutSeconds)
    )
  }

  private func cancelConnect(token: UUID) {
    guard let attempt, attempt.token == token, attempt.lifecycle.isActive else { return }
    trace?("connect: cancelled")
    failAttempt(attempt, error: .cancelled)
  }

  private func beginDiscovery(_ attempt: BLEConnectAttempt) {
    guard attempt === self.attempt, attempt.lifecycle.isActive,
      attempt.lifecycle.phase == .waitingForBluetooth
    else { return }
    attempt.lifecycle.setPhase(.findingPeripheral)

    if let preferred = attempt.preferredIdentifier, let central {
      if let known = central.retrievePeripherals(withIdentifiers: [preferred]).first {
        trace?("found cached peripheral for preferred identifier")
        attempt.discoveryPath = .cachedIdentifier
        attempt.advertisedName = known.name
        attempt.rssi = nil
        beginConnecting(attempt, peripheral: known)
        return
      }
    }

    if let central,
      let connected = central.retrieveConnectedPeripherals(withServices: [serviceUUID]).first
    {
      trace?("found already-connected peripheral with service \(serviceUUIDString)")
      attempt.discoveryPath = .connectedPeripheral
      attempt.advertisedName = connected.name
      attempt.rssi = nil
      beginConnecting(attempt, peripheral: connected)
      return
    }

    startServiceScan(attempt)
  }

  private func startServiceScan(_ attempt: BLEConnectAttempt) {
    guard attempt === self.attempt, attempt.lifecycle.isActive, let central else { return }
    attempt.lifecycle.setPhase(.scanningService)
    attempt.lifecycle.setScanActive(true)
    trace?("scanning for BMAP service \(serviceUUIDString)")
    central.scanForPeripherals(
      withServices: [serviceUUID],
      options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
    )

    // Give the service-filtered scan a bounded slice of the overall timeout so
    // the broad manufacturer-data fallback still has time to run.
    let serviceWindow = min(max(0.1, attempt.timeoutSeconds * 0.4), 6.0)
    let fallback = DispatchWorkItem { [weak self] in
      self?.serviceScanFallback(token: attempt.token)
    }
    attempt.fallbackItem?.cancel()
    attempt.fallbackItem = fallback
    queue.asyncAfter(
      deadline: .now() + .milliseconds(milliseconds(serviceWindow)),
      execute: fallback
    )
  }

  private func serviceScanFallback(token: UUID) {
    guard let attempt = self.attempt, attempt.token == token,
      attempt.lifecycle.phase == .scanningService,
      attempt.lifecycle.isActive
    else { return }
    stopScan(attempt)
    trace?(
      "no peripheral advertising service \(serviceUUIDString) yet; scanning broadly for manufacturer data 0x009E or a Bose-like name"
    )
    startBroadScan(attempt)
  }

  private func startBroadScan(_ attempt: BLEConnectAttempt) {
    guard attempt === self.attempt, attempt.lifecycle.isActive, let central else { return }
    attempt.lifecycle.setPhase(.scanningBroad)
    attempt.lifecycle.setScanActive(true)
    central.scanForPeripherals(
      withServices: nil,
      options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
    )
  }

  private func stopScan(_ attempt: BLEConnectAttempt) {
    attempt.fallbackItem?.cancel()
    attempt.fallbackItem = nil
    if attempt.lifecycle.scanActive {
      central?.stopScan()
    }
    attempt.lifecycle.setScanActive(false)
  }

  private func beginConnecting(_ attempt: BLEConnectAttempt, peripheral: CBPeripheral) {
    guard attempt === self.attempt, attempt.lifecycle.isActive, let central else { return }
    stopScan(attempt)
    attempt.peripheral = peripheral
    peripheral.delegate = self
    attempt.lifecycle.setPeripheralDelegateAttached(true)
    attempt.lifecycle.setPhase(.connecting)

    if peripheral.state == .connected {
      trace?("peripheral was already connected")
      attempt.lifecycle.setConnectionInUse(false)
      proceedToDiscoverServices(attempt, peripheral: peripheral)
      return
    }

    trace?("connecting to peripheral")
    attempt.lifecycle.setConnectionInUse(true)
    central.connect(peripheral, options: nil)
  }

  private func proceedToDiscoverServices(
    _ attempt: BLEConnectAttempt,
    peripheral: CBPeripheral
  ) {
    guard attempt === self.attempt, attempt.lifecycle.isActive else { return }
    attempt.lifecycle.setPhase(.discoveringService)
    trace?("discovering service \(serviceUUIDString)")
    peripheral.discoverServices([serviceUUID])
  }

  private func tryNextCandidate(_ attempt: BLEConnectAttempt) {
    guard attempt === self.attempt, attempt.lifecycle.isActive,
      let peripheral = attempt.peripheral
    else { return }

    if attempt.candidateIndex >= attempt.candidateQueue.count {
      let error =
        attempt.lastCandidateError
        ?? .characteristicUnavailable(
          "no usable candidate remained for preference \(attempt.preference.rawValue)")
      failAttempt(attempt, error: error)
      return
    }

    let candidate = attempt.candidateQueue[attempt.candidateIndex]
    guard
      let characteristic = attempt.characteristics.first(where: {
        knownUUIDString($0.uuid) == candidate.uuid
      })
    else {
      attempt.lastCandidateError = .characteristicUnavailable(
        "\(candidate.role.rawValue) characteristic \(candidate.uuid) disappeared")
      attempt.candidateIndex += 1
      tryNextCandidate(attempt)
      return
    }

    attempt.lifecycle.setPhase(.enablingNotifications)
    let info = BmapBLELinkInfo(
      peripheralIdentifier: peripheral.identifier,
      advertisedName: attempt.advertisedName,
      characteristicRole: candidate.role,
      characteristicUUID: candidate.uuid,
      usesWriteWithoutResponse: candidate.usesWriteWithoutResponse,
      rssi: attempt.rssi,
      discoveryPath: attempt.discoveryPath
    )
    let token = UUID()
    let link = BmapBLELink(
      info: info,
      token: token,
      trace: trace,
      sendSegments: { [weak self] segments in
        guard let self else { throw BLEError.closed }
        try await self.writeSegments(segments, token: token)
      },
      closeHandler: { [weak self] in
        guard let self else { return }
        await self.closeLink(token: token)
      }
    )
    attempt.pendingLink = link
    attempt.pendingCharacteristic = characteristic
    trace?("trying \(candidate.role.rawValue) characteristic \(candidate.uuid); enabling notifications")
    peripheral.setNotifyValue(true, for: characteristic)
  }

  private func candidateFailed(
    _ attempt: BLEConnectAttempt,
    characteristic: CBCharacteristic,
    error: BLEError
  ) {
    guard attempt === self.attempt, attempt.lifecycle.isActive else { return }
    attempt.lastCandidateError = error
    let pending = attempt.pendingLink
    attempt.pendingLink = nil
    attempt.pendingCharacteristic = nil
    pending?.abortFromCentral(error: error)
    attempt.peripheral?.setNotifyValue(false, for: characteristic)

    let hasNext =
      attempt.preference == .auto
      && attempt.candidateIndex + 1 < attempt.candidateQueue.count
    if hasNext {
      trace?(
        "characteristic \(knownUUIDString(characteristic.uuid)) failed: \(error.errorDescription ?? "unknown error"); trying next candidate"
      )
      attempt.candidateIndex += 1
      tryNextCandidate(attempt)
    } else {
      failAttempt(attempt, error: error)
    }
  }

  private func finishAttemptSuccess(
    _ attempt: BLEConnectAttempt,
    link: BmapBLELink,
    peripheral: CBPeripheral,
    characteristic: CBCharacteristic,
    candidate: BLECharacteristicCandidate
  ) {
    guard attempt === self.attempt, attempt.lifecycle.isActive else { return }
    let actions = attempt.lifecycle.finishReady()
    if actions.stopScan {
      central?.stopScan()
    }
    attempt.timeoutItem?.cancel()
    attempt.timeoutItem = nil
    attempt.fallbackItem?.cancel()
    attempt.fallbackItem = nil
    attempt.pendingLink = nil
    attempt.pendingCharacteristic = nil

    self.attempt = nil
    activeLinkToken = link.linkToken()
    activeLink = link
    activeLinkPeripheral = peripheral
    activeLinkCharacteristic = characteristic
    linkTermination = nil
    trace?(
      "selected \(candidate.role.rawValue) characteristic \(candidate.uuid); notifications enabled and confirmed"
    )
    attempt.continuation.resume(returning: link)
  }

  private func failAttempt(_ attempt: BLEConnectAttempt, error: BLEError) {
    guard attempt === self.attempt, let actions = attempt.lifecycle.abort() else { return }
    attempt.timeoutItem?.cancel()
    attempt.timeoutItem = nil
    attempt.fallbackItem?.cancel()
    attempt.fallbackItem = nil

    if actions.stopScan {
      central?.stopScan()
    }
    if let pending = attempt.pendingLink {
      pending.abortFromCentral(error: error)
      attempt.pendingLink = nil
      attempt.pendingCharacteristic = nil
    }
    if let peripheral = attempt.peripheral {
      if actions.removePeripheralDelegate {
        peripheral.delegate = nil
      }
      if actions.cancelPeripheralConnection {
        central?.cancelPeripheralConnection(peripheral)
      }
    }
    self.attempt = nil
    trace?("connect failed: \(error)")
    attempt.continuation.resume(throwing: error)
  }

  private func knownUUIDString(_ uuid: CBUUID) -> String {
    if uuid == secureCBUUID {
      return BmapBLE.secureCharacteristicUUID
    }
    if uuid == unsecureCBUUID {
      return BmapBLE.unsecureCharacteristicUUID
    }
    return uuid.uuidString.uppercased()
  }

  private func descriptor(for characteristic: CBCharacteristic) -> BLECharacteristicDescriptor {
    BLECharacteristicDescriptor(
      uuid: knownUUIDString(characteristic.uuid),
      hasNotify: characteristic.properties.contains(.notify),
      hasWriteWithoutResponse: characteristic.properties.contains(.writeWithoutResponse),
      hasWrite: characteristic.properties.contains(.write)
    )
  }

  private func characteristicUnavailableDetail(
    preference: BLECharacteristicPreference,
    descriptors: [BLECharacteristicDescriptor]
  ) -> String {
    let known = descriptors.filter {
      $0.uuid == BmapBLE.secureCharacteristicUUID || $0.uuid == BmapBLE.unsecureCharacteristicUUID
    }
    let described = known.map { descriptor -> String in
      let role =
        descriptor.uuid == BmapBLE.secureCharacteristicUUID ? "secure" : "unsecure"
      return
        "\(role) \(descriptor.uuid) (notify=\(descriptor.hasNotify), writeWithoutResponse=\(descriptor.hasWriteWithoutResponse))"
    }.joined(separator: ", ")
    let base =
      "preference \(preference.rawValue); no characteristic has both notify and writeWithoutResponse"
    return described.isEmpty ? base : "\(base) [\(described)]"
  }

  // MARK: - Write and close paths (async → queue)

  private func terminationError(for token: UUID) -> BLEError? {
    if let linkTermination, linkTermination.token == token {
      return linkTermination.error
    }
    return nil
  }

  func writeSegments(_ segments: [[UInt8]], token: UUID) async throws {
    try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<Void, Error>) in
      queue.async { [self] in
        guard activeLinkToken == token,
          let peripheral = activeLinkPeripheral,
          let characteristic = activeLinkCharacteristic
        else {
          continuation.resume(throwing: terminationError(for: token) ?? .closed)
          return
        }
        guard peripheral.state == .connected else {
          continuation.resume(throwing: BLEError.disconnected(reason: nil))
          return
        }
        guard characteristic.properties.contains(.writeWithoutResponse) else {
          continuation.resume(
            throwing: BLEError.writeFailed(
              "characteristic \(knownUUIDString(characteristic.uuid)) does not support write without response"
            )
          )
          return
        }
        for segment in segments {
          guard activeLinkToken == token else {
            continuation.resume(throwing: terminationError(for: token) ?? .closed)
            return
          }
          guard peripheral.state == .connected else {
            continuation.resume(throwing: BLEError.disconnected(reason: nil))
            return
          }
          peripheral.writeValue(Data(segment), for: characteristic, type: .withoutResponse)
        }
        continuation.resume()
      }
    }
  }

  func closeLink(token: UUID) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      queue.async { [self] in
        guard activeLinkToken == token else {
          continuation.resume()
          return
        }
        let peripheral = activeLinkPeripheral
        activeLinkToken = nil
        activeLink = nil
        activeLinkPeripheral = nil
        activeLinkCharacteristic = nil
        linkTermination = (token, .closed)
        peripheral?.delegate = nil
        if let peripheral {
          central?.cancelPeripheralConnection(peripheral)
        }
        trace?("link closed")
        continuation.resume()
      }
    }
  }

  private func terminateActiveLinkFromCentral(
    reason: String?,
    cancelPeripheral: Bool
  ) {
    guard let token = activeLinkToken else { return }
    let link = activeLink
    let peripheral = activeLinkPeripheral
    let error = BLEError.disconnected(reason: reason)
    activeLinkToken = nil
    activeLink = nil
    activeLinkPeripheral = nil
    activeLinkCharacteristic = nil
    linkTermination = (token, error)
    peripheral?.delegate = nil
    if cancelPeripheral, let peripheral {
      central?.cancelPeripheralConnection(peripheral)
    }
    link?.handleUnexpectedDisconnect(reason: reason)
  }
}

// MARK: - CoreBluetooth state mapping

extension BLEAdapterState {
  init(_ state: CBManagerState) {
    switch state {
    case .unknown:
      self = .unknown
    case .resetting:
      self = .resetting
    case .unsupported:
      self = .unsupported
    case .unauthorized:
      self = .unauthorized
    case .poweredOff:
      self = .poweredOff
    case .poweredOn:
      self = .poweredOn
    @unknown default:
      self = .unknown
    }
  }
}

// MARK: - CBCentralManagerDelegate

extension CentralCore: CBCentralManagerDelegate {
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    let state = BLEAdapterState(central.state)
    adapterState = state
    trace?("Bluetooth state: \(state)")

    if let attempt, attempt.lifecycle.isActive {
      switch BLEAdapterDecision.decision(for: state) {
      case .ready:
        if attempt.lifecycle.phase == .waitingForBluetooth {
          beginDiscovery(attempt)
        }
      case .fail(let error):
        failAttempt(attempt, error: error)
      case .wait:
        if attempt.lifecycle.phase != .waitingForBluetooth {
          failAttempt(
            attempt,
            error: .bluetoothUnavailable("adapter entered \(state) state while connecting")
          )
        }
      }
    }

    if state != .poweredOn && activeLinkToken != nil {
      terminateActiveLinkFromCentral(
        reason: "Bluetooth became unavailable (\(state))",
        cancelPeripheral: true
      )
    }
  }

  func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    guard let attempt, attempt.lifecycle.isActive else { return }
    let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
    let manufacturerData = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
      .map { [UInt8]($0) }
    let rssiValue = RSSI.intValue
    let capturedRSSI: Int? = rssiValue == 127 ? nil : rssiValue

    switch attempt.lifecycle.phase {
    case .scanningService:
      attempt.discoveryPath = .serviceScan
      attempt.advertisedName = localName ?? peripheral.name
      attempt.rssi = capturedRSSI
      stopScan(attempt)
      trace?("found peripheral advertising service \(serviceUUIDString)")
      beginConnecting(attempt, peripheral: peripheral)

    case .scanningBroad:
      guard
        BLEAdvertisementMatcher.matchesBose(
          manufacturerData: manufacturerData,
          advertisedName: localName,
          peripheralName: peripheral.name
        )
      else { return }
      attempt.discoveryPath = .broadScan
      attempt.advertisedName = localName ?? peripheral.name
      attempt.rssi = capturedRSSI
      stopScan(attempt)
      trace?("matched peripheral via Bose manufacturer data (0x009E) or Bose-like name")
      beginConnecting(attempt, peripheral: peripheral)

    default:
      return
    }
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard let attempt, attempt.lifecycle.isActive,
      attempt.peripheral === peripheral,
      attempt.lifecycle.phase == .connecting
    else { return }
    trace?("connected")
    proceedToDiscoverServices(attempt, peripheral: peripheral)
  }

  func centralManager(
    _ central: CBCentralManager,
    didFailToConnect peripheral: CBPeripheral,
    error: Error?
  ) {
    guard let attempt, attempt.lifecycle.isActive, attempt.peripheral === peripheral else {
      return
    }
    failAttempt(
      attempt,
      error: .connectionFailed(error?.localizedDescription ?? "unknown connection error")
    )
  }

  func centralManager(
    _ central: CBCentralManager,
    didDisconnectPeripheral peripheral: CBPeripheral,
    error: Error?
  ) {
    if let attempt, attempt.lifecycle.isActive, attempt.peripheral === peripheral {
      failAttempt(attempt, error: .disconnected(reason: error?.localizedDescription))
      return
    }
    if activeLinkToken != nil, activeLinkPeripheral === peripheral {
      let reason = error?.localizedDescription
      trace?("peripheral disconnected: \(reason ?? "no error detail")")
      terminateActiveLinkFromCentral(reason: reason, cancelPeripheral: false)
    }
  }
}

// MARK: - CBPeripheralDelegate

extension CentralCore: CBPeripheralDelegate {
  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let attempt, attempt.lifecycle.isActive, attempt.peripheral === peripheral else {
      return
    }
    if let error {
      failAttempt(attempt, error: .serviceDiscoveryFailed(error.localizedDescription))
      return
    }
    guard
      let service = (peripheral.services ?? []).first(where: { $0.uuid == serviceUUID })
    else {
      failAttempt(attempt, error: .serviceNotFound(uuid: serviceUUIDString))
      return
    }
    attempt.service = service
    attempt.lifecycle.setPhase(.discoveringCharacteristics)
    trace?("discovered service \(serviceUUIDString)")
    peripheral.discoverCharacteristics([secureCBUUID, unsecureCBUUID], for: service)
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didDiscoverCharacteristicsFor service: CBService,
    error: Error?
  ) {
    guard let attempt, attempt.lifecycle.isActive, attempt.peripheral === peripheral,
      service.uuid == serviceUUID
    else { return }
    if let error {
      failAttempt(attempt, error: .characteristicDiscoveryFailed(error.localizedDescription))
      return
    }
    let characteristics = service.characteristics ?? []
    attempt.characteristics = characteristics
    let descriptors = characteristics.map { descriptor(for: $0) }
    let candidates = BLECharacteristicSelector.rankedCandidates(
      from: descriptors,
      preference: attempt.preference
    )
    trace?("discovered \(characteristics.count) candidate characteristic(s)")
    guard !candidates.isEmpty else {
      failAttempt(
        attempt,
        error: .characteristicUnavailable(
          characteristicUnavailableDetail(
            preference: attempt.preference,
            descriptors: descriptors
          )
        )
      )
      return
    }
    attempt.candidateQueue = candidates
    attempt.candidateIndex = 0
    attempt.lastCandidateError = nil
    attempt.lifecycle.setPhase(.enablingNotifications)
    tryNextCandidate(attempt)
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard let attempt, attempt.lifecycle.isActive, attempt.peripheral === peripheral,
      attempt.lifecycle.phase == .enablingNotifications,
      let pendingCharacteristic = attempt.pendingCharacteristic,
      pendingCharacteristic.uuid == characteristic.uuid,
      attempt.candidateIndex < attempt.candidateQueue.count
    else { return }
    let candidate = attempt.candidateQueue[attempt.candidateIndex]
    let uuidString = knownUUIDString(characteristic.uuid)

    if let error {
      candidateFailed(
        attempt,
        characteristic: characteristic,
        error: .notificationsFailed(
          uuid: uuidString,
          reason: error.localizedDescription
        )
      )
      return
    }
    guard characteristic.isNotifying else {
      candidateFailed(
        attempt,
        characteristic: characteristic,
        error: .notificationsFailed(
          uuid: uuidString,
          reason: "CoreBluetooth did not enable notifications"
        )
      )
      return
    }
    guard let link = attempt.pendingLink else {
      failAttempt(attempt, error: .notReady)
      return
    }
    finishAttemptSuccess(
      attempt,
      link: link,
      peripheral: peripheral,
      characteristic: characteristic,
      candidate: candidate
    )
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateValueFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    if let error {
      trace?("notification read error: \(error.localizedDescription)")
      return
    }
    guard let value = characteristic.value else { return }
    let segment = [UInt8](value)

    if let attempt, attempt.lifecycle.isActive,
      let pending = attempt.pendingCharacteristic,
      pending.uuid == characteristic.uuid,
      let link = attempt.pendingLink
    {
      link.receiveRawSegment(segment)
      return
    }
    if activeLinkToken != nil,
      let selected = activeLinkCharacteristic,
      selected.uuid == characteristic.uuid,
      let link = activeLink
    {
      link.receiveRawSegment(segment)
    }
  }
}
